#include "system_input.h"
#include <hilog/log.h>
#include <multimodalinput/oh_input_manager.h>
#include <multimodalinput/oh_key_code.h>
#include <window_manager/oh_window.h>
#if SESAME_DESKTOP_MODE == 2
#include <accesstoken/ability_access_control.h>
#endif

#include <array>
#include <chrono>
#include <mutex>

bool HasScreenPermission()
{
#if SESAME_DESKTOP_MODE == 2
    return OH_AT_CheckSelfPermission("ohos.permission.CUSTOM_SCREEN_RECORDING");
#else
    return true; // Session builds require the system picker and capture callbacks.
#endif
}

bool HasControlPermission()
{
#if SESAME_DESKTOP_MODE == 2
    return OH_AT_CheckSelfPermission("ohos.permission.CONTROL_DEVICE");
#else
    return false; // Session builds always request and check temporary authorization.
#endif
}

namespace {
using Clock = std::chrono::steady_clock;
constexpr int INVALID = -1;
constexpr std::array<int, 8> KEYS = { KEYCODE_SHIFT_LEFT, KEYCODE_F8, KEYCODE_DPAD_LEFT,
    KEYCODE_DPAD_RIGHT, KEYCODE_DPAD_UP, KEYCODE_DPAD_DOWN, KEYCODE_SPACE, KEYCODE_SHIFT_RIGHT };
constexpr std::array<int, 3> BUTTONS = { MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE };
constexpr int DESKTOP_FIRST = 46;
constexpr std::array<int, 24> DESKTOP_KEYS = {
    KEYCODE_TAB, KEYCODE_ESCAPE, KEYCODE_FORWARD_DEL, KEYCODE_MOVE_HOME, KEYCODE_MOVE_END,
    KEYCODE_PAGE_UP, KEYCODE_PAGE_DOWN, KEYCODE_GRAVE, KEYCODE_MINUS, KEYCODE_EQUALS,
    KEYCODE_LEFT_BRACKET, KEYCODE_RIGHT_BRACKET, KEYCODE_BACKSLASH, KEYCODE_SEMICOLON,
    KEYCODE_APOSTROPHE, KEYCODE_COMMA, KEYCODE_PERIOD, KEYCODE_SLASH,
    KEYCODE_NUMPAD_ADD, KEYCODE_NUMPAD_SUBTRACT, KEYCODE_NUMPAD_MULTIPLY, KEYCODE_NUMPAD_DIVIDE,
    KEYCODE_COPY, KEYCODE_PASTE
};
constexpr int KEY_COUNT = DESKTOP_FIRST + static_cast<int>(DESKTOP_KEYS.size());
std::mutex gate;
struct Target {
    uint64_t epoch = 0;
    // Pending local approval and the isolated input pad are still time-bound.
    // An active desktop grant is renewed only by the monitored UI pump.
    Clock::time_point expires{};
    int32_t display = 0, window = 0, left = 0, top = 0, right = 0, bottom = 0, x = 0, y = 0;
    std::array<bool, KEY_COUNT> keys{};
    uint32_t buttons = 0;
    int64_t sentKeys = 0, sentMouse = 0;
    int64_t blockedClicks = 0, blockedKeys = 0, unfocusedKeys = 0;
    bool enabled = false;
    bool textMode = false;
    bool desktop = false;
    DesktopGuard area{};
    Clock::time_point pumpUntil{};
} target;

// A missing, destroyed or restored window is never evidence of minimization.
bool WindowSafe(const DesktopGuard& area)
{
    if (!area.minimizedWindow) return true;
    bool shown = true;
    return OH_WindowManager_IsWindowShown(area.minimizedWindow, &shown) == 0 && !shown;
}

void AuthorizationChanged(Input_InjectionStatus) {} // Query the system, not a possibly stale callback.

int Authorization()
{
    if (SESAME_DESKTOP_MODE == 2) return HasControlPermission() ? AUTHORIZED : INVALID;
    Input_InjectionStatus status = UNAUTHORIZED;
    const int rc = OH_Input_QueryAuthorizedStatus(&status);
    return rc == INPUT_SUCCESS ? static_cast<int>(status) : -rc;
}

int Mouse(int action, int button, float wheel = 0)
{
    auto* event = OH_Input_CreateMouseEvent();
    if (!event) return INVALID;
    OH_Input_SetMouseEventDisplayId(event, target.display);
    if (!target.desktop) OH_Input_SetMouseEventWindowId(event, target.window);
    OH_Input_SetMouseEventDisplayX(event, target.x);
    OH_Input_SetMouseEventDisplayY(event, target.y);
    OH_Input_SetMouseEventAction(event, action);
    OH_Input_SetMouseEventButton(event, button);
    if (action >= MOUSE_ACTION_AXIS_BEGIN) {
        OH_Input_SetMouseEventAxisType(event, MOUSE_AXIS_SCROLL_VERTICAL);
        OH_Input_SetMouseEventAxisValue(event, wheel);
    }
    const int rc = OH_Input_InjectMouseEvent(event);
    OH_Input_DestroyMouseEvent(&event);
    if (rc == INPUT_SUCCESS) ++target.sentMouse;
    return rc;
}

int SystemKey(int index)
{
    if (index >= 0 && index < static_cast<int>(KEYS.size())) {
        return target.textMode && index == 1 ? INVALID : KEYS[index];
    }
    if (!target.textMode) return INVALID;
    if (index >= 8 && index < 34) return KEYCODE_A + index - 8;
    if (index >= 34 && index < 44) return KEYCODE_0 + index - 34;
    if (index == 44) return KEYCODE_ENTER;
    if (index == 45) return KEYCODE_DEL;
    if (target.desktop && index >= DESKTOP_FIRST && index < KEY_COUNT) return DESKTOP_KEYS[index - DESKTOP_FIRST];
    return INVALID;
}

int Key(int index, int action)
{
    const int key = SystemKey(index);
    if (key < 0) return INVALID;
    auto* event = OH_Input_CreateKeyEvent();
    if (!event) return INVALID;
    OH_Input_SetKeyEventDisplayId(event, target.display);
    if (!target.desktop) OH_Input_SetKeyEventWindowId(event, target.window);
    OH_Input_SetKeyEventKeyCode(event, key);
    OH_Input_SetKeyEventAction(event, action);
    const int rc = OH_Input_InjectKeyEvent(event);
    OH_Input_DestroyKeyEvent(&event);
    if (rc == INPUT_SUCCESS) ++target.sentKeys;
    return rc;
}

bool Release()
{
    int buttons = 0, keys = 0, failed = 0;
    for (size_t i = 0; i < BUTTONS.size(); ++i) {
        if ((target.buttons & (1u << i)) == 0) continue;
        if (Mouse(MOUSE_ACTION_BUTTON_UP, BUTTONS[i]) == INPUT_SUCCESS) {
            target.buttons &= ~(1u << i);
            ++buttons;
        } else ++failed;
    }
    // Release physical text keys before Shift so the modifier remains valid throughout.
    for (int i = KEY_COUNT - 1; i >= 0; --i) {
        if (!target.keys[i]) continue;
        if (Key(i, KEY_ACTION_UP) == INPUT_SUCCESS) {
            target.keys[i] = false;
            ++keys;
        } else ++failed;
    }
    if (keys + buttons + failed > 0) {
        OH_LOG_Print(LOG_APP, LOG_INFO, 0x3331, "SesameSystemInput",
            "release run=%{public}llu keys=%{public}d buttons=%{public}d failed=%{public}d",
            static_cast<unsigned long long>(target.epoch), keys, buttons, failed);
    }
    return failed == 0;
}

void CancelLocked()
{
    if (target.epoch == 0) return;
    target.enabled = false;
    // Only release downs which the OS actually accepted, before revoking the OS grant.
    Release();
    if (SESAME_DESKTOP_MODE != 2) OH_Input_CancelInjection();
    if (target.desktop) {
        OH_LOG_Print(LOG_APP, LOG_INFO, 0x3331, "SesameSystemInput",
            "stage=desktop_guard run=%{public}llu protected_clicks=%{public}lld protected_keys=%{public}lld "
            "no_target_keys=%{public}lld", static_cast<unsigned long long>(target.epoch),
            static_cast<long long>(target.blockedClicks), static_cast<long long>(target.blockedKeys),
            static_cast<long long>(target.unfocusedKeys));
    }
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x3331, "SesameSystemInput",
        "closed run=%{public}llu mouse=%{public}lld keys=%{public}lld",
        static_cast<unsigned long long>(target.epoch), static_cast<long long>(target.sentMouse),
        static_cast<long long>(target.sentKeys));
    target = {};
}
} // namespace

