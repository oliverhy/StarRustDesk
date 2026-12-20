#pragma once
#include <cstdint>

// All dimensions are pixels of the primary display, except the encoded frame.
// The visible local approval / stop window is deliberately not controllable.
struct DesktopGuard {
    int32_t width = 0, height = 0, frameW = 0, frameH = 0;
    int32_t left = 0, top = 0, right = 0, bottom = 0;
    bool hostFocused = true;
    bool clicked = false;
    int32_t minimizedWindow = 0;

    bool Valid() const
    {
        if (frameW < 16 || frameH < 16 || width < frameW || height < frameH) return false;
        if (minimizedWindow != 0) {
            return minimizedWindow > 0 && !hostFocused && !left && !top && !right && !bottom;
        }
        return left >= 0 && top >= 0 && right > left && bottom > top && right <= width && bottom <= height &&
            (left > 0 || top > 0 || right < width || bottom < height);
    }

    static int32_t Pixel(int32_t point, int32_t encoded, int32_t native)
    {
        return static_cast<int32_t>((int64_t(point) * (native - 1) + (encoded - 1) / 2) / (encoded - 1));
    }

    bool Map(int32_t fx, int32_t fy, int32_t& x, int32_t& y) const
    {
        if (fx < 0 || fx >= frameW || fy < 0 || fy >= frameH || !Valid()) return false;
        const int32_t px = Pixel(fx, frameW, width);
        const int32_t py = Pixel(fy, frameH, height);
        if (px >= left && px < right && py >= top && py < bottom) return false;
        x = px;
        y = py;
        return true;
    }

    bool Focus(bool focused)
    {
        if (focused && (minimizedWindow || !hostFocused)) return false; // local takeover
        hostFocused = focused;
        return true;
    }

    bool CanType() const { return !hostFocused && clicked; }
};
