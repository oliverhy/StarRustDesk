#include "napi/native_api.h"
#include "core/rustdesk_ffi.h"
#include "core/scoped_request_napi.h"
#include "core/config.h"
#include "core/diagnostic_log.h"
#include "core/connection_deadline.h"
#include "core/gamepad_input.h"
#include "crypto/aead.h"
#include "core/video_render.h"
#include "core/secondary_video_render.h"
#include "core/xcomponent_render.h"
#include "core/audio_player.h"
#include "core/communication_napi.h"
#include <cstring>
#include <cstdio>
#include <string>
#include <fstream>
#include <sstream>
#include <sys/socket.h>
#include <sys/select.h>
#include <sys/time.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <unistd.h>
#include <fcntl.h>
#include <atomic>
#include <cstdint>
#include <thread>
#include <mutex>
#include <memory>
#include <condition_variable>
#include <vector>
#include <deque>
#include <chrono>
#include <algorithm>
#include <utility>
#include <cstdlib>
#include <dlfcn.h>
#include <hilog/log.h>
#include <ace/xcomponent/native_interface_xcomponent.h>
#include <multimodalinput/oh_input_manager.h>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0001
#define LOG_TAG "RustDeskNapi"

// ===== Connection Management =====

static std::atomic<int> g_connectionStatus{0};
static constexpr int WAITING_PEER_PASSWORD = 5;
static constexpr int WAITING_PEER_APPROVAL = 6;
static std::atomic<int> g_peerSecurityState{0}; // pending, encrypted, unsigned, rejected
static std::atomic<int64_t> g_attemptStartedAtMs{0};
static std::atomic<int64_t> g_stageStartedAtMs{0};
static std::atomic<int> g_lastConnectionResult{0};
static std::atomic<uint64_t> g_connectionGeneration{0};
static std::atomic<uint64_t> g_gamepadGeneration{0};
static std::atomic<int64_t> g_connectionStartedAtMs{0};
static std::atomic<int64_t> g_loginStartedAtMs{0};
static std::atomic<int> g_loginProgress{0}; // transport, first packet, challenge, queued, written, response
static std::atomic<bool> g_secondFactorSubmitted{false};
static std::atomic<bool> g_disconnectInProgress{false};
static std::atomic<bool> g_enableTrustedDevices{false};
static std::atomic<uint64_t> g_videoReadyGeneration{0};
static std::atomic<uint64_t> g_frameCallbackEnteredGeneration{0};
static std::atomic<uint64_t> g_frameCallbackCompletedGeneration{0};
static std::atomic<int64_t> g_lastVideoHealthLogMs{0};
static std::atomic<uint64_t> g_lastVideoHealthFrameCount{0};
static std::atomic<uint64_t> g_lastVideoHealthDecodedCount{0};
static std::atomic<bool> g_backgroundVideoMode{false};
static std::atomic<bool> g_remoteAudioEnabled{true};
static std::mutex g_lastConnectionMessageMutex;
static std::string g_lastConnectionMessage;
static std::mutex g_connectionLifecycleMutex;
static std::condition_variable g_disconnectFinished;
static std::mutex g_secondaryControlMutex;
static std::mutex g_secondaryRendererMutex;
static std::shared_ptr<SecondaryVideoRender> g_secondaryRenderer;
static std::atomic<int> g_secondaryDisplay{-1};
static std::atomic<int> g_secondaryError{0};
static std::atomic<int> g_secondaryWidth{0};
static std::atomic<int> g_secondaryHeight{0};
static std::atomic<int> g_secondaryToken{0};
static std::atomic<int> g_secondaryTokenCounter{0};
// Protected by g_secondaryControlMutex, including teardown and focus loss.
static int g_secondaryHeldButtons = 0;
static int g_secondaryLastModifiers = 0;
static double g_secondaryLastX = 0;
static double g_secondaryLastY = 0;
static bool g_secondaryKeyboardFocused = false;
static constexpr int SECONDARY_KEY_SOURCE = 1001;

struct NativeMouseInputEvent {
    float x{0.0F};
    float y{0.0F};
    int32_t action{0};
    int32_t button{0};
    int32_t hover{-1};
    int64_t timestamp{0};
    int32_t modifierMask{0};
    bool modifierValid{false};
    uint64_t surfaceWidth{0};
    uint64_t surfaceHeight{0};
};

struct NativeKeyInputEvent {
    int32_t keyCode{-1};
    int32_t action{-1};
    int64_t timestamp{0};
    int32_t modifierMask{0};
    bool modifierValid{false};
    bool capsLockOn{false};
    bool capsLockValid{false};
    int32_t source{-1};
    int64_t deviceId{-1};
};

enum class NativeInputKind { Mouse, Key, Reset };

struct NativeInputEvent {
    uint64_t sequence{0};
    NativeInputKind kind{NativeInputKind::Reset};
    NativeMouseInputEvent mouse;
    NativeKeyInputEvent key;
};

// Sequence assignment, coalescing and draining share this single lock.
static std::mutex g_nativeInputMutex;
static std::deque<NativeInputEvent> g_nativeInputEvents;
static uint64_t g_nativeInputSequence{0};
static constexpr size_t NATIVE_INPUT_QUEUE_LIMIT = 256;
static OH_NativeXComponent* g_registeredMouseXComponent = nullptr;
static OH_NativeXComponent* g_registeredKeyXComponent = nullptr;

using GetExtraMouseEventInfoFn = int32_t (*)(
    OH_NativeXComponent*, OH_NativeXComponent_ExtraMouseEventInfo**);
using GetMouseModifierKeyStatesFn = int32_t (*)(
    OH_NativeXComponent_ExtraMouseEventInfo*, uint64_t*);
using GetKeyModifierKeyStatesFn = int32_t (*)(OH_NativeXComponent_KeyEvent*, uint64_t*);
using GetKeyCapsLockStateFn = int32_t (*)(OH_NativeXComponent_KeyEvent*, bool*);

struct HardwareKeyState {
    bool valid{false};
    int32_t modifierMask{0};
    bool capsLockOn{false};
    bool capsLockValid{false};
    int32_t querySuccessCount{0};
};

static bool QueryHardwareKeyState(int32_t keyCode, int32_t& pressed, int32_t& keySwitch) {
    Input_KeyState* state = OH_Input_CreateKeyState();
    if (state == nullptr) {
        return false;
    }
    OH_Input_SetKeyCode(state, keyCode);
    const Input_Result result = OH_Input_GetKeyState(state);
    if (result == INPUT_SUCCESS) {
        pressed = OH_Input_GetKeyPressed(state);
        keySwitch = OH_Input_GetKeySwitch(state);
    }
    OH_Input_DestroyKeyState(&state);
    return result == INPUT_SUCCESS;
}

static HardwareKeyState GetHardwareKeyState() {
    HardwareKeyState state;
    int32_t pressed = KEY_DEFAULT;
    int32_t keySwitch = KEY_DEFAULT;
    bool anyValid = false;
    if (QueryHardwareKeyState(KEYCODE_CTRL_LEFT, pressed, keySwitch) && pressed == KEY_PRESSED) {
        state.modifierMask |= 1;
    }
    state.querySuccessCount += pressed != KEY_DEFAULT ? 1 : 0;
    anyValid = anyValid || pressed != KEY_DEFAULT;
    pressed = KEY_DEFAULT;
    keySwitch = KEY_DEFAULT;
    if (QueryHardwareKeyState(KEYCODE_CTRL_RIGHT, pressed, keySwitch) && pressed == KEY_PRESSED) {
        state.modifierMask |= 1;
    }
    state.querySuccessCount += pressed != KEY_DEFAULT ? 1 : 0;
    anyValid = anyValid || pressed != KEY_DEFAULT;
    pressed = KEY_DEFAULT;
    keySwitch = KEY_DEFAULT;
    if (QueryHardwareKeyState(KEYCODE_SHIFT_LEFT, pressed, keySwitch) && pressed == KEY_PRESSED) {
        state.modifierMask |= 2;
    }
    state.querySuccessCount += pressed != KEY_DEFAULT ? 1 : 0;
    anyValid = anyValid || pressed != KEY_DEFAULT;
    pressed = KEY_DEFAULT;
    keySwitch = KEY_DEFAULT;
    if (QueryHardwareKeyState(KEYCODE_SHIFT_RIGHT, pressed, keySwitch) && pressed == KEY_PRESSED) {
        state.modifierMask |= 2;
    }
    state.querySuccessCount += pressed != KEY_DEFAULT ? 1 : 0;
    anyValid = anyValid || pressed != KEY_DEFAULT;
    pressed = KEY_DEFAULT;
    keySwitch = KEY_DEFAULT;
    if (QueryHardwareKeyState(KEYCODE_ALT_LEFT, pressed, keySwitch) && pressed == KEY_PRESSED) {
        state.modifierMask |= 4;
    }
    state.querySuccessCount += pressed != KEY_DEFAULT ? 1 : 0;
    anyValid = anyValid || pressed != KEY_DEFAULT;
    pressed = KEY_DEFAULT;
    keySwitch = KEY_DEFAULT;
    if (QueryHardwareKeyState(KEYCODE_ALT_RIGHT, pressed, keySwitch) && pressed == KEY_PRESSED) {
        state.modifierMask |= 4;
    }
    state.querySuccessCount += pressed != KEY_DEFAULT ? 1 : 0;
    anyValid = anyValid || pressed != KEY_DEFAULT;
    pressed = KEY_DEFAULT;
    keySwitch = KEY_DEFAULT;
    if (QueryHardwareKeyState(KEYCODE_META_LEFT, pressed, keySwitch) && pressed == KEY_PRESSED) {
        state.modifierMask |= 8;
    }
    state.querySuccessCount += pressed != KEY_DEFAULT ? 1 : 0;
    anyValid = anyValid || pressed != KEY_DEFAULT;
    pressed = KEY_DEFAULT;
    keySwitch = KEY_DEFAULT;
    if (QueryHardwareKeyState(KEYCODE_META_RIGHT, pressed, keySwitch) && pressed == KEY_PRESSED) {
        state.modifierMask |= 8;
    }
    state.querySuccessCount += pressed != KEY_DEFAULT ? 1 : 0;
    anyValid = anyValid || pressed != KEY_DEFAULT;
    pressed = KEY_DEFAULT;
    keySwitch = KEY_DEFAULT;
    if (QueryHardwareKeyState(KEYCODE_CAPS_LOCK, pressed, keySwitch)) {
        state.capsLockValid = keySwitch == KEY_SWITCH_ON || keySwitch == KEY_SWITCH_OFF;
        state.capsLockOn = keySwitch == KEY_SWITCH_ON;
        anyValid = true;
    }
    state.querySuccessCount += pressed != KEY_DEFAULT ? 1 : 0;
    state.valid = anyValid;
    const int32_t signature = (state.querySuccessCount << 8) |
        (state.capsLockValid ? 1 << 7 : 0) | (state.capsLockOn ? 1 << 6 : 0) |
        (state.modifierMask & 0x0F);
    static std::atomic<int32_t> lastSignature{-1};
    if (lastSignature.exchange(signature) != signature) {
        OH_LOG_INFO(LOG_APP,
            "InputTrace hardware queries=%{public}d valid=%{public}d mask=%{public}d capsValid=%{public}d caps=%{public}d",
            state.querySuccessCount, state.valid ? 1 : 0, state.modifierMask,
            state.capsLockValid ? 1 : 0, state.capsLockOn ? 1 : 0);
    }
    return state;
}

static int32_t ToInputModifierMask(uint64_t keys) {
    int32_t mask = 0;
    if ((keys & ARKUI_MODIFIER_KEY_CTRL) != 0) {
        mask |= 1;
    }
    if ((keys & ARKUI_MODIFIER_KEY_SHIFT) != 0) {
        mask |= 2;
    }
    if ((keys & ARKUI_MODIFIER_KEY_ALT) != 0) {
        mask |= 4;
    }
    return mask;
}

static bool TryGetNativeMouseModifiers(OH_NativeXComponent* component, int32_t& modifierMask) {
    static auto getExtraInfo = reinterpret_cast<GetExtraMouseEventInfoFn>(
        dlsym(RTLD_DEFAULT, "OH_NativeXComponent_GetExtraMouseEventInfo"));
    static auto getModifierStates = reinterpret_cast<GetMouseModifierKeyStatesFn>(
        dlsym(RTLD_DEFAULT, "OH_NativeXComponent_GetMouseEventModifierKeyStates"));
    if (getExtraInfo == nullptr || getModifierStates == nullptr) {
        return false;
    }
    OH_NativeXComponent_ExtraMouseEventInfo* extraInfo = nullptr;
    uint64_t keys = 0;
    if (getExtraInfo(component, &extraInfo) != 0 || extraInfo == nullptr ||
        getModifierStates(extraInfo, &keys) != 0) {
        return false;
    }
    modifierMask = ToInputModifierMask(keys);
    return true;
}

static bool TryGetNativeKeyModifiers(OH_NativeXComponent_KeyEvent* event, int32_t& modifierMask) {
    static auto getModifierStates = reinterpret_cast<GetKeyModifierKeyStatesFn>(
        dlsym(RTLD_DEFAULT, "OH_NativeXComponent_GetKeyEventModifierKeyStates"));
    if (getModifierStates == nullptr) {
        return false;
    }
    uint64_t keys = 0;
    if (getModifierStates(event, &keys) != 0) {
        return false;
    }
    modifierMask = ToInputModifierMask(keys);
    return true;
}

static bool TryGetNativeCapsLockState(OH_NativeXComponent_KeyEvent* event, bool& capsLockOn) {
    static auto getCapsLockState = reinterpret_cast<GetKeyCapsLockStateFn>(
        dlsym(RTLD_DEFAULT, "OH_NativeXComponent_GetKeyEventCapsLockState"));
    return getCapsLockState != nullptr && getCapsLockState(event, &capsLockOn) == 0;
}

static bool IsNativeMouseMove(const NativeInputEvent& input) {
    return input.kind == NativeInputKind::Mouse && input.mouse.hover < 0 &&
        input.mouse.action == OH_NATIVEXCOMPONENT_MOUSE_MOVE;
}

static uint64_t QueueNativeInput(NativeInputEvent input) {
    std::lock_guard<std::mutex> lock(g_nativeInputMutex);
    if (IsNativeMouseMove(input) && !g_nativeInputEvents.empty()) {
        NativeInputEvent& last = g_nativeInputEvents.back();
        // Only consecutive enqueues may merge, even if a legacy drain has
        // removed an intervening key. Preserve button/modifier transitions.
        if (IsNativeMouseMove(last) && last.sequence == g_nativeInputSequence &&
            last.mouse.button == input.mouse.button &&
            last.mouse.modifierMask == input.mouse.modifierMask &&
            last.mouse.modifierValid == input.mouse.modifierValid) {
            input.sequence = ++g_nativeInputSequence;
            last = input;
            return input.sequence;
        }
    }
    if (g_nativeInputEvents.size() >= NATIVE_INPUT_QUEUE_LIMIT) {
        const size_t discarded = g_nativeInputEvents.size();
        g_nativeInputEvents.clear();
        NativeInputEvent reset;
        reset.sequence = ++g_nativeInputSequence;
        reset.kind = NativeInputKind::Reset;
        g_nativeInputEvents.push_back(reset);
        const int64_t timestamp = input.kind == NativeInputKind::Mouse ?
            input.mouse.timestamp : input.key.timestamp;
        DiagnosticLog::instance().append("W", "input-native",
            "queue_overflow reset=1 seq=" + std::to_string(reset.sequence) +
            " timestamp=" + std::to_string(timestamp) +
            " discarded=" + std::to_string(discarded));
    }
    input.sequence = ++g_nativeInputSequence;
    g_nativeInputEvents.push_back(input);
    return input.sequence;
}

static uint64_t QueueNativeMouseInput(const NativeMouseInputEvent& mouse) {
    NativeInputEvent input;
    input.kind = NativeInputKind::Mouse;
    input.mouse = mouse;
    return QueueNativeInput(input);
}

static void DispatchNativeMouseEvent(OH_NativeXComponent* component, void* window) {
    OH_NativeXComponent_MouseEvent event{};
    const int32_t result = OH_NativeXComponent_GetMouseEvent(component, window, &event);
    if (result != OH_NATIVEXCOMPONENT_RESULT_SUCCESS) {
        return;
    }
    int32_t modifierMask = 0;
    bool modifierValid = TryGetNativeMouseModifiers(component, modifierMask);
    if (!modifierValid) {
        const HardwareKeyState hardwareState = GetHardwareKeyState();
        modifierMask = hardwareState.modifierMask;
        // A non-zero fallback is useful evidence. An empty fallback is not
        // authoritative on all HarmonyOS PC builds and must not clear a real
        // modifier snapshot captured by ArkUI.
        modifierValid = hardwareState.valid && hardwareState.modifierMask != 0;
    }
    uint64_t width = 0;
    uint64_t height = 0;
    // Native coordinates are component pixels; ArkUI coordinates are vp.
    // Use the owning surface size, not the phone display's density.
    if (OH_NativeXComponent_GetXComponentSize(component, window, &width, &height) !=
        OH_NATIVEXCOMPONENT_RESULT_SUCCESS) {
        width = 0;
        height = 0;
    }
    const uint64_t sequence = QueueNativeMouseInput({event.x, event.y, static_cast<int32_t>(event.action),
        static_cast<int32_t>(event.button), -1, event.timestamp, modifierMask, modifierValid, width, height});
    if (event.action != OH_NATIVEXCOMPONENT_MOUSE_MOVE) {
        DiagnosticLog::instance().append("I", "input-native",
            "mouse seq=" + std::to_string(sequence) +
            " timestamp=" + std::to_string(event.timestamp) +
            " action=" + std::to_string(static_cast<int32_t>(event.action)) +
            " button=" + std::to_string(static_cast<int32_t>(event.button)) +
            " x=" + std::to_string(event.x) + " y=" + std::to_string(event.y) +
            " surface=" + std::to_string(width) + "x" + std::to_string(height) +
            " modifiers=" + std::to_string(modifierMask) +
            " modifier_valid=" + std::to_string(modifierValid ? 1 : 0));
    }
}

static void DispatchNativeHoverEvent(OH_NativeXComponent*, bool isHover) {
    QueueNativeMouseInput({0.0F, 0.0F, 0, 0, isHover ? 1 : 0, 0, 0, false});
}

static OH_NativeXComponent_MouseEvent_Callback g_nativeMouseCallbacks = {
    .DispatchMouseEvent = DispatchNativeMouseEvent,
    .DispatchHoverEvent = DispatchNativeHoverEvent,
};

static uint64_t QueueNativeKeyInput(const NativeKeyInputEvent& key) {
    NativeInputEvent input;
    input.kind = NativeInputKind::Key;
    input.key = key;
    return QueueNativeInput(input);
}

