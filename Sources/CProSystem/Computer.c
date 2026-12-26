#include "Computer.h"
#include "libretro.h"
#include <dlfcn.h>
#include <string.h>

static PlayerOutput screen;
static uint8_t pixels[400 * 300 * 4];
static int16_t samples[4096];
static const char *machine;
static bool useBasic, usePAL, rgb565, loaded;
static uint8_t font[1024];
static uint8_t basicImage[0x9c00];
static size_t imageStart, imageEnd;
static unsigned bootFrames;
static bool relocateBasic, replugged, nord;
static uint8_t *guestRAM;
static bool fontPending, hasFont, tapeIntro;
static const uint8_t *keyboard;
static size_t keyCount;
static unsigned buttons;
static bool fourPorts, penDown, saturnBridge, shipBridge;
static int (*mountDisk)(int, const char *, int);
static void (*latchPen)(int, int);

void computer_pen(int x, int y) {
    if (!loaded || !fourPorts || !latchPen) return;
    penDown = x >= 0 && x < 336 && y >= 0 && y < 240;
    // The 320 by 192 playfield starts at (8,24). A pen tick covers two pixels.
    latchPen(penDown ? 72 + x / 2 : 0, penDown ? (y >= 238 ? 123 : 5 + y / 2) : -1);
}

static struct retro_disk_control_callback drive;
static void (*runFrame)(void), (*reboot)(void), (*unload)(void), (*finish)(void);

static bool environment(unsigned command, void *data) {
    if (!data) return false;
    switch (command) {
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
    case RETRO_ENVIRONMENT_GET_CONTENT_DIRECTORY:
    case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
        *(const char **)data = ".";
        return true;
    case RETRO_ENVIRONMENT_SET_DISK_CONTROL_INTERFACE:
        drive = *(struct retro_disk_control_callback *)data;
        return true;
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: {
        enum retro_pixel_format fmt = *(enum retro_pixel_format *)data;
        rgb565 = fmt == RETRO_PIXEL_FORMAT_RGB565;
        return rgb565 || fmt == RETRO_PIXEL_FORMAT_XRGB8888;
    }
    case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO:
        screen.fps = ((struct retro_system_av_info *)data)->timing.fps;
        return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE: {
        struct retro_variable *v = data;
        if (!v->key) return false;
        static const char *const options[][2] = {
            {"atari800_os_800", "AltirraOS"}, {"atari800_os_xl", "AltirraOS"},
            {"atari800_basic_version", "Altirra BASIC"}, {"atari800_keyboard", "poll"},
            {"atari800_resolution", "336x240"}, {"atari800_cfg", "disabled"}, {"atari800_cassboot", "auto"},
            {"atari800_sioaccel", "enabled"}, {"atari800_vkbd_enabled", "disabled"},
            {"atari800_rdevice", "disabled"}, {"atari800_pdevice", "disabled"},
            {"atari800_pokey_stereo", "disabled"}, {"atarixegs_keyboard_detached", "disabled"}
        };
        v->value = NULL;
        if (!strcmp(v->key, "atari800_system")) v->value = machine;
        if (!strcmp(v->key, "atari800_ntscpal")) v->value = usePAL ? "PAL" : "NTSC";
        if (!strcmp(v->key, "atari800_internalbasic")) v->value = useBasic ? "enabled" : "disabled";
        for (size_t i = 0; i < sizeof(options)/sizeof(options[0]); ++i)
            if (!strcmp(v->key, options[i][0])) v->value = options[i][1];
        return v->value != NULL;
    }
    default: return false;
    }
}

