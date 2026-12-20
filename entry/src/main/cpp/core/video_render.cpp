#include "video_render.h"
#include "diagnostic_log.h"
#include "h264_decoder.h"
#include "software_av1_decoder.h"
#include "software_vp8_decoder.h"
#include "software_vp9_decoder.h"
#include "system_video_decoder.h"
#include "video_decoder_selector.h"
#include "vp9_decoder.h"
#include "xcomponent_render.h"
#include <cstring>
#include <hilog/log.h>
#include <atomic>
#include <mutex>
#include <thread>
#include <chrono>
#include <utility>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0001
#define LOG_TAG "RustDeskVideo"

namespace {
enum class ActiveDecoder {
    None,
    H264,
    VP9,
    SoftwareVP9,
    H265,
    VP8,
    SoftwareVP8,
    AV1,
    SoftwareAV1,
};

std::mutex g_decoderMutex;
ActiveDecoder g_activeDecoder = ActiveDecoder::None;
std::atomic<bool> g_releaseInProgress{false};
std::once_flag g_decoderCapabilitiesOnce;
VideoDecoderCapabilities g_decoderCapabilities{false, false, false, false, false};
VideoDecodeMode g_h264SystemMode = VideoDecodeMode::Unknown;
VideoDecodeMode g_vp9SystemMode = VideoDecodeMode::Unknown;
VideoDecodeMode g_vp8SystemMode = VideoDecodeMode::Unknown;
VideoDecodeMode g_av1SystemMode = VideoDecodeMode::Unknown;
VideoDecodeMode g_h265SystemMode = VideoDecodeMode::Unknown;

bool hasRustDeskFrameTag(const uint8_t* data, int length) {
    return length > 5 && data[0] == 'S' && data[1] == 'R' && data[2] == 'D' && data[3] == '0';
}

void releaseEveryDecoder() {
    H264Decoder::instance().release();
    VP9Decoder::instance().release();
    SoftwareVP9Decoder::instance().release();
    SystemVideoDecoder::h265().release();
    SystemVideoDecoder::vp8().release();
    SoftwareVP8Decoder::instance().release();
    SystemVideoDecoder::av1().release();
    SoftwareAV1Decoder::instance().release();
    VideoRender::instance().resetColorInfo();
    XComponentRender::instance().resetVideoColor();
}

void ensureH264Decoder(OHNativeWindow* window, int width, int height) {
    if (window == nullptr) {
        OH_LOG_WARN(LOG_APP, "H264 decoder waiting for native window");
        return;
    }
    std::lock_guard<std::mutex> lock(g_decoderMutex);
    if (g_activeDecoder != ActiveDecoder::H264) {
        releaseEveryDecoder();
        window = XComponentRender::instance().prepareDecoderSurface();
        g_activeDecoder = ActiveDecoder::H264;
        DiagnosticLog::instance().append("I", "video", "active_decoder=H264");
    }
    H264Decoder::instance().setSurface(window, width, height);
}

bool ensureVP9Decoder(OHNativeWindow* window, int width, int height) {
    if (window == nullptr) {
        OH_LOG_WARN(LOG_APP, "VP9 decoder waiting for native window");
        return false;
    }
    std::lock_guard<std::mutex> lock(g_decoderMutex);
    if (g_activeDecoder != ActiveDecoder::VP9) {
        releaseEveryDecoder();
        window = XComponentRender::instance().prepareDecoderSurface();
        g_activeDecoder = ActiveDecoder::VP9;
        DiagnosticLog::instance().append("I", "video", "active_decoder=VP9");
    }
    VP9Decoder::instance().setSurface(window, width, height);
    return VP9Decoder::instance().isStarted();
}

void ensureSoftwareVP9Decoder() {
    std::lock_guard<std::mutex> lock(g_decoderMutex);
    if (g_activeDecoder != ActiveDecoder::SoftwareVP9) {
        releaseEveryDecoder();
        g_activeDecoder = ActiveDecoder::SoftwareVP9;
        DiagnosticLog::instance().append("I", "video", "active_decoder=VP9_SOFTWARE");
    }
}

bool ensureSystemDecoder(ActiveDecoder active, SystemVideoDecoder& decoder, OHNativeWindow* window,
                         int width, int height, const char* name) {
    if (window == nullptr) {
        return false;
    }
    std::lock_guard<std::mutex> lock(g_decoderMutex);
    if (g_activeDecoder != active) {
        releaseEveryDecoder();
        window = XComponentRender::instance().prepareDecoderSurface();
        g_activeDecoder = active;
        DiagnosticLog::instance().append("I", "video", "active_decoder=" + std::string(name));
    }
    decoder.setSurface(window, width, height);
    return decoder.isStarted();
}

void ensureSoftwareVP8Decoder() {
    std::lock_guard<std::mutex> lock(g_decoderMutex);
    if (g_activeDecoder != ActiveDecoder::SoftwareVP8) {
        releaseEveryDecoder();
        g_activeDecoder = ActiveDecoder::SoftwareVP8;
        DiagnosticLog::instance().append("I", "video", "active_decoder=VP8_SOFTWARE");
    }
}

void ensureSoftwareAV1Decoder() {
    std::lock_guard<std::mutex> lock(g_decoderMutex);
    if (g_activeDecoder != ActiveDecoder::SoftwareAV1) {
        releaseEveryDecoder();
        g_activeDecoder = ActiveDecoder::SoftwareAV1;
        DiagnosticLog::instance().append("I", "video", "active_decoder=AV1_SOFTWARE");
    }
}

void releaseActiveDecoder() {
    std::lock_guard<std::mutex> lock(g_decoderMutex);
    releaseEveryDecoder();
    g_activeDecoder = ActiveDecoder::None;
}

void releaseActiveDecoderAsync() {
    bool expected = false;
    if (!g_releaseInProgress.compare_exchange_strong(expected, true)) {
        return;
    }

    std::thread([]() {
        releaseActiveDecoder();
        g_releaseInProgress.store(false);
    }).detach();
}
}