static void DispatchNativeKeyEvent(OH_NativeXComponent* component, void*) {
    OH_NativeXComponent_KeyEvent* event = nullptr;
    if (OH_NativeXComponent_GetKeyEvent(component, &event) != OH_NATIVEXCOMPONENT_RESULT_SUCCESS ||
        event == nullptr) {
        return;
    }
    OH_NativeXComponent_KeyAction action = OH_NATIVEXCOMPONENT_KEY_ACTION_UNKNOWN;
    OH_NativeXComponent_KeyCode code = KEY_UNKNOWN;
    int64_t timestamp = 0;
    if (OH_NativeXComponent_GetKeyEventAction(event, &action) != OH_NATIVEXCOMPONENT_RESULT_SUCCESS ||
        OH_NativeXComponent_GetKeyEventCode(event, &code) != OH_NATIVEXCOMPONENT_RESULT_SUCCESS) {
        return;
    }
    OH_NativeXComponent_GetKeyEventTimestamp(event, &timestamp);
    OH_NativeXComponent_EventSourceType source = OH_NATIVEXCOMPONENT_SOURCE_TYPE_UNKNOWN;
    OH_NativeXComponent_GetKeyEventSourceType(event, &source);
    int64_t deviceId = -1;
    if (OH_NativeXComponent_GetKeyEventDeviceId(event, &deviceId) != OH_NATIVEXCOMPONENT_RESULT_SUCCESS || deviceId < 0) {
        deviceId = -1;
    }
    int32_t modifierMask = 0;
    bool capsLockOn = false;
    bool modifierValid = TryGetNativeKeyModifiers(event, modifierMask);
    const HardwareKeyState hardwareState = GetHardwareKeyState();
    if (!modifierValid) {
        modifierMask = hardwareState.modifierMask;
        // Some HarmonyOS PC versions do not export the native key modifier
        // query API. A pressed hardware modifier is still authoritative; an
        // empty snapshot is not, because a few builds always report zero.
        modifierValid = hardwareState.valid && hardwareState.modifierMask != 0;
    } else if (hardwareState.modifierMask != 0) {
        // The native event snapshot can lag behind the physical Shift/Ctrl
        // state. Preserve any modifier confirmed by the hardware query for
        // the printable key that is being queued.
        modifierMask |= hardwareState.modifierMask;
    }
    const bool capsLockValid = TryGetNativeCapsLockState(event, capsLockOn);
    const uint64_t sequence = QueueNativeKeyInput({static_cast<int32_t>(code), static_cast<int32_t>(action), timestamp,
        modifierMask, modifierValid, capsLockOn, capsLockValid, static_cast<int32_t>(source), deviceId});
    if (code == KEY_CTRL_LEFT || code == KEY_CTRL_RIGHT || code == KEY_SHIFT_LEFT ||
        code == KEY_SHIFT_RIGHT || code == KEY_ALT_LEFT || code == KEY_ALT_RIGHT ||
        code == KEY_META_LEFT || code == KEY_META_RIGHT || code == KEY_CAPS_LOCK) {
        OH_LOG_INFO(LOG_APP,
            "NativeKey seq=%{public}llu timestamp=%{public}lld action=%{public}d modifiers=%{public}d valid=%{public}d caps=%{public}d",
            static_cast<unsigned long long>(sequence), static_cast<long long>(timestamp),
            static_cast<int32_t>(action), modifierMask,
            modifierValid ? 1 : 0, capsLockOn ? 1 : 0);
    }
    DiagnosticLog::instance().append("I", "input-native",
        // Do not log key codes: printable codes can reconstruct typed text.
        "key seq=" + std::to_string(sequence) +
        " timestamp=" + std::to_string(timestamp) +
        " action=" + std::to_string(static_cast<int32_t>(action)) +
        " modifiers=" + std::to_string(modifierMask) +
        " modifier_valid=" + std::to_string(modifierValid ? 1 : 0) +
        " caps=" + std::to_string(capsLockOn ? 1 : 0) +
        " caps_valid=" + std::to_string(capsLockValid ? 1 : 0));
}

static void TryRegisterNativeInput(napi_env env, napi_value exports) {
    bool hasNativeXComponent = false;
    if (napi_has_named_property(env, exports, OH_NATIVE_XCOMPONENT_OBJ, &hasNativeXComponent) != napi_ok ||
        !hasNativeXComponent) {
        return;
    }
    napi_value nativeObject = nullptr;
    OH_NativeXComponent* component = nullptr;
    if (napi_get_named_property(env, exports, OH_NATIVE_XCOMPONENT_OBJ, &nativeObject) != napi_ok ||
        nativeObject == nullptr ||
        napi_unwrap(env, nativeObject, reinterpret_cast<void**>(&component)) != napi_ok ||
        component == nullptr) {
        DiagnosticLog::instance().append("W", "input-native", "xcomponent_unwrap_failed");
        return;
    }
    if (component != g_registeredMouseXComponent) {
        const int32_t mouseResult = OH_NativeXComponent_RegisterMouseEventCallback(component, &g_nativeMouseCallbacks);
        if (mouseResult == OH_NATIVEXCOMPONENT_RESULT_SUCCESS) {
            g_registeredMouseXComponent = component;
        }
        DiagnosticLog::instance().append(mouseResult == OH_NATIVEXCOMPONENT_RESULT_SUCCESS ? "I" : "W",
            "input-native", "mouse_callback_registered result=" + std::to_string(mouseResult));
    }
    if (component != g_registeredKeyXComponent) {
        const int32_t keyResult = OH_NativeXComponent_RegisterKeyEventCallback(component, DispatchNativeKeyEvent);
        if (keyResult == OH_NATIVEXCOMPONENT_RESULT_SUCCESS) {
            g_registeredKeyXComponent = component;
        }
        OH_LOG_INFO(LOG_APP, "Native key callback registration result=%{public}d", keyResult);
        DiagnosticLog::instance().append(keyResult == OH_NATIVEXCOMPONENT_RESULT_SUCCESS ? "I" : "W",
            "input-native", "key_callback_registered result=" + std::to_string(keyResult));
    }
}

static void SetLastConnectionMessage(const std::string& message) {
    std::lock_guard<std::mutex> lock(g_lastConnectionMessageMutex);
    g_lastConnectionMessage = message;
}

static std::string GetLastConnectionMessage() {
    std::lock_guard<std::mutex> lock(g_lastConnectionMessageMutex);
    return g_lastConnectionMessage;
}

static int64_t NowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}

static std::string MaskPeerId(const std::string& peerId) {
    if (peerId.size() <= 4) {
        return "****";
    }
    return "****" + peerId.substr(peerId.size() - 4);
}

static std::string GetOrCreateClientHwid() {
    std::string hwid = Config::instance().get("trusted-device-hwid");
    if (!hwid.empty()) {
        return hwid;
    }

    uint8_t randomBytes[AEAD::KEY_SIZE] = {0};
    char encoded[AEAD::KEY_SIZE * 2 + 1] = {0};
    AEAD::generateKey(randomBytes);
    for (int i = 0; i < AEAD::KEY_SIZE; ++i) {
        std::snprintf(encoded + i * 2, 3, "%02x", randomBytes[i]);
    }
    hwid.assign(encoded);
    Config::instance().set("trusted-device-hwid", hwid);
    Config::instance().save();
    return hwid;
}

static std::string GetOrCreateClientId() {
    std::string clientId = Config::instance().get("client-id");
    if (!clientId.empty()) {
        return clientId;
    }

    uint8_t randomBytes[AEAD::KEY_SIZE] = {0};
    char encoded[17] = {0};
    AEAD::generateKey(randomBytes);
    for (int i = 0; i < 8; ++i) {
        std::snprintf(encoded + i * 2, 3, "%02x", randomBytes[i]);
    }
    clientId = std::string("harmony-") + encoded;
    Config::instance().set("client-id", clientId);
    Config::instance().save();
    return clientId;
}

static void OnRustVideoFrame(const unsigned char* data, int length, int width, int height,
                             int isKey, int64_t pts) {
    if (data == nullptr || length <= 0) {
        return;
    }
    if (g_backgroundVideoMode.load()) {
        return;
    }
    uint64_t generation = g_connectionGeneration.load();
    if (g_videoReadyGeneration.load() != generation) return;
    if (g_frameCallbackEnteredGeneration.exchange(generation) != generation) {
        OH_LOG_INFO(LOG_APP, "First video frame entered generation=%{public}llu size=%{public}d",
                    static_cast<unsigned long long>(generation), length);
        char codec = length > 5 && data[0] == 'S' && data[1] == 'R' && data[2] == 'D' && data[3] == '0'
            ? static_cast<char>(data[4]) : '?';
        DiagnosticLog::instance().append("I", "video",
            "first_input generation=" + std::to_string(generation) +
            " codec=" + std::string(1, codec) +
            " size=" + std::to_string(length) +
            " resolution=" + std::to_string(width) + "x" + std::to_string(height) +
            " key=" + std::to_string(isKey) + " pts=" + std::to_string(pts));
    }
    VideoRender::instance().onFrameReceived(data, length, width, height, isKey != 0, pts);
    if (g_frameCallbackCompletedGeneration.exchange(generation) != generation) {
        OH_LOG_INFO(LOG_APP, "First video frame completed generation=%{public}llu",
                    static_cast<unsigned long long>(generation));
        DiagnosticLog::instance().append("I", "video",
            "first_input_forwarded generation=" + std::to_string(generation));
    }
}

static bool IsSafeRustLifecycleEvent(const std::string& text) {
    // Restrict address-book events to fixed labels: never export a credential
    // or a value supplied by the server under this category.
    if (text == "address-book-auth phase=credential outcome=invalid" ||
        text == "address-book-auth phase=identity outcome=direct_endpoint_blocked" ||
        text == "address-book-auth phase=identity outcome=unverified" ||
        text == "address-book-auth phase=challenge source=personal" ||
        text == "address-book-auth phase=challenge source=shared") return true;
    const char* prefixes[] = {
        "file-session:",
        "rust_connect entered",
        "connect cancelled session=",
        "connect deadline exceeded session=",
        "relay address-family fallback started",
        "direct peer address-family fallback connected",
        "previous connection cleared",
        "rendezvous tcp connected",
        "rendezvous tcp failed:",
        "rendezvous candidate attempt=",
        "rendezvous configuration updated",
        "rendezvous rejected",
        "rendezvous receive ",
        // Rust emits only fixed phase/type/action labels and boolean metadata
        // under this prefix; no protobuf fields or credentials are included.
        "rv_diag ",
        // Fixed game-transport phase/policy/reason labels and numeric metadata;
        // the Rust producer never includes endpoints, credentials or payloads.
        "game_transport ",
        "connection auth config ",
        "account auth selection ",
        "account rendezvous encryption ",
        "file account rendezvous encryption ",
        "file punch request sent ",
        "relay request sent ",
        "nat probe ",
        "transport preparation ",
        "udp mapping ",
        "ipv6 preparation ",
        "webrtc offer ",
        "route history ",
        "punch request sent",
        "punch request send failed",
        "rendezvous response received",
        "rendezvous response timeout",
        "direct peer connected",
        "IP direct ",
        "invalid direct IP ",
        "direct peer failed:",
        "relay connected",
        "relay failed:",
        "relay response connect failed:",
        "relay response missing",
        "no direct addr",
        "secure fallback failed",
        "secure fallback completed",
        "secure peer: encrypted stream enabled",
        "secure peer: rejected",
        "secure peer: signature_unavailable",
        "secure peer: unavailable; use non-secure connection",
        "secure peer: wait signed id timeout",
        "secure peer: first peer msg not SignedId; use non-secure connection",
        "receive loop spawned",
        "peer-login: ",
        // Only fixed phase/mode/outcome labels; never credential data.
        "trusted-device phase=",
        // Generated by the IME writer: numeric counters and fixed outcomes only.
        "input-ime: edit=",
        "peer message:",
        "login request sent",
        "login response: ok/",
        "login response: 2fa-",
        "performance options sent",
        "remote security:",
        "refresh video sent",
        "initial video received ack",
        "switch display received",
        "audio format received",
        "close reason sent",
        "close wait:",
        "close request:",
        "close reason send failed",
        "peer command channel closed",
        "peer task abort:",
        "receive loop peer eof",
        "receive loop error:",
        "stale receive loop ended",
        "receive loop ended",
        "peer transport interrupted",
        "peer close reason class=",
        "file-operation ",
        "file-only session ",
        "skip stale peer command",
        "video frame:",
        "video fallback:",
        "remote cursor visibility updated:",
        "online state query ",
        "connection lost:",
        "login request send failed:",
        "performance options send failed:",
        "refresh video send failed:",
        "initial video received ack failed:",
        "peer message parse failed"
    };
    for (const char* prefix : prefixes) {
        if (text.rfind(prefix, 0) == 0) {
            return true;
        }
    }
    return false;
}

// Only a wake-up crosses the worker/UI boundary. Rust owns the latest text:
// back-to-back changes require at most one pending callback, never a queue of
// clipboard contents. No N-API value is accessed on the Rust receive thread.
static std::mutex g_clipboardWakeLock;
static napi_threadsafe_function g_clipboardWake = nullptr;
static napi_env g_clipboardEnv = nullptr;

static void CloseClipboardWake(void* data) {
    std::lock_guard<std::mutex> lock(g_clipboardWakeLock);
    if (data != g_clipboardEnv) return;
    if (g_clipboardWake) napi_release_threadsafe_function(g_clipboardWake, napi_tsfn_abort);
    g_clipboardWake = nullptr;
    g_clipboardEnv = nullptr;
}

static napi_value SetClipboardWake(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value arg = nullptr;
    napi_valuetype type = napi_undefined;
    napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr);
    if (argc) napi_typeof(env, arg, &type);
    napi_value result = nullptr;
    napi_get_boolean(env, false, &result);
    std::lock_guard<std::mutex> lock(g_clipboardWakeLock);
    if (g_clipboardEnv && g_clipboardEnv != env) return result;
    if (g_clipboardWake) {
        napi_release_threadsafe_function(g_clipboardWake, napi_tsfn_abort);
        g_clipboardWake = nullptr;
    }
    if (type == napi_function) {
        if (!g_clipboardEnv) {
            if (napi_add_env_cleanup_hook(env, CloseClipboardWake, env) != napi_ok) return result;
            g_clipboardEnv = env;
        }
        napi_value name = nullptr;
        if (napi_create_string_utf8(env, "RemoteClipboardWake", NAPI_AUTO_LENGTH, &name) != napi_ok ||
            napi_create_threadsafe_function(env, arg, nullptr, name, 1, 1, nullptr, nullptr, nullptr,
                                            nullptr, &g_clipboardWake) != napi_ok) return result;
        napi_unref_threadsafe_function(env, g_clipboardWake);
    }
    napi_get_boolean(env, true, &result);
    return result;
}

