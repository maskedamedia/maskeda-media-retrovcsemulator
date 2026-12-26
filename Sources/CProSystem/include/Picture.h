#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

bool picture_enhance(const uint8_t *source, size_t bytes, size_t width, size_t height,
                     uint8_t *output, size_t capacity, unsigned scale,
                     float brightness, float contrast, float saturation);
