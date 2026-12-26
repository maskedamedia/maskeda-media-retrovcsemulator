#include "Player.h"
#include "libretro.h"
#include "Cartridge.h"
#include "Bios.h"
#include <string.h>

// ProSystem has one global machine. Swift serializes access on the main actor.
static PlayerOutput output;
static uint8_t rgba[320 * 312 * 4];
static uint16_t pad[2];
static int regionOverride;

// Invoked after the cartridge database lookup, before palette and timing setup.
void player_apply_region(void) {
    if (regionOverride == 0 || regionOverride == 1)
        cartridge_region = (uint8_t)regionOverride;
}
static bool loaded;

static bool environment(unsigned command, void *data) {
    switch (command) {
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
        *(const char **)data = "/dev/null";
        return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE: {
        struct retro_variable *option = data;
        if (strcmp(option->key, "prosystem_color_depth")) return false;
        option->value = "24bit";
        return true;
    }
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
        return *(enum retro_pixel_format *)data == RETRO_PIXEL_FORMAT_XRGB8888;
    default:
        return false;
    }
}

static void video(const void *data, unsigned w, unsigned h, size_t pitch) {
    if (!data || w > 320 || h > 312) return;
    output.width = w;
    output.height = h;
    uint8_t *dst = rgba;
    for (unsigned y = 0; y < h; y++) {
        const uint8_t *src = (const uint8_t *)data + y * pitch;
        for (unsigned x = 0; x < w; x++, src += 4) {
            *dst++ = src[2];
            *dst++ = src[1];
            *dst++ = src[0];
            *dst++ = 255;
        }
    }
    output.pixels = rgba;
}

static size_t audio(const int16_t *data, size_t count) {
    output.stereo = data;
    output.samples = count;
    return count;
}

static void poll(void) {}
static int16_t input(unsigned port, unsigned device, unsigned index, unsigned id) {
    return port < 2 && device == RETRO_DEVICE_JOYPAD && index == 0 &&
           id < 16 && (pad[port] & (1u << id));
}

void player_close(void) {
    if (!loaded) return;
    retro_unload_game();
    retro_deinit();
    bios_enabled = false;
    loaded = false;
}

bool player_open(const uint8_t *bytes, size_t size, int region, const char *bios) {
    player_close();
    player_levels(1, 1);
    regionOverride = region;
    cartridge_bank = 0;
    output = (PlayerOutput){0};
    cartridge_flags = 0;
    retro_set_environment(environment);
    retro_set_video_refresh(video);
    retro_set_audio_sample_batch(audio);
    retro_set_input_poll(poll);
    retro_set_input_state(input);
    retro_init();
    struct retro_game_info game = {.path = "game.a78", .data = bytes, .size = size};
    if (!retro_load_game(&game)) {
        retro_deinit();
        return false;
    }
    if (bios && *bios) {
        if (!bios_Load(bios)) {
            retro_unload_game();
            retro_deinit();
            return false;
        }
        bios_enabled = true;
        retro_reset();
    }
    struct retro_system_av_info info = {0};
    retro_get_system_av_info(&info);
    output.fps = info.timing.fps;
    output.rate = info.timing.sample_rate;
    loaded = true;
    return true;
}

static void mix_levels(void);
PlayerOutput player_run(uint16_t buttons, uint16_t second) {
    if (!loaded) return (PlayerOutput){0};
    pad[0] = buttons;
    pad[1] = second;
    output.samples = 0;
    retro_run();
    mix_levels();
    return output;
}

#include <zlib.h>

bool cartridge_unpack(const void *input, size_t packed, void *out, size_t size,
                      int method, uint32_t checksum) {
    if (!input || !out || !packed || !size || packed > 8388608 || size > 8388608) return false;
    if (method == 0 && size == packed) {
        memcpy(out, input, size);
    } else if (method == 8) {
        z_stream stream = {0};
        stream.next_in = (Bytef *)input;
        stream.avail_in = (uInt)packed;
        stream.next_out = out;
        stream.avail_out = (uInt)size;
        if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) return false;
        int status = inflate(&stream, Z_FINISH);
        inflateEnd(&stream);
        if (status != Z_STREAM_END || stream.total_in != packed || stream.total_out != size)
            return false;
    } else {
        return false;
    }
    return crc32(0, out, (uInt)size) == checksum;
}

