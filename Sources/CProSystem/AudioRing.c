#include "AudioRing.h"
#include <stdatomic.h>
#include <stdlib.h>

enum { capacity = 8192, ramp = 64 };
_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2 && ATOMIC_INT_LOCK_FREE == 2,
               "Playback requires lock-free counters");

struct AudioRing {
    atomic_ullong written, consumed, discard;
    atomic_uint threshold, gain;
    float stereo[capacity][2];
    // Consumer state. A 64-sample transition lasts about two milliseconds.
    unsigned long long lastDiscard;
    bool playing;
    float level, last[2], tail[2];
    unsigned remaining;
};

AudioRing *audio_ring_create(void) {
    AudioRing *q = calloc(1, sizeof(*q));
    if (q) {
        atomic_init(&q->written, 0);
        atomic_init(&q->consumed, 0);
        atomic_init(&q->discard, 0);
        atomic_init(&q->threshold, 1);
        atomic_init(&q->gain, 100);
    }
    return q;
}

void audio_ring_destroy(AudioRing *q) { free(q); }

void audio_ring_gain(AudioRing *q, unsigned percent) {
    atomic_store(&q->gain, percent > 100 ? 100 : percent);
}

void audio_ring_flush(AudioRing *q) {
    // The reader alone advances consumed, even when discarding old sound.
    atomic_store(&q->discard, atomic_load(&q->written));
}

bool audio_ring_write(AudioRing *q, const int16_t *samples, size_t frames,
                      unsigned latency) {
    if (!samples || !frames || latency < 1 || latency > 4 || frames > capacity / latency)
        return false;
    unsigned long long start = atomic_load(&q->written);
    if (start - atomic_load(&q->consumed) > capacity - frames)
        return false;

    for (size_t i = 0; i < frames; ++i) {
        for (size_t ch = 0; ch < 2; ++ch) {
            float x = samples[i * 2 + ch] / 32768.0f;
            q->stereo[(start + i) % capacity][ch] = x;
        }
    }
    atomic_store(&q->threshold, (unsigned)frames * latency);
    // Publish the complete block only after both channels are ready.
    atomic_store(&q->written, start + frames);
    return true;
}

static void transition(AudioRing *q) {
    q->remaining = ramp;
    q->tail[0] = q->last[0];
    q->tail[1] = q->last[1];
}

size_t audio_ring_render(AudioRing *q, float *left, float *right, size_t frames) {
    unsigned long long start = atomic_load(&q->consumed);
    unsigned long long discard = atomic_load(&q->discard);
    if (discard != q->lastDiscard) {
        q->lastDiscard = discard;
        if (discard > start) start = discard;
        q->playing = false;
        transition(q);
    }
    size_t available = atomic_load(&q->written) - start;
    if (!q->playing && available >= atomic_load(&q->threshold)) {
        q->playing = true;
        transition(q);
    }
    size_t take = q->playing ? (available < frames ? available : frames) : 0;
    float target = atomic_load(&q->gain) / 100.0f;
    float *out[2] = {left, right};
    for (size_t i = 0; i < frames; ++i) {
        if (i == take && q->playing) {
            q->playing = false;
            transition(q);
        }
        if (q->level < target)
            q->level = __builtin_fminf(target, q->level + 1.0f / ramp);
        else if (q->level > target)
            q->level = __builtin_fmaxf(target, q->level - 1.0f / ramp);
        float old = (float)q->remaining / ramp;
        for (size_t ch = 0; ch < 2; ++ch) {
            float x = i < take ? q->stereo[(start + i) % capacity][ch] * q->level : 0;
            x = x * (1 - old) + q->tail[ch] * old;
            q->last[ch] = out[ch][i] = x < -1 ? -1 : (x > 1 ? 1 : x);
        }
        if (q->remaining) --q->remaining;
    }
    atomic_store(&q->consumed, start + take);
    return take;
}