static void OnRustEvent(const char* message) {
    if (message == nullptr) {
        return;
    }
    const std::string text(message);
    if (text == "remote clipboard text received") {
        std::lock_guard<std::mutex> lock(g_clipboardWakeLock);
        if (g_clipboardWake) {
            const auto status = napi_call_threadsafe_function(g_clipboardWake, nullptr, napi_tsfn_nonblocking);
            if (status == napi_closing) g_clipboardWake = nullptr;
        }
        return;
    }
    if (g_connectionStatus.load() == 1) {
        if (text.rfind("peer-login: transport_ready ", 0) == 0) {
            int64_t unset = 0;
            g_loginStartedAtMs.compare_exchange_strong(unset, NowMs());
        }
        int progress = 0;
        if (text.rfind("peer-login: first_packet ", 0) == 0) progress = 1;
        else if (text == "peer message: Hash") progress = 2;
        else if (text == "peer-login: request_queued") progress = 3;
        else if (text == "login request sent") progress = 4;
        else if (text == "peer message: LoginResponse") progress = 5;
        int previous = g_loginProgress.load();
        while (progress > previous && !g_loginProgress.compare_exchange_weak(previous, progress)) {}
    }
    if (text == "previous connection cleared") {
        g_videoReadyGeneration.store(g_connectionGeneration.load());
    }
    // File-transfer sessions use the same verifier; do not let their result
    // replace the already established remote-control security indicator.
    if (g_connectionStatus.load() == 1) {
        if (text == "secure peer: encrypted stream enabled") g_peerSecurityState.store(1);
        if (text.rfind("secure peer: signature_unavailable", 0) == 0) g_peerSecurityState.store(2);
        if (text.rfind("IP direct connected;", 0) == 0) g_peerSecurityState.store(2);
        if (text == "remote security: e2ee=false") g_peerSecurityState.store(2);
        if (text.rfind("secure peer: rejected", 0) == 0) {
            g_peerSecurityState.store(3);
            // Wait for the attempt result (or file-session error event): it
            // distinguishes key mismatch and permits an encrypted relay retry.
        }
    }
    if (text == "rendezvous tcp connected" || text.rfind("punch request sent", 0) == 0 ||
        text == "rendezvous response received" || text == "direct peer connected" ||
        text.rfind("relay connected", 0) == 0 || text.rfind("IP direct connected;", 0) == 0 || text == "receive loop spawned" ||
        text == "login request sent" || text.rfind("login response: ok/", 0) == 0) {
        const int64_t now = NowMs();
        const int64_t previous = g_stageStartedAtMs.exchange(now);
        DiagnosticLog::instance().append("I", "connection-stage",
            "generation=" + std::to_string(g_connectionGeneration.load()) +
            " stage=" + text + " stage_ms=" + std::to_string(previous > 0 ? now - previous : 0) +
            " attempt_ms=" + std::to_string(now - g_attemptStartedAtMs.load()));
    }
    if (IsSafeRustLifecycleEvent(text) || text.rfind("input-trace:", 0) == 0) {
        OH_LOG_INFO(LOG_APP, "rust_event: %{public}s", message);
        if (text != "peer message: CursorData" && text != "peer message: CursorId" &&
            text != "peer message: Misc") {
            DiagnosticLog::instance().append("I", "rust", text);
        }
    } else {
        OH_LOG_DEBUG(LOG_APP, "rust_event: %{private}s", message);
    }
    const std::string twoFactorPrefix = "login response: 2fa-required enable_trusted_devices=";
    const std::string loginErrorPrefix = "login response: error=";
    const int status = g_connectionStatus.load();
    if ((text == "peer-login: password_required" || text == "peer-login: password_wrong" ||
         text == "peer-login: awaiting_remote_approval") &&
        (status == 1 || status == WAITING_PEER_PASSWORD || status == WAITING_PEER_APPROVAL)) {
        const bool approval = text == "peer-login: awaiting_remote_approval";
        SetLastConnectionMessage(text == "peer-login: password_wrong" ? "Wrong Password" : "");
        g_lastConnectionResult.store(0);
        g_connectionStartedAtMs.store(0);
        g_connectionStatus.store(approval ? WAITING_PEER_APPROVAL : WAITING_PEER_PASSWORD);
    } else if (text.rfind(twoFactorPrefix, 0) == 0) {
        g_enableTrustedDevices.store(text.substr(twoFactorPrefix.length()) == "1");
        SetLastConnectionMessage("2FA Required");
        g_lastConnectionResult.store(0);
        g_connectionStartedAtMs.store(0);
        g_connectionStatus.store(4);
    } else if (text == "login response: 2fa-wrong") {
        SetLastConnectionMessage("Wrong 2FA Code");
        g_lastConnectionResult.store(0);
        g_connectionStartedAtMs.store(0);
        g_connectionStatus.store(4);
    } else if (text.rfind("login response: ok/peer info", 0) == 0) {
        // The accepted login belongs to the active connection. Reaffirm the
        // video generation here so a late lifecycle/rebind race cannot leave
        // quality polling permanently masked after the surface is live.
        g_videoReadyGeneration.store(g_connectionGeneration.load());
        SetLastConnectionMessage("");
        g_lastConnectionResult.store(0);
        g_connectionStartedAtMs.store(0);
        g_connectionStatus.store(2);
    } else if (text.rfind(loginErrorPrefix, 0) == 0) {
        const std::string error = text.substr(loginErrorPrefix.length());
        // Peer errors are untrusted text: log only fixed known reasons, never
        // raw error messages that could contain passwords or other user data.
        const char* reason = "other_peer_login_error";
        const char* knownErrors[] = {"Wrong Password", "No Password Access", "Connection not allowed",
            "Connection is not allowed", "Too many wrong password attempts", "Permission denied",
            "Remote desktop is offline", "Connection closed manually by the peer"};
        for (const char* known : knownErrors) {
            if (error == known) { reason = known; break; }
        }
        DiagnosticLog::instance().append("E", "connection-login",
            "login_failed generation=" + std::to_string(g_connectionGeneration.load()) +
            " reason=" + reason + " message_length=" + std::to_string(error.size()) +
            " route=" + std::to_string(rust_get_connection_route()) +
            " transport=" + std::to_string(rust_get_connection_transport()));
        SetLastConnectionMessage(error);
        g_lastConnectionResult.store(-17);
        g_connectionStartedAtMs.store(0);
        g_connectionStatus.store(3);
    } else if (text == "file-only session security_signature_missing") {
        SetLastConnectionMessage("远端身份签名缺失，无法建立加密连接");
        g_lastConnectionResult.store(-34);
        g_connectionStartedAtMs.store(0); g_connectionStatus.store(3);
    } else if (text == "file-only session security_key_invalid") {
        SetLastConnectionMessage("服务器密钥无效");
        g_lastConnectionResult.store(-24);
        g_connectionStartedAtMs.store(0); g_connectionStatus.store(3);
    } else if (text == "file-only session ready") {
        SetLastConnectionMessage(""); g_lastConnectionResult.store(0);
        g_connectionStartedAtMs.store(0); g_connectionStatus.store(2);
    } else if (text == "file-only session ended") {
        if (status == 1 || status == 2 || status == 4 ||
            status == WAITING_PEER_PASSWORD || status == WAITING_PEER_APPROVAL) {
            // Do not disguise a rejected peer handshake as a file permission error.
            if (g_peerSecurityState.load() == 3) {
                SetLastConnectionMessage("与远端安全握手失败");
                g_lastConnectionResult.store(-16);
            } else {
                SetLastConnectionMessage("文件连接结束，请检查远端文件权限、密码和网络");
            }
            g_connectionStatus.store(3);
        }
    } else if (text.rfind("peer close reason class=", 0) == 0) {
        // Preserve terminal close reasons through EOF: never reconnect a peer
        // that manually ended the session or rejected authentication.
        if (status == 1 || status == 2 || status == 4 ||
            status == WAITING_PEER_PASSWORD || status == WAITING_PEER_APPROVAL) {
            const std::string reason = text.substr(std::string("peer close reason class=").size());
            SetLastConnectionMessage(reason == "offline" ? "远端设备已离线" :
                reason == "manual" ? "远端已主动断开连接" :
                reason == "rejected" ? "远端拒绝连接" : "远端已结束本次连接");
            g_lastConnectionResult.store(-18);
            g_connectionStartedAtMs.store(0);
            g_connectionStatus.store(3);
        }
    } else if (text == "peer transport interrupted") {
        if (status == 2 || status == WAITING_PEER_PASSWORD || status == WAITING_PEER_APPROVAL) {
            SetLastConnectionMessage(status == 2 ? "远端传输中断" : "远端连接已断开");
            g_lastConnectionResult.store(-18);
            g_connectionStatus.store(3);
        }
    } else if (text.rfind("connection lost:", 0) == 0) {
        SetLastConnectionMessage("远端连接已断开");
        g_lastConnectionResult.store(-18);
        g_connectionStatus.store(3);
    } else if (text == "receive loop ended" &&
               (status == 1 || status == 2 || status == 4 ||
                status == WAITING_PEER_PASSWORD || status == WAITING_PEER_APPROVAL)) {
        SetLastConnectionMessage("远端连接已断开");
        g_lastConnectionResult.store(-18);
        g_connectionStatus.store(3);
    }
}

static int OnRustAudioStart(int sampleRate, int channels) {
    if (!g_remoteAudioEnabled.load()) {
        return -1;
    }
    OH_LOG_INFO(LOG_APP, "audio start entered sampleRate=%{public}d channels=%{public}d", sampleRate, channels);
    const int result = audio_player_start(sampleRate, channels);
    OH_LOG_INFO(LOG_APP, "audio start completed result=%{public}d", result);
    DiagnosticLog::instance().append(result == 0 ? "I" : "E", "audio",
        "start sample_rate=" + std::to_string(sampleRate) + " channels=" +
        std::to_string(channels) + " result=" + std::to_string(result));
    return result;
}

static void OnRustAudioStop() {
    OH_LOG_INFO(LOG_APP, "audio stop entered");
    audio_player_stop();
    OH_LOG_INFO(LOG_APP, "audio stop completed");
    DiagnosticLog::instance().append("I", "audio", "stopped");
}

static void OnRustAudioFrame(const unsigned char* data, int length) {
    if (g_remoteAudioEnabled.load()) {
        audio_player_push_opus_frame(data, length);
    } else {
        AudioPlayer::instance().noteMutedFrame();
    }
}

static std::string ConnectionResultToMessage(int result) {
    switch (result) {
        case 0: return "";
        case -1: return "无法连接 ID 服务器";
        case -2: return "向 ID 服务器发送连接请求失败";
        case -3: return "ID 服务器未返回远端地址";
        case -4: return "ID 服务器未返回远端或中继地址";
        case -5: return "ID 服务器返回了异常响应";
        case -6: return "无法解析 ID 服务器的响应";
        case -7: return "ID 服务器未响应";
        case -8: return "远端 ID 不存在";
        case -9: return "远端设备已离线";
        // PunchHoleResponse::LICENSE_MISMATCH is a server refusal, not a local key-verification failure.
        case -10: return "ID 服务器密钥不匹配";
        case -11: return "服务器授权使用量已超限";
        case -13: return "ID 服务器拒绝了连接请求";
        case -14: return "与远端直连失败";
        case -15: return "中继连接失败";
        case -16: return "与远端安全握手失败";
        case -17: return "远端登录失败";
        case -18: return "远端连接已断开";
        case -19: return "当前连接已被其他连接替换";
        case -20: return "连接超时";
        case -21: return "上一次连接尚未关闭，请稍后重试";
        case -22: return "连接正忙，请稍后重试";
        case -23: return "直连 IP 地址或端口无效";
        case -24: return "服务器密钥无效";
        case -25: return "服务器要求账号登录，请到设置中的 API 账号登录；这不是远端设备密码";
        case -26: return "服务器账号登录已过期或令牌无效，请到设置中的 API 账号重新登录";
        case -27: return "服务器拒绝访问，请检查账号的远控权限";
        case -28: return "ID 服务器连接中断，请重试；如持续失败，请导出诊断日志";
        case -29: return "ID 服务器账号安全握手超时，令牌未发送，请检查网络或服务器";
        case -30: return "ID 服务器账号安全握手时连接已关闭，令牌未发送";
        case -31: return "ID 服务器账号安全握手通信失败，令牌未发送，请检查网络";
        case -32: return "ID 服务器账号安全握手响应异常，令牌未发送，请检查服务器兼容性";
        case -33: return "ID 服务器安全握手校验失败，令牌未发送，请检查服务器密钥";
        case -34: return "远端身份签名缺失，无法建立加密连接";
        case -35: return "直连无法验证远端身份，连接未加密";
        case -36: return "UDP 直连失败，准备重新协商 TCP";
        case -37: return "无法安全使用地址簿凭证，请检查当前服务器和设备身份";
        case -38: return "无法验证远端身份，请在被控端核对设备 ID 和服务器设置后重试";
        default: return "连接失败（错误码：" + std::to_string(result) + "）";
    }
}

static napi_value Connect(napi_env env, napi_callback_info info) {
    size_t argc = 16;
    napi_value args[16] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool forceRelay = false;
    bool allowInsecureFallback = false;
    int32_t insecureReason = 0;
    if (argc >= 5) napi_get_value_bool(env, args[4], &forceRelay);
    if (argc >= 6) napi_get_value_bool(env, args[5], &allowInsecureFallback);
    if (argc >= 11) napi_get_value_int32(env, args[10], &insecureReason);
    int32_t transportPolicy = 0;
    if (argc >= 12) napi_get_value_int32(env, args[11], &transportPolicy);
    int32_t addressBookKind = 0;
    if (argc >= 13) napi_get_value_int32(env, args[12], &addressBookKind);
    if (transportPolicy < 0 || transportPolicy > 2) transportPolicy = 0;
    if (!allowInsecureFallback || insecureReason < 1 || insecureReason > 3) insecureReason = 0;
    bool fileOnly = false;
    if (argc >= 7) napi_get_value_bool(env, args[6], &fileOnly);
    bool lockAfterDisconnect = false;
    bool privacyMode = false;
    if (argc >= 8) napi_get_value_bool(env, args[7], &lockAfterDisconnect);
    if (argc >= 9) napi_get_value_bool(env, args[8], &privacyMode);

    char peerId[128] = {0}, password[512] = {0};
    char rendezvousServer[256] = {0}, relayServer[256] = {0};
    char osPassword[1024] = {0};
    size_t peerIdLen = 0, passwordLen = 0, rendezvousLen = 0, relayLen = 0, osPasswordLen = 0;

    napi_get_value_string_utf8(env, args[0], peerId, sizeof(peerId), &peerIdLen);
    napi_get_value_string_utf8(env, args[1], password, sizeof(password), &passwordLen);
    if (argc >= 3)
        napi_get_value_string_utf8(env, args[2], rendezvousServer, sizeof(rendezvousServer), &rendezvousLen);
    if (argc >= 4)
        napi_get_value_string_utf8(env, args[3], relayServer, sizeof(relayServer), &relayLen);
    if (argc >= 10)
        napi_get_value_string_utf8(env, args[9], osPassword, sizeof(osPassword), &osPasswordLen);

    std::string peer = peerIdLen > 0 ? peerId : "";
    std::string pass = passwordLen > 0 ? password : "";
    std::string rendezvous = rendezvousLen > 0 ? rendezvousServer : "";
    std::string relay = relayLen > 0 ? relayServer : "";
    std::string osPass = osPasswordLen > 0 ? osPassword : "";
    std::fill(std::begin(osPassword), std::end(osPassword), 0);
    std::string serverKey = Config::instance().get("key");
    std::string clientHwid = Config::instance().get("trust-this-device") == "Y"
        ? GetOrCreateClientHwid() : "";
    std::string clientId = GetOrCreateClientId();

    std::string bookCredential;
    if (addressBookKind != 0) {
        char buffer[512] = {};
        size_t size = 0;
        napi_status read = argc < 14 ? napi_invalid_arg :
            napi_get_value_string_utf8(env, args[13], nullptr, 0, &size);
        if (read == napi_ok && size > 0 && size < sizeof(buffer)) {
            size_t copied = 0;
            if (napi_get_value_string_utf8(env, args[13], buffer, sizeof(buffer), &copied) == napi_ok &&
                copied == size && std::find(buffer, buffer + size, '\0') == buffer + size) {
                bookCredential.assign(buffer, size);
            }
        }
        std::fill(std::begin(buffer), std::end(buffer), 0);
    }
    bool viewOnly = false;
    bool invalidMode = argc >= 15 && napi_get_value_bool(env, args[14], &viewOnly) != napi_ok;
    std::string routeAlias;
    if (argc >= 16) {
        char value[232]{};
        size_t len = 0;
        if (napi_get_value_string_utf8(env, args[15], value, sizeof(value), &len) != napi_ok ||
            len > 230 || std::strlen(value) != len) {
            invalidMode = true;
        } else if (len > 0) {
            routeAlias.assign(value, len);
            invalidMode = invalidMode || rendezvous.empty() || serverKey.empty() || addressBookKind != 0 ||
                !pass.empty() || allowInsecureFallback || lockAfterDisconnect || privacyMode || !osPass.empty();
        }
    }
#ifndef SESAME_PC_OBSERVER
    invalidMode = invalidMode || viewOnly;
#endif
    if (peer.empty() || invalidMode || (viewOnly && (fileOnly || lockAfterDisconnect || privacyMode || !osPass.empty())) ||
        (addressBookKind != 0 &&
        ((addressBookKind != 1 && addressBookKind != 2) || bookCredential.empty() || !pass.empty() ||
         allowInsecureFallback || fileOnly || lockAfterDisconnect || privacyMode || !osPass.empty()))) {
        napi_value ret;
        if (addressBookKind != 0) SetLastConnectionMessage(ConnectionResultToMessage(-37));
        napi_create_int32(env, addressBookKind != 0 ? -37 : -1, &ret);
        return ret;
    }
    rust_peer_preflight_cancel(0);
    uint64_t generation = g_connectionGeneration.fetch_add(1) + 1;
    g_videoReadyGeneration.store(0);
    g_connectionStatus.store(1);
    g_peerSecurityState.store(0);
    g_attemptStartedAtMs.store(NowMs());
    g_stageStartedAtMs.store(NowMs());
    g_lastConnectionResult.store(0);
    g_connectionStartedAtMs.store(NowMs());
    g_loginStartedAtMs.store(0);
    g_loginProgress.store(0);
    g_secondFactorSubmitted.store(false);
    g_enableTrustedDevices.store(false);
    SetLastConnectionMessage("");
    g_lastVideoHealthLogMs.store(0);
    g_lastVideoHealthFrameCount.store(0);
    g_lastVideoHealthDecodedCount.store(0);
    DiagnosticLog::instance().append("I", "connection",
        "connect_requested generation=" + std::to_string(generation) +
        " peer=" + MaskPeerId(peer) +
        " password_configured=" + std::string(pass.empty() ? "no" : "yes") +
        " address_book_credential=" + std::string(addressBookKind != 0 ? "scoped" : "none") +
        " rendezvous=" + std::string(rendezvous.empty() ? "default" : "custom") +
        " relay=" + std::string(relay.empty() ? "default" : "custom") +
        " key=" + std::string(serverKey.empty() ? "empty" : "set") +
        " insecure_fallback=" + std::string(insecureReason != 0 ? "approved_scoped" : "denied") +
        " lock_after_disconnect=" + std::string(lockAfterDisconnect ? "yes" : "no") +
        " privacy_requested=" + std::string(privacyMode ? "yes" : "no") +
        " os_password_configured=" + std::string(osPass.empty() ? "no" : "yes") +
        " transport_policy=" + std::to_string(transportPolicy));
    std::thread([peer, pass, rendezvous, relay, serverKey, clientHwid, clientId,
                 osPass = std::move(osPass), generation, forceRelay, insecureReason,
                 fileOnly, lockAfterDisconnect, privacyMode, transportPolicy,
                 viewOnly, addressBookKind, routeAlias = std::move(routeAlias),
                 bookCredential = std::move(bookCredential)]() mutable {
        {
            std::unique_lock<std::mutex> lock(g_connectionLifecycleMutex);
            g_disconnectFinished.wait(lock, []() { return !g_disconnectInProgress.load(); });
        }
        if (g_connectionGeneration.load() != generation) {
            OH_LOG_INFO(LOG_APP, "Skip stale queued connect generation=%{public}llu",
                        static_cast<unsigned long long>(generation));
            DiagnosticLog::instance().append("W", "connection",
                "skip_stale_connect generation=" + std::to_string(generation));
            return;
        }
        VideoRender::instance().resetSession();
        if (g_connectionGeneration.load() != generation) return;
        OH_LOG_INFO(LOG_APP, "Starting rust_connect");
        OH_LOG_INFO(LOG_APP, "rust_connect thread entered generation=%{public}llu", static_cast<unsigned long long>(generation));
        DiagnosticLog::instance().append("I", "connection",
            "rust_connect_started generation=" + std::to_string(generation));
        int result =
            !routeAlias.empty() ? rust_connect_saved_route(peer.c_str(), rendezvous.c_str(), relay.c_str(),
                serverKey.c_str(), clientHwid.c_str(), clientId.c_str(), forceRelay ? 1 : 0,
                fileOnly ? 1 : 0, transportPolicy, viewOnly ? 1 : 0, routeAlias.c_str()) :
#ifdef SESAME_PC_OBSERVER
            viewOnly ? rust_connect_observer(peer.c_str(), pass.c_str(), rendezvous.c_str(), relay.c_str(),
                  serverKey.c_str(), clientHwid.c_str(), clientId.c_str(), forceRelay ? 1 : 0,
                  insecureReason, transportPolicy, addressBookKind, bookCredential.c_str()) :
#endif
            addressBookKind != 0
            ? rust_connect_with_address_book(peer.c_str(), rendezvous.c_str(), relay.c_str(),
                  serverKey.c_str(), clientHwid.c_str(), clientId.c_str(), forceRelay ? 1 : 0,
                  transportPolicy, addressBookKind, bookCredential.c_str())
            : rust_connect(peer.c_str(), pass.c_str(), rendezvous.c_str(), relay.c_str(),
                                  serverKey.c_str(), clientHwid.c_str(), clientId.c_str(), forceRelay ? 1 : 0,
                                  insecureReason, fileOnly ? 1 : 0,
                                  lockAfterDisconnect ? 1 : 0, privacyMode ? 1 : 0, osPass.c_str(),
                                  transportPolicy);
        std::fill(bookCredential.begin(), bookCredential.end(), '\0');
        std::fill(osPass.begin(), osPass.end(), '\0');
        osPass.clear();
        OH_LOG_INFO(LOG_APP, "rust_connect finished result=%{public}d", result);
        DiagnosticLog::instance().append(result == 0 ? "I" : "E", "connection",
            "rust_connect_finished generation=" + std::to_string(generation) +
            " result=" + std::to_string(result) + " message=" + ConnectionResultToMessage(result) +
            " attempt_route=" + std::to_string(rust_get_connection_route()) +
            " transport=" + std::to_string(rust_get_connection_transport()));
        if (g_connectionGeneration.load() != generation) {
            OH_LOG_INFO(LOG_APP, "Ignore stale rust_connect result generation=%{public}llu", static_cast<unsigned long long>(generation));
            return;
        }
        if (result != 0) {
            g_lastConnectionResult.store(result);
            g_connectionStartedAtMs.store(0);
            g_connectionStatus.store(3);
        }
    }).detach();

    napi_value ret;
    napi_create_int32(env, 0, &ret);
    return ret;
}

