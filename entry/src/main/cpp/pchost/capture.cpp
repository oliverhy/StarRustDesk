#include <napi/native_api.h>
#include <hilog/log.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_videoencoder.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avscreen_capture.h>
#include <native_window/external_window.h>
#include <window_manager/oh_display_manager.h>
#include <window_manager/oh_window.h>
#include <arpa/inet.h>
#include "system_input.h"
#include "playback.h"
#if SESAME_DESKTOP_MODE == 2
#include <accesstoken/ability_access_control.h>
#endif
#include <vector>
#include <sys/statvfs.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <mutex>
#include <thread>

extern "C" {
struct PadSnapshot {
    int32_t enabled, visiblePointer, x, y, moves, down, up, wheel;
    int32_t keyDown, keyUp, buttons, keys, releasedBatches, releasedKeys, releasedButtons, stopReason;
};
uint64_t slh_begin(uint32_t local, uint32_t broker, uint16_t port, uint32_t peer);
int64_t slh_fixed(const char*, const char*, const char*, uint32_t, uint32_t, uint32_t, const char*);
int32_t slh_route(uint64_t);
int32_t slh_relay_history(uint64_t);
int32_t slh_access(uint64_t);
int32_t slh_admission(uint64_t);
bool slh_accept_click(uint64_t);
bool slh_view_only(uint64_t);
uint64_t slh_files(uint64_t, uint32_t);
bool slh_allow_files(uint64_t, const char*, uint64_t, size_t, const char* const*, const int32_t*);
int32_t slh_state(uint64_t);
int32_t slh_progress(uint64_t);
int32_t slh_trust_result(uint64_t);
bool slh_trusted_control(uint64_t);
int32_t slh_peer_tail(uint64_t);
int32_t slh_failure(uint64_t);
uint64_t slh_sent(uint64_t);
int32_t slh_stream_stat(uint64_t, int32_t);
uint8_t slh_media(uint64_t, int32_t);
uint64_t slh_audio_generation(uint64_t);
void slh_opus(uint64_t, uint64_t, const uint8_t*, size_t);
size_t slh_text(uint64_t, uint8_t*, size_t, bool);
bool slh_input_enable(uint64_t, int32_t, int32_t, int32_t, int32_t, bool, bool (*)(int32_t, int32_t, int32_t, int32_t));
bool slh_desktop_enable(uint64_t, int32_t, int32_t, bool (*)(int32_t, int32_t, int32_t, int32_t));
void slh_input_pump(uint64_t, bool, bool);
void slh_input_disable(uint64_t, int32_t);
void slh_input_snapshot(uint64_t, PadSnapshot*);
bool slh_take_idr_request(uint64_t);
bool slh_pairing(uint64_t, uint8_t*, uint8_t*);
bool slh_broker_key(uint64_t, uint8_t*);
bool slh_begin_chooser(uint64_t);
bool slh_capture_granted(uint64_t, int32_t, int32_t);
void slh_revoke(uint64_t, int32_t);
bool slh_offer_frame(uint64_t, const uint8_t*, size_t, uint32_t, int64_t);
}

namespace {
constexpr int STOP_LOCAL = 30;
constexpr int STOP_SYSTEM = 31;
constexpr int STOP_WRONG_SCREEN = 32;
constexpr int STOP_CAPTURE_ERROR = 33;
constexpr int STOP_BACKGROUND = 34;
constexpr int STOP_NO_VIDEO = 35;
constexpr int STOP_GEOMETRY = 36;
constexpr int STOP_ENCODER_ERROR = 37;
constexpr int STOP_PAGE_REMOVED = 38;
constexpr int STOP_WINDOW_DESTROYED = 39;
constexpr int STOP_ABILITY_DESTROYED = 40;
constexpr int STOP_SCREEN_PERMISSION = 41;
constexpr int STOP_SCREEN_INACTIVE = 42;
constexpr int CHOOSER = 3;
constexpr int GRANTED = 4;
constexpr int STREAMING = 5;
constexpr int TERMINAL = 6;
constexpr int FRAME_RATE = 24;

using Clock = std::chrono::steady_clock;
std::mutex operations;
std::mutex sessionMutex;
uint64_t active = 0;
// Set only when the local opt-in flow has obtained its visible OS background
// task and observed this main window minimized. Never restored on process start.
int32_t standbyWindow = 0;
// Accessed only under operations. A frozen ArkUI timer must not keep a
// desktop capture alive after the screen stops being monitored.
Clock::time_point lastPresence{};
bool PresenceFresh();

bool MinimizedWithGrants(int32_t id)
{
    // UI thread only: the native window API may synchronously use the
    // window's event loop. Never wait for that loop from Watch or a codec
    // callback while holding operations/sessionMutex.
    bool shown = true;
    return SESAME_DESKTOP_MODE == 2 && id > 0 && HasScreenPermission() && HasControlPermission() &&
        OH_WindowManager_IsWindowShown(id, &shown) == 0 && !shown;
}

bool TrustedStandby()
{
    return standbyWindow && PresenceFresh() && slh_access(active) == 3 &&
        slh_trust_result(active) == 5 && slh_trusted_control(active) && MinimizedWithGrants(standbyWindow);
}
OH_AVScreenCapture* capture = nullptr;
PcPlayback playback;
constexpr int TEXT = 1;
constexpr int AUDIO = 2;
bool HasPastePermission()
{
#if SESAME_DESKTOP_MODE == 2
    return OH_AT_CheckSelfPermission("ohos.permission.READ_PASTEBOARD");
#else
    return false;
#endif
}
OH_AVCodec* encoder = nullptr;
OHNativeWindow* surface = nullptr;

struct Source {
    uint64_t epoch = 0;
    uint64_t primary = 0;
    bool started = false;
    bool selected = false;
    bool approved = false;
    int32_t width = 0;
    int32_t height = 0;
    int32_t nativeW = 0;
    int32_t nativeH = 0;
    int32_t error = 0;
    bool waitForForeground = false;
    int32_t standby = 0;
    bool frameRateApplied = false;
};
Source source;

uint64_t Epoch(void* cookie)
{
    return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(cookie));
}

void Stage(const char* stage, int32_t reason, uint64_t epoch)
{
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x3331, "SesameLanHost",
        "stage=%{public}s reason=%{public}d sent=%{public}llu run=%{public}llu",
        stage, reason, static_cast<unsigned long long>(slh_sent(epoch)),
        static_cast<unsigned long long>(epoch));
}

void InputSummary(uint64_t epoch)
{
    PadSnapshot p{};
    slh_input_snapshot(epoch, &p);
    if (p.stopReason == 0) return;
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x3331, "SesameLanHost",
        "stage=input_stopped reason=%{public}d run=%{public}llu moves=%{public}d mouse_down=%{public}d "
        "mouse_up=%{public}d key_down=%{public}d key_up=%{public}d "
        "released_keys=%{public}d released_buttons=%{public}d held_keys=%{public}d held_buttons=%{public}d",
        p.stopReason, static_cast<unsigned long long>(epoch), p.moves, p.down, p.up, p.keyDown, p.keyUp,
        p.releasedKeys, p.releasedButtons, p.keys, p.buttons);
}