static void video(const void *data, unsigned w, unsigned h, size_t pitch) {
    unsigned stride = rgb565 ? 2 : 4;
    if (!data || !w || !h || w > 400 || h > 300 || pitch < w * stride || pitch > 4096) return;
    screen.width = w;
    screen.height = h;
    screen.pixels = pixels;
    uint8_t *dst = pixels;
    for (unsigned y = 0; y < h; ++y) {
        const uint8_t *src = (const uint8_t *)data + y * pitch;
        for (unsigned x = 0; x < w; ++x, src += stride) {
            if (rgb565) {
                unsigned p = src[0] | src[1] << 8;
                *dst++ = (p >> 11) * 255 / 31;
                *dst++ = ((p >> 5) & 63) * 255 / 63;
                *dst++ = (p & 31) * 255 / 31;
            } else {
                *dst++ = src[2]; *dst++ = src[1]; *dst++ = src[0];
            }
            *dst++ = 255;
        }
    }
}

static size_t audio(const int16_t *data, size_t frames) {
    if (!data || frames > 2048 - screen.samples) return 0;
    memcpy(samples + 2 * screen.samples, data, frames * 2 * sizeof(*data));
    screen.samples += frames;
    return frames;
}
static void pair(int16_t left, int16_t right) {
    int16_t frame[] = {left, right};
    audio(frame, 1);
}
static void poll(void) {}
static int16_t input(unsigned port, unsigned device, unsigned index, unsigned id) {
    // Some pen programs sense contact on STICK(3) bit 2. No position data.
    if (fourPorts && port == 3 && !index && device == RETRO_DEVICE_JOYPAD)
        return id == RETRO_DEVICE_ID_JOYPAD_LEFT && (penDown ||
               (keyboard && keyCount > RETROK_F6 && keyboard[RETROK_F6]));
    if (port > 1 || index || (fourPorts && device == RETRO_DEVICE_KEYBOARD && id == RETROK_F6)) return 0;
    if (device == RETRO_DEVICE_KEYBOARD) return !port && keyboard && id < keyCount && keyboard[id];
    return device == RETRO_DEVICE_JOYPAD && id < 16 && (buttons & (1u << (id + port * 16)));
}

bool computer_open(const char *library, const char *path, unsigned model, bool pal, bool basic) {
    static const char *const machines[] = {"800XL (64K)", "400/800 (OS B)", "130XE (128K)", "XEGS", "Modern XL/XE(320K CS)"};
    if (loaded || model >= sizeof machines / sizeof machines[0] || !library || !path || strlen(path) > 180) return false;
    machine = machines[model];
    fourPorts = model == 1;
    usePAL = pal;
    useBasic = basic;
    void *core = dlopen(library, RTLD_LOCAL | RTLD_NOW | RTLD_FIRST);
    if (!core) return false;
#define SYMBOL(name) __typeof__(&retro_##name) name = dlsym(core, "retro_" #name); if (!name) return false
    SYMBOL(set_environment);
    SYMBOL(set_video_refresh);
    SYMBOL(set_audio_sample);
    SYMBOL(set_audio_sample_batch);
    SYMBOL(set_input_poll);
    SYMBOL(set_input_state);
    SYMBOL(init);
    SYMBOL(load_game);
    SYMBOL(get_memory_data);
    SYMBOL(get_memory_size);
    SYMBOL(run);
    SYMBOL(reset);
    SYMBOL(unload_game);
    SYMBOL(deinit);
#undef SYMBOL
    mountDisk = dlsym(core, "SIO_Mount");
    latchPen = dlsym(core, "retro_vcs_pen");
    penDown = false;
    if (latchPen) latchPen(0, -1);
    runFrame = run; reboot = reset; unload = unload_game; finish = deinit;
    screen = (PlayerOutput){.stereo = samples, .fps = pal ? 49.86 : 59.92, .rate = 44100};
    set_environment(environment);
    set_video_refresh(video);
    set_audio_sample(pair);
    set_audio_sample_batch(audio);
    set_input_poll(poll);
    set_input_state(input);
    init();
    struct retro_game_info info = {.path = path};
    loaded = load_game(*path ? &info : NULL);
    guestRAM = loaded && get_memory_size(RETRO_MEMORY_SYSTEM_RAM) == 65536
        ? get_memory_data(RETRO_MEMORY_SYSTEM_RAM) : NULL;
    return loaded;
}