static napi_value SetPerformancePreset(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    char preset[32] = {0};
    size_t presetLen = 0;
    if (argc >= 1) {
        napi_get_value_string_utf8(env, args[0], preset, sizeof(preset), &presetLen);
    }

    int result = rust_set_performance_preset(presetLen > 0 ? preset : "smooth");
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value SetGameMode(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool enabled = false;
    if (argc < 1 || napi_get_value_bool(env, args[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "game mode requires a boolean");
        return nullptr;
    }
    napi_value result;
    napi_create_int32(env, rust_set_game_mode(enabled ? 1 : 0, g_connectionStatus.load() == 2 ? 1 : 0), &result);
    return result;
}

static napi_value SetHighPerformance(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool enabled = false;
    if (argc < 1 || napi_get_value_bool(env, args[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "high performance requires a boolean");
        return nullptr;
    }
    napi_value result;
    napi_create_int32(env, rust_set_high_performance(enabled ? 1 : 0,
        g_connectionStatus.load() == 2 ? 1 : 0), &result);
    return result;
}

static napi_value StartGamepadMonitor(napi_env env, napi_callback_info info) {
    // The optional system monitor must not observe input outside a foreground,
    // authenticated remote-control session.
    const uint64_t generation = g_connectionGeneration.load();
    int result = g_connectionStatus.load() == 2 && !g_backgroundVideoMode.load()
        ? StartGamepadInput() : -3;
    if (result == 0 && (generation != g_connectionGeneration.load() ||
        g_connectionStatus.load() != 2 || g_backgroundVideoMode.load())) {
        StopGamepadInput();
        result = -3;
    }
    if (result == 0) g_gamepadGeneration.store(generation);
    DiagnosticLog::instance().append("I", "gamepad", "monitor_start result=" + std::to_string(result));
    napi_value value;
    napi_create_int32(env, result, &value);
    return value;
}

static napi_value StopGamepadMonitor(napi_env env, napi_callback_info info) {
    g_gamepadGeneration.store(0);
    StopGamepadInput();
    napi_value value;
    napi_create_int32(env, 0, &value);
    return value;
}

static napi_value TakeGamepadEvents(napi_env env, napi_callback_info info) {
    auto events = TakeGamepadInput();
    if (g_gamepadGeneration.load() == 0 || g_gamepadGeneration.load() != g_connectionGeneration.load() ||
        g_connectionStatus.load() != 2 || g_backgroundVideoMode.load()) {
        StopGamepadInput();
        g_gamepadGeneration.store(0);
        events.clear();
        events.push_back(GamepadInputEvent{3});
    }
    napi_value array;
    napi_create_array_with_length(env, events.size(), &array);
    uint32_t index = 0;
    for (const auto& event : events) {
        napi_value object, value;
        napi_create_object(env, &object);
        napi_create_int32(env, event.kind, &value); napi_set_named_property(env, object, "kind", value);
        napi_create_int32(env, event.device, &value); napi_set_named_property(env, object, "device", value);
        napi_create_int32(env, event.control, &value); napi_set_named_property(env, object, "control", value);
        napi_create_int32(env, event.action, &value); napi_set_named_property(env, object, "action", value);
        napi_create_double(env, event.x, &value); napi_set_named_property(env, object, "x", value);
        napi_create_double(env, event.y, &value); napi_set_named_property(env, object, "y", value);
        napi_set_element(env, array, index++, object);
    }
    return array;
}

static napi_value SetGameFps(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t fps = 60;
    if (argc < 1 || napi_get_value_int32(env, args[0], &fps) != napi_ok) {
        napi_throw_type_error(env, nullptr, "game fps requires a number");
        return nullptr;
    }
    napi_value result;
    napi_create_int32(env, rust_set_game_fps(fps, g_connectionStatus.load() == 2 ? 1 : 0), &result);
    return result;
}

static napi_value Disconnect(napi_env env, napi_callback_info info) {
    // A second Cancel must invalidate a queued retry even while the first
    // disconnect is still draining its sockets.
    uint64_t disconnectGeneration = g_connectionGeneration.fetch_add(1) + 1;
    g_videoReadyGeneration.store(0);
    g_connectionStatus.store(0);
    g_connectionStartedAtMs.store(0);
    bool expected = false;
    if (!g_disconnectInProgress.compare_exchange_strong(expected, true)) {
        napi_value ret;
        napi_create_int32(env, 0, &ret);
        return ret;
    }
    DiagnosticLog::instance().append("I", "connection",
        "disconnect_requested generation=" + std::to_string(disconnectGeneration));
    std::thread([disconnectGeneration]() {
        OH_LOG_INFO(LOG_APP, "disconnect cleanup started generation=%{public}llu",
                    static_cast<unsigned long long>(disconnectGeneration));
        rust_disconnect();
        OH_LOG_INFO(LOG_APP, "disconnect cleanup rust finished generation=%{public}llu",
                    static_cast<unsigned long long>(disconnectGeneration));
        DiagnosticLog::instance().append("I", "connection",
            "disconnect_core_finished generation=" + std::to_string(disconnectGeneration));
        if (g_connectionGeneration.load() == disconnectGeneration) {
            VideoRender::instance().resetSession();
        } else {
            OH_LOG_INFO(LOG_APP, "Preserve video state for queued connect generation=%{public}llu current=%{public}llu",
                        static_cast<unsigned long long>(disconnectGeneration),
                        static_cast<unsigned long long>(g_connectionGeneration.load()));
        }
        g_disconnectInProgress.store(false);
        g_disconnectFinished.notify_all();
        if (g_connectionGeneration.load() == disconnectGeneration && g_connectionStatus.load() != 1) {
            g_connectionStatus.store(0);
        }
    }).detach();
    napi_value ret;
    napi_create_int32(env, 0, &ret);
    return ret;
}

// ===== Input Events =====

static napi_value SendKeyEvent(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t keyCode = 0, action = 0, modifierMask = 0;
    napi_get_value_int32(env, args[0], &keyCode);
    napi_get_value_int32(env, args[1], &action);
    if (argc >= 3) {
        napi_get_value_int32(env, args[2], &modifierMask);
    }
    int result = rust_send_key_event(keyCode, action, modifierMask);
    if (keyCode == 16 || keyCode == 17 || keyCode == 18 || keyCode == 20 || keyCode == 91 ||
        (keyCode >= 'A' && keyCode <= 'Z') || (keyCode >= 'a' && keyCode <= 'z')) {
        OH_LOG_INFO(LOG_APP,
            "InputTrace napi_key key=redacted action=%{public}d modifiers=%{public}d result=%{public}d",
            action, modifierMask, result);
    }
    if (result != 0) {
        OH_LOG_WARN(LOG_APP, "SendKeyEvent key=redacted action=%{public}d result=%{public}d", action, result);
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value SendPrintableShortcutKey(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t keyCode = 0, modifierMask = 0;
    int result = -3;
    if (argc == 2 && napi_get_value_int32(env, args[0], &keyCode) == napi_ok &&
        napi_get_value_int32(env, args[1], &modifierMask) == napi_ok) {
        result = rust_send_printable_shortcut_key(keyCode, modifierMask);
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value SendCtrlAltDel(napi_env env, napi_callback_info info) {
    int result = rust_send_ctrl_alt_del();
    DiagnosticLog::instance().append(result == 0 ? "I" : "E", "input-shortcut",
        "ctrl_alt_del result=" + std::to_string(result));
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value CanSendCtrlAltDel(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_get_boolean(env, rust_can_send_ctrl_alt_del() != 0, &ret);
    return ret;
}

static napi_value SendPhysicalKeyEvent(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t hidCode = 0, action = 0, modifierMask = 0;
    napi_get_value_int32(env, args[0], &hidCode);
    napi_get_value_int32(env, args[1], &action);
    if (argc >= 3) {
        napi_get_value_int32(env, args[2], &modifierMask);
    }
    int result = rust_send_physical_key_event(hidCode, action, modifierMask);
    OH_LOG_INFO(LOG_APP,
        "InputTrace napi_physical key=redacted action=%{public}d modifiers=%{public}d result=%{public}d",
        action, modifierMask, result);
    if (result != 0) {
        OH_LOG_WARN(LOG_APP, "SendPhysicalKeyEvent key=redacted action=%{public}d result=%{public}d", action, result);
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value GetInputCapabilities(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_int32(env, rust_get_input_capabilities(), &ret);
    return ret;
}

static napi_value SetInputModes(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t mode = -1, relative = 0;
    if (argc == 2) {
        napi_get_value_int32(env, args[0], &mode);
        napi_get_value_int32(env, args[1], &relative);
    }
    napi_value ret;
    napi_create_int32(env, rust_set_input_modes(mode, relative), &ret);
    return ret;
}

static napi_value SendMouseRelative(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    double dx = 0, dy = 0;
    int32_t modifiers = 0;
    int result = -1;
    if (argc == 3 && napi_get_value_double(env, args[0], &dx) == napi_ok &&
        napi_get_value_double(env, args[1], &dy) == napi_ok &&
        napi_get_value_int32(env, args[2], &modifiers) == napi_ok) {
        result = rust_send_mouse_relative(dx, dy, modifiers);
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value SendText(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    size_t textLen = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &textLen);
    std::vector<char> textBuffer(textLen + 1, '\0');
    napi_get_value_string_utf8(env, args[0], textBuffer.data(), textBuffer.size(), &textLen);
    std::string text(textBuffer.data(), textLen);

    int result = rust_send_text(text.c_str());
    if (result != 0) {
        OH_LOG_WARN(LOG_APP, "SendText len=%{public}zu result=%{public}d", textLen, result);
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value SendImeEdit(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    bool mapSoftKeys = false;
    uint32_t editId = 0;
    uint32_t backspaces = 0;
    size_t textLen = 0;
    int result = -3;
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) == napi_ok && (argc == 3 || argc == 4) &&
        (argc == 3 || napi_get_value_bool(env, args[3], &mapSoftKeys) == napi_ok) &&
        napi_get_value_uint32(env, args[0], &editId) == napi_ok &&
        napi_get_value_uint32(env, args[1], &backspaces) == napi_ok &&
        napi_get_value_string_utf8(env, args[2], nullptr, 0, &textLen) == napi_ok && textLen <= 128 * 1024) {
        std::vector<char> buffer(textLen + 1, '\0');
        size_t copied = 0;
        if (napi_get_value_string_utf8(env, args[2], buffer.data(), buffer.size(), &copied) == napi_ok &&
            copied == textLen) {
            result = mapSoftKeys ? rust_send_mapped_ime_edit(editId, backspaces, buffer.data(), copied)
                                 : rust_send_ime_edit(editId, backspaces, buffer.data(), copied);
        }
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value PeerPasswordAccepted(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_get_boolean(env, g_connectionStatus.load() == 2 && rust_peer_password_accepted() != 0, &ret);
    return ret;
}

static napi_value VerifiedRouteProof(napi_env env, napi_callback_info info) {
    napi_value ret;
    uint8_t proof[64]{};
    bool ok = g_connectionStatus.load() == 2 && rust_verified_route_proof(proof, sizeof(proof)) == 1;
    napi_create_string_utf8(env, reinterpret_cast<const char*>(proof), ok ? sizeof(proof) : 0, &ret);
    std::fill(std::begin(proof), std::end(proof), 0);
    return ret;
}

static napi_value SubmitPeerPassword(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    int result = -1;
    size_t bytes = 0;
    if (napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) == napi_ok && argc == 1 &&
        napi_get_value_string_utf8(env, args[0], nullptr, 0, &bytes) == napi_ok && bytes > 0 && bytes <= 1024) {
        std::vector<char> password(bytes + 1, '\0');
        size_t copied = 0;
        int expected = WAITING_PEER_PASSWORD;
        if (napi_get_value_string_utf8(env, args[0], password.data(), password.size(), &copied) == napi_ok &&
            copied == bytes && std::strlen(password.data()) == bytes &&
            g_connectionStatus.compare_exchange_strong(expected, 1)) {
            SetLastConnectionMessage("");
            const int64_t now = NowMs();
            g_connectionStartedAtMs.store(now);
            g_loginStartedAtMs.store(now);
            g_loginProgress.store(3);
            result = rust_submit_peer_password(password.data());
            if (result != 0) {
                expected = 1;
                g_connectionStatus.compare_exchange_strong(expected, WAITING_PEER_PASSWORD);
            }
        }
        std::memset(password.data(), 0, password.size());
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value Send2FA(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    char code[16] = {0};
    size_t codeLen = 0;
    bool trustThisDevice = false;
    if (argc >= 1) {
        napi_get_value_string_utf8(env, args[0], code, sizeof(code), &codeLen);
    }
    if (argc >= 2) {
        napi_get_value_bool(env, args[1], &trustThisDevice);
    }

    int result = -3;
    if (g_connectionStatus.load() == 4) {
        trustThisDevice = trustThisDevice && g_enableTrustedDevices.load();
        int trustMode = rust_get_2fa_trust_mode();
        std::string clientHwid = trustThisDevice && trustMode == 1 ? GetOrCreateClientHwid() : "";
        result = rust_send_2fa(code, clientHwid.c_str(), trustThisDevice ? 1 : 0);
        if (result == 0 && trustMode == 1) {
            Config::instance().set("trust-this-device", trustThisDevice ? "Y" : "");
            Config::instance().save();
        }
        if (result == 0) {
            SetLastConnectionMessage("");
            g_connectionStatus.store(1);
            g_connectionStartedAtMs.store(NowMs());
            g_loginStartedAtMs.store(NowMs());
            g_loginProgress.store(4);
            g_secondFactorSubmitted.store(true);
        } else {
            SetLastConnectionMessage("Invalid 2FA code");
        }
    }

    std::memset(code, 0, sizeof(code));
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value GetEnableTrustedDevices(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_get_boolean(env, g_enableTrustedDevices.load(), &ret);
    return ret;
}

static napi_value TakeTrustedDeviceNotice(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_int32(env, rust_take_trusted_device_notice(), &ret);
    return ret;
}

static napi_value SendMouseEvent(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    double x = 0, y = 0;
    int32_t action = 0, modifierMask = 0;
    napi_get_value_double(env, args[0], &x);
    napi_get_value_double(env, args[1], &y);
    napi_get_value_int32(env, args[2], &action);
    if (argc >= 4) {
        napi_get_value_int32(env, args[3], &modifierMask);
    }
    int result = rust_send_mouse_event(x, y, action, modifierMask);
    if (action != 0) {
        OH_LOG_INFO(LOG_APP,
            "InputTrace napi_mouse action=%{public}d modifiers=%{public}d x=%{public}.1f y=%{public}.1f result=%{public}d",
            action, modifierMask, x, y, result);
    }
    if (result != 0) {
        OH_LOG_WARN(LOG_APP, "SendMouseEvent x=%{public}.1f y=%{public}.1f action=%{public}d result=%{public}d", x, y, action, result);
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value SendMouseWheel(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    double deltaX = 0, deltaY = 0;
    int32_t modifierMask = 0;
    napi_get_value_double(env, args[0], &deltaX);
    napi_get_value_double(env, args[1], &deltaY);
    if (argc >= 3) {
        napi_get_value_int32(env, args[2], &modifierMask);
    }
    int result = rust_send_mouse_wheel(deltaX, deltaY, modifierMask);
    if (result != 0) {
        OH_LOG_WARN(LOG_APP, "SendMouseWheel x=%{public}.1f y=%{public}.1f result=%{public}d", deltaX, deltaY, result);
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value GetDisplayCount(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_int32(env, rust_get_display_count(), &ret);
    return ret;
}

static napi_value GetCurrentDisplay(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_int32(env, rust_get_current_display(), &ret);
    return ret;
}

static napi_value GetDisplayControls(napi_env env, napi_callback_info info) {
    const bool connected = g_connectionStatus.load() == 2;
    char* controls = connected ? rust_get_display_controls() : nullptr;
    napi_value ret;
    napi_create_string_utf8(env, controls ? controls : "{}", NAPI_AUTO_LENGTH, &ret);
    if (controls) rust_free_string(controls);
    return ret;
}

static napi_value ChangeDisplayResolution(napi_env env, napi_callback_info info, bool confirm) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t display = -1, width = 0, height = 0;
    int result = confirm ? 0 : -1;
    if (argc == 3 && g_connectionStatus.load() == 2 &&
        napi_get_value_int32(env, args[0], &display) == napi_ok &&
        napi_get_value_int32(env, args[1], &width) == napi_ok &&
        napi_get_value_int32(env, args[2], &height) == napi_ok) {
        result = confirm ? rust_confirm_display_resolution(display, width, height) :
            rust_request_display_resolution(display, width, height);
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value RequestDisplayResolution(napi_env env, napi_callback_info info) {
    return ChangeDisplayResolution(env, info, false);
}

static napi_value ConfirmDisplayResolution(napi_env env, napi_callback_info info) {
    return ChangeDisplayResolution(env, info, true);
}

static napi_value AddVirtualDisplay(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_int32(env, g_connectionStatus.load() == 2 ? rust_add_virtual_display() : -1, &ret);
    return ret;
}

static napi_value SwitchDisplay(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t display = 0;
    napi_get_value_int32(env, args[0], &display);
    int result = rust_switch_display(display);
    OH_LOG_INFO(LOG_APP, "SwitchDisplay display=%{public}d result=%{public}d", display, result);
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value RestartVideoDecoder(napi_env env, napi_callback_info info) {
    const uint64_t generation = g_connectionGeneration.load();
    std::thread([generation]() {
        std::lock_guard<std::mutex> lock(g_connectionLifecycleMutex);
        if (g_connectionGeneration.load() != generation || g_connectionStatus.load() != 2) return;
        VideoRender::instance().restartDecoder();
        if (g_connectionGeneration.load() == generation && g_connectionStatus.load() == 2) {
            const int result = rust_refresh_video();
            DiagnosticLog::instance().append("I", "video-recovery", "decoder_restart_complete refresh=" + std::to_string(result));
        }
    }).detach();
    napi_value ret;
    napi_create_int32(env, 0, &ret);
    return ret;
}

static napi_value RefreshVideo(napi_env env, napi_callback_info info) {
    int result = rust_refresh_video();
    OH_LOG_INFO(LOG_APP, "RefreshVideo result=%{public}d", result);
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

// ===== Device Info =====

static napi_value GetDeviceName(napi_env env, napi_callback_info info) {
    char hostname[256] = {0};
    if (gethostname(hostname, sizeof(hostname)) != 0) {
        strcpy(hostname, "HarmonyOS Device");
    }
    napi_value ret;
    napi_create_string_utf8(env, hostname, NAPI_AUTO_LENGTH, &ret);
    return ret;
}

// ===== Connection Status =====

static napi_value GetConnectionStatus(napi_env env, napi_callback_info info) {
    int status = g_connectionStatus.load();
    if (status == 1) {
        int64_t startedAt = g_connectionStartedAtMs.load();
        const int64_t now = NowMs();
        const int64_t loginStarted = g_loginStartedAtMs.load();
        const auto expired = ConnectionDeadline::evaluate(startedAt, loginStarted, now);
        if (expired != ConnectionDeadline::Expired::None) {
            DiagnosticLog::instance().append("W", "connection-login",
                "attempt_timeout generation=" + std::to_string(g_connectionGeneration.load()) +
                " phase=" + (expired == ConnectionDeadline::Expired::Login ? "login" :
                    expired == ConnectionDeadline::Expired::Total ? "total" : "transport") +
                " total_ms=" + std::to_string(now - startedAt) +
                " login_ms=" + std::to_string(loginStarted > 0 ? now - loginStarted : 0) +
                " progress=" + std::to_string(g_loginProgress.load()) +
                " two_factor_submitted=" + std::to_string(g_secondFactorSubmitted.load()) +
                " route=" + std::to_string(rust_get_connection_route()) +
                " transport=" + std::to_string(rust_get_connection_transport()));
            const uint64_t timeoutGeneration = g_connectionGeneration.fetch_add(1) + 1;
            g_videoReadyGeneration.store(0);
            g_connectionStartedAtMs.store(0);
            g_lastConnectionResult.store(-20);
            SetLastConnectionMessage(expired == ConnectionDeadline::Expired::Login ?
                (g_secondFactorSubmitted.load() ? "两步验证响应超时，请重试" : "远端登录超时") : "连接超时");
            g_connectionStatus.store(3);
            bool expected = false;
            if (g_disconnectInProgress.compare_exchange_strong(expected, true)) {
                std::thread([timeoutGeneration]() {
                    rust_disconnect();
                    if (g_connectionGeneration.load() == timeoutGeneration) {
                        VideoRender::instance().resetSession();
                    }
                    g_disconnectInProgress.store(false);
                    g_disconnectFinished.notify_all();
                }).detach();
            }
            status = 3;
        }
    }
    if ((status == 2 || status == 4 || status == WAITING_PEER_PASSWORD || status == WAITING_PEER_APPROVAL) &&
        rust_get_connection_status() == 0) {
        status = 3;
        g_connectionStatus.store(status);
        if (GetLastConnectionMessage().empty() || GetLastConnectionMessage() == "Wrong Password") {
            SetLastConnectionMessage("远端连接已断开");
            g_lastConnectionResult.store(-18);
        }
    }
    napi_value ret;
    napi_create_int32(env, status, &ret);
    return ret;
}

static napi_value GetConnectionRoute(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_int32(env, rust_get_connection_route(), &ret);
    return ret;
}

static napi_value GetConnectionTransport(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_int32(env, rust_get_connection_transport(), &ret);
    return ret;
}

static std::string LocalizePeerLoginError(const std::string& error) {
    if (error == "Wrong Password") return "远端密码错误";
    if (error == "No Password Access") return "远端未启用密码访问";
    if (error == "Connection not allowed" || error == "Connection is not allowed") return "远端拒绝连接";
    if (error == "Too many wrong password attempts") return "远端密码错误次数过多，请稍后重试";
    if (error == "Permission denied") return "远端拒绝访问，请检查权限";
    if (error == "Remote desktop is offline") return "远端设备已离线";
    if (error == "Connection closed manually by the peer") return "远端已主动断开连接";
    return "";
}

static napi_value GetLastConnectionError(napi_env env, napi_callback_info info) {
    const int result = g_lastConnectionResult.load();
    std::string message = GetLastConnectionMessage();
    if (!message.empty()) {
        const std::string loginMessage = LocalizePeerLoginError(message);
        if (!loginMessage.empty()) {
            message = loginMessage;
        } else if (result == -17) {
            // Unknown peer-controlled login text may contain private input.
            message = "远端登录失败，请检查远端设备并导出诊断日志";
        }
    }
    if (!message.empty()) {
        napi_value ret;
        napi_create_string_utf8(env, message.c_str(), message.length(), &ret);
        return ret;
    }
    message = ConnectionResultToMessage(result);
    napi_value ret;
    napi_create_string_utf8(env, message.c_str(), message.length(), &ret);
    return ret;
}

// ===== Peer List =====

extern "C" char* rust_get_peer_list() {
    // Stub: Rust static lib doesn't export this yet.
    // In a full build, the Rust side would query the rendezvous server.
    static char empty[] = "[]";
    return empty;
}

static napi_value GetPeerList(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_array(env, &ret);

    const char* peerListJson = rust_get_peer_list();
    if (peerListJson != nullptr && strlen(peerListJson) > 2) {
        napi_value jsonStr;
        napi_create_string_utf8(env, peerListJson, NAPI_AUTO_LENGTH, &jsonStr);
        napi_value global;
        napi_get_global(env, &global);
        napi_value jsonGlobal;
        napi_get_named_property(env, global, "JSON", &jsonGlobal);
        napi_value parseFn;
        napi_get_named_property(env, jsonGlobal, "parse", &parseFn);
        napi_value parsed;
        napi_call_function(env, jsonGlobal, parseFn, 1, &jsonStr, &parsed);
        ret = parsed;
    }

    return ret;
}

// ===== Clipboard (delegated to ArkTS pasteboard) =====

static napi_value GetClipboardText(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_string_utf8(env, "", NAPI_AUTO_LENGTH, &ret);
    return ret;
}

static napi_value SetClipboardText(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_int32(env, 0, &ret);
    return ret;
}

static napi_value SendClipboardText(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    size_t textLen = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &textLen);
    std::vector<char> textBuffer(textLen + 1, '\0');
    napi_get_value_string_utf8(env, args[0], textBuffer.data(), textBuffer.size(), &textLen);
    std::string text(textBuffer.data(), textLen);

    int result = rust_send_clipboard_text(text.c_str());
    if (result < 0) {
        OH_LOG_WARN(LOG_APP, "SendClipboardText result=%{public}d", result);
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value GetClipboardSendAgeMs(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t ticket = 0;
    napi_value ret;
    if (argc == 1) napi_get_value_int32(env, args[0], &ticket);
    napi_create_int32(env, rust_clipboard_send_age_ms(ticket), &ret);
    return ret;
}

static napi_value SetRemoteAudioEnabled(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool enabled = true;
    if (argc > 0 && args[0] != nullptr) {
        napi_get_value_bool(env, args[0], &enabled);
    }
    g_remoteAudioEnabled.store(enabled);
    const int result = rust_set_audio_enabled(enabled ? 1 : 0);
    if (!enabled) {
        audio_player_stop();
    }
    DiagnosticLog::instance().append("I", "audio",
        std::string("remote_audio_enabled=") + (enabled ? "true" : "false"));
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value SetPrivacyMode(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool enabled = false;
    if (argc > 0 && args[0] != nullptr) napi_get_value_bool(env, args[0], &enabled);
    int result = rust_set_privacy_mode(enabled ? 1 : 0);
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value GetPrivacyModeState(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_create_int32(env, rust_get_privacy_mode_state(), &ret);
    return ret;
}

static napi_value SendMobileAction(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t action = -1;
    if (argc >= 1) {
        napi_get_value_int32(env, args[0], &action);
    }
    int result = rust_send_mobile_action(action);
    OH_LOG_INFO(LOG_APP, "SendMobileAction action=%{public}d result=%{public}d", action, result);
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value IsPeerAndroid(napi_env env, napi_callback_info info) {
    napi_value ret;
    napi_get_boolean(env, rust_is_peer_android() != 0, &ret);
    return ret;
}

static napi_value IsRemoteAudioActive(napi_env env, napi_callback_info info) {
    AudioPlayer::instance().reportDiagnostics();
    napi_value ret;
    napi_get_boolean(env, AudioPlayer::instance().hasRecentFrames(6000), &ret);
    return ret;
}

static napi_value SetBackgroundVideoMode(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool enabled = false;
    if (argc > 0 && args[0] != nullptr) {
        napi_get_value_bool(env, args[0], &enabled);
    }
    g_backgroundVideoMode.store(enabled);
    const int result = rust_set_background_video_mode(enabled ? 1 : 0);
    DiagnosticLog::instance().append("I", "video",
        std::string("background_mode=") + (enabled ? "true" : "false") +
        " result=" + std::to_string(result));
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value FallbackVideoToVp9(napi_env env, napi_callback_info info) {
    int result = rust_fallback_video_to_vp9();
    OH_LOG_WARN(LOG_APP, "FallbackVideoToVp9 result=%{public}d", result);
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static std::string GetStringArgument(napi_env env, napi_value value) {
    size_t length = 0;
    napi_get_value_string_utf8(env, value, nullptr, 0, &length);
    std::vector<char> buffer(length + 1, '\0');
    napi_get_value_string_utf8(env, value, buffer.data(), buffer.size(), &length);
    return std::string(buffer.data(), length);
}

#ifdef SESAME_PC_OBSERVER
static napi_value ValidPcTarget(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value value = nullptr;
    napi_get_cb_info(env, info, &argc, &value, nullptr, nullptr);
    const auto id = argc == 1 ? GetStringArgument(env, value) : std::string();
    napi_value result;
    napi_get_boolean(env, !id.empty() && id.size() < 128 && id.find('\0') == std::string::npos &&
        rust_pc_valid_target(id.c_str()), &result);
    return result;
}
#endif

static napi_value QueryPeerOnlineStates(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 1 || args[0] == nullptr) {
        napi_value ret;
        napi_create_int32(env, -1, &ret);
        return ret;
    }
    const std::string peersJson = GetStringArgument(env, args[0]);
    const std::string rendezvousServer = argc > 1 && args[1] != nullptr
        ? GetStringArgument(env, args[1]) : "";
    const std::string clientId = GetOrCreateClientId();
    const int result = rust_query_peer_online_states(
        peersJson.c_str(), rendezvousServer.c_str(), clientId.c_str());
    DiagnosticLog::instance().append(result == 0 || result == 1 ? "I" : "E", "online-state",
        "query_requested result=" + std::to_string(result));
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value TakePeerOnlineStates(napi_env env, napi_callback_info info) {
    char* value = rust_take_peer_online_states();
    napi_value ret;
    napi_create_string_utf8(env, value == nullptr ? "" : value, NAPI_AUTO_LENGTH, &ret);
    if (value != nullptr) {
        rust_free_string(value);
    }
    return ret;
}

static napi_value InitializeDiagnosticLog(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc > 0 && args[0] != nullptr) {
        DiagnosticLog::instance().initialize(GetStringArgument(env, args[0]));
        DiagnosticLog::instance().append("I", "app", "diagnostic_log_initialized");
    }
    napi_value ret;
    napi_create_int32(env, 0, &ret);
    return ret;
}

static napi_value SetDiagnosticLogEnabled(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool enabled = false;
    if (argc > 0 && args[0] != nullptr) {
        napi_get_value_bool(env, args[0], &enabled);
    }
    DiagnosticLog::instance().setEnabled(enabled);
    napi_value ret;
    napi_create_int32(env, 0, &ret);
    return ret;
}

static napi_value AppendDiagnosticLog(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string component = argc > 0 && args[0] != nullptr ? GetStringArgument(env, args[0]) : "arkts";
    std::string message = argc > 1 && args[1] != nullptr ? GetStringArgument(env, args[1]) : "";
    DiagnosticLog::instance().append("I", component.c_str(), message);
    napi_value ret;
    napi_create_int32(env, 0, &ret);
    return ret;
}

static napi_value GetDiagnosticLog(napi_env env, napi_callback_info info) {
    AudioPlayer::instance().reportDiagnostics(true, "export");
    std::string content = std::string("native_build=official-transports-20260911-r2 cpp=") + __DATE__ + " " + __TIME__ +
        " rust=" + rust_get_build_id() + " connection_policy=staged-login-v1\n" + DiagnosticLog::instance().exportText();
    napi_value ret;
    napi_create_string_utf8(env, content.c_str(), content.size(), &ret);
    return ret;
}

static napi_value BeginFeedbackLog(napi_env env, napi_callback_info) {
    napi_value ret;
    napi_create_int32(env, DiagnosticLog::instance().beginFeedbackLog(), &ret);
    return ret;
}

static napi_value FeedbackLogRemaining(napi_env env, napi_callback_info) {
    napi_value ret;
    napi_create_int32(env, DiagnosticLog::instance().feedbackLogRemaining(), &ret);
    return ret;
}

static napi_value FinishFeedbackLog(napi_env env, napi_callback_info) {
    const auto snapshot = DiagnosticLog::instance().finishFeedbackLog();
    napi_value ret;
    napi_create_string_utf8(env, snapshot.c_str(), snapshot.size(), &ret);
    return ret;
}

static napi_value DiscardFeedbackLog(napi_env env, napi_callback_info) {
    DiagnosticLog::instance().discardFeedbackLog();
    napi_value ret;
    napi_get_undefined(env, &ret);
    return ret;
}

static napi_value ClearDiagnosticLog(napi_env env, napi_callback_info info) {
    DiagnosticLog::instance().clear();
    DiagnosticLog::instance().append("I", "app", "diagnostic_log_cleared");
    napi_value ret;
    napi_create_int32(env, 0, &ret);
    return ret;
}

static napi_value RequestRemoteDirectory(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string path = argc > 0 ? GetStringArgument(env, args[0]) : "";
    int result = rust_request_remote_directory(path.c_str());
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value GetRemoteCursorPosition(napi_env env, napi_callback_info info) {
    int32_t x = 0;
    int32_t y = 0;
    uint64_t sequence = 0;
    bool valid = rust_get_remote_cursor_position(&x, &y, &sequence) != 0;
    bool embedded = rust_is_remote_cursor_embedded() != 0;
    napi_value object;
    napi_create_object(env, &object);
    napi_value validValue;
    napi_get_boolean(env, valid, &validValue);
    napi_set_named_property(env, object, "valid", validValue);
    napi_value embeddedValue;
    napi_get_boolean(env, embedded, &embeddedValue);
    napi_set_named_property(env, object, "embedded", embeddedValue);
    napi_value xValue;
    napi_create_int32(env, x, &xValue);
    napi_set_named_property(env, object, "x", xValue);
    napi_value yValue;
    napi_create_int32(env, y, &yValue);
    napi_set_named_property(env, object, "y", yValue);
    napi_value sequenceValue;
    napi_create_int64(env, static_cast<int64_t>(sequence), &sequenceValue);
    napi_set_named_property(env, object, "sequence", sequenceValue);
    return object;
}

static napi_value GetRemoteCursorData(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t lastSequence = -1;
    if (argc > 0) napi_get_value_int64(env, args[0], &lastSequence);
    uint64_t id = 0;
    uint64_t sequence = 0;
    int32_t hotx = 0;
    int32_t hoty = 0;
    int32_t width = 0;
    int32_t height = 0;
    int required = rust_get_remote_cursor_data(
        &id, &hotx, &hoty, &width, &height, &sequence, nullptr, 0);

    napi_value object;
    napi_create_object(env, &object);
    napi_value validValue;
    const bool changed = required > 0 && (lastSequence < 0 || sequence != static_cast<uint64_t>(lastSequence));
    napi_get_boolean(env, changed, &validValue);
    napi_set_named_property(env, object, "valid", validValue);
    if (!changed) {
        return object;
    }

    std::vector<unsigned char> colors(static_cast<size_t>(required));
    int copied = rust_get_remote_cursor_data(
        &id, &hotx, &hoty, &width, &height, &sequence,
        colors.data(), static_cast<int32_t>(colors.size()));
    if (copied <= 0 || copied > static_cast<int>(colors.size())) {
        napi_get_boolean(env, false, &validValue);
        napi_set_named_property(env, object, "valid", validValue);
        return object;
    }

    napi_value idValue;
    napi_create_int64(env, static_cast<int64_t>(id), &idValue);
    napi_set_named_property(env, object, "id", idValue);
    napi_value hotxValue;
    napi_create_int32(env, hotx, &hotxValue);
    napi_set_named_property(env, object, "hotx", hotxValue);
    napi_value hotyValue;
    napi_create_int32(env, hoty, &hotyValue);
    napi_set_named_property(env, object, "hoty", hotyValue);
    napi_value widthValue;
    napi_create_int32(env, width, &widthValue);
    napi_set_named_property(env, object, "width", widthValue);
    napi_value heightValue;
    napi_create_int32(env, height, &heightValue);
    napi_set_named_property(env, object, "height", heightValue);
    napi_value sequenceValue;
    napi_create_int64(env, static_cast<int64_t>(sequence), &sequenceValue);
    napi_set_named_property(env, object, "sequence", sequenceValue);
    napi_value buffer;
    void* bufferData = nullptr;
    napi_create_arraybuffer(env, static_cast<size_t>(copied), &bufferData, &buffer);
    if (bufferData != nullptr) {
        std::memcpy(bufferData, colors.data(), static_cast<size_t>(copied));
    }
    napi_set_named_property(env, object, "colors", buffer);
    return object;
}

static napi_value TakeRemoteDirectoryResult(napi_env env, napi_callback_info info) {
    char* value = rust_take_remote_directory_result();
    napi_value ret;
    napi_create_string_utf8(env, value == nullptr ? "" : value, NAPI_AUTO_LENGTH, &ret);
    if (value != nullptr) rust_free_string(value);
    return ret;
}

static napi_value StartFileUpload(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 3) {
        napi_value ret;
        napi_create_int32(env, -1, &ret);
        return ret;
    }
    std::string path = GetStringArgument(env, args[0]);
    std::string name = GetStringArgument(env, args[1]);
    std::string directory = GetStringArgument(env, args[2]);
    int result = rust_start_file_upload(path.c_str(), name.c_str(), directory.c_str());
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value RemoteFileOperation(napi_env env, napi_callback_info info) {
    size_t argc = 3; napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t kind = -1; int result = -1;
    if (argc == 3 && napi_get_value_int32(env, args[0], &kind) == napi_ok) {
        const auto path = GetStringArgument(env, args[1]);
        const auto name = GetStringArgument(env, args[2]);
        result = rust_remote_file_operation(kind, path.c_str(), name.c_str());
    }
    napi_value ret; napi_create_int32(env, result, &ret); return ret;
}
static napi_value TakeFileOperationResult(napi_env env, napi_callback_info info) {
    char* result = rust_take_file_operation_result();
    napi_value ret; napi_create_string_utf8(env, result ? result : "", NAPI_AUTO_LENGTH, &ret);
    if (result) rust_free_string(result); return ret;
}
static napi_value CancelFileOperation(napi_env env, napi_callback_info info) {
    rust_cancel_file_operation(); napi_value ret; napi_get_undefined(env, &ret); return ret;
}

static napi_value StartRecording(napi_env env, napi_callback_info info) {
    size_t argc = 1; napi_value arg = nullptr;
    napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr);
    const auto path = argc ? GetStringArgument(env, arg) : "";
    napi_value ret; napi_create_int32(env, rust_start_recording(path.c_str()), &ret); return ret;
}
static napi_value StopRecording(napi_env env, napi_callback_info info) {
    napi_value ret; napi_create_int32(env, rust_stop_recording(), &ret); return ret;
}
static napi_value GetRecordingStatus(napi_env env, napi_callback_info info) {
    napi_value ret; napi_create_int32(env, rust_get_recording_status(), &ret); return ret;
}

static napi_value StartFileDownloadBatch(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 2) {
        napi_value ret;
        napi_create_int32(env, -1, &ret);
        return ret;
    }
    std::string requestsJson = GetStringArgument(env, args[0]);
    std::string localRoot = GetStringArgument(env, args[1]);
    int result = rust_start_file_download_batch(requestsJson.c_str(), localRoot.c_str());
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value GetFileTransferStatus(napi_env env, napi_callback_info info) {
    char* value = rust_get_file_transfer_status();
    napi_value ret;
    napi_create_string_utf8(env, value == nullptr ? "" : value, NAPI_AUTO_LENGTH, &ret);
    if (value != nullptr) rust_free_string(value);
    return ret;
}

static napi_value CancelFileTransfer(napi_env env, napi_callback_info info) {
    int result = rust_cancel_file_transfer();
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static napi_value TakeRemoteClipboardText(napi_env env, napi_callback_info info) {
    char* text = rust_take_remote_clipboard_text();
    napi_value ret;
    if (text == nullptr) {
        napi_create_string_utf8(env, "", NAPI_AUTO_LENGTH, &ret);
        return ret;
    }
    napi_create_string_utf8(env, text, NAPI_AUTO_LENGTH, &ret);
    rust_free_string(text);
    return ret;
}

static napi_value FileClipboardCommand(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t command = -1;
    int64_t session = 0;
    int result = -2;
    size_t length = 0;
    if (argc == 3 && napi_get_value_int32(env, args[0], &command) == napi_ok &&
        napi_get_value_int64(env, args[1], &session) == napi_ok && session > 0 &&
        napi_get_value_string_utf8(env, args[2], nullptr, 0, &length) == napi_ok &&
        length <= (command == 2 ? 1024U * 1024U : 16384U)) {
        std::vector<char> payload(length + 1, 0);
        if (napi_get_value_string_utf8(env, args[2], payload.data(), payload.size(), &length) == napi_ok &&
            std::strlen(payload.data()) == length) {
            result = rust_file_clipboard_command(command, static_cast<uint64_t>(session), payload.data());
        }
    }
    napi_value value;
    napi_create_int32(env, result, &value);
    return value;
}

static napi_value FileClipboardStatus(napi_env env, napi_callback_info info) {
    char* status = rust_file_clipboard_status();
    napi_value value;
    napi_create_string_utf8(env, status ? status : "{}", NAPI_AUTO_LENGTH, &value);
    if (status) rust_free_string(status);
    return value;
}

// ===== Options (Config Persistence) =====

// Account token is kept only by the Rust session, never by Config::save().
static napi_value SetApiAccountContext(napi_env env, napi_callback_info info) {
    size_t argc = 1, length = 0;
    napi_value arg = nullptr, result;
    napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr);
    int code = -1;
    if (argc == 1 && napi_get_value_string_utf8(env, arg, nullptr, 0, &length) == napi_ok && length <= 32768) {
        std::vector<char> json(length + 1, '\0');
        if (napi_get_value_string_utf8(env, arg, json.data(), json.size(), &length) == napi_ok) {
            rust_peer_preflight_cancel(0);
            code = rust_set_api_account_context(json.data());
        }
    }
    napi_create_int32(env, code, &result);
    return result;
}

static napi_value SetOption(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    size_t keyLen = 0, valueLen = 0;
    napi_get_value_string_utf8(env, args[0], nullptr, 0, &keyLen);
    napi_get_value_string_utf8(env, args[1], nullptr, 0, &valueLen);
    std::vector<char> keyBuffer(keyLen + 1, '\0');
    std::vector<char> valueBuffer(valueLen + 1, '\0');
    napi_get_value_string_utf8(env, args[0], keyBuffer.data(), keyBuffer.size(), &keyLen);
    napi_get_value_string_utf8(env, args[1], valueBuffer.data(), valueBuffer.size(), &valueLen);
    std::string key(keyBuffer.data(), keyLen);
    std::string value(valueBuffer.data(), valueLen);
    bool accountContextChanged = false;
    const bool saved = Config::instance().setOptionsAndSave({{key, value}}, &accountContextChanged);
    if (saved && (accountContextChanged || key == "relay-server")) rust_peer_preflight_cancel(0);
    if (saved && accountContextChanged) {
        rust_oidc_proxy_cancel(0);
        rust_set_api_account_context("");
    }
    napi_value ret;
    napi_create_int32(env, saved ? 0 : -2, &ret);
    return ret;
}

static napi_value SetServerConfig(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::vector<std::string> values;
    values.reserve(4);
    bool valid = argc == 4;
    for (size_t i = 0; valid && i < argc; ++i) {
        napi_valuetype type = napi_undefined;
        size_t length = 0;
        if (napi_typeof(env, args[i], &type) != napi_ok || type != napi_string ||
            napi_get_value_string_utf8(env, args[i], nullptr, 0, &length) != napi_ok || length > 16384) {
            valid = false;
            break;
        }
        std::vector<char> buffer(length + 1, '\0');
        if (napi_get_value_string_utf8(env, args[i], buffer.data(), buffer.size(), &length) != napi_ok) {
            valid = false;
            break;
        }
        std::string value(buffer.data(), length);
        if (value.find('\0') != std::string::npos || value.find_first_of("\r\n") != std::string::npos) {
            valid = false;
            break;
        }
        values.push_back(std::move(value));
    }
    int result = -1;
    if (valid) {
        bool accountContextChanged = false;
        const bool saved = Config::instance().setOptionsAndSave({
            {"custom-rendezvous-server", values[0]}, {"relay-server", values[1]},
            {"api-server", values[2]}, {"key", values[3]}
        }, &accountContextChanged);
        result = saved ? 0 : -2;
        if (saved) rust_peer_preflight_cancel(0);
        if (saved && accountContextChanged) {
            rust_oidc_proxy_cancel(0);
            rust_set_api_account_context("");
        }
    }
    napi_value ret;
    napi_create_int32(env, result, &ret);
    return ret;
}

static bool ReadCloudRestoreStringArray(napi_env env, napi_value value, uint32_t count,
                                        size_t maxLength, std::vector<std::string>& out) {
    bool isArray = false;
    uint32_t actual = 0;
    if (napi_is_array(env, value, &isArray) != napi_ok || !isArray ||
        napi_get_array_length(env, value, &actual) != napi_ok || actual != count) return false;
    out.reserve(count);
    for (uint32_t i = 0; i < count; ++i) {
        napi_value item = nullptr;
        napi_valuetype type = napi_undefined;
        size_t length = 0;
        if (napi_get_element(env, value, i, &item) != napi_ok || napi_typeof(env, item, &type) != napi_ok ||
            type != napi_string || napi_get_value_string_utf8(env, item, nullptr, 0, &length) != napi_ok ||
            length > maxLength) return false;
        std::vector<char> buffer(length + 1, '\0');
        if (napi_get_value_string_utf8(env, item, buffer.data(), buffer.size(), &length) != napi_ok) return false;
        std::string text(buffer.data(), length);
        if (text.find('\0') != std::string::npos || text.find_first_of("\r\n") != std::string::npos) return false;
        out.push_back(std::move(text));
    }
    return true;
}

static napi_value CommitCloudRestore(napi_env env, napi_callback_info info) {
    // Allocate every possible JS result before touching disk. Once committed,
    // no NAPI allocation may turn a successful commit into an apparent error.
    napi_value ok = nullptr, invalid = nullptr, ioError = nullptr, stale = nullptr;
    if (napi_create_int32(env, 0, &ok) != napi_ok || napi_create_int32(env, -1, &invalid) != napi_ok ||
        napi_create_int32(env, -2, &ioError) != napi_ok || napi_create_int32(env, -3, &stale) != napi_ok) return nullptr;
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    uint32_t count = 0;
    bool array = false;
    int result = -1;
    if (argc == 3 && napi_is_array(env, args[0], &array) == napi_ok && array &&
        napi_get_array_length(env, args[0], &count) == napi_ok && count > 0 && count <= 16) {
        std::vector<std::string> keys, expected, values;
        if (ReadCloudRestoreStringArray(env, args[0], count, 80, keys) &&
            ReadCloudRestoreStringArray(env, args[1], count, 8 * 1024 * 1024, expected) &&
            ReadCloudRestoreStringArray(env, args[2], count, 8 * 1024 * 1024, values)) {
            static const std::vector<std::string> allowed = {
                "saved-connections", "saved-connection-groups", "credential-aliases-v1",
                "remote-security-options", "remote-os-password-server-binding",
                "custom-rendezvous-server", "relay-server", "api-server", "key",
                "cloud-sync-enabled", "cloud-sync-include-secrets", "cloud-sync-last-applied-at",
                "cloud-sync-local-changed-at", "cloud-sync-last-success-at", "cloud-sync-baseline-established"
            };
            std::map<std::string, std::string> before, after;
            bool valid = true;
            for (uint32_t i = 0; i < count; ++i) {
                // A book checkpoint belongs to the same transaction as its
                // devices and groups. Only allow our fixed, hashed namespace.
                const bool bookCheckpoint = keys[i].size() == 12 + 64 &&
                    keys[i].compare(0, 12, "api-book-v3:") == 0 &&
                    keys[i].find_first_not_of("0123456789abcdef", 12) == std::string::npos;
                if ((!bookCheckpoint && std::find(allowed.begin(), allowed.end(), keys[i]) == allowed.end()) ||
                    !before.emplace(keys[i], expected[i]).second) { valid = false; break; }
                after.emplace(keys[i], values[i]);
            }
            if (valid) {
                bool accountContextChanged = false;
                result = Config::instance().compareAndSetOptionsAndSave(before, after, &accountContextChanged);
                if (result == 0) rust_peer_preflight_cancel(0);
                if (result == 0 && accountContextChanged) {
                    rust_oidc_proxy_cancel(0);
                    rust_set_api_account_context("");
                }
            }
        }
    }
    return result == 0 ? ok : result == -2 ? ioError : result == -3 ? stale : invalid;
}

static napi_value GetOption(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    size_t keyLen = 0;
    std::string value;
    // Per-peer keys include the encoded server and endpoint, which can exceed
    // 127 bytes for IPv6. Use the same complete UTF-8 key as SetOption.
    if (argc == 1 && napi_get_value_string_utf8(env, args[0], nullptr, 0, &keyLen) == napi_ok &&
        keyLen <= 16384) {
        std::vector<char> keyBuffer(keyLen + 1, '\0');
        if (napi_get_value_string_utf8(env, args[0], keyBuffer.data(), keyBuffer.size(), &keyLen) == napi_ok) {
            value = Config::instance().get(std::string(keyBuffer.data(), keyLen));
        }
    }
    napi_value ret;
    napi_create_string_utf8(env, value.c_str(), value.length(), &ret);
    return ret;
}

static std::string EscapeJsonString(const std::string& value) {
    std::string escaped;
    escaped.reserve(value.size());
    for (char ch : value) {
        switch (ch) {
            case '\\': escaped += "\\\\"; break;
            case '"': escaped += "\\\""; break;
            case '\b': escaped += "\\b"; break;
            case '\f': escaped += "\\f"; break;
            case '\n': escaped += "\\n"; break;
            case '\r': escaped += "\\r"; break;
            case '\t': escaped += "\\t"; break;
            default:
                if (static_cast<unsigned char>(ch) < 0x20) {
                    char buf[7] = {0};
                    snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned char>(ch));
                    escaped += buf;
                } else {
                    escaped += ch;
                }
                break;
        }
    }
    return escaped;
}

static napi_value GetAllOptions(napi_env env, napi_callback_info info) {
    auto all = Config::instance().getAll();
    std::string json = "{";
    bool first = true;
    for (const auto& pair : all) {
        if (!first) json += ",";
        first = false;
        json += "\"" + EscapeJsonString(pair.first) + "\":\"" + EscapeJsonString(pair.second) + "\"";
    }
    json += "}";
    napi_value ret;
    napi_create_string_utf8(env, json.c_str(), json.length(), &ret);
    return ret;
}

static napi_value TestIfValidServer(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char server[256] = {0};
    size_t serverLen = 0;
    napi_get_value_string_utf8(env, args[0], server, sizeof(server), &serverLen);
    std::string result;
    if (serverLen == 0) { napi_value ret; napi_create_string_utf8(env, "", NAPI_AUTO_LENGTH, &ret); return ret; }

    std::string endpoint(server, serverLen);
    std::string hostname = endpoint;
    int port = 21116;
    auto parsePort = [](const std::string& value, int& parsedPort) -> bool {
        if (value.empty()) return false;
        char* end = nullptr;
        long candidate = std::strtol(value.c_str(), &end, 10);
        if (end == nullptr || *end != '\0' || candidate <= 0 || candidate > 65535) return false;
        parsedPort = static_cast<int>(candidate);
        return true;
    };

    if (!endpoint.empty() && endpoint.front() == '[') {
        size_t closingBracket = endpoint.find(']');
        if (closingBracket != std::string::npos) {
            hostname = endpoint.substr(1, closingBracket - 1);
            if (closingBracket + 1 < endpoint.size() && endpoint[closingBracket + 1] == ':') {
                parsePort(endpoint.substr(closingBracket + 2), port);
            }
        }
    } else if (std::count(endpoint.begin(), endpoint.end(), ':') == 1) {
        size_t colonPos = endpoint.rfind(':');
        int parsedPort = port;
        if (parsePort(endpoint.substr(colonPos + 1), parsedPort)) {
            hostname = endpoint.substr(0, colonPos);
            port = parsedPort;
        }
    }

    struct addrinfo hints;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_protocol = IPPROTO_TCP;
    struct addrinfo* addresses = nullptr;
    std::string portText = std::to_string(port);
    int resolveRet = getaddrinfo(hostname.c_str(), portText.c_str(), &hints, &addresses);
    if (resolveRet != 0 || addresses == nullptr) {
        result = "DNS/IPv6解析失败";
        napi_value ret;
        napi_create_string_utf8(env, result.c_str(), result.length(), &ret);
        return ret;
    }

    bool connected = false;
    result = "连接失败";
    for (struct addrinfo* address = addresses; address != nullptr && !connected; address = address->ai_next) {
        int sock = socket(address->ai_family, address->ai_socktype, address->ai_protocol);
        if (sock < 0) continue;
        int flags = fcntl(sock, F_GETFL, 0);
        if (flags < 0 || fcntl(sock, F_SETFL, flags | O_NONBLOCK) < 0) {
            close(sock);
            continue;
        }

        int connectRet = ::connect(sock, address->ai_addr, address->ai_addrlen);
        if (connectRet == 0) {
            connected = true;
        } else if (errno == EINPROGRESS) {
            fd_set fdset;
            FD_ZERO(&fdset);
            FD_SET(sock, &fdset);
            struct timeval tv;
            tv.tv_sec = 5;
            tv.tv_usec = 0;
            int selectRet = select(sock + 1, nullptr, &fdset, nullptr, &tv);
            if (selectRet > 0) {
                int socketError = 0;
                socklen_t errorLength = sizeof(socketError);
                if (getsockopt(sock, SOL_SOCKET, SO_ERROR, &socketError, &errorLength) == 0 && socketError == 0) {
                    connected = true;
                } else if (socketError != 0) {
                    result = "连接被拒绝 (" + std::string(strerror(socketError)) + ")";
                }
            } else if (selectRet == 0) {
                result = "连接超时 (5秒)";
            }
        } else {
            result = "连接被拒绝 (" + std::string(strerror(errno)) + ")";
        }
        close(sock);
    }
    freeaddrinfo(addresses);
    if (connected) result.clear();

    napi_value ret;
    napi_create_string_utf8(env, result.c_str(), result.length(), &ret);
    return ret;
}

static napi_value IsUsingPublicServer(napi_env env, napi_callback_info info) {
    std::string idServer = Config::instance().get("custom-rendezvous-server");
    napi_value ret;
    napi_get_boolean(env, idServer.empty(), &ret);
    return ret;
}

// ===== Video Rendering =====

static napi_value GetVideoFrame(napi_env env, napi_callback_info info) {
    auto frame = VideoRender::instance().getLatestFrame();
    int queuedFrames = rust_get_game_mode() != 0 ? VideoRender::instance().queuedFrameCount() : -1;
    if (g_videoReadyGeneration.load() != g_connectionGeneration.load()) {
        frame = {};
        queuedFrames = -1;
    }
    const bool hasFrame = frame.hasFrame;
    const int length = frame.length, width = frame.width, height = frame.height;
    const uint64_t totalFrames = frame.received, totalBytes = frame.bytes;
    const uint64_t decodedFrames = frame.decoded, renderedFrames = frame.rendered;
    int codec = VideoRender::instance().activeCodec();
    int decoderMode = VideoRender::instance().activeDecodeMode();
    const bool surfaceReady = XComponentRender::instance().isReady();
    auto color = VideoRender::instance().colorInfo();
    if (g_videoReadyGeneration.load() != g_connectionGeneration.load()) color = {};
    int64_t now = NowMs();
    int64_t previousHealthLog = g_lastVideoHealthLogMs.load();
    int status = g_connectionStatus.load();
    if ((status == 1 || status == 2 || status == 4) &&
        (previousHealthLog == 0 || now - previousHealthLog >= 5000) &&
        g_lastVideoHealthLogMs.compare_exchange_strong(previousHealthLog, now)) {
        uint64_t previousFrames = g_lastVideoHealthFrameCount.exchange(totalFrames);
        uint64_t previousDecoded = g_lastVideoHealthDecodedCount.exchange(decodedFrames);
        DiagnosticLog::instance().append("I", "video-health",
            "generation=" + std::to_string(g_connectionGeneration.load()) +
            " status=" + std::to_string(status) +
            " route=" + std::to_string(rust_get_connection_route()) +
            " transport=" + std::to_string(rust_get_connection_transport()) +
            " codec=" + std::to_string(codec) +
            " decoder_mode=" + std::to_string(decoderMode) +
            " dynamic_range=" + std::to_string(static_cast<int>(color.dynamicRange())) +
            " color_output=" + std::to_string(static_cast<int>(color.output)) +
            " bit_depth=" + std::to_string(color.bitDepth) +
            " input_total=" + std::to_string(totalFrames) +
            " input_delta=" + std::to_string(totalFrames - std::min(totalFrames, previousFrames)) +
            " bytes_total=" + std::to_string(totalBytes) +
            " decoded_total=" + std::to_string(decodedFrames) +
            " presented_total=" + std::to_string(renderedFrames) +
            " surface_ready=" + std::string(surfaceReady ? "yes" : "no") +
            " surface_revision=" + std::to_string(frame.surfaceRevision) +
            " surface_input=" + (frame.surfaceHasInput ? "yes" : "no") +
            " surface_decoded=" + (frame.surfaceHasDecoded ? "yes" : "no") +
            " app_queued_frames=" + std::to_string(queuedFrames) +
            " decoded_delta=" + std::to_string(decodedFrames - std::min(decodedFrames, previousDecoded)) +
            " frame=" + std::to_string(width) + "x" + std::to_string(height) +
            " latest_size=" + std::to_string(length) +
            " has_frame=" + std::string(hasFrame ? "yes" : "no"));
    }
    napi_value obj;
    napi_create_object(env, &obj);
    napi_value hasFrameVal; napi_get_boolean(env, hasFrame, &hasFrameVal); napi_set_named_property(env, obj, "hasFrame", hasFrameVal);
    napi_value presentedVal; napi_create_int64(env, renderedFrames, &presentedVal); napi_set_named_property(env, obj, "renderedFrames", presentedVal);
    napi_value readyVal; napi_get_boolean(env, surfaceReady, &readyVal); napi_set_named_property(env, obj, "surfaceReady", readyVal);
    napi_value revisionVal, inputVal, decodedVal;
    napi_create_int64(env, static_cast<int64_t>(frame.surfaceRevision), &revisionVal);
    napi_set_named_property(env, obj, "surfaceRevision", revisionVal);
    napi_get_boolean(env, frame.surfaceHasInput, &inputVal);
    napi_set_named_property(env, obj, "surfaceHasInput", inputVal);
    napi_get_boolean(env, frame.surfaceHasDecoded, &decodedVal);
    napi_set_named_property(env, obj, "surfaceHasDecoded", decodedVal);
    napi_value generationVal; napi_create_int64(env, g_connectionGeneration.load(), &generationVal); napi_set_named_property(env, obj, "generation", generationVal);
    napi_value securityVal; napi_create_int32(env, g_peerSecurityState.load(), &securityVal); napi_set_named_property(env, obj, "security", securityVal);
    napi_value widthVal; napi_create_int32(env, width, &widthVal); napi_set_named_property(env, obj, "width", widthVal);
    napi_value heightVal; napi_create_int32(env, height, &heightVal); napi_set_named_property(env, obj, "height", heightVal);
    napi_value lengthVal; napi_create_int32(env, length, &lengthVal); napi_set_named_property(env, obj, "length", lengthVal);
    napi_value frameCountVal; napi_create_int64(env, static_cast<int64_t>(totalFrames), &frameCountVal); napi_set_named_property(env, obj, "totalFrames", frameCountVal);
    napi_value byteCountVal; napi_create_int64(env, static_cast<int64_t>(totalBytes), &byteCountVal); napi_set_named_property(env, obj, "totalBytes", byteCountVal);
    napi_value decodedCountVal; napi_create_int64(env, static_cast<int64_t>(decodedFrames), &decodedCountVal); napi_set_named_property(env, obj, "decodedFrames", decodedCountVal);
    napi_value queuedVal; napi_create_int32(env, queuedFrames, &queuedVal); napi_set_named_property(env, obj, "queuedFrames", queuedVal);
    napi_value gameFpsVal; napi_create_int32(env, rust_get_game_effective_fps(), &gameFpsVal); napi_set_named_property(env, obj, "gameEffectiveFps", gameFpsVal);
    const bool connected = g_connectionStatus.load() == 2;
    napi_value requestedFpsVal; napi_create_int32(env, connected ? rust_get_requested_performance_fps() : 0, &requestedFpsVal);
    napi_set_named_property(env, obj, "requestedFps", requestedFpsVal);
    napi_value requestedBitrateVal; napi_create_int32(env, connected ? rust_get_requested_bitrate_percent() : 0, &requestedBitrateVal);
    napi_set_named_property(env, obj, "requestedBitratePercent", requestedBitrateVal);
    napi_value codecVal; napi_create_int32(env, codec, &codecVal); napi_set_named_property(env, obj, "codec", codecVal);
    napi_value decoderModeVal; napi_create_int32(env, decoderMode, &decoderModeVal); napi_set_named_property(env, obj, "decoderMode", decoderModeVal);
    napi_value dynamicRangeVal; napi_create_int32(env, static_cast<int>(color.dynamicRange()), &dynamicRangeVal); napi_set_named_property(env, obj, "dynamicRange", dynamicRangeVal);
    napi_value colorOutputVal; napi_create_int32(env, static_cast<int>(color.output), &colorOutputVal); napi_set_named_property(env, obj, "colorOutput", colorOutputVal);
    napi_value bitDepthVal; napi_create_int32(env, color.bitDepth, &bitDepthVal); napi_set_named_property(env, obj, "bitDepth", bitDepthVal);
    const uint64_t delaySample = rust_get_connection_delay_sample();
    napi_value interaction;
    napi_create_int64(env, static_cast<int64_t>(rust_get_video_interaction_seq()), &interaction);
    napi_set_named_property(env, obj, "interactionSeq", interaction);
    napi_value delayVal; napi_create_int32(env, static_cast<int32_t>(delaySample & 0xffffffffU), &delayVal); napi_set_named_property(env, obj, "delayMs", delayVal);
    napi_value delaySeqVal; napi_create_int64(env, static_cast<int64_t>(delaySample >> 32), &delaySeqVal); napi_set_named_property(env, obj, "delaySampleSeq", delaySeqVal);
    napi_value targetBitrateVal; napi_create_int32(env, rust_get_connection_target_bitrate_kb(), &targetBitrateVal); napi_set_named_property(env, obj, "targetBitrateKb", targetBitrateVal);
    return obj;
}

// ===== XComponent Surface =====

static napi_value SetHdrDisplayFormats(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t formats = 0;
    if (argc == 1) napi_get_value_int32(env, args[0], &formats);
    XComponentRender::instance().setHdrDisplayFormats(formats);
    napi_value result;
    napi_create_int32(env, 0, &result);
    return result;
}

static void OnSecondaryVideoFrame(const unsigned char* data, int length, int width, int height,
                                  int isKey, int64_t pts, int display, int codec) {
    if (g_secondaryDisplay.load() != display || g_secondaryError.load() != 0) return;
    if (codec != 'V' && codec != 'H' && codec != '5') {
        g_secondaryError.store(-5);
        DiagnosticLog::instance().append("W", "multi-display", "secondary_unsupported_codec");
        return;
    }
    std::shared_ptr<SecondaryVideoRender> renderer;
    { std::lock_guard<std::mutex> lock(g_secondaryRendererMutex); renderer = g_secondaryRenderer; }
    if (!renderer || !renderer->enqueue(data, length, width, height, isKey != 0, pts, codec)) return;
    g_secondaryWidth.store(width);
    g_secondaryHeight.store(height);
}

static void ReleaseSecondaryButtonsInternal() {
    const int display = g_secondaryDisplay.load();
    if (display >= 0) {
        if (g_secondaryHeldButtons & 1) rust_send_secondary_mouse_event(display, g_secondaryLastX, g_secondaryLastY, 2, g_secondaryLastModifiers);
        if (g_secondaryHeldButtons & 2) rust_send_secondary_mouse_event(display, g_secondaryLastX, g_secondaryLastY, 4, g_secondaryLastModifiers);
        if (g_secondaryHeldButtons & 4) rust_send_secondary_mouse_event(display, g_secondaryLastX, g_secondaryLastY, 6, g_secondaryLastModifiers);
    }
    g_secondaryHeldButtons = 0;
}

// All secondary key events are processed by the primary window's existing
// keyboard mapper. A reset is ordered after previously queued key events.
static void EndSecondaryKeyboardInternal() {
    if (!g_secondaryKeyboardFocused) return;
    g_secondaryKeyboardFocused = false;
    NativeKeyInputEvent key;
    key.source = SECONDARY_KEY_SOURCE;
    key.action = -1;
    QueueNativeKeyInput(key);
}

static void StopSecondaryDisplayInternal() {
    EndSecondaryKeyboardInternal();
    ReleaseSecondaryButtonsInternal();
    g_secondaryDisplay.store(-1);
    rust_set_secondary_frame_callback(nullptr);
    std::shared_ptr<SecondaryVideoRender> old;
    { std::lock_guard<std::mutex> lock(g_secondaryRendererMutex); old.swap(g_secondaryRenderer); }
    if (old) old->reset();
    g_secondaryWidth.store(0); g_secondaryHeight.store(0); g_secondaryError.store(0);
    g_secondaryToken.store(0);
}

static napi_value SetSecondaryKeyboardFocus(napi_env env, napi_callback_info info) {
    size_t argc = 2; napi_value args[2] = {}; int32_t token = 0; bool focused = false;
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int result = -1;
    if (argc == 2 && napi_get_value_int32(env, args[0], &token) == napi_ok &&
        napi_get_value_bool(env, args[1], &focused) == napi_ok) {
        std::lock_guard<std::mutex> control(g_secondaryControlMutex);
        if (token > 0 && token == g_secondaryToken.load()) {
            if (focused) g_secondaryKeyboardFocused = true;
            else EndSecondaryKeyboardInternal();
            result = 0;
        }
    }
    napi_value ret; napi_create_int32(env, result, &ret); return ret;
}

static napi_value QueueSecondaryKey(napi_env env, napi_callback_info info) {
    size_t argc = 7; napi_value args[7] = {}; int32_t token = 0, code = 0, action = -1, mask = 0, caps = -1;
    int64_t deviceId = -1;
    bool valid = false;
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int result = -1;
    if ((argc == 6 || argc == 7) && (argc == 6 || napi_get_value_int64(env, args[6], &deviceId) == napi_ok) &&
        deviceId >= -1 && napi_get_value_int32(env, args[0], &token) == napi_ok &&
        napi_get_value_int32(env, args[1], &code) == napi_ok &&
        napi_get_value_int32(env, args[2], &action) == napi_ok &&
        napi_get_value_int32(env, args[3], &mask) == napi_ok &&
        napi_get_value_bool(env, args[4], &valid) == napi_ok &&
        napi_get_value_int32(env, args[5], &caps) == napi_ok &&
        code > 0 && (action == 0 || action == 1) && mask >= 0 && mask <= 15 && caps >= -1 && caps <= 1) {
        std::lock_guard<std::mutex> control(g_secondaryControlMutex);
        if (token > 0 && token == g_secondaryToken.load() && g_secondaryKeyboardFocused &&
            g_secondaryError.load() == 0) {
            NativeKeyInputEvent key;
            key.keyCode = code; key.action = action; key.modifierMask = mask; key.modifierValid = valid;
            key.capsLockValid = caps >= 0; key.capsLockOn = caps == 1; key.source = SECONDARY_KEY_SOURCE;
            key.deviceId = deviceId;
            QueueNativeKeyInput(key);
            result = 0;
        }
    }
    napi_value ret; napi_create_int32(env, result, &ret); return ret;
}

static napi_value IsSecondaryDisplaySupported(napi_env env, napi_callback_info) {
    napi_value result;
    napi_get_boolean(env, rust_is_secondary_display_supported() != 0, &result);
    return result;
}

static napi_value StartSecondaryDisplay(napi_env env, napi_callback_info info) {
    size_t argc = 2; napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    char surface[128] = {}; size_t length = 0; int32_t display = -1;
    if (argc < 2 || napi_get_value_string_utf8(env, args[0], surface, sizeof(surface), &length) != napi_ok ||
        napi_get_value_int32(env, args[1], &display) != napi_ok || length == 0 || length >= sizeof(surface) - 1 || display < 0) {
        napi_value ret; napi_create_int32(env, -1, &ret); return ret;
    }
    std::lock_guard<std::mutex> control(g_secondaryControlMutex);
    StopSecondaryDisplayInternal();
    int result = -5;
    const int primaryCodec = VideoRender::instance().activeCodec();
    if (primaryCodec == 1 || primaryCodec == 2 || primaryCodec == 3) {
        auto renderer = std::make_shared<SecondaryVideoRender>();
        if (renderer->setSurface(surface)) {
            { std::lock_guard<std::mutex> lock(g_secondaryRendererMutex); g_secondaryRenderer = renderer; }
            g_secondaryDisplay.store(display);
            rust_set_secondary_frame_callback(OnSecondaryVideoFrame);
            result = rust_set_secondary_display(display);
            if (result != 0) StopSecondaryDisplayInternal();
            else {
                int token = g_secondaryTokenCounter.fetch_add(1) + 1;
                if (token <= 0) { g_secondaryTokenCounter.store(1); token = 1; }
                g_secondaryToken.store(token);
                result = token;
            }
        } else result = -6;
    }
    DiagnosticLog::instance().append(result > 0 ? "I" : "W", "multi-display",
        std::string("secondary_start result=") + (result > 0 ? "ok" : std::to_string(result)));
    napi_value ret; napi_create_int32(env, result, &ret); return ret;
}

static napi_value StopSecondaryDisplay(napi_env env, napi_callback_info info) {
    size_t argc = 1; napi_value arg = nullptr; int32_t token = 0;
    napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr);
    if (argc > 0) napi_get_value_int32(env, arg, &token);
    std::lock_guard<std::mutex> control(g_secondaryControlMutex);
    if (token > 0 && token != g_secondaryToken.load()) {
        napi_value ret; napi_create_int32(env, -1, &ret); return ret;
    }
    StopSecondaryDisplayInternal();
    napi_value ret; napi_create_int32(env, 0, &ret); return ret;
}

static napi_value ReleaseSecondaryButtons(napi_env env, napi_callback_info info) {
    size_t argc = 1; napi_value arg = nullptr; int32_t token = 0;
    napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr);
    int result = -1;
    if (argc == 1 && napi_get_value_int32(env, arg, &token) == napi_ok && token > 0) {
        std::lock_guard<std::mutex> control(g_secondaryControlMutex);
        if (token == g_secondaryToken.load()) { ReleaseSecondaryButtonsInternal(); result = 0; }
    }
    napi_value ret; napi_create_int32(env, result, &ret); return ret;
}

static napi_value GetSecondaryDisplayState(napi_env env, napi_callback_info) {
    std::shared_ptr<SecondaryVideoRender> renderer;
    { std::lock_guard<std::mutex> lock(g_secondaryRendererMutex); renderer = g_secondaryRenderer; }
    napi_value obj; napi_create_object(env, &obj);
    const auto setInt = [env, obj](const char* name, int value) {
        napi_value v; napi_create_int32(env, value, &v); napi_set_named_property(env, obj, name, v);
    };
    const int error = g_secondaryError.load() != 0 ? g_secondaryError.load() : renderer ? renderer->error() : 0;
    setInt("display", g_secondaryDisplay.load()); setInt("error", error);
    setInt("token", g_secondaryToken.load());
    setInt("width", g_secondaryWidth.load()); setInt("height", g_secondaryHeight.load());
    setInt("frames", renderer && renderer->presentedFrames() > 0 ? 1 : 0);
    return obj;
}

static napi_value SendSecondaryPointer(napi_env env, napi_callback_info info) {
    size_t argc = 5; napi_value args[5] = {}; int32_t token = 0, action = -1, modifiers = 0;
    double x = 0, y = 0;
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int result = -1;
    if (argc == 5 && napi_get_value_int32(env, args[0], &token) == napi_ok &&
        napi_get_value_double(env, args[1], &x) == napi_ok && napi_get_value_double(env, args[2], &y) == napi_ok &&
        napi_get_value_int32(env, args[3], &action) == napi_ok && napi_get_value_int32(env, args[4], &modifiers) == napi_ok) {
        std::lock_guard<std::mutex> control(g_secondaryControlMutex);
        std::shared_ptr<SecondaryVideoRender> renderer;
        { std::lock_guard<std::mutex> lock(g_secondaryRendererMutex); renderer = g_secondaryRenderer; }
        if (token > 0 && token == g_secondaryToken.load() && g_secondaryError.load() == 0 &&
            renderer && renderer->error() == 0 && renderer->presentedFrames() > 0) {
            result = rust_send_secondary_mouse_event(g_secondaryDisplay.load(), x, y, action, modifiers);
            if (result == 0) {
                g_secondaryLastX = x; g_secondaryLastY = y; g_secondaryLastModifiers = modifiers;
                if (action == 1) g_secondaryHeldButtons |= 1;
                if (action == 2) g_secondaryHeldButtons &= ~1;
                if (action == 3) g_secondaryHeldButtons |= 2;
                if (action == 4) g_secondaryHeldButtons &= ~2;
                if (action == 5) g_secondaryHeldButtons |= 4;
                if (action == 6) g_secondaryHeldButtons &= ~4;
            }
        }
    }
    napi_value ret; napi_create_int32(env, result, &ret); return ret;
}

static napi_value SendSecondaryWheel(napi_env env, napi_callback_info info) {
    size_t argc = 6; napi_value args[6] = {}; int32_t token = 0, modifiers = 0;
    double x = 0, y = 0, dx = 0, dy = 0;
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int result = -1;
    if (argc == 6 && napi_get_value_int32(env, args[0], &token) == napi_ok &&
        napi_get_value_double(env, args[1], &x) == napi_ok && napi_get_value_double(env, args[2], &y) == napi_ok &&
        napi_get_value_double(env, args[3], &dx) == napi_ok && napi_get_value_double(env, args[4], &dy) == napi_ok &&
        napi_get_value_int32(env, args[5], &modifiers) == napi_ok) {
        std::lock_guard<std::mutex> control(g_secondaryControlMutex);
        std::shared_ptr<SecondaryVideoRender> renderer;
        { std::lock_guard<std::mutex> lock(g_secondaryRendererMutex); renderer = g_secondaryRenderer; }
        if (token > 0 && token == g_secondaryToken.load() && g_secondaryError.load() == 0 &&
            renderer && renderer->error() == 0 && renderer->presentedFrames() > 0) {
            result = rust_send_secondary_wheel(g_secondaryDisplay.load(), x, y, dx, dy, modifiers);
            if (result == 0) { g_secondaryLastX = x; g_secondaryLastY = y; g_secondaryLastModifiers = modifiers; }
        }
    }
    napi_value ret; napi_create_int32(env, result, &ret); return ret;
}

static napi_value SetSurfaceId(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    char surfaceId[128] = {0};
    size_t surfaceIdLen = 0;
    napi_get_value_string_utf8(env, args[0], surfaceId, sizeof(surfaceId), &surfaceIdLen);

    std::string surface(surfaceId, surfaceIdLen);
    // Keep surface updates ordered. Dispatching the empty-surface update to a
    // detached thread allows an old cleanup to run after a new XComponent has
    // already been bound, destroying the new native window and leaving video
    // decoding active against a stale surface.
    DiagnosticLog::instance().append("I", "surface", surface.empty() ? "unbind" : "bind");
    VideoRender::instance().setSurfaceId(surface);

    napi_value ret;
    napi_create_int32(env, surface.empty() || XComponentRender::instance().isReady() ? 0 : -1, &ret);
    return ret;
}

static napi_value PrepareSurfaceRebind(napi_env env, napi_callback_info info) {
    VideoRender::instance().prepareSurfaceRebind();
    napi_value ret;
    napi_create_int32(env, 0, &ret);
    return ret;
}

static napi_value RebindSurface(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    char surfaceId[128] = {0};
    size_t surfaceIdLen = 0;
    napi_get_value_string_utf8(env, args[0], surfaceId, sizeof(surfaceId), &surfaceIdLen);
    VideoRender::instance().rebindSurface(std::string(surfaceId, surfaceIdLen));

    napi_value ret;
    napi_create_int32(env, XComponentRender::instance().isReady() ? 0 : -1, &ret);
    return ret;
}

static napi_value NativeMouseInputToJs(napi_env env, const NativeMouseInputEvent& input) {
    napi_value object;
    napi_create_object(env, &object);
    napi_value x;
    napi_create_double(env, input.x, &x);
    napi_set_named_property(env, object, "x", x);
    napi_value y;
    napi_create_double(env, input.y, &y);
    napi_set_named_property(env, object, "y", y);
    napi_value action;
    napi_create_int32(env, input.action, &action);
    napi_set_named_property(env, object, "action", action);
    napi_value button;
    napi_create_int32(env, input.button, &button);
    napi_set_named_property(env, object, "button", button);
    napi_value hover;
    napi_create_int32(env, input.hover, &hover);
    napi_set_named_property(env, object, "hover", hover);
    napi_value timestamp;
    napi_create_int64(env, input.timestamp, &timestamp);
    napi_set_named_property(env, object, "timestamp", timestamp);
    napi_value modifierMask;
    napi_create_int32(env, input.modifierMask, &modifierMask);
    napi_set_named_property(env, object, "modifierMask", modifierMask);
    napi_value modifierValid;
    napi_get_boolean(env, input.modifierValid, &modifierValid);
    napi_set_named_property(env, object, "modifierValid", modifierValid);
    napi_value surfaceWidth;
    napi_create_double(env, static_cast<double>(input.surfaceWidth), &surfaceWidth);
    napi_set_named_property(env, object, "surfaceWidth", surfaceWidth);
    napi_value surfaceHeight;
    napi_create_double(env, static_cast<double>(input.surfaceHeight), &surfaceHeight);
    napi_set_named_property(env, object, "surfaceHeight", surfaceHeight);
    return object;
}

static napi_value NativeKeyInputToJs(napi_env env, const NativeKeyInputEvent& input) {
    napi_value object;
    napi_create_object(env, &object);
    napi_value keyCode;
    napi_create_int32(env, input.keyCode, &keyCode);
    napi_set_named_property(env, object, "keyCode", keyCode);
    napi_value action;
    napi_create_int32(env, input.action, &action);
    napi_set_named_property(env, object, "action", action);
    napi_value timestamp;
    napi_create_int64(env, input.timestamp, &timestamp);
    napi_set_named_property(env, object, "timestamp", timestamp);
    napi_value modifierMask;
    napi_create_int32(env, input.modifierMask, &modifierMask);
    napi_set_named_property(env, object, "modifierMask", modifierMask);
    napi_value modifierValid;
    napi_get_boolean(env, input.modifierValid, &modifierValid);
    napi_set_named_property(env, object, "modifierValid", modifierValid);
    napi_value capsLockOn;
    napi_get_boolean(env, input.capsLockOn, &capsLockOn);
    napi_set_named_property(env, object, "capsLockOn", capsLockOn);
    napi_value capsLockValid;
    napi_get_boolean(env, input.capsLockValid, &capsLockValid);
    napi_set_named_property(env, object, "capsLockValid", capsLockValid);
    napi_value source;
    napi_create_int32(env, input.source, &source);
    napi_set_named_property(env, object, "source", source);
    napi_value deviceId;
    napi_create_int64(env, input.deviceId, &deviceId);
    napi_set_named_property(env, object, "deviceId", deviceId);
    return object;
}

static napi_value TakeNativeInputEvents(napi_env env, napi_callback_info info) {
    (void)info;
    std::deque<NativeInputEvent> pending;
    {
        std::lock_guard<std::mutex> lock(g_nativeInputMutex);
        pending.swap(g_nativeInputEvents);
    }
    napi_value array;
    napi_create_array_with_length(env, pending.size(), &array);
    uint32_t index = 0;
    for (const NativeInputEvent& input : pending) {
        napi_value object;
        napi_create_object(env, &object);
        napi_value sequence;
        napi_create_double(env, static_cast<double>(input.sequence), &sequence);
        napi_set_named_property(env, object, "sequence", sequence);
        if (input.kind == NativeInputKind::Mouse) {
            napi_set_named_property(env, object, "mouse", NativeMouseInputToJs(env, input.mouse));
        } else if (input.kind == NativeInputKind::Key) {
            napi_set_named_property(env, object, "key", NativeKeyInputToJs(env, input.key));
        } else {
            napi_value reset;
            napi_get_boolean(env, true, &reset);
            napi_set_named_property(env, object, "reset", reset);
        }
        napi_set_element(env, array, index++, object);
    }
    if (!pending.empty()) {
        const auto timestampMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
        // Diagnostics are synchronously written to disk. In game mode,
        // sample move-only drains; always retain key/button/reset boundaries.
        static std::atomic<int64_t> lastGameMoveLogMs{0};
        const bool boundary = std::any_of(pending.begin(), pending.end(),
            [](const NativeInputEvent& input) { return !IsNativeMouseMove(input); });
        bool logDrain = rust_get_game_mode() == 0 || boundary;
        if (!logDrain) {
            int64_t last = lastGameMoveLogMs.load();
            logDrain = (last == 0 || timestampMs - last >= 1000) &&
                lastGameMoveLogMs.compare_exchange_strong(last, timestampMs);
        }
        if (logDrain) {
            DiagnosticLog::instance().append("I", "input-native",
                "drain first_seq=" + std::to_string(pending.front().sequence) +
                " last_seq=" + std::to_string(pending.back().sequence) +
                " timestamp_ms=" + std::to_string(timestampMs) +
                " count=" + std::to_string(pending.size()));
        }
    }
    return array;
}

// Compatibility consumers remove only their kind from the same bounded queue.
// They cannot represent reset markers or cross-device order. Never mix these
// APIs with the unified drain, and never silently consume a pending reset.
static napi_value TakeLegacyNativeEvents(napi_env env, NativeInputKind kind) {
    std::deque<NativeInputEvent> pending;
    bool needsReset = false;
    {
        std::lock_guard<std::mutex> lock(g_nativeInputMutex);
        needsReset = std::any_of(g_nativeInputEvents.begin(), g_nativeInputEvents.end(),
            [](const NativeInputEvent& input) { return input.kind == NativeInputKind::Reset; });
        if (!needsReset) {
            for (auto it = g_nativeInputEvents.begin(); it != g_nativeInputEvents.end();) {
                if (it->kind == kind) {
                    pending.push_back(*it);
                    it = g_nativeInputEvents.erase(it);
                } else {
                    ++it;
                }
            }
        }
    }
    if (needsReset) {
        napi_throw_error(env, "ERR_NATIVE_INPUT_RESET",
            "Native input overflow: use takeNativeInputEvents and handle reset before dispatch");
        return nullptr;
    }
    napi_value array;
    napi_create_array_with_length(env, pending.size(), &array);
    uint32_t index = 0;
    for (const NativeInputEvent& input : pending) {
        napi_value object = kind == NativeInputKind::Mouse ?
            NativeMouseInputToJs(env, input.mouse) : NativeKeyInputToJs(env, input.key);
        napi_set_element(env, array, index++, object);
    }
    return array;
}

static napi_value TakeNativeMouseEvents(napi_env env, napi_callback_info info) {
    (void)info;
    return TakeLegacyNativeEvents(env, NativeInputKind::Mouse);
}

static napi_value TakeNativeKeyEvents(napi_env env, napi_callback_info info) {
    (void)info;
    return TakeLegacyNativeEvents(env, NativeInputKind::Key);
}

static napi_value GetHardwareKeyStateForJs(napi_env env, napi_callback_info info) {
    (void)info;
    const HardwareKeyState state = GetHardwareKeyState();
    napi_value object;
    napi_create_object(env, &object);
    napi_value valid;
    napi_get_boolean(env, state.valid, &valid);
    napi_set_named_property(env, object, "valid", valid);
    napi_value modifierMask;
    napi_create_int32(env, state.modifierMask, &modifierMask);
    napi_set_named_property(env, object, "modifierMask", modifierMask);
    napi_value capsLockOn;
    napi_get_boolean(env, state.capsLockOn, &capsLockOn);
    napi_set_named_property(env, object, "capsLockOn", capsLockOn);
    napi_value capsLockValid;
    napi_get_boolean(env, state.capsLockValid, &capsLockValid);
    napi_set_named_property(env, object, "capsLockValid", capsLockValid);
    return object;
}

// ===== Module Registration =====

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    TryRegisterNativeInput(env, exports);
    static std::once_flag initialized;
    std::call_once(initialized, []() {
    Config::instance().load();
    // Always subscribe to the controlled device's real cursor. The local
    // pointer preference only controls HarmonyOS' own physical mouse pointer.
    rust_set_remote_cursor_visible(1);
    rust_set_frame_callback(OnRustVideoFrame);
    rust_set_event_callback(OnRustEvent);
    rust_set_audio_callbacks(OnRustAudioStart, OnRustAudioStop, OnRustAudioFrame);
    VideoDecoderCapabilities decoderCapabilities = VideoRender::instance().decoderCapabilities();
    rust_set_video_codec_support(decoderCapabilities.h264 ? 1 : 0,
                                 decoderCapabilities.vp9 ? 1 : 0,
                                 decoderCapabilities.vp8 ? 1 : 0,
                                 decoderCapabilities.av1 ? 1 : 0,
                                 decoderCapabilities.h265 ? 1 : 0);
    DiagnosticLog::instance().append("I", "native", "module_initialized");
    });

    napi_property_descriptor desc[] = {
        {"connect", nullptr, Connect, nullptr, nullptr, nullptr, napi_default, nullptr},
#ifdef SESAME_PC_OBSERVER
        {"validPcTarget", nullptr, ValidPcTarget, nullptr, nullptr, nullptr, napi_default, nullptr},
#endif
        {"initializeDiagnosticLog", nullptr, InitializeDiagnosticLog, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setDiagnosticLogEnabled", nullptr, SetDiagnosticLogEnabled, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"appendDiagnosticLog", nullptr, AppendDiagnosticLog, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getDiagnosticLog", nullptr, GetDiagnosticLog, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"beginFeedbackLog", nullptr, BeginFeedbackLog, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"feedbackLogRemaining", nullptr, FeedbackLogRemaining, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"finishFeedbackLog", nullptr, FinishFeedbackLog, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"discardFeedbackLog", nullptr, DiscardFeedbackLog, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"clearDiagnosticLog", nullptr, ClearDiagnosticLog, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setPerformancePreset", nullptr, SetPerformancePreset, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setGameMode", nullptr, SetGameMode, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setHighPerformance", nullptr, SetHighPerformance, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"startGamepadMonitor", nullptr, StartGamepadMonitor, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stopGamepadMonitor", nullptr, StopGamepadMonitor, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takeGamepadEvents", nullptr, TakeGamepadEvents, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setGameFps", nullptr, SetGameFps, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setPrivacyMode", nullptr, SetPrivacyMode, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getPrivacyModeState", nullptr, GetPrivacyModeState, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"disconnect", nullptr, Disconnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendKeyEvent", nullptr, SendKeyEvent, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendPrintableShortcutKey", nullptr, SendPrintableShortcutKey, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendCtrlAltDel", nullptr, SendCtrlAltDel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"canSendCtrlAltDel", nullptr, CanSendCtrlAltDel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendPhysicalKeyEvent", nullptr, SendPhysicalKeyEvent, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getInputCapabilities", nullptr, GetInputCapabilities, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setInputModes", nullptr, SetInputModes, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendMouseRelative", nullptr, SendMouseRelative, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendText", nullptr, SendText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendImeEdit", nullptr, SendImeEdit, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"send2FA", nullptr, Send2FA, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"submitPeerPassword", nullptr, SubmitPeerPassword, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"peerPasswordAccepted", nullptr, PeerPasswordAccepted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"verifiedRouteProof", nullptr, VerifiedRouteProof, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getEnableTrustedDevices", nullptr, GetEnableTrustedDevices, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takeTrustedDeviceNotice", nullptr, TakeTrustedDeviceNotice, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendMouseEvent", nullptr, SendMouseEvent, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendMouseWheel", nullptr, SendMouseWheel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendMobileAction", nullptr, SendMobileAction, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isPeerAndroid", nullptr, IsPeerAndroid, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getDisplayCount", nullptr, GetDisplayCount, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getCurrentDisplay", nullptr, GetCurrentDisplay, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getDisplayControls", nullptr, GetDisplayControls, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestDisplayResolution", nullptr, RequestDisplayResolution, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"confirmDisplayResolution", nullptr, ConfirmDisplayResolution, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"addVirtualDisplay", nullptr, AddVirtualDisplay, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getRemoteCursorPosition", nullptr, GetRemoteCursorPosition, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getRemoteCursorData", nullptr, GetRemoteCursorData, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"switchDisplay", nullptr, SwitchDisplay, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"refreshVideo", nullptr, RefreshVideo, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"restartVideoDecoder", nullptr, RestartVideoDecoder, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setRemoteAudioEnabled", nullptr, SetRemoteAudioEnabled, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isRemoteAudioActive", nullptr, IsRemoteAudioActive, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setBackgroundVideoMode", nullptr, SetBackgroundVideoMode, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"fallbackVideoToVp9", nullptr, FallbackVideoToVp9, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getPeerList", nullptr, GetPeerList, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"queryPeerOnlineStates", nullptr, QueryPeerOnlineStates, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takePeerOnlineStates", nullptr, TakePeerOnlineStates, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getConnectionStatus", nullptr, GetConnectionStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getConnectionRoute", nullptr, GetConnectionRoute, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getConnectionTransport", nullptr, GetConnectionTransport, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getLastConnectionError", nullptr, GetLastConnectionError, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getDeviceName", nullptr, GetDeviceName, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getClipboardText", nullptr, GetClipboardText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setClipboardText", nullptr, SetClipboardText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendClipboardText", nullptr, SendClipboardText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getClipboardSendAgeMs", nullptr, GetClipboardSendAgeMs, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendChatMessage", nullptr, SendChatMessage, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takeChatMessages", nullptr, TakeChatMessages, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestVoiceCall", nullptr, RequestVoiceCall, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getVoiceCallState", nullptr, VoiceCallState, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"endVoiceCall", nullptr, EndVoiceCall, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"startVoiceCapture", nullptr, StartVoiceCapture, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stopVoiceCapture", nullptr, StopVoiceCapture, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestRemoteDirectory", nullptr, RequestRemoteDirectory, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takeRemoteDirectoryResult", nullptr, TakeRemoteDirectoryResult, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"startFileUpload", nullptr, StartFileUpload, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"remoteFileOperation", nullptr, RemoteFileOperation, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takeFileOperationResult", nullptr, TakeFileOperationResult, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancelFileOperation", nullptr, CancelFileOperation, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"startRecording", nullptr, StartRecording, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stopRecording", nullptr, StopRecording, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getRecordingStatus", nullptr, GetRecordingStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"startFileDownloadBatch", nullptr, StartFileDownloadBatch, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getFileTransferStatus", nullptr, GetFileTransferStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancelFileTransfer", nullptr, CancelFileTransfer, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takeRemoteClipboardText", nullptr, TakeRemoteClipboardText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setClipboardWake", nullptr, SetClipboardWake, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"fileClipboardCommand", nullptr, FileClipboardCommand, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"fileClipboardStatus", nullptr, FileClipboardStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setApiAccountContext", nullptr, SetApiAccountContext, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"oidcProxy", nullptr, oidc_proxy::Start, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancelOidcProxy", nullptr, oidc_proxy::Cancel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"peerPreflight", nullptr, peer_preflight::Start, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancelPeerPreflight", nullptr, peer_preflight::Cancel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setOption", nullptr, SetOption, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setServerConfig", nullptr, SetServerConfig, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"commitCloudRestore", nullptr, CommitCloudRestore, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getOption", nullptr, GetOption, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getAllOptions", nullptr, GetAllOptions, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"testIfValidServer", nullptr, TestIfValidServer, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isUsingPublicServer", nullptr, IsUsingPublicServer, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getVideoFrame", nullptr, GetVideoFrame, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setHdrDisplayFormats", nullptr, SetHdrDisplayFormats, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setSurfaceId", nullptr, SetSurfaceId, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isSecondaryDisplaySupported", nullptr, IsSecondaryDisplaySupported, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"startSecondaryDisplay", nullptr, StartSecondaryDisplay, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stopSecondaryDisplay", nullptr, StopSecondaryDisplay, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"releaseSecondaryButtons", nullptr, ReleaseSecondaryButtons, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getSecondaryDisplayState", nullptr, GetSecondaryDisplayState, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendSecondaryPointer", nullptr, SendSecondaryPointer, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setSecondaryKeyboardFocus", nullptr, SetSecondaryKeyboardFocus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"queueSecondaryKey", nullptr, QueueSecondaryKey, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendSecondaryWheel", nullptr, SendSecondaryWheel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"prepareSurfaceRebind", nullptr, PrepareSurfaceRebind, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rebindSurface", nullptr, RebindSurface, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takeNativeInputEvents", nullptr, TakeNativeInputEvents, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takeNativeMouseEvents", nullptr, TakeNativeMouseEvents, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"takeNativeKeyEvents", nullptr, TakeNativeKeyEvents, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getHardwareKeyState", nullptr, GetHardwareKeyStateForJs, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module rustdeskModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "entry",
    .nm_priv = ((void*)0),
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterRustDeskModule(void) {
    napi_module_register(&rustdeskModule);
}