VideoRender& VideoRender::instance() {
    static VideoRender render;
    return render;
}

void VideoRender::updateColorInfo(const VideoColorInfo& color) {
    std::lock_guard<std::mutex> lock(colorMutex_);
    if (color == colorInfo_) return;
    colorInfo_ = color;
    DiagnosticLog::instance().append("I", "video-color",
        "source=" + std::to_string(static_cast<int>(color.dynamicRange())) +
        " bits=" + std::to_string(color.bitDepth) + " primaries=" + std::to_string(color.primaries) +
        " transfer=" + std::to_string(color.transfer) + " matrix=" + std::to_string(color.matrix) +
        " range=" + std::to_string(color.range) + " output=" + std::to_string(static_cast<int>(color.output)));
}

VideoColorInfo VideoRender::colorInfo() {
    std::lock_guard<std::mutex> lock(colorMutex_);
    return colorInfo_;
}

void VideoRender::resetColorInfo() {
    std::lock_guard<std::mutex> lock(colorMutex_);
    colorInfo_ = {};
}

VideoDecoderCapabilities VideoRender::decoderCapabilities() {
    std::call_once(g_decoderCapabilitiesOnce, []() {
        g_h264SystemMode = preferredSystemDecoderMode(OH_AVCODEC_MIMETYPE_VIDEO_AVC);
        g_vp9SystemMode = preferredSystemDecoderMode("video/x-vnd.on2.vp9");
        g_vp8SystemMode = preferredSystemDecoderMode("video/x-vnd.on2.vp8");
        g_av1SystemMode = preferredSystemDecoderMode("video/av01");
        g_h265SystemMode = preferredSystemDecoderMode("video/hevc");
        g_decoderCapabilities.h264 = g_h264SystemMode != VideoDecodeMode::Unknown;
        g_decoderCapabilities.vp9 = true;
        g_decoderCapabilities.vp8 = true;
        g_decoderCapabilities.av1 = true;
        g_decoderCapabilities.h265 = g_h265SystemMode != VideoDecodeMode::Unknown;
        DiagnosticLog::instance().append("I", "video",
            "decoder_capabilities h264=" + std::string(g_decoderCapabilities.h264 ? "yes" : "no") +
            " vp9=yes vp8=yes av1=yes h265=" + std::string(g_decoderCapabilities.h265 ? "yes" : "no") +
            " system_modes h264=" + videoDecodeModeName(g_h264SystemMode) +
            " vp9=" + videoDecodeModeName(g_vp9SystemMode) +
            " vp8=" + videoDecodeModeName(g_vp8SystemMode) +
            " av1=" + videoDecodeModeName(g_av1SystemMode) +
            " h265=" + videoDecodeModeName(g_h265SystemMode) +
            " software_fallbacks=vp8,vp9,av1");
    });
    return g_decoderCapabilities;
}

