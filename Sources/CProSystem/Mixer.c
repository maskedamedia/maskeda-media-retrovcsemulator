#include "Player.h"

static unsigned gains[6] = {256, 256, 256, 256, 256, 256};

bool player_set_channel_gains(const uint16_t levels[6]) {
    bool changed = false;
    for (unsigned i = 0; i < 6; i++) {
        unsigned value = levels && levels[i] <= 256 ? levels[i] : 256;
        changed |= gains[i] != value;
        gains[i] = value;
    }
    return changed;
}

unsigned player_channel_gain(unsigned channel) {
    return channel < 6 ? gains[channel] : 256;
}
