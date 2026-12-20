#ifndef RUSTDESK_CORE_VIDEO_RENDER_H
#define RUSTDESK_CORE_VIDEO_RENDER_H

#include <cstdint>
#include <atomic>
#include <deque>
#include <functional>
#include <mutex>
#include <vector>
#include "video_color.h"
#include "video_task_queue.h"

struct VideoDecoderCapabilities {
    bool h264;
    bool vp9;
    bool vp8;
    bool av1;
    bool h265;
};

// Read session totals and current-target evidence in the same critical section.
// A previous target's presentation is never proof of progress on the next.
struct VideoFrameSnapshot {
    uint64_t received{0}, bytes{0}, decoded{0}, rendered{0};
    uint64_t surfaceRevision{0};
    bool surfaceHasInput{false}, surfaceHasDecoded{false}, hasFrame{false};
    int length{0}, width{0}, height{0};
};

class VideoRender {
public:
    static VideoRender& instance();

    void onFrameReceived(const uint8_t* data, int length, int width, int height, bool key, int64_t pts);

    void setFrameCallback(std::function<void(const uint8_t*, int, int, int)> callback);

    VideoFrameSnapshot getLatestFrame();
    uint64_t decodedFrameCount() const;
    uint64_t receivedFrameCount() const { return receivedFrameCount_.load(); }
    uint64_t receivedByteCount() const { return receivedByteCount_.load(); }
    uint64_t renderedFrameCount() const { return renderedFrameCount_.load(); }
    // Non-blocking snapshot of application-owned compressed-frame queues.
    // -1 means the snapshot was unavailable; platform/driver buffers are not included.
    int queuedFrameCount();
    void restartDecoder();
    int activeCodec() const;
    int activeDecodeMode() const;
    void markDecodedFrame(int codec, int width = 0, int height = 0, int decodeMode = 0, bool presented = true);
    bool presentSoftwareFrame(int codec, const uint8_t* bgra, int length, int width, int height);

    void setSurfaceId(const std::string& surfaceId);
    void prepareSurfaceRebind();
    void rebindSurface(const std::string& surfaceId);
    std::string getSurfaceId();
    void resetSession();
    VideoDecoderCapabilities decoderCapabilities();
    void updateColorInfo(const VideoColorInfo& color);
    VideoColorInfo colorInfo();
    void resetColorInfo();

private:
    struct PendingFrame {
        std::vector<uint8_t> data;
        int width;
        int height;
        bool key;
        int64_t pts;
    };

    VideoRender() {}
    void renderFrameNow(const uint8_t* data, int length, int width, int height, bool key, int64_t pts);
    void queuePendingFrame(const uint8_t* data, int length, int width, int height, bool key, int64_t pts);
    void flushPendingFrames();
    void flushPendingFramesAsync();

    std::mutex mutex_;
    std::deque<PendingFrame> pendingFrames_;
    size_t pendingFrameBytes_{0};
    bool flushScheduled_{false};
    std::mutex renderMutex_;
    std::mutex softwarePresentationMutex_;
    int frameWidth_{0};
    int frameHeight_{0};
    int decodedFrameWidth_{0};
    int decodedFrameHeight_{0};
    int frameLength_{0};
    bool hasFrame_{false};
    uint64_t surfaceRevision_{0};
    bool surfaceHasInput_{false};
    bool surfaceHasDecoded_{false};
    std::atomic<uint64_t> decodedFrameCount_{0};
    std::atomic<uint64_t> receivedFrameCount_{0};
    std::atomic<uint64_t> receivedByteCount_{0};
    std::atomic<uint64_t> renderedFrameCount_{0};
    std::atomic<int> activeCodec_{0};
    std::atomic<int> activeDecodeMode_{0};
    std::mutex surfaceMutex_;
    std::string surfaceId_;
    std::function<void(const uint8_t*, int, int, int)> frameCallback_;
    std::mutex colorMutex_;
    VideoColorInfo colorInfo_;
    VideoTaskQueue frameWorker_;
};

#endif
