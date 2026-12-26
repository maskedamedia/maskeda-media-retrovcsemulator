#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef struct {
    unsigned width, height;
    double fps, rate;
    const uint8_t *pixels;
    const int16_t *stereo;
    size_t samples;
} PlayerOutput;

bool player_open(const uint8_t *bytes, size_t size, int region, const char *bios);
void player_close(void);
PlayerOutput player_run(uint16_t buttons, uint16_t second);
size_t player_legacy_size(void);
size_t player_state_size(void);
bool player_save(void *data, size_t count);
bool player_restore(const void *data, size_t count);

bool cartridge_unpack(const void *input, size_t packed, void *output, size_t size,
                      int method, uint32_t checksum);

void player_levels(float tia, float pokey);
typedef struct {
    uint16_t pc, scanline, pokey;
    uint8_t a, x, y, p, s, bank, type, region;
    const uint8_t *ram;
} PlayerInspection;
PlayerInspection player_inspect(void);
const uint8_t *player_colors(void);
void player_palette(const uint8_t *rgb, size_t count);
bool player_can_predict(void);

bool console_open(const char *library, const uint8_t *image, size_t size, bool vcs, bool paddles, bool nes);
void console_close(void);
void console_reset(void);
const uint8_t *player_region_colors(bool pal);
bool player_set_channel_gains(const uint16_t levels[6]);
unsigned player_channel_gain(unsigned channel);
void console_media(unsigned palette, unsigned mode, unsigned synthesis,
                   bool blend, bool sprites, bool filter, const uint16_t levels[6]);
PlayerOutput console_run(uint16_t first, uint16_t second, int16_t x, int16_t y,
                         int16_t x2, int16_t y2, int keypad);
size_t console_size(void);
bool console_save(void *bytes, size_t size);
bool console_restore(const void *bytes, size_t size);
uint8_t *console_battery(size_t *size);