// Detect if the binary data is H264 AnnexB format (starts with 00 00 00 01 or 00 00 01)
static bool isAnnexB(const uint8_t* data, int length) {
    if (length < 3) return false;
    if (length >= 4 && data[0] == 0 && data[1] == 0 && data[2] == 0 && data[3] == 1) return true;
    if (data[0] == 0 && data[1] == 0 && data[2] == 1) return true;
    return false;
}

void VideoRender::onFrameReceived(const uint8_t* data, int length, int width, int height, bool key, int64_t pts) {
    if (data == nullptr || length <= 0 || width <= 0 || height <= 0) return;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        frameWidth_ = width;
        frameHeight_ = height;
        frameLength_ = length;
        receivedFrameCount_.fetch_add(1);
        receivedByteCount_.fetch_add(length > 0 ? length : 0);
    }

    // Return to the peer receive loop immediately. A slow video driver must
    // never prevent heartbeats, input, close, or reconnection commands.
    queuePendingFrame(data, length, width, height, key, pts);
    flushPendingFramesAsync();

    if (frameCallback_) {
        frameCallback_(data, length, width, height);
    }
}

uint64_t VideoRender::decodedFrameCount() const {
    return decodedFrameCount_.load();
}

int VideoRender::queuedFrameCount() {
    int pending = 0;
    {
        std::unique_lock<std::mutex> lock(mutex_, std::try_to_lock);
        if (!lock.owns_lock()) return -1;
        pending = static_cast<int>(pendingFrames_.size());
    }
    std::unique_lock<std::mutex> decoder(g_decoderMutex, std::try_to_lock);
    if (!decoder.owns_lock()) return -1;
    int queued = -1;
    switch (g_activeDecoder) {
        case ActiveDecoder::H264: queued = H264Decoder::instance().queuedFrameCount(); break;
        case ActiveDecoder::VP9: queued = VP9Decoder::instance().queuedFrameCount(); break;
        case ActiveDecoder::SoftwareVP9: queued = SoftwareVP9Decoder::instance().queuedFrameCount(); break;
        case ActiveDecoder::H265: queued = SystemVideoDecoder::h265().queuedFrameCount(); break;
        case ActiveDecoder::VP8: queued = SystemVideoDecoder::vp8().queuedFrameCount(); break;
        case ActiveDecoder::SoftwareVP8: queued = SoftwareVP8Decoder::instance().queuedFrameCount(); break;
        case ActiveDecoder::AV1: queued = SystemVideoDecoder::av1().queuedFrameCount(); break;
        case ActiveDecoder::SoftwareAV1: queued = SoftwareAV1Decoder::instance().queuedFrameCount(); break;
        case ActiveDecoder::None: return -1;
    }
    return queued < 0 ? -1 : pending + queued;
}

int VideoRender::activeCodec() const {
    return activeCodec_.load();
}

int VideoRender::activeDecodeMode() const {
    return activeDecodeMode_.load();
}

bool VideoRender::presentSoftwareFrame(int codec, const uint8_t* bgra, int length, int width, int height) {
    // CPU decoders keep running across a rebind. Do not let a completed
    // old-window write publish its result after the new target was installed.
    std::lock_guard<std::mutex> output(softwarePresentationMutex_);
    const bool presented = XComponentRender::instance().renderBGRAFrame(bgra, length, width, height);
    markDecodedFrame(codec, width, height, 2, presented);
    return presented;
}

void VideoRender::markDecodedFrame(int codec, int width, int height, int decodeMode, bool presented) {
    activeCodec_.store(codec);
    if (decodeMode > 0) {
        activeDecodeMode_.store(decodeMode);
    }
    uint64_t previous;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (width > 0 && height > 0 && (decodedFrameWidth_ != width || decodedFrameHeight_ != height)) {
            DiagnosticLog::instance().append("I", "video",
                "decoded_size_changed input=" + std::to_string(frameWidth_) + "x" +
                std::to_string(frameHeight_) + " output=" + std::to_string(width) + "x" +
                std::to_string(height));
            decodedFrameWidth_ = width;
            decodedFrameHeight_ = height;
        }
        previous = decodedFrameCount_.fetch_add(1);
        surfaceHasDecoded_ = true;
        if (presented) {
            renderedFrameCount_.fetch_add(1);
            hasFrame_ = true;
        }
    }
    if (previous == 0) {
        OH_LOG_INFO(LOG_APP, "First decoded video output codec=%{public}d", codec);
        DiagnosticLog::instance().append("I", "video",
            "first_decoded_output codec=" + std::to_string(codec) +
            " mode=" + std::to_string(activeDecodeMode_.load()));
    }
}