#include "Tia.h"
#include "Pokey.h"
#include "Sally.h"
#include "Memory.h"
#include "Maria.h"
#include <math.h>

static float tiaLevel = 1, pokeyLevel = 1;
static int16_t adjusted[TIA_BUFFER_SIZE * 2];

void player_levels(float tia, float pokey) {
    tiaLevel = isfinite(tia) && tia >= 0 && tia <= 1 ? tia : 1;
    pokeyLevel = isfinite(pokey) && pokey >= 0 && pokey <= 1 ? pokey : 1;
}

static void mix_levels(void) {
    if (cartridge_bupchip || (tiaLevel == 1 && (pokeyLevel == 1 || !cartridge_pokey_address)) ||
        output.samples > TIA_BUFFER_SIZE || output.samples > POKEY_BUFFER_SIZE)
        return;
    for (size_t i = 0; i < output.samples; ++i) {
        float sample = tia_buffer[i] * tiaLevel;
        if (cartridge_pokey_address)
            sample = (sample + pokey_buffer[i] * pokeyLevel) * 0.5f;
        adjusted[i*2] = adjusted[i*2+1] = (int16_t)((unsigned)(sample * 256));
    }
    output.stereo = adjusted;
}

PlayerInspection player_inspect(void) {
    if (!loaded) return (PlayerInspection){0};
    return (PlayerInspection){sally_pc.w, maria_scanline, cartridge_pokey_address,
        sally_a, sally_x, sally_y, sally_p, sally_s, cartridge_bank, cartridge_type,
        cartridge_region, memory_ram};
}

#include "Palette.h"
const uint8_t *player_colors(void) { return loaded ? palette_data : NULL; }

// The v2 prefix uses only fixed-width fields on both little-endian Mac targets.
// Keep the unmodified legacy ProSystem state at the end of the payload.
extern void player_maria_state(uint8_t *, bool);
extern void player_riot_read(int32_t *);
extern void player_riot_write(const int32_t *);
extern uint32_t player_cycle_read(void);
extern void player_cycle_write(uint32_t);

typedef struct {
    int32_t riot[6];
    uint32_t cycles, rate;
    uint32_t poly4[2], poly5[2], poly9[2], tiaIndex;
    uint32_t size17, adjust, p4, p5, p17, period[4], remain[4], sample[2], multiplier, pokeyIndex;
    uint8_t volume[2], maximum[2], counter[2], control[2], frequency[2], level[2];
    uint8_t freq[4], ctrl[4], output[4], outVol[4], audctl, skctl, filter[2];
    uint8_t line[168];
} FrameState;

_Static_assert(sizeof(FrameState) == 328, "v2 frame state layout changed");

static void transfer_audio(FrameState *state, bool restore) {
#define FIELD(field, chip) do { \
    _Static_assert(sizeof(state->field) == sizeof(chip), "chip field mismatch"); \
    if (restore) memcpy(&chip, &state->field, sizeof(chip)); \
    else memcpy(&state->field, &chip, sizeof(chip)); \
} while (0)
    FIELD(poly4, tia_poly4Cntr);
    FIELD(poly5, tia_poly5Cntr);
    FIELD(poly9, tia_poly9Cntr);
    FIELD(tiaIndex, tia_soundCntr);
    FIELD(volume, tia_volume);
    FIELD(maximum, tia_counterMax);
    FIELD(counter, tia_counter);
    FIELD(control, tia_audc);
    FIELD(frequency, tia_audf);
    FIELD(level, tia_audv);
    FIELD(size17, pokey_poly17Size);
    FIELD(adjust, pokey_polyAdjust);
    FIELD(p4, pokey_poly04Cntr);
    FIELD(p5, pokey_poly05Cntr);
    FIELD(p17, pokey_poly17Cntr);
    FIELD(period, pokey_divideMax);
    FIELD(remain, pokey_divideCount);
    FIELD(sample, pokey_sampleCount);
    FIELD(multiplier, pokey_baseMultiplier);
    FIELD(pokeyIndex, pokey_soundCntr);
    FIELD(freq, pokey_audf);
    FIELD(ctrl, pokey_audc);
    FIELD(output, pokey_output);
    FIELD(outVol, pokey_outVol);
    FIELD(audctl, pokey_audctl);
    FIELD(skctl, pokey_skctl);
    FIELD(filter, pokey_filterSample);