int RequestSystemInput(uint64_t epoch)
{
    std::lock_guard lock(gate);
    if (!epoch || target.epoch) return INVALID;
    if (SESAME_DESKTOP_MODE == 2) {
        if (!HasScreenPermission() || !HasControlPermission()) return INPUT_PERMISSION_DENIED;
        target.epoch = epoch;
        target.expires = Clock::now() + std::chrono::seconds(40);
        return INPUT_SUCCESS;
    }
    if (Authorization() != UNAUTHORIZED) {
        // An existing grant must not implicitly authorize this session.
        OH_Input_CancelInjection();
        if (Authorization() != UNAUTHORIZED) return INVALID;
    }
    const int rc = OH_Input_RequestInjection(AuthorizationChanged);
    if (rc == INPUT_SUCCESS) {
        target.epoch = epoch;
        target.expires = Clock::now() + std::chrono::seconds(40);
    }
    return rc;
}

int SystemInputStatus(uint64_t epoch)
{
    std::lock_guard lock(gate);
    if (!epoch || target.epoch != epoch) return UNAUTHORIZED;
    if (Clock::now() >= (target.desktop ? target.pumpUntil : target.expires)) return INVALID;
    return Authorization();
}

bool ConfigureSystemInput(uint64_t epoch, int32_t display, int32_t window,
    int32_t left, int32_t top, int32_t right, int32_t bottom, bool textMode)
{
    std::lock_guard lock(gate);
    if (SESAME_DESKTOP_MODE != 0 || !epoch || target.epoch != epoch || target.enabled || Clock::now() >= target.expires ||
        Authorization() != AUTHORIZED || display < 0 || window <= 0 || left < 0 || top < 0 ||
        right <= left || bottom <= top) return false;
    target.display = display; target.window = window;
    target.left = left; target.top = top; target.right = right; target.bottom = bottom;
    target.x = left; target.y = top;
    target.textMode = textMode;
    target.expires = Clock::now() + std::chrono::seconds(120);
    target.enabled = true;
    return true;
}