// Wait for BASIC to finish loading the saved program before restoring its
// companion code. Never write the interpreter, I/O, OS or live BASIC workspace.
bool computer_set_basic_memory(const uint8_t *bytes, size_t count) {
    if (!loaded || !guestRAM || !useBasic || !bytes) return false;
    switch (count) {
    case 0x3b70:
        imageStart = 0x3100;
        imageEnd = count;
        memcpy(basicImage + 0x600, bytes + 0x600, 194);
        break;
    case 0xb900: imageStart = 0x5100; imageEnd = sizeof basicImage; break;
    case 0x6800: imageStart = 0x2301; imageEnd = count; break;
    case 0x9b00:
        imageStart = 0x8050;
        imageEnd = count;
        memcpy(basicImage + 0x600, bytes + 0x600, 256);
        break;
    case 0x9b62: imageStart = 0x2300; imageEnd = count; break;
    default: return false;
    }
    relocateBasic = count == 0x9b62;
    memcpy(basicImage + imageStart, bytes + imageStart, imageEnd - imageStart);
    bootFrames = 120;
    return true;
}

static void restore_basic_memory(void) {
    --bootFrames;
    // Reserve low memory for the disk program's sound driver before BASIC starts.
    if (relocateBasic && guestRAM[0x2e8] == 7) {
        guestRAM[0x2e7] = 0x71;
        guestRAM[0x2e8] = 0x17;
    }
    unsigned base = guestRAM[0x80] + 256u * guestRAM[0x81];
    unsigned end = guestRAM[0x8c] + 256u * guestRAM[0x8d];
    unsigned expected = relocateBasic ? 0x2108 : imageEnd == 0x6800 ? 0x2301 : 0x5097;
    if (imageEnd == 0x3b70) expected = 0x2792;
    if (imageEnd == 0x9b00) expected = 0x8050;
    if (base == (relocateBasic ? 0x1771u : 0x700u) && end == expected) {
        if (imageEnd == 0x3b70) memcpy(guestRAM + 0x600, basicImage + 0x600, 194);
        if (imageEnd == 0x9b00) memcpy(guestRAM + 0x600, basicImage + 0x600, 256);
        memcpy(guestRAM + imageStart, basicImage + imageStart, imageEnd - imageStart);
        bootFrames = 0;
    }
}

// Turbo BASIC banks out the XL ROM. Its default display interrupt then
// enters a BASIC fill loop at $FDE1. Only in that bank, return via the
// adjacent RTI instead. Keep the indirect jump for custom handlers.
static void ship_display_interrupt(bool enabled) {
    static const uint8_t prefix[] = {0x68,0x40,0x2c,0x0f,0xd4,0x10,0x03};
    static const uint8_t indirect[] = {0x6c,0x00,0x02};
    static const uint8_t idle[] = {0x4c,0xaa,0x24};
    if (!guestRAM || memcmp(guestRAM + 0x24a9, prefix, sizeof prefix)) return;
    uint8_t *jump = guestRAM + 0x24b0;
    bool skip = enabled && guestRAM[0x200] == 0xe1 && guestRAM[0x201] == 0xfd;
    if (!memcmp(jump, skip ? indirect : idle, sizeof indirect)) {
        memcpy(jump, skip ? idle : indirect, sizeof indirect);
    }
}

// Banzai restores an XL snapshot inside an OS call. Capture the active
// replacement OS vectors before decompression and resume at the caller
// via its own RTS. Do not transplant unrelated state or change the disk.
static bool boardBridge, vectorsReady;
static uint8_t interrupts[24], vertical[4], editor[2];