void TryGrantLocked(bool checkedStandby = false)
{
    if (source.waitForForeground || !source.started || !source.selected ||
        !source.frameRateApplied || source.approved) return;
    // In standby the OS callback only records STARTED. The next UI heartbeat
    // performs a fresh window and trust check before allowing the first frame.
    if (source.standby && !checkedStandby) return;
    if (!HasScreenPermission() || (source.standby && !HasControlPermission())) {
        slh_revoke(source.epoch, STOP_SCREEN_PERMISSION);
        return;
    }
    source.approved = slh_capture_granted(source.epoch, source.width, source.height);
    if (source.approved) Stage("primary_granted", 0, source.epoch);
}

void OnCaptureState(OH_AVScreenCapture*, OH_AVScreenCaptureStateCode state, void* cookie)
{
    const auto epoch = Epoch(cookie);
    std::lock_guard guard(sessionMutex);
    if (source.epoch != epoch) return;
    Stage("system_capture_state", state, epoch);
    switch (state) {
        case OH_SCREEN_CAPTURE_STATE_STARTED:
            source.started = true;
            TryGrantLocked();
            break;
        case OH_SCREEN_CAPTURE_STATE_CANCELED:
        case OH_SCREEN_CAPTURE_STATE_STOPPED_BY_USER:
        case OH_SCREEN_CAPTURE_STATE_INTERRUPTED_BY_OTHER:
        case OH_SCREEN_CAPTURE_STATE_STOPPED_BY_CALL:
        case OH_SCREEN_CAPTURE_STATE_ENTER_PRIVATE_SCENE:
        case OH_SCREEN_CAPTURE_STATE_STOPPED_BY_USER_SWITCHES:
        case OH_SCREEN_CAPTURE_STATE_PAUSED_BY_USER:
        case OH_SCREEN_CAPTURE_STATE_PAUSED_BY_APP:
            source.approved = false;
            slh_revoke(epoch, STOP_SYSTEM);
            Stage("system_stop", state, epoch);
            break;
        default:
            break;
    }
}

void OnSelected(OH_AVScreenCapture*, uint64_t display, void* cookie)
{
    const auto epoch = Epoch(cookie);
    std::lock_guard guard(sessionMutex);
    if (source.epoch != epoch) return;
    if (display != source.primary) {
        source.approved = false;
        slh_revoke(epoch, STOP_WRONG_SCREEN);
        Stage("wrong_display", 0, epoch);
        return;
    }
    source.selected = true;
    TryGrantLocked();
}

void NativeError(uint64_t epoch, int32_t reason, int32_t error)
{
    std::lock_guard guard(sessionMutex);
    if (source.epoch != epoch) return;
    source.error = error;
    source.approved = false;
    slh_revoke(epoch, reason);
    Stage("native_error", error, epoch);
}

void OnCaptureError(OH_AVScreenCapture*, int32_t error, void* cookie)
{
    NativeError(Epoch(cookie), STOP_CAPTURE_ERROR, error);
}

void OnSelection(OH_AVScreenCapture*, OH_AVScreenCapture_UserSelectionInfo* info, void* cookie)
{
    int32_t type = -1;
    uint64_t display = 0;
    if (!info || OH_AVScreenCapture_GetCaptureTypeSelected(info, &type) != AV_SCREEN_CAPTURE_ERR_OK ||
        type != 0 || OH_AVScreenCapture_GetDisplayIdSelected(info, &display) != AV_SCREEN_CAPTURE_ERR_OK) {
        slh_revoke(Epoch(cookie), STOP_WRONG_SCREEN);
        return;
    }
    OnSelected(nullptr, display, cookie);
}

void OnCodecError(OH_AVCodec*, int32_t error, void* cookie)
{
    NativeError(Epoch(cookie), STOP_ENCODER_ERROR, error);
}

void OnCodecFormat(OH_AVCodec*, OH_AVFormat*, void*) {}
void OnInput(OH_AVCodec*, uint32_t, OH_AVBuffer*, void*) {}

void OnOutput(OH_AVCodec* codec, uint32_t index, OH_AVBuffer* buffer, void* cookie)
{
    const auto epoch = Epoch(cookie);
    bool granted = false;
    {
        std::lock_guard guard(sessionMutex);
        granted = source.epoch == epoch && source.approved;
    }
    if (buffer && (granted || slh_state(epoch) == CHOOSER)) {
        OH_AVCodecBufferAttr attr{};
        auto* bytes = OH_AVBuffer_GetAddr(buffer);
        const auto cap = OH_AVBuffer_GetCapacity(buffer);
        if (OH_AVBuffer_GetBufferAttr(buffer, &attr) == AV_ERR_OK) {
            const bool config = (attr.flags & AVCODEC_BUFFER_FLAGS_CODEC_DATA) != 0;
            if (attr.size > 0 && (granted || config)) {
                if (bytes && attr.offset >= 0 && cap >= attr.offset && attr.size <= cap - attr.offset) {
                    slh_offer_frame(epoch, bytes + attr.offset, static_cast<size_t>(attr.size),
                        config ? 8u : 0u, attr.pts);
                } else {
                    NativeError(epoch, STOP_ENCODER_ERROR, -2);
                }
            }
        } else if (granted) {
            NativeError(epoch, STOP_ENCODER_ERROR, -3);
        }
    }
    OH_VideoEncoder_FreeOutputBuffer(codec, index);
}

void OnPlayback(OH_AVScreenCapture*, OH_AVBuffer* buffer, OH_AVScreenCaptureBufferType kind,
    int64_t, void* cookie)
{
    // Do not acquire, encode or forward microphone/other buffer types.
    if (!buffer || kind != OH_SCREEN_CAPTURE_BUFFERTYPE_AUDIO_INNER) return;
    const auto epoch = Epoch(cookie);
    const auto generation = slh_audio_generation(epoch);
    if (!generation) {
        playback.mute(epoch);
        return;
    }
    OH_AVCodecBufferAttr attr{};
    auto* bytes = OH_AVBuffer_GetAddr(buffer);
    const auto cap = OH_AVBuffer_GetCapacity(buffer);
    if (!bytes || OH_AVBuffer_GetBufferAttr(buffer, &attr) != AV_ERR_OK ||
        attr.offset < 0 || attr.size <= 0 || attr.offset > cap || attr.size > cap - attr.offset) return;
    playback.feed(epoch, generation, bytes + attr.offset, static_cast<size_t>(attr.size), slh_opus);
}

void ReleaseResources()
{
    playback.stop();
    {
        std::lock_guard guard(sessionMutex);
        source.approved = false;
        source.epoch = 0;
    }
    if (capture) {
        OH_AVScreenCapture_StopScreenCapture(capture);
        OH_AVScreenCapture_Release(capture);
        capture = nullptr;
    }
    if (encoder) {
        OH_VideoEncoder_Stop(encoder);
        if (surface) {
            OH_NativeWindow_DestroyNativeWindow(surface);
            surface = nullptr;
        }
        OH_VideoEncoder_Destroy(encoder);
        encoder = nullptr;
    }
}

void RequestIdr()
{
    auto* options = OH_AVFormat_Create();
    if (!options) return;
    OH_AVFormat_SetIntValue(options, OH_MD_KEY_REQUEST_I_FRAME, 1);
    OH_VideoEncoder_SetParameter(encoder, options);
    OH_AVFormat_Destroy(options);
}

struct VideoProfile {
    int fps;
    int64_t bitrate;
};

