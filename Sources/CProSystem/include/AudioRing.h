#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct AudioRing AudioRing;
AudioRing *audio_ring_create(void);
void audio_ring_destroy(AudioRing *ring);

// One producer owns writes and flushes. One render thread owns reads.
bool audio_ring_write(AudioRing *ring, const int16_t *samples, size_t frames,
                      unsigned latency);
void audio_ring_flush(AudioRing *ring);
void audio_ring_gain(AudioRing *ring, unsigned percent);
size_t audio_ring_render(AudioRing *ring, float *left, float *right, size_t frames);