static void resume_board(void) {
    static const uint8_t stack[] = {0x40,0x7b,0x40,0xff,0xa0,0x10,0xf3,0xd8,0x21,0x83,0xef};
    static const uint8_t caller[] = {0x60,0xee,0x01,0xd3,0x06,0x2a,0x20,0xfd,0xf2,0xce,0x01,0xd3};
    static const uint8_t snapshot[] = {0xe2,0xc0,0x8a,0xc2};
    if (!vectorsReady && guestRAM[0x200] == 0x55 && guestRAM[0x201] == 0xc0 &&
        guestRAM[0x222] == 0x0c && guestRAM[0x223] == 0xc0 &&
        guestRAM[0x346] == 0xba && guestRAM[0x347] == 0xfa) {
        memcpy(interrupts, guestRAM + 0x200, sizeof interrupts);
        memcpy(vertical, guestRAM + 0x222, sizeof vertical);
        memcpy(editor, guestRAM + 0x346, sizeof editor);
        vectorsReady = true;
    }
    if (!vectorsReady || memcmp(guestRAM + 0x1b0c, stack, sizeof stack) ||
        memcmp(guestRAM + 0x21d0, caller, sizeof caller) ||
        memcmp(guestRAM + 0x222, snapshot, sizeof snapshot) ||
        guestRAM[0x346] != 0xaf || guestRAM[0x347] != 0xf2) return;
    memcpy(guestRAM + 0x200, interrupts, sizeof interrupts);
    memcpy(guestRAM + 0x222, vertical, sizeof vertical);
    memcpy(guestRAM + 0x346, editor, sizeof editor);
    guestRAM[0x1b11] = 0xd0;
    guestRAM[0x1b12] = 0x21;
    vectorsReady = false;
}

// Replugged unpacks private XL OS calls after boot. Recognize only the
// original instructions and redirect deferred vertical blank exits to XITVBV.
bool computer_set_interrupt_profile(ComputerInterrupt profile) {
    if (!loaded || !guestRAM || (unsigned)profile > ComputerBoard) return false;
    if (shipBridge && profile != ComputerShip) ship_display_interrupt(false);
    shipBridge = profile == ComputerShip;
    boardBridge = profile == ComputerBoard;
    vectorsReady = false;
    saturnBridge = profile == ComputerSaturn;
    replugged = profile == ComputerMaze;
    nord = profile == ComputerAdventure;
    return true;
}

static void restore_vbi_exits(void) {
    static const unsigned sites[] = {
        0x20da, 0x20e4, 0x20f7, 0x212b, 0x21d8, 0x25ce,
        0x25d9, 0x2678, 0x2acf, 0x2ae8, 0x2af0, 0x2cd4
    };
    for (size_t i = 0; i < sizeof sites / sizeof sites[0]; ++i) {
        uint8_t *jump = guestRAM + sites[i];
        if (jump[0] == 0x4c && jump[1] == 0x8a && jump[2] == 0xc2) {
            jump[1] = 0x62;
            jump[2] = 0xe4;
        }
    }
    static const uint8_t restore[] = {0xa2, 0x8a, 0xa0, 0xc2, 0x8e, 0x24, 2, 0x8c, 0x25, 2};
    if (!memcmp(guestRAM + 0x537d, restore, sizeof restore)) {
        guestRAM[0x537e] = 0x62;
        guestRAM[0x5380] = 0xe4;
    }
}