// Start a relay conservatively; raise the rate only on authenticated feedback.
// Direct and local sessions retain their original encoder parameters.
VideoProfile ProfileFor(bool relay, int tier)
{
    if (!relay) return {FRAME_RATE, 2'000'000};
    switch (tier) {
        case 1: return {10, 144'000};
        case 2: return {16, 384'000};
        case 3: return {FRAME_RATE, 960'000};
        default: return {6, 48'000};
    }
}

// Watch owns operations, so capture cannot be released here. Do not call the
// capture API from an OS callback or while holding sessionMutex.
void ApplyInitialCaptureRate(uint64_t epoch, bool relay)
{
    {
        std::lock_guard guard(sessionMutex);
        if (source.epoch != epoch || !source.started || source.frameRateApplied) return;
    }
    const auto mode = ProfileFor(relay, 0);
    const int result = OH_AVScreenCapture_SetMaxVideoFrameRate(capture, mode.fps);
    Stage("capture_fps_cap", result, epoch);
    std::lock_guard guard(sessionMutex);
    if (source.epoch != epoch || slh_state(epoch) != CHOOSER) return;
    // Hardware without a capture cap can still use the sender's relay window.
    source.frameRateApplied = true;
    TryGrantLocked();
}

void DeliverySummary(uint64_t epoch)
{
    OH_LOG_Print(LOG_APP, LOG_INFO, 0x3331, "SesameLanHost",
        "delivery first_bytes=%{public}d probes=%{public}d echoes=%{public}d rtt_ms=%{public}d "
        "peak_ms=%{public}d tier=%{public}d full=%{public}d fault=%{public}d",
        slh_stream_stat(epoch, 0), slh_stream_stat(epoch, 1), slh_stream_stat(epoch, 2),
        slh_stream_stat(epoch, 3), slh_stream_stat(epoch, 4), slh_stream_stat(epoch, 5),
        slh_stream_stat(epoch, 6), slh_stream_stat(epoch, 7));
}

bool AdjustRelay(uint64_t epoch, int tier)
{
    const auto mode = ProfileFor(true, tier);
    auto* opts = OH_AVFormat_Create();
    if (!opts) return false;
    OH_AVFormat_SetLongValue(opts, OH_MD_KEY_BITRATE, mode.bitrate);
    OH_AVFormat_SetDoubleValue(opts, OH_MD_KEY_FRAME_RATE, static_cast<double>(mode.fps));
    const int rc = OH_VideoEncoder_SetParameter(encoder, opts);
    OH_AVFormat_Destroy(opts);
    if (rc) {
        Stage("relay_encoder_rate_error", rc, epoch);
        return false;
    }
    const int cap = OH_AVScreenCapture_SetMaxVideoFrameRate(capture, mode.fps);
    if (cap) Stage("relay_capture_rate_error", cap, epoch);
    Stage("relay_encoder_tier", tier, epoch);
    return true;
}

void Watch(uint64_t epoch)
{
    int lastProgress = 0;
    int lastRoute = 0;
    auto nextWaitingReport = Clock::now() + std::chrono::seconds(30);
    bool trustLogged = false;
    auto videoDeadline = Clock::time_point::max();
    bool requested = false;
    bool firstFrame = false;
    int appliedTier = 0;
    auto nextAdjustment = Clock::time_point{};
    auto nextDeliveryReport = Clock::time_point{};
    auto streamingSince = Clock::time_point{};
    auto nextStreamReport = Clock::time_point{};
    auto lastIdr = Clock::time_point::min();
    for (;;) {
        std::this_thread::sleep_for(std::chrono::milliseconds(150));
        std::lock_guard op(operations);
        if (active != epoch) return;
        const int state = slh_state(epoch);
        const int progress = slh_progress(epoch);
        const int route = slh_route(epoch);
        if (route && route != lastRoute) {
            Stage("transport", route, epoch);
            if (route == 4) {
                // 1/2: recent TCP/UDP candidate; 4/8: respective explicit failure.
                // This never contains the remote endpoint or any account data.
                Stage("relay_history", slh_relay_history(epoch), epoch);
                // 1 request, 2 forced, 3 NAT, 4 WebRTC, 5 reserved port,
                // 6 unverified source address, 7 local-address request.
                Stage("last_relay_offer", slh_stream_stat(epoch, 9), epoch);
            }
            lastRoute = route;
        }
        if (!trustLogged) {
            const int trust = slh_trust_result(epoch);
            if (trust) {
                Stage("trusted_check", trust, epoch);
                trustLogged = true;
            }
        }
        if (progress && progress != lastProgress && state == 1) {
            Stage("pairing_phase", progress, epoch);
            lastProgress = progress;
        }
        if (state >= TERMINAL || state == 0) {
            CancelSystemInput(epoch);
            ReleaseResources();
            DeliverySummary(epoch);
            InputSummary(epoch);
            Stage("stopped", slh_failure(epoch), epoch);
            return;
        }
        if (standbyWindow && (!HasScreenPermission() || !HasControlPermission() ||
            Clock::now() - lastPresence >= std::chrono::milliseconds(1000) ||
            (state >= CHOOSER && !slh_trusted_control(epoch)))) {
            slh_revoke(epoch, STOP_SCREEN_INACTIVE);
            CancelSystemInput(epoch);
            Stage("standby_guard_stop", STOP_SCREEN_INACTIVE, epoch);
            continue;
        }
        if (standbyWindow && state == 1 && progress == 17 && Clock::now() >= nextWaitingReport) {
            Stage("standby_waiting", progress, epoch);
            nextWaitingReport = Clock::now() + std::chrono::seconds(60);
        }
        if (state >= CHOOSER && !HasScreenPermission()) {
            slh_revoke(epoch, STOP_SCREEN_PERMISSION);
            Stage("screen_permission_revoked", STOP_SCREEN_PERMISSION, epoch);
            continue;
        }
        if (state == STREAMING && (slh_media(epoch, -2) & TEXT) && !HasPastePermission()) {
            slh_media(epoch, AUDIO);
            Stage("clipboard_revoked", 0, epoch);
        }
        if (state == CHOOSER && capture) ApplyInitialCaptureRate(epoch, route == 4);
        if (state != GRANTED && state != STREAMING) continue;
        if (SESAME_DESKTOP_MODE != 0 && state == STREAMING) {
            const auto now = Clock::now();
            if (streamingSince == Clock::time_point{}) {
                streamingSince = now;
                nextStreamReport = now + std::chrono::seconds(30);
            }
            if (now - std::max(lastPresence, streamingSince) > std::chrono::milliseconds(1600)) {
                slh_revoke(epoch, STOP_SCREEN_INACTIVE);
                CancelSystemInput(epoch);
                Stage("desktop_monitor_lost", STOP_SCREEN_INACTIVE, epoch);
                continue;
            }
        }
        if (slh_files(epoch, 0)) continue; // No capture, geometry, IDR or desktop grant in file sessions.
        if (DesktopGrantExpired(epoch)) {
            slh_input_disable(epoch, 58);
            CancelSystemInput(epoch);
            if (standbyWindow) slh_revoke(epoch, 58);
            Stage("desktop_lease_ended", 58, epoch);
        } else if (SESAME_DESKTOP_MODE != 0 && state == STREAMING && Clock::now() >= nextStreamReport) {
            PadSnapshot p{};
            slh_input_snapshot(epoch, &p);
            // Session state and frame count only; never log individual input.
            Stage(standbyWindow ? "standby_streaming" : "attended_streaming", p.enabled, epoch);
            nextStreamReport = Clock::now() + std::chrono::seconds(30);
        }
        const auto clockNow = Clock::now();
        if (route == 4 && encoder && capture && clockNow >= nextAdjustment) {
            const int tier = slh_stream_stat(epoch, 5);
            if (tier != appliedTier) {
                const bool changed = AdjustRelay(epoch, tier);
                if (changed) appliedTier = tier;
                nextAdjustment = clockNow + std::chrono::seconds(changed ? 1 : 5);
            }
        }
        if (!requested && encoder) {
            requested = true;
            videoDeadline = clockNow + std::chrono::seconds(6);
            nextDeliveryReport = clockNow + std::chrono::seconds(2);
            // The first encoder IDR may already have been sent. Do not put a
            // second large IDR immediately behind it on a slow link.
            if (slh_sent(epoch) == 0 && slh_stream_stat(epoch, 8) == 0) RequestIdr();
            lastIdr = clockNow;
        } else if (encoder && clockNow - lastIdr >= std::chrono::milliseconds(450) &&
            slh_take_idr_request(epoch)) {
            RequestIdr();
            lastIdr = Clock::now();
            Stage("idr_recovery", 0, epoch);
        }
        uint64_t primary = 0;
        int32_t w = 0;
        int32_t h = 0;
        bool unchanged = false;
        if (OH_NativeDisplayManager_GetDefaultDisplayId(&primary) == 0 &&
            OH_NativeDisplayManager_GetDefaultDisplayWidth(&w) == 0 &&
            OH_NativeDisplayManager_GetDefaultDisplayHeight(&h) == 0) {
            std::lock_guard stateGuard(sessionMutex);
            unchanged = primary == source.primary && w == source.nativeW && h == source.nativeH;
        }
        if (!unchanged) {
            slh_revoke(epoch, STOP_GEOMETRY);
            continue;
        }
        if (requested && clockNow >= nextDeliveryReport) {
            DeliverySummary(epoch);
            nextDeliveryReport = clockNow + std::chrono::seconds(15);
        }
        if (!firstFrame && slh_sent(epoch) > 0) {
            firstFrame = true;
            Stage("first_h264_sent", 0, epoch);
        } else if (!firstFrame && Clock::now() > videoDeadline) {
            slh_revoke(epoch, STOP_NO_VIDEO);
        }
    }
}

int32_t ConfigureCapture(uint64_t epoch, int channels)
{
    uint64_t primary = 0;
    int32_t width = 0;
    int32_t height = 0;
    if (OH_NativeDisplayManager_GetDefaultDisplayId(&primary) != 0 ||
        OH_NativeDisplayManager_GetDefaultDisplayWidth(&width) != 0 ||
        OH_NativeDisplayManager_GetDefaultDisplayHeight(&height) != 0 ||
        width < 16 || height < 16) return -11;
    const bool relay = slh_route(epoch) == 4;
    const auto mode = ProfileFor(relay, 0);
    const auto factor = std::min(1.0, (relay ? 768.0 : 1280.0) / std::max(width, height));
    const auto w = static_cast<int32_t>(width * factor) & ~1;
    const auto h = static_cast<int32_t>(height * factor) & ~1;
    if (w < 16 || h < 16) return -12;
    {
        std::lock_guard lock(sessionMutex);
        source = {epoch, primary, false, false, false, w, h, width, height, 0};
        source.standby = standbyWindow;
        // In this mode the source is explicitly bound to the primary display.
        // Wait for STARTED from the OS regardless of the selection strategy.
        source.selected = standbyWindow != 0;
    }
    auto* cookie = reinterpret_cast<void*>(static_cast<uintptr_t>(epoch));
    encoder = OH_VideoEncoder_CreateByMime("video/avc");
    if (!encoder) return -13;
    auto* format = OH_AVFormat_Create();
    if (!format) return -14;
    OH_AVFormat_SetIntValue(format, OH_MD_KEY_WIDTH, w);
    OH_AVFormat_SetIntValue(format, OH_MD_KEY_HEIGHT, h);
    OH_AVFormat_SetIntValue(format, OH_MD_KEY_PIXEL_FORMAT, AV_PIXEL_FORMAT_SURFACE_FORMAT);
    OH_AVFormat_SetDoubleValue(format, OH_MD_KEY_FRAME_RATE, static_cast<double>(mode.fps));
    OH_AVFormat_SetLongValue(format, OH_MD_KEY_BITRATE, mode.bitrate);
    OH_AVFormat_SetIntValue(format, OH_MD_KEY_VIDEO_ENCODE_BITRATE_MODE, BITRATE_MODE_CBR);
    OH_AVFormat_SetIntValue(format, OH_MD_KEY_I_FRAME_INTERVAL, relay ? 4000 : 1000);
    auto err = OH_VideoEncoder_Configure(encoder, format);
    OH_AVFormat_Destroy(format);
    if (!err) err = OH_VideoEncoder_GetSurface(encoder, &surface);
    if (!err && !surface) return -15;
    if (!err) err = OH_VideoEncoder_RegisterCallback(encoder,
        {OnCodecError, OnCodecFormat, OnInput, OnOutput}, cookie);
    if (!err) err = OH_VideoEncoder_Prepare(encoder);
    if (!err) err = OH_VideoEncoder_Start(encoder);
    if (err) return 1000 + err;
    capture = OH_AVScreenCapture_Create();
    if (!capture) return -16;
    OH_AVScreenCaptureConfig config{};
    config.captureMode = OH_CAPTURE_SPECIFIED_SCREEN;
    config.dataType = OH_ORIGINAL_STREAM;
    config.videoInfo.videoCapInfo.displayId = primary;
    config.videoInfo.videoCapInfo.videoFrameWidth = w;
    config.videoInfo.videoCapInfo.videoFrameHeight = h;
    config.videoInfo.videoCapInfo.videoSource = OH_VIDEO_SOURCE_SURFACE_RGBA;
    int32_t result = OH_AVScreenCapture_SetStateCallback(capture, OnCaptureState, cookie);
    if (!result) result = OH_AVScreenCapture_SetErrorCallback(capture, OnCaptureError, cookie);
    if (!result && SESAME_DESKTOP_MODE != 0) {
        // Attended sessions always keep the explicit local screen picker.
        auto* strategy = OH_AVScreenCapture_CreateCaptureStrategy();
        if (!strategy) return -18;
        result = OH_AVScreenCapture_StrategyForPickerPopUp(strategy, standbyWindow == 0);
        if (!result) result = OH_AVScreenCapture_SetCaptureStrategy(capture, strategy);
        OH_AVScreenCapture_ReleaseCaptureStrategy(strategy);
        if (!result && !standbyWindow) result = OH_AVScreenCapture_SetSelectionCallback(capture, OnSelection, cookie);
        if (!result && standbyWindow) result = OH_AVScreenCapture_SetDisplayCallback(capture, OnSelected, cookie);
    } else if (!result) {
        result = OH_AVScreenCapture_SetDisplayCallback(capture, OnSelected, cookie);
    }
    if (!result && (channels & AUDIO)) {
        config.audioInfo.innerCapInfo = {48000, 2, OH_ALL_PLAYBACK};
        if (!playback.start(epoch)) return -20;
        result = OH_AVScreenCapture_SetDataCallback(capture, OnPlayback, cookie);
    }
    if (!result) result = OH_AVScreenCapture_Init(capture, config);
    if (!result) result = OH_AVScreenCapture_SetMicrophoneEnabled(capture, false);
    if (!result && standbyWindow && !TrustedStandby()) return -19;
    if (!result && slh_state(epoch) != CHOOSER) result = -17;
    if (!result) result = OH_AVScreenCapture_StartScreenCaptureWithSurface(capture, surface);
    return result;
}

napi_value SetNum(napi_env env, napi_value obj, const char* key, int64_t value)
{
    napi_value v;
    napi_create_int64(env, value, &v);
    napi_set_named_property(env, obj, key, v);
    return v;
}

void SetText(napi_env env, napi_value obj, const char* key, const char* value)
{
    napi_value v;
    napi_create_string_utf8(env, value, NAPI_AUTO_LENGTH, &v);
    napi_set_named_property(env, obj, key, v);
}

bool Ip(napi_env env, napi_value arg, uint32_t& result)
{
    std::array<char, 16> buffer{};
    size_t n = 0;
    in_addr address{};
    if (napi_get_value_string_utf8(env, arg, nullptr, 0, &n) != napi_ok || n < 7 || n >= buffer.size() ||
        napi_get_value_string_utf8(env, arg, buffer.data(), buffer.size(), &n) != napi_ok ||
        inet_pton(AF_INET, buffer.data(), &address) != 1) return false;
    result = ntohl(address.s_addr);
    return true;
}

bool WatchStart(uint64_t epoch, int32_t windowId = 0)
{
    active = epoch;
    standbyWindow = windowId;
    lastPresence = windowId ? Clock::now() : Clock::time_point{};
    if (!active) return false;
    try {
        std::thread(Watch, active).detach();
        Stage("armed", 0, active);
        return true;
    } catch (...) {
        slh_revoke(active, STOP_CAPTURE_ERROR);
        return false;
    }
}

template<size_t N>
bool ReadString(napi_env env, napi_value input, std::array<char,N>& out)
{
    size_t size = 0, actual = 0;
    if (napi_get_value_string_utf8(env,input,nullptr,0,&size) != napi_ok || size >= N ||
        napi_get_value_string_utf8(env,input,out.data(),N,&actual) != napi_ok || actual != size) return false;
    return std::find(out.begin(),out.begin()+size,'\0') == out.begin()+size;
}

// Actions 30/31 are ACL-only automatic foreground/standby. Automatic
// never accepts a caller-selected peer or bypasses the standby window guard.
napi_value Fixed(napi_env env, napi_callback_info info)
{
    std::array<napi_value,9> args{};
    std::array<char,268> addr{}, relay{};
    bool internet = false;
    std::array<char,65> key{}, secret{};
    size_t argc = args.size();
    uint32_t action = 0, local = 0, peer = 0;
    int32_t windowId = 0;
    int64_t result = -2;
    if (SESAME_DESKTOP_MODE && napi_get_cb_info(env,info,&argc,args.data(),nullptr,nullptr) == napi_ok &&
        argc >= 6 && napi_get_value_uint32(env,args[0],&action) == napi_ok && action <= 83 &&
        (action <= 5 || SESAME_DESKTOP_MODE == 2) &&
        (action != 83 || (HasScreenPermission() && HasControlPermission())) &&
        ((action == 3 || action == 5 || action == 30 || action == 31) ?
            (argc == 9 && napi_get_value_int32(env,args[6],&windowId) == napi_ok &&
             ((action == 5 || action == 31) ? MinimizedWithGrants(windowId) : windowId == 0) &&
             napi_get_value_bool(env,args[7],&internet) == napi_ok &&
             (!internet || (SESAME_DESKTOP_MODE == 2 && ReadString(env,args[8],relay)))) : argc == 6) &&
        ReadString(env,args[1],addr) && ReadString(env,args[2],key) && ReadString(env,args[3],secret) &&
        ((action == 30 || action == 31) ? (internet && Ip(env,args[4],local)) :
            ((action != 3 && action != 5) || (Ip(env,args[4],local) && Ip(env,args[5],peer))))) {
        std::lock_guard lock(operations);
        if (active && slh_state(active) < TERMINAL) {
            result = -4;
        } else {
            if (action == 3 || action == 5 || action == 30 || action == 31) {
                if (active) CancelSystemInput(active);
                ReleaseResources();
            }
            result = slh_fixed(addr.data(), key.data(), secret.data(), action, local, peer,
                internet ? relay.data() : nullptr);
            if ((action == 3 || action == 5 || action == 30 || action == 31) && result > 0)
                result = WatchStart(static_cast<uint64_t>(result), windowId) ? 1 : -1;
        }
    }
    for (auto& c : secret) static_cast<volatile char&>(c) = 0;
    napi_value value;
    napi_create_int64(env,result,&value);
    return value;
}

napi_value Arm(napi_env env, napi_callback_info info)
{
    napi_value ret;
    std::array<napi_value, 4> args{};
    size_t argc = args.size();
    uint32_t local = 0, broker = 0, peer = 0, port = 0;
    bool ok = false;
    if (napi_get_cb_info(env, info, &argc, args.data(), nullptr, nullptr) == napi_ok && argc == args.size() &&
        Ip(env, args[0], local) && Ip(env, args[1], broker) && Ip(env, args[3], peer) &&
        napi_get_value_uint32(env, args[2], &port) == napi_ok && port >= 1024 && port <= 65535) {
        std::lock_guard lock(operations);
        if (active == 0 || slh_state(active) >= TERMINAL) {
            // A new invitation can arrive before the old watcher wakes up.
            if (active) CancelSystemInput(active);
            ReleaseResources();
            ok = WatchStart(slh_begin(local, broker, static_cast<uint16_t>(port), peer));
        }
    }
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value AllowFiles(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    std::array<napi_value, 5> args{};
    size_t n = args.size();
    int64_t epoch = 0;
    bool incoming = false;
    std::array<char, 512> root{};
    constexpr size_t MAX = 32;
    std::array<std::array<char, 241>, MAX> storage{};
    const char* names[MAX]{};
    int32_t fds[MAX]{};
    uint32_t count = 0, countFds = 0;
    bool ok = SESAME_DESKTOP_MODE == 2 && active && !standbyWindow && HasScreenPermission() &&
        slh_state(active) == 2 && slh_files(active, 0) &&
        napi_get_cb_info(env, info, &n, args.data(), nullptr, nullptr) == napi_ok && n == 5 &&
        napi_get_value_int64(env, args[0], &epoch) == napi_ok && epoch > 0 &&
        static_cast<uint64_t>(epoch) == active && ReadString(env, args[1], root) &&
        napi_get_value_bool(env, args[2], &incoming) == napi_ok &&
        napi_get_array_length(env, args[3], &count) == napi_ok && count <= MAX &&
        napi_get_array_length(env, args[4], &countFds) == napi_ok && count == countFds && (count || incoming);
    for (uint32_t i = 0; ok && i < count; ++i) {
        napi_value name{}, fd{};
        ok = napi_get_element(env, args[3], i, &name) == napi_ok && ReadString(env, name, storage[i]) &&
            napi_get_element(env, args[4], i, &fd) == napi_ok &&
            napi_get_value_int32(env, fd, &fds[i]) == napi_ok && fds[i] >= 0;
        names[i] = storage[i].data();
    }
    uint64_t quota = 0;
    if (ok && incoming) {
        struct statvfs space{};
        ok = statvfs(root.data(), &space) == 0;
        // Leave at least 512 MiB and half the available space for the owner.
        const uint64_t available = static_cast<uint64_t>(space.f_bavail) * space.f_frsize;
        const uint64_t reserve = std::max<uint64_t>(512ULL << 20, available / 2);
        ok = ok && available > reserve;
        if (ok) quota = available - reserve;
    }
    ok = ok && slh_allow_files(active, root.data(), quota, count, names, fds);
    if (ok) lastPresence = Clock::now();
    napi_value result;
    napi_get_boolean(env, ok, &result);
    return result;
}

bool MediaSession(int64_t epoch)
{
    return SESAME_DESKTOP_MODE == 2 && epoch > 0 && static_cast<uint64_t>(epoch) == active &&
        !standbyWindow && slh_state(active) == STREAMING && !slh_view_only(active) &&
        HasScreenPermission() && PresenceFresh();
}

napi_value RestrictMedia(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    napi_value args[2]{}, value{};
    size_t n = 2;
    int64_t epoch = 0;
    int32_t mask = 0;
    if (napi_get_cb_info(env, info, &n, args, nullptr, nullptr) == napi_ok && n == 2 &&
        napi_get_value_int64(env, args[0], &epoch) == napi_ok && epoch > 0 && static_cast<uint64_t>(epoch) == active &&
        napi_get_value_int32(env, args[1], &mask) == napi_ok && mask >= 0 && mask <= 3 &&
        slh_state(active) == STREAMING) {
        slh_media(active, mask);
        if (!(mask & AUDIO)) playback.stop();
    }
    napi_get_undefined(env, &value);
    return value;
}

napi_value PasteAccess(napi_env env, napi_callback_info)
{
    napi_value value;
    napi_get_boolean(env, HasPastePermission(), &value);
    return value;
}

// 1 argument: take the most recent text. 2 arguments: enqueue local text.
// Reject stale reads when a permission, session or grant changed during IPC.
napi_value ClipboardText(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    constexpr size_t LIMIT = 65536;
    napi_value args[2]{}, value{};
    size_t n = 2;
    int64_t epoch = 0;
    napi_create_string_utf8(env, "", 0, &value);
    if (napi_get_cb_info(env, info, &n, args, nullptr, nullptr) != napi_ok || n == 0 ||
        napi_get_value_int64(env, args[0], &epoch) != napi_ok || !MediaSession(epoch) ||
        !(slh_media(active, -1) & TEXT) || !HasControlPermission() || !HasPastePermission()) return value;
    std::vector<uint8_t> buffer(LIMIT + 1);
    auto* data = reinterpret_cast<char*>(buffer.data());
    if (n == 2) {
        size_t bytes = 0, written = 0;
        if (napi_get_value_string_utf8(env, args[1], nullptr, 0, &bytes) == napi_ok && bytes > 0 && bytes <= LIMIT &&
            napi_get_value_string_utf8(env, args[1], data, buffer.size(), &written) == napi_ok && written == bytes) {
            if (slh_text(active, buffer.data(), bytes, true) == bytes)
                napi_create_string_utf8(env, "ok", 2, &value);
        }
    } else {
        size_t bytes = slh_text(active, buffer.data(), LIMIT, false);
        if (bytes && bytes <= LIMIT) napi_create_string_utf8(env, data, bytes, &value);
    }
    for (auto& c : buffer) static_cast<volatile uint8_t&>(c) = 0;
    return value;
}

napi_value AcceptClick(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    napi_value arg, value;
    size_t n = 1;
    int64_t epoch = 0;
    bool ok = SESAME_DESKTOP_MODE == 2 && !standbyWindow && HasScreenPermission() &&
        napi_get_cb_info(env, info, &n, &arg, nullptr, nullptr) == napi_ok && n == 1 &&
        napi_get_value_int64(env, arg, &epoch) == napi_ok && epoch > 0 &&
        static_cast<uint64_t>(epoch) == active && slh_accept_click(active);
    napi_get_boolean(env, ok, &value);
    return value;
}

// Bind one authenticated foreground request to the same guarded, minimized
// window as standby. No listener is restarted and the caller cannot grant trust.
napi_value AdoptTrusted(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    std::array<napi_value, 2> args{};
    size_t argc = args.size();
    int64_t epoch = 0;
    int32_t windowId = 0;
    const bool ok = napi_get_cb_info(env, info, &argc, args.data(), nullptr, nullptr) == napi_ok &&
        argc == 2 && napi_get_value_int64(env, args[0], &epoch) == napi_ok && epoch > 0 &&
        napi_get_value_int32(env, args[1], &windowId) == napi_ok && !standbyWindow &&
        active == static_cast<uint64_t>(epoch) && slh_state(active) == 2 &&
        slh_trusted_control(active) && MinimizedWithGrants(windowId);
    if (ok) {
        lastPresence = Clock::now();
        standbyWindow = windowId;
        Stage("trusted_visit_adopted", 0, active);
    }
    napi_value value;
    napi_get_boolean(env, ok, &value);
    return value;
}

napi_value AllowShare(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    int32_t result = -21;
    std::array<napi_value, 2> args{};
    size_t argc = args.size();
    int64_t epoch = 0;
    int32_t channels = 0;
    if (napi_get_cb_info(env, info, &argc, args.data(), nullptr, nullptr) != napi_ok ||
        (argc && (argc != 2 || standbyWindow || SESAME_DESKTOP_MODE != 2 ||
         napi_get_value_int64(env, args[0], &epoch) != napi_ok || epoch <= 0 ||
         static_cast<uint64_t>(epoch) != active ||
         napi_get_value_int32(env, args[1], &channels) != napi_ok || channels < 0 || channels > 3))) {
        result = -22;
    } else if (active && (!HasScreenPermission() || (standbyWindow && !TrustedStandby()) ||
        (!standbyWindow && slh_admission(active) == 5))) {
        slh_revoke(active, STOP_SCREEN_PERMISSION);
        result = -41;
    } else if (active && slh_begin_chooser(active)) {
        if (slh_access(active) > 0) Stage("fixed_share_request", slh_access(active), active);
        if (slh_view_only(active) || slh_access(active) == 2 || standbyWindow) channels = 0;
        if ((channels & TEXT) && !HasPastePermission()) channels &= ~TEXT;
        channels &= slh_media(active, channels);
        result = ConfigureCapture(active, channels);
        if (result != 0) {
            slh_revoke(active, STOP_CAPTURE_ERROR);
            Stage("capture_start_error", result, active);
            ReleaseResources();
            std::lock_guard state(sessionMutex);
            source.error = result;
        }
    }
    napi_value value;
    napi_create_int32(env, result, &value);
    return value;
}

// Log the caller before revoking or releasing the capture. This distinguishes
// an OS callback from callbacks caused by our own resource release.
void StopFrom(const char* origin, int reason)
{
    const int state = slh_state(active);
    if (state > 0 && state < TERMINAL) {
        Stage(origin, reason, active);
        slh_revoke(active, reason);
    }
    if (active) CancelSystemInput(active);
    ReleaseResources();
}

napi_value StopWithOrigin(napi_env env, const char* origin, int reason)
{
    std::lock_guard lock(operations);
    StopFrom(origin, reason);
    napi_value value;
    napi_get_undefined(env, &value);
    return value;
}

napi_value Stop(napi_env env, napi_callback_info)
{
    return StopWithOrigin(env, "stop_app_button", STOP_LOCAL);
}

napi_value PageRemoved(napi_env env, napi_callback_info)
{
    return StopWithOrigin(env, "stop_page_removed", STOP_PAGE_REMOVED);
}

napi_value WindowDestroyed(napi_env env, napi_callback_info)
{
    return StopWithOrigin(env, "stop_window_destroyed", STOP_WINDOW_DESTROYED);
}

napi_value AbilityDestroyed(napi_env env, napi_callback_info)
{
    return StopWithOrigin(env, "stop_ability_destroyed", STOP_ABILITY_DESTROYED);
}

napi_value Background(napi_env env, napi_callback_info)
{
    std::lock_guard lock(operations);
    // The OS picker may hide the ability. Don't grant or send video while hidden.
    {
        std::lock_guard guard(sessionMutex);
        if (active && source.epoch == active && slh_state(active) == CHOOSER) {
            source.waitForForeground = true;
        }
    }
    if (active && slh_state(active) != CHOOSER) StopFrom("stop_background", STOP_BACKGROUND);
    napi_value value;
    napi_get_undefined(env, &value);
    return value;
}

napi_value Foreground(napi_env env, napi_callback_info)
{
    std::lock_guard lock(operations);
    std::lock_guard guard(sessionMutex);
    if (active && source.epoch == active && source.waitForForeground && slh_state(active) == CHOOSER) {
        source.waitForForeground = false;
        TryGrantLocked();
    }
    napi_value value;
    napi_get_undefined(env, &value);
    return value;
}

napi_value InputRequest(napi_env env, napi_callback_info)
{
    std::lock_guard lock(operations);
    const int rc = slh_state(active) == STREAMING && !slh_view_only(active) && slh_sent(active) > 0 &&
        (!standbyWindow || TrustedStandby()) ? RequestSystemInput(active) : -1;
    Stage("system_input_request", rc, active);
    napi_value value;
    napi_create_int32(env, rc, &value);
    return value;
}

napi_value InputAuthorization(napi_env env, napi_callback_info)
{
    std::lock_guard lock(operations);
    napi_value value;
    napi_create_int32(env, SystemInputStatus(active), &value);
    return value;
}

napi_value DesktopMode(napi_env env, napi_callback_info)
{
    napi_value value;
    napi_create_int32(env, SESAME_DESKTOP_MODE, &value);
    return value;
}

napi_value DesktopPermissions(napi_env env, napi_callback_info)
{
    napi_value value;
    const int bits = SESAME_DESKTOP_MODE == 2 ?
        ((HasScreenPermission() ? 1 : 0) | (HasControlPermission() ? 2 : 0)) : 0;
    napi_create_int32(env, bits, &value);
    return value;
}

napi_value DesktopPresence(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    size_t argc = 1;
    napi_value arg{}, value{};
    bool unlocked = false;
    if (SESAME_DESKTOP_MODE && active && (slh_state(active) == STREAMING ||
        (standbyWindow && slh_state(active) < TERMINAL))) {
        if (napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) == napi_ok && argc == 1 &&
            napi_get_value_bool(env, arg, &unlocked) == napi_ok && unlocked &&
            (!standbyWindow || MinimizedWithGrants(standbyWindow))) {
            lastPresence = Clock::now();
            if (standbyWindow && slh_state(active) == CHOOSER &&
                slh_access(active) == 3 && slh_trust_result(active) == 5) {
                std::lock_guard guard(sessionMutex);
                if (source.epoch == active && source.standby == standbyWindow) TryGrantLocked(true);
            }
        } else {
            StopFrom("desktop_screen_inactive", STOP_SCREEN_INACTIVE);
        }
    }
    napi_get_undefined(env, &value);
    return value;
}

bool PresenceFresh()
{
    return Clock::now() - lastPresence < std::chrono::milliseconds(600);
}

napi_value DesktopEnable(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    std::array<napi_value, 8> args{};
    size_t argc = args.size();
    std::array<int32_t, 8> px{};
    bool valid = SESAME_DESKTOP_MODE != 0 && active && PresenceFresh() && !slh_view_only(active) && slh_state(active) == STREAMING &&
        slh_sent(active) > 0 && napi_get_cb_info(env, info, &argc, args.data(), nullptr, nullptr) == napi_ok &&
        argc == args.size();
    for (size_t i = 0; i < args.size() && valid; ++i) {
        double number = -1;
        valid = napi_get_value_double(env, args[i], &number) == napi_ok &&
            number >= 0 && number <= INT32_MAX && std::floor(number) == number;
        if (valid) px[i] = static_cast<int32_t>(number);
    }
    bool granted = false;
    if (valid && (!standbyWindow || (px[7] == standbyWindow && TrustedStandby()))) {
        std::lock_guard guard(sessionMutex);
        DesktopGuard area{source.nativeW, source.nativeH, source.width, source.height,
            px[0], px[1], px[2], px[3], px[7] == 0, false, px[7]};
        if (source.epoch == active && source.approved && source.primary == static_cast<uint64_t>(px[4]) &&
            source.nativeW == px[5] && source.nativeH == px[6] &&
            ConfigureDesktop(active, px[4], area)) {
            granted = slh_desktop_enable(active, area.frameW, area.frameH, DispatchSystemInput);
            if (!granted) CancelSystemInput(active);
            else Stage(px[7] ? "desktop_minimized_approved" : "desktop_local_approved", SESAME_DESKTOP_MODE, active);
        }
    }
    napi_value value;
    napi_get_boolean(env, granted, &value);
    return value;
}

napi_value DesktopPump(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    size_t argc = 2;
    napi_value args[2]{};
    bool focused = true, current = false;
    if (SESAME_DESKTOP_MODE != 0 && active && PresenceFresh() && slh_state(active) == STREAMING &&
        (!standbyWindow || TrustedStandby()) &&
        napi_get_cb_info(env, info, &argc, args, nullptr, nullptr) == napi_ok && (argc == 1 || argc == 2) &&
        napi_get_value_bool(env, args[0], &focused) == napi_ok && PrepareDesktopPump(active, focused)) {
        const bool text = !standbyWindow && argc == 2 && (slh_media(active, -1) & TEXT) &&
            napi_get_value_bool(env, args[1], &current) == napi_ok && HasPastePermission();
        slh_input_pump(active, text, text && current);
    } else if (active) {
        slh_input_disable(active, 58);
        CancelSystemInput(active);
    }
    napi_value value;
    napi_get_undefined(env, &value);
    return value;
}

napi_value InputPump(napi_env env, napi_callback_info)
{
    std::lock_guard lock(operations);
    if (SESAME_DESKTOP_MODE == 0 && SystemInputStatus(active) == 2) slh_input_pump(active, false, false);
    else {
        slh_input_disable(active, 58);
        CancelSystemInput(active);
    }
    napi_value value;
    napi_get_undefined(env, &value);
    return value;
}

napi_value InputEnable(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    std::array<napi_value, 7> args{};
    size_t argc = args.size();
    std::array<double, 4> rect{};
    bool valid = napi_get_cb_info(env, info, &argc, args.data(), nullptr, nullptr) == napi_ok && argc == args.size();
    for (size_t i = 0; i < rect.size() && valid; ++i) {
        valid = napi_get_value_double(env, args[i], &rect[i]) == napi_ok && std::isfinite(rect[i]);
    }
    int32_t display = -1, window = -1;
    bool textMode = false;
    valid = valid && napi_get_value_int32(env, args[4], &display) == napi_ok &&
        napi_get_value_int32(env, args[5], &window) == napi_ok && napi_get_value_bool(env, args[6], &textMode) == napi_ok;
    bool granted = false;
    if (valid && active) {
        std::lock_guard stateLock(sessionMutex);
        if (source.epoch == active && source.approved && display >= 0 && static_cast<uint64_t>(display) == source.primary &&
            source.nativeW > 0 && source.nativeH > 0 &&
            rect[0] >= 0 && rect[1] >= 0 && rect[2] <= source.nativeW && rect[3] <= source.nativeH &&
            rect[2] > rect[0] && rect[3] > rect[1]) {
            // Shrink by rounding inward so no point outside the actual pad is accepted.
            const auto l = static_cast<int32_t>(std::ceil(rect[0] * source.width / source.nativeW));
            const auto t = static_cast<int32_t>(std::ceil(rect[1] * source.height / source.nativeH));
            const auto r = static_cast<int32_t>(std::floor(rect[2] * source.width / source.nativeW));
            const auto b = static_cast<int32_t>(std::floor(rect[3] * source.height / source.nativeH));
            if (ConfigureSystemInput(active, display, window, std::ceil(rect[0]), std::ceil(rect[1]),
                std::floor(rect[2]), std::floor(rect[3]), textMode)) {
                granted = slh_input_enable(active, l, t, r, b, textMode, DispatchSystemInput);
                if (!granted) CancelSystemInput(active);
            }
            if (granted) Stage("input_local_approved", 0, active);
        }
    }
    napi_value value;
    napi_get_boolean(env, granted, &value);
    return value;
}

napi_value InputDisable(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    napi_value arg{};
    size_t argc = 1;
    int32_t reason = 51;
    if (napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) == napi_ok && argc == 1) {
        napi_get_value_int32(env, arg, &reason);
    }
    if (reason < 51 || reason > 54) reason = 51;
    PadSnapshot before{};
    slh_input_snapshot(active, &before);
    slh_input_disable(active, reason);
    CancelSystemInput(active);
    if (before.enabled) InputSummary(active);
    napi_value value;
    napi_get_undefined(env, &value);
    return value;
}

napi_value InputStatus(napi_env env, napi_callback_info)
{
    std::lock_guard lock(operations);
    PadSnapshot p{};
    slh_input_snapshot(active, &p);
    napi_value obj;
    napi_create_object(env, &obj);
    SetNum(env, obj, "enabled", p.enabled);
    SetNum(env, obj, "visiblePointer", p.visiblePointer);
    SetNum(env, obj, "x", p.x);
    SetNum(env, obj, "y", p.y);
    SetNum(env, obj, "moves", p.moves);
    SetNum(env, obj, "down", p.down);
    SetNum(env, obj, "up", p.up);
    SetNum(env, obj, "wheel", p.wheel);
    SetNum(env, obj, "keyDown", p.keyDown);
    SetNum(env, obj, "keyUp", p.keyUp);
    SetNum(env, obj, "buttons", p.buttons);
    SetNum(env, obj, "keys", p.keys);
    SetNum(env, obj, "releasedKeys", p.releasedKeys);
    SetNum(env, obj, "releasedButtons", p.releasedButtons);
    SetNum(env, obj, "stopReason", p.stopReason);
    return obj;
}

napi_value Status(napi_env env, napi_callback_info info)
{
    std::lock_guard lock(operations);
    bool reveal = false;
    size_t argc = 1;
    napi_value arg;
    if (napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) == napi_ok && argc == 1) {
        napi_get_value_bool(env, arg, &reveal);
    }
    napi_value value;
    napi_create_object(env, &value);
    SetNum(env, value, "epoch", static_cast<int64_t>(active));
    SetNum(env, value, "media", slh_media(active, -1));
    SetNum(env, value, "allowedMedia", slh_media(active, -2));
    if (slh_files(active, 0)) {
        SetNum(env, value, "files", 1);
        SetNum(env, value, "received", slh_files(active, 1));
        SetNum(env, value, "sentFiles", slh_files(active, 2));
        SetNum(env, value, "fileBytes", slh_files(active, 3));
        SetNum(env, value, "rejectedFiles", slh_files(active, 4));
    }
    SetNum(env, value, "state", slh_state(active));
    const int progress = slh_progress(active);
    SetNum(env, value, "progress", progress);
    SetNum(env, value, "viewOnly", slh_view_only(active) ? 1 : 0);
    SetNum(env, value, "route", slh_route(active));
    SetNum(env, value, "access", slh_access(active));
    SetNum(env, value, "trustCheck", slh_trust_result(active));
    SetNum(env, value, "admission", slh_admission(active));
    SetNum(env, value, "peerTail", slh_peer_tail(active));
    SetNum(env, value, "reason", slh_failure(active));
    SetNum(env, value, "frames", slh_sent(active));
    {
        std::lock_guard guard(sessionMutex);
        SetNum(env, value, "nativeError", source.error);
        SetNum(env, value, "width", source.width);
        SetNum(env, value, "height", source.height);
    }
    std::array<uint8_t, 16> id{};
    std::array<uint8_t, 32> code{};
    std::array<uint8_t, 48> publicKey{};
    slh_pairing(active, id.data(), code.data());
    slh_broker_key(active, publicKey.data());
    SetText(env, value, "id", reinterpret_cast<const char*>(id.data()));
    SetText(env, value, "code", reveal && !standbyWindow && progress == slh_progress(active) &&
        slh_state(active) == 1 ? reinterpret_cast<const char*>(code.data()) : "");
    SetText(env, value, "publicKey", reinterpret_cast<const char*>(publicKey.data()));
    for (auto& item : code) static_cast<volatile uint8_t&>(item) = 0;
    return value;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor items[] = {
        {"arm", nullptr, Arm, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"fixed", nullptr, Fixed, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"restrictMedia", nullptr, RestrictMedia, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"clipboardText", nullptr, ClipboardText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"pasteAccess", nullptr, PasteAccess, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"allowFiles", nullptr, AllowFiles, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"acceptClick", nullptr, AcceptClick, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"adoptTrusted", nullptr, AdoptTrusted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"allowShare", nullptr, AllowShare, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stop", nullptr, Stop, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"pageRemoved", nullptr, PageRemoved, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"windowDestroyed", nullptr, WindowDestroyed, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"abilityDestroyed", nullptr, AbilityDestroyed, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"background", nullptr, Background, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"foreground", nullptr, Foreground, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inputEnable", nullptr, InputEnable, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inputRequest", nullptr, InputRequest, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"desktopMode", nullptr, DesktopMode, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"desktopPermissions", nullptr, DesktopPermissions, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"desktopEnable", nullptr, DesktopEnable, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"desktopPresence", nullptr, DesktopPresence, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"desktopPump", nullptr, DesktopPump, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inputAuthorization", nullptr, InputAuthorization, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inputPump", nullptr, InputPump, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inputDisable", nullptr, InputDisable, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inputStatus", nullptr, InputStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"status", nullptr, Status, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(items) / sizeof(items[0]), items);
    return exports;
}

napi_module module = {1, 0, nullptr, Init, "sesame_lan_host", nullptr, {nullptr}};
} // namespace

extern "C" __attribute__((constructor)) void RegisterSesameLanHost()
{
    napi_module_register(&module);
}
