#include "playback.h"
#include <cmath>
#include <cstdlib>
#include <cstdio>

static unsigned packets = 0;
static OpusDecoder *decoder = nullptr;
static void check(bool ok) { if (!ok) std::abort(); }
static void decode(uint64_t epoch, uint64_t generation, const uint8_t *data, size_t size)
{
    check(epoch == 23 && data && size && size <= 1275);
    check(generation == (packets < 3 ? 1 : 3));
    std::array<opus_int16, 1920> pcm{};
    check(opus_decode(decoder, data, static_cast<opus_int32>(size), pcm.data(), 960, 0) == 960);
    check(std::any_of(pcm.begin(), pcm.end(), [](int s){ return std::abs(s) > 100; }));
    ++packets;
}

int main()
{
    int err = 0;
    decoder = opus_decoder_create(48000, 2, &err);
    check(decoder && err == OPUS_OK);
    PcPlayback encoder;
    std::array<opus_int16, 1920 * 3> pcm{};
    for (size_t i = 0; i < pcm.size(); ++i) {
        pcm[i] = static_cast<opus_int16>(5000.0 * std::sin(0.07 * (i / 2)));
    }
    const auto data = reinterpret_cast<const uint8_t*>(pcm.data());
    check(encoder.start(22));
    encoder.feed(22, 1, data, 1200, decode);
    encoder.stop();
    check(encoder.start(23));
    encoder.feed(22, 1, data, sizeof(pcm), decode);
    encoder.feed(23, 1, data, 1, decode);
    encoder.feed(23, 1, data, 3000, decode);
    check(packets == 0);
    encoder.feed(23, 1, data + 3000, sizeof(pcm) - 3000, decode);
    check(packets == 3);
    encoder.feed(23, 1, data, 1920, decode);
    encoder.mute(23);
    encoder.feed(23, 2, data, 1920, decode);
    check(packets == 3);
    // No muted callback between generation 2 and 3.
    encoder.feed(23, 3, data, 1920, decode);
    encoder.feed(23, 2, data, sizeof(pcm), decode);
    encoder.mute(22);
    check(packets == 3);
    encoder.feed(23, 3, data + 1920, 1920, decode);
    check(packets == 4);
    encoder.stop();
    encoder.feed(23, 3, data, sizeof(pcm), decode);
    check(packets == 4);
    opus_decoder_destroy(decoder);
    std::puts("48 kHz stereo, 20 ms Opus, split callbacks, mute, revoke and epoch isolation: OK");
}