void VideoRender::setFrameCallback(std::function<void(const uint8_t*, int, int, int)> callback) {
    frameCallback_ = callback;
}

VideoFrameSnapshot VideoRender::getLatestFrame() {
    std::lock_guard<std::mutex> lock(mutex_);
    VideoFrameSnapshot frame;
    frame.received = receivedFrameCount_.load();
    frame.bytes = receivedByteCount_.load();
    frame.decoded = decodedFrameCount_.load();
    frame.rendered = renderedFrameCount_.load();
    frame.surfaceRevision = surfaceRevision_;
    frame.surfaceHasInput = surfaceHasInput_;
    frame.surfaceHasDecoded = surfaceHasDecoded_;
    frame.hasFrame = hasFrame_;
    if (hasFrame_) {
        frame.length = frameLength_;
        frame.width = decodedFrameWidth_ > 0 ? decodedFrameWidth_ : frameWidth_;
        frame.height = decodedFrameHeight_ > 0 ? decodedFrameHeight_ : frameHeight_;
    }
    return frame;
}

void VideoRender::setSurfaceId(const std::string& surfaceId) {
    std::lock_guard<std::mutex> rendering(renderMutex_);
    bool unchanged = false;
    {
        std::lock_guard<std::mutex> lock(surfaceMutex_);
        unchanged = !surfaceId.empty() && surfaceId == surfaceId_;
        surfaceId_ = surfaceId;
    }
    if (unchanged && XComponentRender::instance().window() != nullptr) {
        // A coalesced resize may settle back to its original surface. Resume
        // the paused CPU writer via the same-target fast path (no window or
        // decoder recreation), before flushing pending frames.
        XComponentRender::instance().setSurface(surfaceId);
        flushPendingFramesAsync();
        return;
    }

    if (!surfaceId.empty()) {
        XComponentRender::instance().setSurface(surfaceId);
        flushPendingFramesAsync();
    } else {
        releaseActiveDecoderAsync();
        XComponentRender::instance().release();
    }
}

void VideoRender::prepareSurfaceRebind() {
    DiagnosticLog::instance().append("I", "surface", "layout_rebind_prepare");
    XComponentRender::instance().prepareSurfaceRebind();
}

void VideoRender::rebindSurface(const std::string& surfaceId) {
    std::lock_guard<std::mutex> rendering(renderMutex_);
    DiagnosticLog::instance().append("I", "surface", "layout_rebind_start");
    {
        std::lock_guard<std::mutex> lock(g_decoderMutex);
        // CPU decoders own no native window; retain their reference frames.
        if (g_activeDecoder != ActiveDecoder::SoftwareVP9 &&
            g_activeDecoder != ActiveDecoder::SoftwareVP8 &&
            g_activeDecoder != ActiveDecoder::SoftwareAV1) {
            releaseEveryDecoder();
            g_activeDecoder = ActiveDecoder::None;
        }
    }
    {
        std::lock_guard<std::mutex> lock(surfaceMutex_);
        surfaceId_ = surfaceId;
    }
    // A presentation on the previous native window does not prove this one
    // can display frames. Keep cumulative counters for stats and resolution
    // changes. Take this lock only after draining hardware callbacks. Never
    // hold the frame snapshot/queue mutex during a native window operation.
    {
        std::lock_guard<std::mutex> output(softwarePresentationMutex_);
        XComponentRender::instance().rebindSurface(surfaceId);
        std::lock_guard<std::mutex> lock(mutex_);
        hasFrame_ = false;
        ++surfaceRevision_;
        // Frames not yet consumed by the render worker belong to the new target.
        surfaceHasInput_ = !pendingFrames_.empty();
        surfaceHasDecoded_ = false;
    }
    DiagnosticLog::instance().append("I", "surface",
        XComponentRender::instance().window() == nullptr ? "layout_rebind_failed" : "layout_rebind_complete");
    flushPendingFramesAsync();
}

std::string VideoRender::getSurfaceId() {
    std::lock_guard<std::mutex> lock(surfaceMutex_);
    return surfaceId_;
}

