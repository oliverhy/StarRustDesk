#include "../../../entry/src/main/cpp/pchost/desktop_guard.h"
#include <cassert>

// This exercises the same integer mapping used for native input, without
// creating a screen capture, an input event, or a network connection.
int main()
{
    DesktopGuard area{2880, 1920, 1280, 852, 900, 100, 1400, 880};
    assert(area.Valid());
    int32_t x = -1, y = -1;
    assert(area.Map(0, 0, x, y) && x == 0 && y == 0);
    assert(area.Map(1279, 851, x, y) && x == 2879 && y == 1919);
    assert(!area.Map(1280, 851, x, y) && !area.Map(1279, 852, x, y));
    assert(!area.Map(-1, 0, x, y) && !area.Map(0, -1, x, y));
    assert(!area.Map(500, 100, x, y));
    assert(x == 2879 && y == 1919); // release at last safe point
    for (int i = 0; i < area.frameW; ++i) {
        const int expected = DesktopGuard::Pixel(i, area.frameW, area.width);
        assert(area.Map(i, 200, x, y) == (expected < area.left || expected >= area.right));
    }
    DesktopGuard exact{1024, 768, 1024, 768, 12, 72, 668, 588};
    assert(exact.Map(11, 72, x, y) && !exact.Map(12, 72, x, y));
    assert(!exact.Map(667, 587, x, y) && exact.Map(668, 587, x, y));
    assert(exact.Map(667, 588, x, y) && exact.Map(667, 71, x, y));
    assert(!area.CanType());
    area.clicked = true;
    assert(!area.CanType() && area.Focus(false) && area.CanType());
    assert(!area.Focus(true)); // native caller must close the lease on takeover
    exact.left = 0;
    exact.top = 0;
    exact.right = exact.width;
    exact.bottom = exact.height;
    assert(!exact.Valid() && !exact.Map(50, 50, x, y));
    exact.left = -1;
    assert(!exact.Valid());
    area.frameW = 1;
    assert(!area.Map(0, 0, x, y));
    DesktopGuard hidden{3120, 2080, 1280, 852, 0, 0, 0, 0};
    assert(!hidden.Valid()); // a missing rect by itself must not open the whole screen
    hidden.minimizedWindow = 185;
    assert(!hidden.Valid() && hidden.Focus(false));
    assert(hidden.Valid() && !hidden.CanType());
    assert(hidden.Map(640, 426, x, y) && x == 1561 && y == 1041);
    assert(hidden.Map(0, 0, x, y) && hidden.Map(1279, 851, x, y));
    assert(!hidden.Map(1280, 851, x, y));
    hidden.clicked = true;
    assert(hidden.CanType() && !hidden.Focus(true));
    hidden.left = 20;
    assert(!hidden.Valid());
    DesktopGuard dock{3120, 2080, 1280, 852, 2320, 100, 3110, 750};
    assert(dock.Map(640, 426, x, y) && !dock.Map(1120, 180, x, y));
}
