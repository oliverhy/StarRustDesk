'use strict';
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = path.resolve(__dirname, '..');
const source = fs.readFileSync(path.join(root, 'entry/src/main/ets/model/RemoteWheelNormalizer.ets'), 'utf8');
const page = fs.readFileSync(path.join(root, 'entry/src/main/ets/pages/RemotePage.ets'), 'utf8').replace(/\r\n/g, '\n');
const context = vm.createContext({exports: {}, Math, Number});
vm.runInContext(ts.transpileModule(source, {compilerOptions: {module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021}}).outputText, context);
const Normalizer = context.exports.RemoteWheelNormalizer;
let count = 0;
const test = (name, run) => {run(); count++; console.log('PASS ' + name);};
test('logged 88/89-detent jumps become one detent without an integer backlog', () => {
  const n = new Normalizer();
  for (const [i, raw] of [1100, 1112.5, -1100, 1100, -1100].entries()) {
    const result = n.convert(0, raw, 'mouse', 1, i * 100);
    assert.equal(result.y, Math.sign(raw)); assert.equal(result.limited, true);
  }
  assert.equal(n.convert(0, 0, 'mouse', 1, 600).y, 0);
});
test('normal mouse notches, horizontal input, fractions and reversal', () => {
  const n = new Normalizer();
  assert.equal(n.convert(15, -15, 'mouse', 1, 0).x, 1);
  assert.equal(n.convert(0, 5, 'mouse', 1, 40).y, 0);
  assert.equal(n.convert(0, 5, 'mouse', 1, 80).y, 0);
  assert.equal(n.convert(0, -15, 'mouse', 1, 120).y, -1);
});
test('continuous touchpad fractions accumulate independently of mouse angle units', () => {
  const n = new Normalizer();
  assert.equal(n.convert(0, 6.25, 'touchpad', 2, 0).y, 0);
  assert.equal(n.convert(0, 6.25, 'touchpad', 2, 40).y, 1);
  assert.equal(n.convert(0, -4000, 'touchpad', 2, 80).y, -3);
  assert.equal(n.convert(0, -1, 'touchpad', 2, 120).y, 0);
});
test('touch and virtual inputs are bounded and do not inherit another source remainder', () => {
  const n = new Normalizer();
  n.convert(0, 12, 'touchpad', 1, 0);
  assert.equal(n.convert(0, 1, 'virtual', -1, 1).y, 1);
  assert.equal(n.convert(0, 1200, 'touch', -1, 2).y, 3);
  assert.equal(n.convert(0, 0, 'touch', -1, 40).y, 0);
});
test('burst output has a bounded budget and no delayed replay', () => {
  const n = new Normalizer(); let total = 0;
  for (let i = 0; i < 32; i++) total += n.convert(0, 1500, 'mouse', 1, i).y;
  assert.equal(total, 3);
  assert.equal(n.convert(0, 0, 'mouse', 1, 32).y, 0);
  assert.equal(n.convert(0, 15, 'mouse', 1, 33).y, 1);
});
test('device change, inactivity, clock reversal and explicit reset clear fractions', () => {
  for (const [device, time, reset] of [[2, 1, false], [1, 300, false], [1, -1, false], [1, 1, true]]) {
    const n = new Normalizer(); n.convert(0, 10, 'mouse', 1, 0); if (reset) n.reset();
    assert.equal(n.convert(0, 5, 'mouse', device, time).y, 0);
  }
});
test('non-finite input never reaches the protocol and next event recovers', () => {
  for (const value of [NaN, Infinity, -Infinity]) {
    const n = new Normalizer(); assert.equal(n.convert(0, value, 'mouse', 1, 0).y, 0);
    assert.equal(n.convert(0, 15, 'mouse', 1, 1).y, 1);
  }
});
test('actual axis handler preserves modifiers, direction, gates and sampled diagnostics', () => {
  function method(name) {const a = page.indexOf('\n  ' + name + '('); assert(a >= 0); return page.slice(a, page.indexOf('\n  }', a) + 4);}
  const sent = [], logs = []; let modifiers = 0;
  const sandbox = vm.createContext({Date: {now: () => 1000}, Math, Number, SourceTool: {TOUCHPAD: 5},
    AxisAction: {BEGIN: 1, UPDATE: 2, END: 3}, ConnectionStatus: {CONNECTED: 1},
    RustDeskNapi: {appendDiagnosticLog: (...v) => logs.push(v)},
    ConnectionService: {sendMouseWheel: (...v) => sent.push(v)}});
  vm.runInContext(ts.transpile('class Page {' + method('handleRemoteAxis') + method('dispatchPhysicalWheel') +
    '}; globalThis.Page = Page;'), sandbox);
  const p = Object.assign(new sandbox.Page(), {connectionStatus: 1, remoteWheel: new Normalizer(),
    wheelDiagnosticAt: 0, wheelDiagnosticEvents: 0, wheelDiagnosticLimited: 0,
    syncModifiersFromPointerEvent: () => modifiers++, stopEdgeAutoPan() {}, clearLongPressTimer() {},
    clearTapTimer() {}, requestRemoteInputFocus() {}});
  const event = {action: 2, sourceTool: 7, deviceId: 1, scrollStep: 3,
    getHorizontalAxisValue: () => 0, getVerticalAxisValue: () => 1100};
  p.handleRemoteAxis(event); assert.deepEqual(sent, [[0, -1]]); assert.equal(modifiers, 1);
  assert.match(logs[0][1], /source=mouse tool=7 result=dispatch.*limited=1/);
  assert.doesNotMatch(logs[0][1], /1100|raw_|device/);
  p.controlMenu = 'more'; p.handleRemoteAxis(event); assert.equal(sent.length, 1);
  p.controlMenu = ''; p.handleRemoteAxis({...event, action: 3});
  assert.equal(sent.length, 1);
});
function padHarness() {
  const method = name => {
    const a = page.indexOf('\n  ' + name + '(');
    assert(a >= 0, name);
    return page.slice(a, page.indexOf('\n  }', a) + 4);
  };
  const sent = [], logs = [], buttons = [], packets = [];
  let now = 1000;
  const ctx = vm.createContext({ Date: {now: () => now}, Math, Number,
    SourceType: {Mouse: 2}, SourceTool: {TOUCHPAD: 9, MOUSE: 7},
    INPUT_MODE_TOUCH: 'touch', INPUT_MODE_MOUSE: 'mouse', MULTI_TOUCH_MOVE_THRESHOLD: 8, PINCH_DISTANCE_THRESHOLD: 12,
    AxisAction: {BEGIN: 1, UPDATE: 2, END: 3}, TouchType: {Down: 1, Move: 2, Up: 3, Cancel: 4},
    ConnectionStatus: {CONNECTED: 1}, RustDeskNapi: {appendDiagnosticLog: (...v) => logs.push(v)},
    ConnectionService: {
      sendMouseWheel(...v) { packets.push(['wheel', ...v]); sent.push(v); },
      sendMouseEvent(...v) { packets.push(['mouse', ...v]); return p.moveResult; }
    } });
  const names = ['handleRemoteAxis','dispatchPhysicalWheel','handleRemoteTouch','handlePadContacts','touchGesturePoint',
    'handleMultiTouch','finishMultiTouchGesture','cancelActiveTouchGesture','sendTouchScroll','syncOrdinaryMouseButtonPosition'];
  vm.runInContext(ts.transpile('class Page {'+names.map(method).join('\n')+'}; globalThis.Page=Page;'),ctx);
  const p = Object.assign(new ctx.Page(), {connectionStatus: 1, remoteWheel: new Normalizer(),
    inputMode: 'touch', zoomScale: 1, touchSequenceMaxFingers: 0, remoteWidth: 1000, remoteHeight: 600, moveResult: 0,
    updatePointerFromLocal(x,y) { return {x,y}; }, endLocalPointerGesture() {}, flushPendingTap() {},
    ensurePointerInitialized() {}, clampViewportOffset() {}, applyPinchTransform() { packets.push(['pinch']); },
    releaseHeldMouseButtons() {}, displaySwipe: {reset() {}}, discardViewportPanFrame() {},
    wheelDiagnosticAt: 0, wheelDiagnosticEvents: 0, wheelDiagnosticLimited: 0,
    syncModifiersFromPointerEvent() {}, stopEdgeAutoPan() {}, clearLongPressTimer() {}, clearTapTimer() {},
    handlePointerCompatibilityTouch(e) {buttons.push(e.type);}, requestRemoteInputFocus() {},
    sendLeftUp() {buttons.push('release'); this.leftButtonHeld=false;} });
  const axis = (dy, action=2, deviceId=17) => {
    now += 16;
    p.handleRemoteAxis({action, sourceTool:9, deviceId,
      getHorizontalAxisValue:()=>0, getVerticalAxisValue:()=>dy});
  };
  const touch = (type, y, n=2, separation=30, tool=9, elapsed=16, x=0) => {
    now += elapsed;
    const points = [0,1,2].map(id=>({x: x+id*separation, y, windowX: x+id*separation, windowY:y, id}));
    p.handleRemoteTouch({type, deviceId:17, sourceTool:tool, source:1, touches:points.slice(0,n),
      changedTouches: type===3 ? points.slice(n) : [], stopPropagation() {}});
  };
  const finger = (type, y, elapsed=16, separation=30, x=0) => touch(type, y, type===3 ? 1 : 2, separation, 1, elapsed, x);
  return {p, sent, buttons, packets, logs, axis, touch, finger, wait(ms) {now += ms;}};
}
test('pad short swipes match 1.3.6, consume no END sample, and expire on pause, cancel or device change', () => {
  const h=padHarness();
  h.axis(0,1); h.axis(12); h.axis(12); h.axis(12); h.axis(12,3);
  assert.deepEqual(h.sent,[[0,-1],[0,-1]]);
  for (const which of ['next','idle','reverse','cancel','other']) {
    const {axis,wait,sent}=padHarness();
    axis(7); axis(7,which==='cancel'?4:3); wait(which==='idle'?300:20);
    axis(0,1); axis(which==='reverse'?-7:7,2,which==='other'?18:17);
    assert.deepEqual(sent,which==='next'?[[0,-1]]:[],which);
  }
});
test('two physical contacts scroll only once with or without a simultaneous axis; no click on release', () => {
  for (const path of ['contact','axis-first','contact-first']) {
    const {axis,touch,sent,buttons}=padHarness();
    axis(0,1); touch(1,100);
    if (path==='axis-first') axis(13);
    touch(2,113);
    if (path==='contact-first') axis(13);
    touch(3,113,1); touch(2,140,1); touch(3,140,0);
    assert.deepEqual(sent,[[0,-1]],path);
    assert.deepEqual(buttons,[],path);
    touch(1,130,1); touch(3,130,0);
    assert.deepEqual(buttons,[1,3]);
  }
});
test('contacts release a prior compatibility press once, ignore pinch, cancel, menu and unfocused movement', () => {
  const {p,touch,sent,buttons}=padHarness();
  p.compatibilityLeftSequence=true; p.leftButtonHeld=true;
  touch(1,100); touch(2,101,2,80); touch(4,101,0);
  p.controlMenu='more'; touch(1,130); touch(2,205);
  p.controlMenu=''; p.desktopWindowActive=false; touch(1,130); touch(2,205);
  assert.deepEqual(buttons,['release']); assert.deepEqual(sent,[]);
});
test('screen scroll counts the full stroke, including pre-threshold and fast samples', () => {
  for (const [step, elapsed] of [[2,20], [1,8], [6,4], [12,5], [-2,16]]) {
    const h = padHarness();
    h.finger(1,100);
    for (let dy = step; Math.abs(dy) <= 12; dy += step) h.finger(2,100+dy,elapsed);
    h.finger(3,100 + Math.sign(step)*12);
    assert.deepEqual(h.sent, [[0, -Math.sign(step)]], step + ' per ' + elapsed + 'ms');
  }
});
test('direct touch positions at the original centroid once, before any wheel packet', () => {
  const h = padHarness();
  h.finger(1,100);
  h.finger(2,105);
  h.finger(2,112);
  h.finger(2,124);
  h.finger(3,124);
  assert.deepEqual(h.packets, [['mouse',15,100,0],['wheel',0,-1],['wheel',0,-1]]);
});
test('ordinary two-finger taps and pinches never dispatch a wheel or warping move', () => {
  const h = padHarness();
  h.finger(1,100); h.finger(2,100,20,60); h.finger(3,100);
  assert.deepEqual(h.packets, [['pinch']]);
  const tap = padHarness();
  tap.finger(1,100); tap.finger(2,102); tap.finger(3,102);
  assert.deepEqual(tap.packets.map(v=>v[3]), [0,3,4]);
});
test('touchpad-style, virtual mouse and relative inputs keep the cursor in place', () => {
  for (const opts of [{inputMode:'mouse'}, {showVirtualMouse:true}, {relativeMouseEnabled:true}]) {
    const h = padHarness();
    Object.assign(h.p, opts);
    h.finger(1,100); h.finger(2,112); h.finger(3,112);
    assert.deepEqual(h.packets, [['wheel',0,-1]]);
  }
  const h = padHarness();
  h.p.sendTouchScroll(-12,0);
  assert.deepEqual(h.packets, [['wheel',1,0]]);
});
test('a rejected move never scrolls another window; next step retries positioning', () => {
  const h = padHarness();
  h.p.moveResult = -1;
  h.finger(1,100); h.finger(2,112);
  assert.deepEqual(h.packets, [['mouse',15,100,0]]);
  h.p.moveResult = 0;
  h.finger(2,124);
  assert.deepEqual(h.packets.slice(1), [['mouse',15,100,0],['wheel',0,-1]]);
});
test('continuous finger scroll survives a pause but does not leak into the next stroke', () => {
  const slow = padHarness();
  slow.finger(1,100);
  for (let i = 1; i <= 12; ++i) slow.finger(2,100+i,300);
  slow.finger(3,112);
  assert.deepEqual(slow.sent, [[0,-1]]);
  const h = padHarness();
  h.finger(1,100); h.finger(2,111); h.finger(3,111);
  h.touch(3,111,0,30,1);
  h.finger(1,200); h.finger(2,213); h.finger(3,213);
  assert.deepEqual(h.packets, [['mouse',15,200,0], ['wheel',0,-1]]);
});
test('scroll detents add up in both directions, then stop on reversal, cancel or pause for pads', () => {
  const wheel = new Normalizer();
  for (const [i,step] of [2,2,2,2,2,2].entries()) {
    const s = wheel.convert(step,-step,'touch',-1,i*18);
    assert.equal(s.x, i===5 ? 1 : 0); assert.equal(s.y, i===5 ? -1 : 0);
  }
  for (const path of ['touchpad','touchpad-contact']) {
    wheel.reset();
    assert.equal(wheel.convert(0,10,path,1,0).y,0);
    assert.equal(wheel.convert(0,-10,path,1,10).y,0);
    assert.equal(wheel.convert(0,-5,path,1,276).y,0);
    wheel.reset();
    assert.equal(wheel.convert(0,-10,path,1,280).y,0);
  }
});
test('horizontal scroll cancels cleanly; held or unfocused contacts cannot resume it', () => {
  const h = padHarness();
  h.finger(1,100);
  for (let x=1; x<=12; x++) h.finger(2,100,6,30,x);
  h.finger(4,100);
  h.finger(2,150);
  h.finger(3,150);
  assert.deepEqual(h.packets, [['mouse',15,100,0], ['wheel',-1,0]]);
  h.p.desktopWindowActive = false;
  h.finger(1,200); h.finger(2,230); h.finger(3,230);
  assert.equal(h.packets.length, 2);
});
test('invalid target, disconnected session and sub-threshold drift cannot scroll another panel', () => {
  for (const opts of [{connectionStatus:0}, {remoteWidth:0}, {remoteHeight:0}]) {
    const h = padHarness();
    Object.assign(h.p,opts);
    h.finger(1,100); h.finger(2,112); h.finger(3,112);
    assert.deepEqual(h.packets, []);
  }
  const h = padHarness();
  h.finger(1,100); h.finger(2,111.99); h.finger(3,111.99);
  assert.deepEqual(h.packets, []);
});
test('tiny high-resolution axis samples reach the exact detent in either direction', () => {
  for (const [source,count] of [['touchpad',125], ['touchpad-contact',125], ['touch',120]]) {
    const n = new Normalizer();
    for (let i=1; i<=count*2; i++) {
      const step = n.convert(0.1,-0.1,source,12,i*8);
      assert.equal(step.x,i%count===0 ? 1 : 0,source + ' sample ' + i);
      assert.equal(step.y,i%count===0 ? -1 : 0);
    }
  }
});
test('small contact jitter cannot block a real pad axis or let it scroll twice', () => {
  for (const jitter of [0.25, 1, 2]) {
    const {axis, touch, sent, buttons} = padHarness();
    touch(1, 100);
    for (let i = 1; i <= 8; ++i) {
      touch(2, 100 + i * jitter);
      axis(13);
    }
    touch(3, 120, 0);
    assert.deepEqual(sent, Array(8).fill([0, -1]), 'jitter=' + jitter);
    assert.deepEqual(buttons, []);
  }
});
test('two sub-step input streams accumulate separately and produce just one scroll', () => {
  for (const axisFirst of [false, true]) {
    const {axis, touch, sent} = padHarness();
    touch(1, 100);
    for (let i = 1; i <= 4; ++i) {
      if (axisFirst) axis(6.25);
      touch(2, 100 + 6.25 * i);
      if (!axisFirst) axis(6.25);
      assert.equal(sent.length, Math.floor(i / 2));
    }
  }
});
test('a weak axis cannot starve a contact-only pad; no stale replay on device change', () => {
  const h = padHarness();
  h.touch(1, 100);
  h.axis(1);
  h.touch(2, 113);
  assert.deepEqual(h.sent, [[0, -1]]);
  h.axis(13);
  assert.equal(h.sent.length, 1);
  h.axis(13, 2, 21);
  assert.equal(h.sent.length, 2);
});
test('pad ownership expires after real output, not the last sub-step sample', () => {
  const n = new Normalizer();
  assert.equal(n.convert(0, 13, 'touchpad-contact', 5, 0).y, 1);
  assert.equal(n.convert(0, 1, 'touchpad-contact', 5, 100).y, 0);
  assert.equal(n.convert(0, 13, 'touchpad', 5, 110).y, 0);
  assert.equal(n.convert(0, 13, 'touchpad', 5, 135).y, 1);
  assert.equal(n.convert(0, 15, 'mouse', 5, 136).y, 1);
});
console.log(`${count} remote wheel tests passed`);
