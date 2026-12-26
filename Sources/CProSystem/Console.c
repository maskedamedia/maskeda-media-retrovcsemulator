// The main actor serializes access to each libretro module and its callbacks.
#include "Player.h"
#include "libretro.h"
#include <dlfcn.h>
#include <string.h>

#define CORE_API(X) X(api_version) X(init) X(deinit) X(load_game) X(unload_game) \
    X(set_environment) X(set_video_refresh) X(set_audio_sample) X(set_audio_sample_batch) \
    X(set_input_poll) X(set_input_state) X(set_controller_port_device) X(get_system_av_info) \
    X(get_memory_data) X(get_memory_size) X(run) X(reset) X(serialize_size) X(serialize) X(unserialize)
#define FIELD(name) __typeof__(&retro_##name) name;
static struct {
    CORE_API(FIELD)
    void *handle;
    struct retro_game_info_ext cartridge;
    bool initialized, loaded, atari5200;
    enum retro_pixel_format format;
    PlayerOutput output;
    uint16_t buttons[2];
    int16_t axes[2][2][2];
} core;

static uint8_t rgba[1024 * 576 * 4];
static int16_t stereo[8192 * 2];

// Per-machine settings, independent of cartridge state and controller data.
static unsigned color, artifact, quality;
static bool phosphor, unlimited, soften, changed;

void console_media(unsigned palette, unsigned mode, unsigned synthesis,
                   bool blend, bool sprites, bool filter, const uint16_t levels[6]) {
    changed |= color != palette || artifact != mode || quality != synthesis ||
               phosphor != blend || unlimited != sprites || soften != filter;
    color = palette;
    artifact = mode;
    quality = synthesis;
    phosphor = blend;
    unlimited = sprites;
    soften = filter;
    changed |= player_set_channel_gains(levels);
}

static const char *media_option(const char *key) {
    static const char *const vcs[] = {"standard", "z26", "josho", "rv-ntsc", "rv-pal"};
    static const char *const nes[] = {"default", "rgb", "ntsc-hardware-fbx", "wavebeam"};
    static const char *const modes[] = {"none", "blue/brown 1", "blue/brown 2", "GTIA", "CTIA"};
    static const char *const audio[] = {"Low", "High", "Very High"};
    if (!strcmp(key, "stella_palette")) return vcs[color < 5 ? color : 0];
    if (!strcmp(key, "stella_phosphor")) return phosphor ? "on" : "off";
    if (!strcmp(key, "a5200_artifacting_mode")) return modes[artifact < 5 ? artifact : 0];
    if (!strcmp(key, "a5200_low_pass_filter")) return soften ? "enabled" : "disabled";
    if (!strcmp(key, "fceumm_palette")) return nes[color < 4 ? color : 0];
    if (!strcmp(key, "fceumm_nospritelimit")) return unlimited ? "enabled" : "disabled";
    if (!strcmp(key, "fceumm_sndquality")) return audio[quality < 3 ? quality : 0];
    return NULL;
}

static bool timing(const struct retro_system_av_info *info) {
    double fps = info->timing.fps, rate = info->timing.sample_rate;
    if (!(fps >= 40 && fps <= 75 && rate >= 8000 && rate <= 192000)) return false;
    core.output.fps = fps;
    core.output.rate = rate;
    return true;
}

static bool environment(unsigned cmd, void *data) {
    if (!data) return false;
    switch (cmd) {
        case 0x52564353u: // Private mixer request from the three pinned core builds.
            for (unsigned i = 0; i < 5; ++i) {
                unsigned gain = player_channel_gain(i);
                memcpy((uint8_t *)data + i * sizeof gain, &gain, sizeof gain);
            }
            return true;
        case RETRO_ENVIRONMENT_SET_CONTENT_INFO_OVERRIDE:
            return core.cartridge.data != NULL;
        case RETRO_ENVIRONMENT_GET_GAME_INFO_EXT:
            if (!core.cartridge.data) return false;
            *(const struct retro_game_info_ext **)data = &core.cartridge;
            return true;
        case RETRO_ENVIRONMENT_GET_CAN_DUPE:
            *(bool *)data = true;
            return true;
        case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: {
            enum retro_pixel_format format = *(enum retro_pixel_format *)data;
            if (format != RETRO_PIXEL_FORMAT_RGB565 && format != RETRO_PIXEL_FORMAT_XRGB8888)
                return false;
            core.format = format;
            return true;
        }
        case RETRO_ENVIRONMENT_GET_VARIABLE: {
            struct retro_variable *option = data;
            option->value = NULL;
            if (!option->key) return false;
            option->value = media_option(option->key);
            if (!strcmp(option->key, "a5200_bios")) option->value = "internal";
            if (!strcmp(option->key, "a5200_enable_new_pokey")) option->value = "enabled";
            // The frontend already calibrates each physical stick.
            if (!strcmp(option->key, "a5200_analog_deadzone") ||
                !strcmp(option->key, "stella_paddle_analog_deadzone")) option->value = "0";
            return option->value != NULL;
        }
        case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
            *(bool *)data = changed;
            changed = false;
            return true;
        case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO:
            return timing(data);
        case RETRO_ENVIRONMENT_SET_GEOMETRY:
            return true;
        default:
            return false;
    }
}

