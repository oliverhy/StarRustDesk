#pragma once
#include <opus.h>
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <mutex>

// ScreenCapture supplies interleaved S16LE. Assemble exactly 20 ms per
// Opus packet even when Harmony splits a frame between callbacks.
class PcPlayback {
    std::mutex mutex;
    OpusEncoder* enc = nullptr;
    std::array<opus_int16, 960 * 2> frame{};
    size_t used = 0;
    uint64_t session = 0;
    uint64_t activeGeneration = 0;

    void discard()
    {
        used = 0;
        frame.fill(0);
        // Drop the prediction history too; no pre-mute PCM in the next packet.
        if (enc && opus_encoder_ctl(enc, OPUS_RESET_STATE) != OPUS_OK) reset();
    }

    void reset()
    {
        if (enc) opus_encoder_destroy(enc);
        enc = nullptr;
        used = 0;
        session = 0;
        activeGeneration = 0;
        frame.fill(0);
    }
public:
    ~PcPlayback() { reset(); }
    bool start(uint64_t epoch)
    {
        std::lock_guard lock(mutex);
        reset();
        int code = OPUS_OK;
        enc = opus_encoder_create(48000, 2, OPUS_APPLICATION_AUDIO, &code);
        if (!enc || code != OPUS_OK || opus_encoder_ctl(enc, OPUS_SET_BITRATE(64000)) != OPUS_OK) {
            reset();
            return false;
        }
        session = epoch;
        return true;
    }
    void stop()
    {
        std::lock_guard lock(mutex);
        reset();
    }
    void mute(uint64_t epoch)
    {
        std::lock_guard lock(mutex);
        if (!enc || session != epoch || !activeGeneration) return;
        discard();
        activeGeneration = 0;
    }
    void feed(uint64_t epoch, uint64_t generation, const uint8_t* data, size_t len,
              void (*sink)(uint64_t, uint64_t, const uint8_t*, size_t))
    {
        if (!sink || !data || !len || len > 192000 || len % 4) return;
        std::lock_guard lock(mutex);
        if (!enc || !epoch || session != epoch || !generation || generation < activeGeneration) return;
        if (generation != activeGeneration) {
            if (activeGeneration) discard(); // muted and resumed between two callbacks
            if (!enc) return;
            activeGeneration = generation;
        }
        while (len) {
            const auto size = std::min(len, sizeof(frame) - used);
            std::memcpy(reinterpret_cast<uint8_t*>(frame.data()) + used, data, size);
            data += size;
            used += size;
            len -= size;
            if (used == sizeof(frame)) {
                std::array<unsigned char, 1275> packet;
                const auto n = opus_encode(enc, frame.data(), 960, packet.data(), packet.size());
                used = 0;
                if (n > 0) sink(epoch, generation, packet.data(), static_cast<size_t>(n));
            }
        }
    }
};