PlayerOutput computer_step(unsigned mask, const uint8_t *keys, size_t count) {
    if (!loaded) return (PlayerOutput){0};
    buttons = mask; keyboard = keys; keyCount = count;
    screen.samples = 0;
    runFrame();
    if (boardBridge && guestRAM) resume_board();
    if (shipBridge) ship_display_interrupt(true);
    if (replugged && guestRAM) restore_vbi_exits();
    // The verified loader unpacks an NMI trampoline in guest RAM.
    // Its jump to the original XL handler must follow Altirra XL's vector.
    static const uint8_t trampoline[] = {
        0x48,0xad,0x01,0xd3,0x48,0x09,0x01,0x8d,0x01,0xd3,0xa9,0x62,
        0x48,0xa9,0x2d,0x48,0x08,0x68,0x29,0xfb,0x48,0x4c,0x18,0xc0
    };
    if (saturnBridge && guestRAM && !memcmp(guestRAM + 0x6200, trampoline, sizeof trampoline)) {
        guestRAM[0x6216] = 0x8e;
        guestRAM[0x6217] = 0xc1;
    }
    // Once the adventure has loaded, its title picture reuses the intro
    // handler's page. Return VVBLKI to SYSVBV before the screen clear.
    if (nord && guestRAM && guestRAM[0x222] == 3 && guestRAM[0x223] == 0x90 &&
        guestRAM[0x5cf5] == 0x96 && guestRAM[0x5cf6] == 0x7e) {
        guestRAM[0x222] = 0x5f;
        guestRAM[0x223] = 0xe4;
    }
    if (bootFrames && guestRAM) restore_basic_memory();
    // Wait for the program to select its character page after OS memory initialization.
    const unsigned fontPage = tapeIntro ? 0x18 : 0x64;
    if (fontPending && guestRAM && guestRAM[0x2f4] == fontPage) {
        memcpy(guestRAM + fontPage * 256, font, sizeof font);
        fontPending = false;
    }
    keyboard = NULL;
    return screen;
}

// Only allow session-local ATR basenames. The pinned SIO API is one-based.
static bool localDisk(const char *name) {
    if (!name || strlen(name) != 40 || strcmp(name + 36, ".atr")) return false;
    return strspn(name, "0123456789ABCDEFabcdef-") == 36;
}

bool computer_pair(const char *first, const char *second) {
    if (!loaded || !mountDisk || !localDisk(first) || !localDisk(second) ||
        !strcmp(first, second)) return false;
    return mountDisk(2, second, 1) && mountDisk(1, first, 1);
}

bool computer_pen_sample(int column, int line, int stick) {
    return loaded && guestRAM && guestRAM[564] == column && guestRAM[565] == line &&
           guestRAM[635] == stick && guestRAM[632] == 15;
}

bool computer_swap(const char *path) {
    if (!loaded || !path || strlen(path) > 180 || !drive.set_eject_state ||
        !drive.replace_image_index || !drive.get_num_images || !drive.get_num_images()) return false;
    struct retro_game_info info = {.path = path};
    return drive.set_eject_state(true) && drive.replace_image_index(0, &info) &&
           drive.set_eject_state(false);
}

// Stop only this edition at the DATRI loader, before its private ROM call.
bool computer_tape_boundary(void) {
    static const uint8_t loader[] = {0xa2,0xa0,0xa0,5,0x20,0x42,0xc6};
    return loaded && tapeIntro && !fontPending && guestRAM &&
           !memcmp(guestRAM + 0x400, loader, sizeof loader);
}

bool computer_set_charset(const uint8_t *bytes, size_t count, bool intro) {
    if (!loaded || !guestRAM || !bytes || count != sizeof font) return false;
    tapeIntro = intro;
    memcpy(font, bytes, sizeof font);
    fontPending = hasFont = true;
    return true;
}

void computer_reset(void) {
    if (loaded) {
        vectorsReady = false;
        fontPending = hasFont;
        if (imageEnd) bootFrames = 120;
        reboot();
    }
}
void computer_close(void) {
    bootFrames = 0;
    imageStart = imageEnd = 0;
    memset(basicImage, 0, sizeof basicImage);
    replugged = nord = saturnBridge = shipBridge = false;
    vectorsReady = boardBridge = false;
    guestRAM = NULL;
    tapeIntro = fontPending = hasFont = false;
    memset(font, 0, sizeof font);
    if (loaded) { unload(); finish(); loaded = false; }
}
