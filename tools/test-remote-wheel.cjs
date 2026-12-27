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
  const sent = [], logs = [], buttons = [];
  let now = 1000;
  const ctx = vm.createContext({ Date: {now: () => now}, Math, Number,
    SourceType: {Mouse: 2}, SourceTool: {TOUCHPAD: 9, MOUSE: 7},
    AxisAction: {BEGIN: 1, UPDATE: 2, END: 3}, TouchType: {Down: 1, Move: 2, Up: 3, Cancel: 4},
    ConnectionStatus: {CONNECTED: 1}, RustDeskNapi: {appendDiagnosticLog: (...v) => logs.push(v)},
    ConnectionService: {sendMouseWheel: (...v) => sent.push(v)} });
  const names = ['handleRemoteAxis','dispatchPhysicalWheel','handleRemoteTouch','handlePadContacts','touchGesturePoint'];
  vm.runInContext(ts.transpile('class Page {'+names.map(method).join('\n')+'}; globalThis.Page=Page;'),ctx);
  const p = Object.assign(new ctx.Page(), {connectionStatus: 1, remoteWheel: new Normalizer(),
    wheelDiagnosticAt: 0, wheelDiagnosticEvents: 0, wheelDiagnosticLimited: 0,
    syncModifiersFromPointerEvent() {}, stopEdgeAutoPan() {}, clearLongPressTimer() {}, clearTapTimer() {},
    handlePointerCompatibilityTouch(e) {buttons.push(e.type);}, requestRemoteInputFocus() {},
    sendLeftUp() {buttons.push('release'); this.leftButtonHeld=false;} });
  const axis = (dy, action=2, deviceId=17) => {
    now += 16;
    p.handleRemoteAxis({action, sourceTool:9, deviceId,
      getHorizontalAxisValue:()=>0, getVerticalAxisValue:()=>dy});
  };
  const touch = (type, y, n=2, separation=30) => {
    now += 16;
    const points = [0,1,2].map(id=>({windowX: id*separation, windowY:y, id}));
    p.handleRemoteTouch({type, deviceId:17, sourceTool:9, source:1, touches:points.slice(0,n),
      changedTouches: type===3 ? points.slice(n) : [], stopPropagation() {}});
  };
  return {p, sent, buttons, logs, axis, touch, wait(ms) {now += ms;}};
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
console.log(`${count} remote wheel tests passed`);
