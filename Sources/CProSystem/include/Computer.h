#pragma once
#include "Player.h"

// One Atari800 instance per helper process. All calls on the main thread.
bool computer_open(const char *library, const char *path, unsigned model, bool pal, bool basic);
PlayerOutput computer_step(unsigned buttons, const uint8_t *keys, size_t count);
// Coordinates in the displayed 336 by 240 image. Out of bounds releases the pen.
void computer_pen(int x, int y);
bool computer_pair(const char *first, const char *second);
bool computer_pen_sample(int column, int line, int stick);
bool computer_swap(const char *path);
bool computer_set_charset(const uint8_t *bytes, size_t count, bool intro);
bool computer_tape_boundary(void);
bool computer_set_basic_memory(const uint8_t *bytes, size_t count);
typedef enum {
    ComputerNormal, ComputerMaze, ComputerAdventure, ComputerSaturn, ComputerShip, ComputerBoard
} ComputerInterrupt;
bool computer_set_interrupt_profile(ComputerInterrupt profile);
void computer_reset(void);
void computer_close(void);
