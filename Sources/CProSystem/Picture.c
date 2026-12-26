#include "Picture.h"
#include <math.h>
#include <string.h>

static uint8_t channel(float x) {
    return x <= 0 ? 0 : x >= 255 ? 255 : (uint8_t)(x + 0.5f);
}

static uint32_t pixel(const uint8_t *src, size_t index) {
    uint32_t value;
    memcpy(&value, src + index * 4, 4);
    return value;
}

bool picture_enhance(const uint8_t *source, size_t bytes, size_t width, size_t height,
                     uint8_t *output, size_t capacity, unsigned scale,
                     float brightness, float contrast, float saturation) {
    if (!source || !output || !width || !height || width > 320 || height > 312 ||
        scale < 1 || scale > 4 || bytes != width * height * 4 ||
        capacity < bytes * scale * scale || !isfinite(brightness) || fabsf(brightness) > 1 ||
        !isfinite(contrast) || contrast < 0 || contrast > 2 ||
        !isfinite(saturation) || saturation < 0 || saturation > 2)
        return false;
    const size_t stride = width * scale;
    for (size_t y = 0; y < height; ++y) {
        for (size_t x = 0; x < width; ++x) {
            size_t i = y * width + x;
            uint32_t center = pixel(source, i);
            uint32_t left = x ? pixel(source, i - 1) : center;
            uint32_t right = x + 1 < width ? pixel(source, i + 1) : center;
            uint32_t up = y ? pixel(source, i - width) : center;
            uint32_t down = y + 1 < height ? pixel(source, i + width) : center;
            // Extend matching neighbors into a corner only at a diagonal.
            // Preserve isolated dots, horizontal lines and vertical strokes.
            bool corner = left != right && up != down;
            for (unsigned row = 0; row < scale; ++row) {
                size_t pos = (y * scale + row) * stride + x * scale;
                uint32_t vertical = row * 2 < scale ? up : down;
                unsigned dy = row * 2 < scale ? row : scale - 1 - row;
                for (unsigned col = 0; col < scale; ++col) {
                    uint32_t horizontal = col * 2 < scale ? left : right;
                    unsigned dx = col * 2 < scale ? col : scale - 1 - col;
                    uint32_t selected = corner && dx + dy < scale / 2 && horizontal == vertical
                        ? vertical : center;
                    memcpy(output + (pos + col) * 4, &selected, 4);
                }
            }
        }
    }
    if (brightness != 0 || saturation != 1 || contrast != 1) {
        for (size_t i = 0; i < bytes * scale * scale; i += 4) {
            uint8_t *p = output + i;
            float luma = 0.2126f * p[0] + 0.7152f * p[1] + 0.0722f * p[2];
            float gray = (luma - 127.5f) * contrast + 127.5f + 255 * brightness;
            for (unsigned c = 0; c < 3; ++c)
                p[c] = channel(gray + (p[c] - luma) * saturation * contrast);
        }
    }
    return true;
}