static void video(const void *data, unsigned w, unsigned h, size_t pitch) {
    if (!data) return; // Repeat the previous picture.
    bool rgb565 = core.format == RETRO_PIXEL_FORMAT_RGB565;
    core.output.pixels = NULL;
    if (!w || !h || w > 1024 || h > 576 || pitch < w * (rgb565 ? 2 : 4) || pitch > 65536)
        return;
    uint8_t *dst = rgba;
    for (unsigned y = 0; y < h; y++) {
        const uint8_t *src = (const uint8_t *)data + y * pitch;
        for (unsigned x = 0; x < w; x++) {
            if (rgb565) {
                uint16_t pixel;
                memcpy(&pixel, src, 2);
                *dst++ = (pixel >> 11) * 255 / 31;
                *dst++ = ((pixel >> 5) & 63) * 255 / 63;
                *dst++ = (pixel & 31) * 255 / 31;
                src += 2;
            } else {
                *dst++ = src[2];
                *dst++ = src[1];
                *dst++ = src[0];
                src += 4;
            }
            if (core.atari5200 && color) {
                // Two display variants of the core's fixed NTSC palette.
                if (color == 1) {
                    dst[-1] = dst[-1] * 88 / 100;
                    dst[-2] = dst[-2] * 96 / 100;
                } else if (color == 2) {
                    int gray = (dst[-3] * 3 + dst[-2] * 6 + dst[-1]) / 10;
                    for (int c = -3; c < 0; c++) {
                        int value = dst[c] + ((int)dst[c] - gray) / 4;
                        dst[c] = value < 0 ? 0 : value > 255 ? 255 : value;
                    }
                }
            }
            *dst++ = 255;
        }
    }
    core.output.width = w;
    core.output.height = h;
    core.output.pixels = rgba;
}

static size_t batch(const int16_t *data, size_t frames) {
    if (!data || frames > 8192 - core.output.samples) return 0;
    memcpy(stereo + 2 * core.output.samples, data, frames * 2 * sizeof(int16_t));
    core.output.samples += frames;
    return frames;
}

static void sample(int16_t left, int16_t right) {
    batch((int16_t[]){left, right}, 1);
}

static void poll_input(void) {}

static int16_t input(unsigned port, unsigned device, unsigned index, unsigned id) {
    if (port >= 2) return 0;
    if (device == RETRO_DEVICE_JOYPAD && id < 16) return (core.buttons[port] >> id) & 1;
    if (device == RETRO_DEVICE_ANALOG && index < 2 && id < 2)
        return core.axes[port][index][id];
    return 0;
}

void console_close(void) {
    if (core.loaded) core.unload_game();
    if (core.initialized) core.deinit();
    if (core.handle) dlclose(core.handle);
    memset(&core, 0, sizeof(core));
}

bool console_open(const char *library, const uint8_t *image, size_t size, bool vcs, bool paddles, bool nes) {
    console_close();
    core.handle = dlopen(library, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
    if (!core.handle) return false;
#define LOAD(name) if (!(core.name = dlsym(core.handle, "retro_" #name))) goto fail;
    CORE_API(LOAD)
    if (core.api_version() != RETRO_API_VERSION) goto fail;
    core.output.stereo = stereo;
    core.atari5200 = !vcs && !nes;
    if (nes) {
        core.cartridge = (struct retro_game_info_ext){
            .full_path = "/game.nes", .dir = "/", .name = "game", .ext = "nes",
            .data = image, .size = size
        };
    }
    core.set_environment(environment);
    core.set_video_refresh(video);
    core.set_audio_sample(sample);
    core.set_audio_sample_batch(batch);
    core.set_input_poll(poll_input);
    core.set_input_state(input);
    core.init();
    core.initialized = true;
    struct retro_game_info game = {nes ? "game.nes" : vcs ? "game.a26" : "game.a52", image, size, NULL};
    if (!core.load_game(&game)) goto fail;
    // The frontend buffer is borrowed only until retro_load_game returns.
    core.cartridge.data = NULL;
    core.cartridge.size = 0;
    core.loaded = true;
    for (unsigned port = 0; port < 2; port++) {
        unsigned device = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 0);
        if (nes) device = RETRO_DEVICE_JOYPAD;
        if (vcs) device = paddles ? RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 4) : RETRO_DEVICE_JOYPAD;
        core.set_controller_port_device(port, device);
    }
    struct retro_system_av_info info = {0};
    core.get_system_av_info(&info);
    if (timing(&info)) return true;
fail:
    console_close();
    return false;
}

PlayerOutput console_run(uint16_t first, uint16_t second, int16_t x, int16_t y,
                         int16_t x2, int16_t y2, int keypad) {
    if (!core.loaded) return (PlayerOutput){0};
    core.buttons[0] = first;
    core.buttons[1] = second;
    core.axes[0][0][0] = x;
    core.axes[0][0][1] = y;
    core.axes[1][0][0] = x2;
    core.axes[1][0][1] = y2;
    // a5200 keymap uses joypad buttons and the right stick for its keypad.
    static const unsigned keys[] = {11, 13, 0, 12, 0, 15, 0, 14, 0, 10, 1, 9};
    if (keypad >= 0 && keypad < 12 && keys[keypad]) core.buttons[0] |= 1u << keys[keypad];
    core.axes[0][1][0] = keypad == 4 ? -32767 : keypad == 6 ? 32767 : 0;
    core.axes[0][1][1] = keypad == 2 ? -32767 : keypad == 8 ? 32767 : 0;
    core.output.samples = 0;
    core.run();
    return core.output;
}

void console_reset(void) { if (core.loaded) core.reset(); }
size_t console_size(void) { return core.loaded ? core.serialize_size() : 0; }
bool console_save(void *bytes, size_t size) { return core.loaded && core.serialize(bytes, size); }
bool console_restore(const void *bytes, size_t size) {
    return core.loaded && core.unserialize(bytes, size);
}

uint8_t *console_battery(size_t *size) {
    if (!core.loaded || !size) return NULL;
    *size = core.get_memory_size(RETRO_MEMORY_SAVE_RAM);
    if (!*size || *size > 1048576) return NULL;
    return core.get_memory_data(RETRO_MEMORY_SAVE_RAM);
}