bool ConfigureDesktop(uint64_t epoch, int32_t display, const DesktopGuard& area)
{
    std::lock_guard lock(gate);
    if (SESAME_DESKTOP_MODE == 0 || !epoch || target.epoch != epoch || target.enabled ||
        Clock::now() >= target.expires || display < 0 || !area.Valid() || !WindowSafe(area) ||
        !HasScreenPermission() || Authorization() != AUTHORIZED) return false;
    target.desktop = true;
    target.textMode = true;
    target.display = display;
    target.area = area;
    target.pumpUntil = Clock::now() + std::chrono::milliseconds(600);
    target.enabled = true;
    return true;
}

bool PrepareDesktopPump(uint64_t epoch, bool hostFocused)
{
    std::lock_guard lock(gate);
    const auto now = Clock::now();
    if (!epoch || target.epoch != epoch || !target.desktop || !target.enabled ||
        now >= target.pumpUntil || !target.area.Focus(hostFocused) || !WindowSafe(target.area) ||
        !HasScreenPermission() || Authorization() != AUTHORIZED) return false;
    target.pumpUntil = now + std::chrono::milliseconds(600);
    return true;
}

bool DesktopGrantExpired(uint64_t epoch)
{
    std::lock_guard lock(gate);
    if (SESAME_DESKTOP_MODE == 0 || !epoch || target.epoch != epoch) return false;
    const auto now = Clock::now();
    if (!target.enabled) return now >= target.expires;
    return !target.desktop || now >= target.pumpUntil || !HasScreenPermission() || Authorization() != AUTHORIZED;
}