void VideoRender::resetSession() {
    DiagnosticLog::instance().append("I", "video", "session_reset");
    std::lock_guard<std::mutex> rendering(renderMutex_);
    // Called on the connection lifecycle worker. Drain old decoder callbacks
    // before clearing session counters, including an already queued release.
    while (g_releaseInProgress.load()) {
        std::this_thread::sleep_for(std::chrono::milliseconds(2));
    }
    releaseActiveDecoder();
    std::lock_guard<std::mutex> lock(mutex_);
    pendingFrames_.clear();
    pendingFrameBytes_ = 0;
    frameWidth_ = 0;
    frameHeight_ = 0;
    decodedFrameWidth_ = 0;
    decodedFrameHeight_ = 0;
    frameLength_ = 0;
    hasFrame_ = false;
    surfaceRevision_ = 0;
    surfaceHasInput_ = false;
    surfaceHasDecoded_ = false;
    decodedFrameCount_.store(0);
    receivedFrameCount_.store(0);
    receivedByteCount_.store(0);
    renderedFrameCount_.store(0);
    activeCodec_.store(0);
    activeDecodeMode_.store(0);
}

void VideoRender::restartDecoder() {
    DiagnosticLog::instance().append("I", "video-recovery", "decoder_restart_requested");
    // NAPI already runs this on its lifecycle worker; finish before it requests
    // a keyframe, otherwise the refreshed frame could reach the old decoder.
    std::lock_guard<std::mutex> rendering(renderMutex_);
    releaseActiveDecoder();
    {
        std::lock_guard<std::mutex> lock(mutex_);
        // These frames reference the decoder that was just destroyed. The
        // lifecycle worker requests a fresh keyframe after this method returns.
        pendingFrames_.clear();
        pendingFrameBytes_ = 0;
    }
    DiagnosticLog::instance().append("I", "video-recovery", "decoder_restart_completed");
}

void VideoRender::renderFrameNow(const uint8_t* data, int length, int width, int height, bool key, int64_t pts) {
    // Software VP9 only needs to enqueue compressed data here. Do not take
    // the native-window presentation lock on the network receive thread.
    if (hasRustDeskFrameTag(data, length) && data[4] == 'V' &&
        g_vp9SystemMode != VideoDecodeMode::Hardware) {
        activeCodec_.store(2);
        ensureSoftwareVP9Decoder();
        activeDecodeMode_.store(static_cast<int>(VideoDecodeMode::Software));
        SoftwareVP9Decoder::instance().decodeFrame(data + 5, length - 5, key, pts);
        return;
    }
    OHNativeWindow* window = XComponentRender::instance().window();
    if (hasRustDeskFrameTag(data, length)) {
        char codec = static_cast<char>(data[4]);
        const uint8_t* payload = data + 5;
        int payloadLength = length - 5;
        if (codec == 'H') {
            activeCodec_.store(1);
            ensureH264Decoder(window, width, height);
            activeDecodeMode_.store(static_cast<int>(H264Decoder::instance().decodeMode()));
            H264Decoder::instance().decodeFrame(payload, payloadLength, key, pts);
        } else if (codec == 'V') {
            activeCodec_.store(2);
            if (g_vp9SystemMode == VideoDecodeMode::Hardware && ensureVP9Decoder(window, width, height)) {
                activeDecodeMode_.store(static_cast<int>(VP9Decoder::instance().decodeMode()));
                VP9Decoder::instance().decodeFrame(payload, payloadLength, key, pts);
            } else {
                ensureSoftwareVP9Decoder();
                activeDecodeMode_.store(static_cast<int>(VideoDecodeMode::Software));
                SoftwareVP9Decoder::instance().decodeFrame(payload, payloadLength, key, pts);
            }
        } else if (codec == '5') {
            activeCodec_.store(3);
            if (ensureSystemDecoder(ActiveDecoder::H265, SystemVideoDecoder::h265(), window,
                                    width, height, "H265")) {
                activeDecodeMode_.store(static_cast<int>(SystemVideoDecoder::h265().decodeMode()));
                SystemVideoDecoder::h265().decodeFrame(payload, payloadLength, key, pts);
            }
        } else if (codec == '8') {
            activeCodec_.store(4);
            if (g_vp8SystemMode == VideoDecodeMode::Hardware &&
                ensureSystemDecoder(ActiveDecoder::VP8, SystemVideoDecoder::vp8(), window,
                                    width, height, "VP8")) {
                activeDecodeMode_.store(static_cast<int>(SystemVideoDecoder::vp8().decodeMode()));
                SystemVideoDecoder::vp8().decodeFrame(payload, payloadLength, key, pts);
            } else {
                ensureSoftwareVP8Decoder();
                activeDecodeMode_.store(static_cast<int>(VideoDecodeMode::Software));
                SoftwareVP8Decoder::instance().decodeFrame(payload, payloadLength, key, pts);
            }
        } else if (codec == 'A') {
            activeCodec_.store(5);
            if (g_av1SystemMode == VideoDecodeMode::Hardware &&
                ensureSystemDecoder(ActiveDecoder::AV1, SystemVideoDecoder::av1(), window,
                                    width, height, "AV1")) {
                activeDecodeMode_.store(static_cast<int>(SystemVideoDecoder::av1().decodeMode()));
                SystemVideoDecoder::av1().decodeFrame(payload, payloadLength, key, pts);
            } else {
                ensureSoftwareAV1Decoder();
                activeDecodeMode_.store(static_cast<int>(VideoDecodeMode::Software));
                SoftwareAV1Decoder::instance().decodeFrame(payload, payloadLength, key, pts);
            }
        } else {
            OH_LOG_WARN(LOG_APP, "Unsupported tagged codec=%{public}c", codec);
        }
    } else if (length >= width * height * 4) {
        releaseActiveDecoder();
        const bool presented = XComponentRender::instance().renderFrame(data, length, width, height);
        markDecodedFrame(3, width, height, 2, presented);
    } else if (isAnnexB(data, length)) {
        activeCodec_.store(1);
        ensureH264Decoder(window, width, height);
        activeDecodeMode_.store(static_cast<int>(H264Decoder::instance().decodeMode()));
        H264Decoder::instance().decodeFrame(data, length, key, pts);
    } else {
        activeCodec_.store(2);
        if (g_vp9SystemMode == VideoDecodeMode::Hardware && ensureVP9Decoder(window, width, height)) {
            activeDecodeMode_.store(static_cast<int>(VP9Decoder::instance().decodeMode()));
            VP9Decoder::instance().decodeFrame(data, length, key, pts);
        } else {
            ensureSoftwareVP9Decoder();
            activeDecodeMode_.store(static_cast<int>(VideoDecodeMode::Software));
            SoftwareVP9Decoder::instance().decodeFrame(data, length, key, pts);
        }
    }
}