#undef FIELD
}

static bool valid_frame(const FrameState *s) {
    int clocks = s->riot[3];
    if (clocks != 1 && clocks != 8 && clocks != 64 && clocks != 1024 &&
        (clocks != 0 || s->riot[0])) return false;
    if (s->riot[2] < -1024 || s->riot[2] > 261120 || s->cycles > 65535 ||
        s->rate != tia_size || s->tiaIndex >= tia_size || s->pokeyIndex >= pokey_size ||
        (s->pokeyIndex & 1) || s->sample[1] || s->sample[0] > pokey_sampleMax + 255 ||
        (s->size17 != 511 && s->size17 != 131071) ||
        (s->multiplier != 28 && s->multiplier != 114)) return false;
    for (int i = 0; i < 2; i++)
        if (s->poly4[i] >= 15 || s->poly5[i] >= 31 || s->poly9[i] >= 511) return false;
    for (int i = 0; i < 4; i++)
        if (!s->period[i] || s->period[i] > 0x7fffffff || s->remain[i] > 0x7fffffff) return false;
    return true;
}

size_t player_legacy_size(void) { return loaded ? retro_serialize_size() : 0; }
size_t player_state_size(void) {
    return loaded ? sizeof(FrameState) + MARIA_SURFACE_SIZE + retro_serialize_size() : 0;
}

bool player_save(void *data, size_t count) {
    if (!loaded || !data || count != player_state_size()) return false;
    FrameState state = {0};
    state.rate = tia_size;
    state.cycles = player_cycle_read();
    player_riot_read(state.riot);
    transfer_audio(&state, false);
    player_maria_state(state.line, false);
    // Some Supercarts boot before selecting bank zero. Preserve the empty window.
    if (cartridge_type >= CARTRIDGE_TYPE_SUPERCART && cartridge_type <= CARTRIDGE_TYPE_SUPERCART_ROM
        && cartridge_bank == 0) {
        static const uint8_t empty[16384] = {0};
        state.line[166] = memcmp(memory_ram + 32768, empty, sizeof(empty)) == 0;
    }
    if (!valid_frame(&state)) return false;
    memcpy(data, &state, sizeof(state));
    uint8_t *surface = (uint8_t *)data + sizeof(state);
    memcpy(surface, maria_surface, MARIA_SURFACE_SIZE);
    return retro_serialize(surface + MARIA_SURFACE_SIZE, retro_serialize_size());
}

bool player_restore(const void *data, size_t count) {
    if (!loaded || !data) return false;
    bool legacy = count == player_legacy_size();
    FrameState state;
    if (!legacy) {
        if (count != player_state_size()) return false;
        memcpy(&state, data, sizeof(state));
        if (!valid_frame(&state)) return false;
        data = (const uint8_t *)data + sizeof(state) + MARIA_SURFACE_SIZE;
    }
    if (bios_enabled) cartridge_Store();
    if (!retro_unserialize(data, retro_serialize_size())) return false;
    if (!legacy) {
        player_maria_state(state.line, true);
        if (state.line[166] && cartridge_type >= CARTRIDGE_TYPE_SUPERCART &&
            cartridge_type <= CARTRIDGE_TYPE_SUPERCART_ROM && cartridge_bank == 0)
            memset(memory_ram + 32768, 0, 16384);
        memcpy(maria_surface, (const uint8_t *)data - MARIA_SURFACE_SIZE, MARIA_SURFACE_SIZE);
        player_riot_write(state.riot);
        player_cycle_write(state.cycles);
        transfer_audio(&state, true);
    }
    return true;
}

bool player_can_predict(void) {
    return loaded && !bios_enabled && !cartridge_bupchip && cartridge_type == CARTRIDGE_TYPE_NORMAL;
}
