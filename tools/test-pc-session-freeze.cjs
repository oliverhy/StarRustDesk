'use strict';
const fs = require('node:fs');
const path = require('node:path');
const cp = require('node:child_process');
const assert = require('node:assert/strict');
const root = path.resolve(__dirname, '..');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
for (const name of ['h264_decoder', 'vp9_decoder', 'system_video_decoder']) {
  const source = read(`entry/src/main/cpp/core/${name}.cpp`);
  for (const callback of ['onNeedInputBuffer', 'onNewOutputBuffer']) {
    const start = source.indexOf(`::${callback}(`);
    const body = source.slice(start, source.indexOf('\n}', start) + 2);
    assert(body.indexOf('callbackQueue_.post') < body.indexOf('lock(decoder->mutex_)'));
    assert.match(body, /!active->load\(\)/);
    assert.match(body, /decoder->codec_ != codec/);
  }
  assert.match(source, /callbackContext_\.get\(\)/);
  assert.match(source, /stopLocked\(\) \{\s+if \(callbackContext_\) callbackContext_->active->store\(false\)/);
}
const video = read('entry/src/main/cpp/core/video_render.cpp');
const receive = video.slice(video.indexOf('void VideoRender::onFrameReceived'), video.indexOf('uint64_t VideoRender::decodedFrameCount'));
assert.doesNotMatch(receive, /renderFrameNow|flushPendingFrames\(\)/);
assert.match(receive, /queuePendingFrame/);
assert.match(receive, /flushPendingFramesAsync/);
assert.match(video, /pendingFrameBytes_ \+ frame.data.size\(\) > MAX_PENDING_BYTES/);
assert.match(video, /frameWorker_\.post/);
for (const operation of ['resetSession', 'rebindSurface', 'restartDecoder']) {
  const start = video.indexOf(`void VideoRender::${operation}(`);
  const body = video.slice(start, video.indexOf('\n}', start) + 2);
  assert.match(body, /rendering\(renderMutex_\)/);
}
const rust = read('entry/src/main/rust/src/lib.rs');
assert.match(rust, /health_timer.tick\(\)/);
assert.match(rust, /health.received\(last_message_at\)/);
assert.match(rust, /video_messages > 0 && test_delay_messages > 0/);
assert.match(rust, /session_health::display_rect\(&CURRENT_DISPLAY, &DISPLAY_INFOS\)/);
assert.doesNotMatch(rust, /DISPLAY_INFOS.try_lock\(\)/);

const vswhere = 'C:/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe';
const vs = cp.execFileSync(vswhere, ['-latest', '-products', '*', '-requires',
  'Microsoft.VisualStudio.Component.VC.Tools.x86.x64', '-property', 'installationPath'], {encoding:'utf8'}).trim();
const out = path.join(root, 'build-artifacts/pc-session-freeze-tests');
fs.mkdirSync(out, {recursive:true});
const exe = path.join(out, 'test-video-task-queue.exe');
// Run the real snapshot, software presentation and rebind code with a fake
// native window. Block one write deliberately, without touching a real screen.
const fixture = path.join(out, 'test-video-surface.cpp');
const surfaceExe = path.join(out, 'test-video-surface.exe');
const implementation = name => {
  const start = video.indexOf(name + '(');
  assert(start >= 0, name);
  const end = video.indexOf('\n}', start);
  assert(end > start);
  return video.slice(start, end + 2);
};
const bodies = ['VideoRender& VideoRender::instance', 'void VideoRender::onFrameReceived',
  'void VideoRender::queuePendingFrame', 'void VideoRender::markDecodedFrame',
  'bool VideoRender::presentSoftwareFrame', 'VideoFrameSnapshot VideoRender::getLatestFrame',
  'void VideoRender::rebindSurface', 'void VideoRender::resetSession'].map(implementation).join('\n');
fs.writeFileSync(fixture, `
#include <chrono>
#include <future>
#include <string>
#include <cassert>
#include "video_render.h"
#define OH_LOG_INFO(...) ((void)0)
using namespace std::chrono_literals;
struct DiagnosticLog {
    static DiagnosticLog& instance() { static DiagnosticLog log; return log; }
    void append(const char*, const char*, const std::string&) {}
};
std::mutex g_decoderMutex;
std::atomic<bool> g_releaseInProgress{false};
enum class ActiveDecoder { None, SoftwareVP9, SoftwareVP8, SoftwareAV1 };
ActiveDecoder g_activeDecoder = ActiveDecoder::SoftwareVP9;
void releaseEveryDecoder() {}
void releaseActiveDecoder() {}
void VideoRender::flushPendingFramesAsync() {} // Retain queued input until reset.
std::promise<void> writing, binding, resume;
struct XComponentRender {
    static XComponentRender& instance() { static XComponentRender target; return target; }
    bool renderBGRAFrame(const uint8_t*, int, int, int) {
        writing.set_value();
        resume.get_future().wait();
        return true;
    }
    void rebindSurface(const std::string&) {}
    void* window() { return this; }
};
${bodies}
int main() {
    auto& r = VideoRender::instance();
    const uint8_t data[4] = {};
    auto writer = std::async(std::launch::async, [&]{ return r.presentSoftwareFrame(2, data, 4, 1, 1); });
    writing.get_future().wait();
    auto bind = std::async(std::launch::async, [&]{ binding.set_value(); r.rebindSurface("new"); });
    binding.get_future().wait();
    assert(bind.wait_for(40ms) == std::future_status::timeout);
    assert(!r.getLatestFrame().hasFrame);
    resume.set_value();
    assert(writer.get());
    bind.get();
    auto f = r.getLatestFrame();
    assert(f.surfaceRevision == 1 && f.rendered == 1 && !f.hasFrame && !f.surfaceHasDecoded && !f.surfaceHasInput);
    r.onFrameReceived(data, 4, 1, 1, true, 0);
    assert(r.getLatestFrame().surfaceHasInput);
    r.rebindSurface("resized");
    f = r.getLatestFrame();
    assert(f.surfaceRevision == 2 && f.surfaceHasInput && !f.surfaceHasDecoded && f.received == 1);
    r.markDecodedFrame(2, 1, 1, 2, false);
    f = r.getLatestFrame();
    assert(f.surfaceHasDecoded && !f.hasFrame && f.rendered == 1 && f.width == 0);
    r.markDecodedFrame(2, 1, 1, 2, true);
    f = r.getLatestFrame();
    assert(f.hasFrame && f.rendered == 2 && f.width == 1 && f.height == 1);
    r.resetSession();
    f = r.getLatestFrame();
    assert(!f.hasFrame && !f.surfaceHasDecoded && !f.surfaceHasInput && !f.surfaceRevision && !f.rendered);
}
`);
function runNative(source, binary) {
  const command = `call "${path.join(vs, 'VC/Auxiliary/Build/vcvars64.bat')}" >nul && ` +
    `cl /nologo /std:c++17 /EHsc /O2 /I"${path.join(root, 'entry/src/main/cpp/core')}" ` +
    `"${source}" /Fe:"${binary}" /Fo:"${out}/"`;
  cp.execFileSync('cmd.exe', ['/d','/s','/c',command], {cwd:root,windowsVerbatimArguments:true,stdio:'inherit'});
  process.stdout.write(cp.execFileSync(binary, [], {encoding:'utf8', timeout:10000}));
}
runNative(path.join(root, 'tools/native/test-video-task-queue.cpp'), exe);
runNative(fixture, surfaceExe);
console.log('PASS concurrent software presentation, per-target progress and session reset');
const rustc = path.join(process.env.USERPROFILE, '.cargo/bin/rustc.exe');
const rustExe = path.join(out, 'test-session-health.exe');
cp.execFileSync(rustc, ['--edition=2021', '--test', path.join(root, 'entry/src/main/rust/src/session_health.rs'), '-o', rustExe], {cwd:root,stdio:'pipe'});
process.stdout.write(cp.execFileSync(rustExe, [], {encoding:'utf8', timeout:10000}));
console.log('PASS PC session freeze integration guards');
