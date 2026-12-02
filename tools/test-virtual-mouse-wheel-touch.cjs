'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require('C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/RemotePage.ets'), 'utf8');
const methods = ['canUseVirtualMouseSideControls', 'clearVirtualMouseWheelTimer', 'resetVirtualMouseWheelTouch',
  'scheduleVirtualMouseWheelRepeat', 'clickVirtualMouseWheelFallback', 'handleVirtualMouseWheelTouch', 'releaseVirtualMouseButtons'];
const constants = source.match(/^const VIRTUAL_MOUSE_WHEEL_[A-Z_]+: number = \d+;/gm).join('\n');
const page = methods.map(name => {
  const start = source.indexOf('\n  ' + name + '(');
  assert(start >= 0, name);
  return source.slice(start, source.indexOf('\n  }', start) + 4);
}).join('\n');
const TouchType = { Down: 0, Move: 1, Up: 2, Cancel: 3 };
const SourceType = { TouchScreen: 1, Mouse: 2 };
function fixture() {
  let now = 1000, next = 0, events = [];
  const timers = new Map();
  const Page = vm.runInNewContext(ts.transpile(`${constants}\nclass Page {${page}}\nPage;`), {
    TouchType, SourceType, ConnectionStatus: { CONNECTED: 1 }, Date: { now: () => now },
    setTimeout(fn, delay) { const id = ++next; timers.set(id, { fn, at: now + delay }); return id; },
    clearTimeout(id) { timers.delete(id); }
  });
  const p = Object.assign(new Page(), {
    remotePageVisible: true, showVirtualMouse: true, desktopWindowActive: true, controlMenu: '', connectionStatus: 1,
    virtualMouseSideActive: 0, virtualMouseWheelEpoch: 0, virtualMouseWheelTimer: -1, virtualMouseLastTouchResolvedAt: 0,
    sendVirtualMouseWheel(dir) { events.push(dir); },
    clickVirtualMouseButton(button) { events.push(button); }
  });
  const event = (zone, type, x, y, id = 1, live, anonymous = false) => {
    const point = { windowX: x, windowY: y, id };
    let stopped = false;
    p.handleVirtualMouseWheelTouch(zone, {
      type, changedTouches: anonymous ? [] : [point],
      touches: live ?? (type === TouchType.Up || type === TouchType.Cancel ? [] : [point]),
      stopPropagation() { stopped = true; }
    });
    assert(stopped, 'virtual controls must not leak to remote canvas gestures');
  };
  const tick = ms => {
    const until = now + ms;
    for (;;) {
      const due = [...timers].sort((a, b) => a[1].at - b[1].at)[0];
      if (!due || due[1].at > until) break;
      timers.delete(due[0]); now = due[1].at; due[1].fn();
    }
    now = until;
  };
  return { p, events, timers, tick, event };
}
const { Down, Move, Up, Cancel } = TouchType;
{
  const { p, events, tick, event } = fixture();
  event(-1, Down, 180, 20); event(-1, Up, 180, 20);
  p.clickVirtualMouseWheelFallback(-1, { source: SourceType.TouchScreen });
  tick(500);
  assert.deepEqual(events, [-1]);
  p.clickVirtualMouseWheelFallback(1, { source: SourceType.Mouse });
  assert.deepEqual(events, [-1, 1]);
}
{
  const { events, tick, event } = fixture();
  event(1, Down, 180, 135);
  tick(279); assert.deepEqual(events, [1]);
  tick(1); tick(115); assert.deepEqual(events, [1, 1, 1]);
  event(1, Up, 180, 135); tick(600); assert.deepEqual(events, [1, 1, 1]);
}
{
  const { events, tick, event } = fixture();
  event(2, Down, 180, 65);
  event(2, Move, 180, 71); assert.deepEqual(events, []);
  event(2, Move, 180, 93); event(2, Move, 180, 79);
  event(3, Up, 126, 76); tick(600); assert.deepEqual(events, [1, 1, -1]);
  event(3, Down, 126, 76); event(3, Up, 127, 79); assert.deepEqual(events, [1, 1, -1, 'middle']);
  event(3, Down, 126, 76); event(3, Move, 144, 76); event(3, Up, 126, 76);
  event(3, Down, 126, 76); event(3, Cancel, 126, 76); assert.equal(events.length, 4);
}
{
  const { events, timers, tick, event } = fixture();
  event(1, Down, 180, 135);
  event(3, Down, 126, 76, 2); event(3, Up, 126, 76, 2);
  assert.equal(timers.size, 1, 'another finger must not steal the wheel');
  event(1, Move, 180, 121); assert.equal(timers.size, 0);
  tick(700); assert.deepEqual(events, [1, -1]);
  event(1, Up, 180, 121);
}
for (const stop of ['cancel', 'up without changed touches', 'release', 'window inactive', 'hidden', 'disconnected']) {
  const { p, events, timers, tick, event } = fixture();
  event(-1, Down, 180, 20); tick(280);
  const staleRepeat = [...timers.values()][0].fn;
  if (stop === 'cancel') event(-1, Cancel, 180, 20, 1, [], true);
  if (stop === 'up without changed touches') event(-1, Up, 180, 20, 1, [], true);
  if (stop === 'release') p.releaseVirtualMouseButtons();
  if (stop === 'window inactive') p.desktopWindowActive = false;
  if (stop === 'hidden') p.remotePageVisible = false;
  if (stop === 'disconnected') p.connectionStatus = 0;
  tick(520); staleRepeat(); assert.deepEqual(events, [-1, -1], stop); assert.equal(timers.size, 0);
}
console.log('PASS virtual mouse: detents, hold timing, bidirectional drag, separate middle, touch ownership and cancellation');