bool DispatchSystemInput(int32_t kind, int32_t value, int32_t x, int32_t y)
{
    std::lock_guard lock(gate);
    if (kind == 0) { CancelLocked(); return true; }
    if (!target.enabled || Clock::now() >= (target.desktop ? target.pumpUntil : target.expires)) return false;
    if (kind == 7) { target.area.clicked = false; return Release(); }
    if (target.desktop) {
        if (kind != 1 && !WindowSafe(target.area)) return false;
        // Do not move a held button into the grant UI or allow typing into it.
        // Release at the last safe coordinates, not the blocked coordinates.
        if (!target.area.Map(x, y, target.x, target.y)) {
            if (kind == 2) ++target.blockedClicks;
            if (kind == 5) ++target.blockedKeys;
            target.area.clicked = false;
            return Release();
        }
        if (kind == 5 && !target.area.CanType()) {
            ++target.unfocusedKeys;
            return true;
        }
    } else {
        if (x < 0 || x >= 1000 || y < 0 || y >= 1000) return false;
        target.x = target.left + (target.right - target.left) * x / 1000;
        target.y = target.top + (target.bottom - target.top) * y / 1000;
    }
    int rc = INVALID;
    if (kind == 1) {
        rc = Mouse(MOUSE_ACTION_MOVE, (target.buttons & 1u) ? MOUSE_BUTTON_LEFT :
            (target.buttons & 2u) ? MOUSE_BUTTON_RIGHT : (target.buttons & 4u) ? MOUSE_BUTTON_MIDDLE : MOUSE_BUTTON_NONE);
    }
    if (kind == 2 || kind == 3) {
        const int slot = value == 1 ? 0 : value == 2 ? 1 : value == 4 ? 2 : -1;
        if (slot < 0 || (target.textMode && !target.desktop && slot != 0)) return false;
        const uint32_t bit = 1u << slot;
        if (kind == 3 && !(target.buttons & bit)) return true;
        if (kind == 2) target.buttons |= bit; // Also try to release an ambiguous failed down.
        rc = Mouse(kind == 2 ? MOUSE_ACTION_BUTTON_DOWN : MOUSE_ACTION_BUTTON_UP, BUTTONS[slot]);
        if (kind == 2 && rc == INPUT_SUCCESS && target.desktop) target.area.clicked = true;
        if (kind == 3 && rc == INPUT_SUCCESS) target.buttons &= ~bit;
    }
    if (kind == 4 && (value == -1 || value == 1)) {
        rc = Mouse(MOUSE_ACTION_AXIS_BEGIN, MOUSE_BUTTON_NONE);
        if (rc == INPUT_SUCCESS) {
            const int delta = Mouse(MOUSE_ACTION_AXIS_UPDATE, MOUSE_BUTTON_NONE, -value * 3.0f);
            const int end = Mouse(MOUSE_ACTION_AXIS_END, MOUSE_BUTTON_NONE);
            rc = delta == INPUT_SUCCESS ? end : delta;
        }
    }
    if ((kind == 5 || kind == 6) && SystemKey(value) >= 0) {
        if (kind == 6 && !target.keys[value]) return true;
        if (kind == 5) target.keys[value] = true;
        rc = Key(value, kind == 5 ? KEY_ACTION_DOWN : KEY_ACTION_UP);
        if (kind == 6 && rc == INPUT_SUCCESS) target.keys[value] = false;
    }
    if (rc != INPUT_SUCCESS) {
        OH_LOG_Print(LOG_APP, LOG_WARN, 0x3331, "SesameSystemInput",
            "dispatch_refused code=%{public}d run=%{public}llu", rc,
            static_cast<unsigned long long>(target.epoch));
    }
    return rc == INPUT_SUCCESS;
}

void CancelSystemInput(uint64_t epoch)
{
    std::lock_guard lock(gate);
    if (target.epoch == epoch) CancelLocked();
}