void VideoRender::queuePendingFrame(const uint8_t* data, int length, int width, int height, bool key, int64_t pts) {
    constexpr size_t MAX_PENDING_BYTES = 32 * 1024 * 1024;
    if (static_cast<size_t>(length) > MAX_PENDING_BYTES) return;
    PendingFrame frame;
    frame.data.assign(data, data + length);
    frame.width = width;
    frame.height = height;
    frame.key = key;
    frame.pts = pts;

    std::lock_guard<std::mutex> lock(mutex_);
    while (!pendingFrames_.empty() && (pendingFrames_.size() >= 120 ||
        pendingFrameBytes_ + frame.data.size() > MAX_PENDING_BYTES)) {
        pendingFrameBytes_ -= pendingFrames_.front().data.size();
        pendingFrames_.pop_front();
    }
    pendingFrameBytes_ += frame.data.size();
    pendingFrames_.push_back(std::move(frame));
    surfaceHasInput_ = true;
}

void VideoRender::flushPendingFrames() {
    // A short batch yields to queued recovery jobs. Taking a frame and decoding
    // it share the reset/rebind barrier, so old frames cannot cross sessions.
    for (int count = 0; count < 8; ++count) {
        std::lock_guard<std::mutex> rendering(renderMutex_);
        PendingFrame frame;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (pendingFrames_.empty() || !XComponentRender::instance().isReady()) {
                flushScheduled_ = false;
                return;
            }
            frame = std::move(pendingFrames_.front());
            pendingFrames_.pop_front();
            pendingFrameBytes_ -= frame.data.size();
        }
        renderFrameNow(frame.data.data(), static_cast<int>(frame.data.size()),
            frame.width, frame.height, frame.key, frame.pts);
    }
    frameWorker_.post([this]() { flushPendingFrames(); });
}

void VideoRender::flushPendingFramesAsync() {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (flushScheduled_) return;
        flushScheduled_ = true;
    }
    frameWorker_.post([this]() { flushPendingFrames(); });
}
