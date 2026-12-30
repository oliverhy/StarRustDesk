'use strict';
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = path.resolve(__dirname, '..');
const read = file => fs.readFileSync(path.join(root, 'entry/src/main/ets', file), 'utf8');
const model = { exports: {} };
const tablet = { exports: {} };
vm.runInNewContext(ts.transpile(read('model/TabletPortraitInput.ets')), tablet);
vm.runInNewContext(ts.transpile(read('model/FoldHoverLayout.ets')), model);
const { foldHoverLayout, isFoldHoverPosture, manualSplitKeyboardLayout, MANUAL_SPLIT_KEYBOARD_OPTION } = model.exports;
const layout = foldHoverLayout(690, 658, { x: -10, y: 301, width: 720, height: 12 });
assert.equal(layout.top, 297);
assert.equal(layout.lowerStart, 317);
assert.equal(layout.lowerHeight, 341);
assert.equal(foldHoverLayout(690, 658, { x: 330, y: 0, width: 18, height: 658 }), undefined);
assert.equal(foldHoverLayout(690, 280, { x: 0, y: 155, width: 690, height: 12 }), undefined);
assert.equal(foldHoverLayout(690, 658, { x: 100, y: 301, width: 720, height: 12 }), undefined);
assert.equal(foldHoverLayout(690, 658, { x: 0, y: NaN, width: 690, height: 12 }), undefined);
for (const angle of [1, 45, 75, 90, 110, 120, 124.9]) {
  assert(isFoldHoverPosture(true, true, [angle]), 'enter at ' + angle);
}
for (const angle of [-1, 0, 125, 125.1, 135, 180, NaN, Infinity]) {
  assert(!isFoldHoverPosture(true, true, [angle]), 'do not split at ' + angle);
}
assert(isFoldHoverPosture(true, true, []));
assert(!isFoldHoverPosture(true, true, [120, 120]));
assert(!isFoldHoverPosture(false, true, [120]));
assert(!isFoldHoverPosture(true, false, [120]));
assert.equal(manualSplitKeyboardLayout(360, 740, 450).top, 290);
assert.equal(manualSplitKeyboardLayout(690, 658, 100, layout).lowerStart, 317);
assert.equal(manualSplitKeyboardLayout(210, 740, 0), undefined);
const page = read('pages/RemotePage.ets');
function method(name) {
  const start = page.indexOf('\n  ' + name + '(');
  assert(start >= 0, name);
  return page.slice(start, page.indexOf('\n  }', start) + 4);
}
const events = [];
const timers = new Map();
const dueAt = new Map();
let nextTimer = 0;
let now = 1000;
let imeOpenRequests = 0;
let avoidMode = '';
let localPreference = '';
const TouchType = { Down: 0, Up: 1, Move: 2, Cancel: 3 };
const sandbox = { TouchType, ConnectionStatus: { CONNECTED: 1 }, VIRTUAL_MODIFIER_CTRL: 17,
  ...tablet.exports, deviceInfo: { deviceType: 'phone' }, MODIFIER_MASK_CTRL: 1, MODIFIER_MASK_SHIFT: 2, MODIFIER_MASK_META: 8,
  isFoldHoverPosture,
  display: { FoldStatus: { FOLD_STATUS_HALF_FOLDED: 1 }, getFoldStatus: () => 1,
    FoldDisplayMode: { FOLD_DISPLAY_MODE_FULL: 1 }, getFoldDisplayMode: () => 1 },
  manualSplitKeyboardLayout, MANUAL_SPLIT_KEYBOARD_OPTION, KeyboardAvoidMode: { NONE: 'none' },
  Date: { now: () => now },
  setTimeout: (callback, delay) => { timers.set(++nextTimer, callback); dueAt.set(nextTimer, now + delay); return nextTimer; },
  clearTimeout: id => { timers.delete(id); dueAt.delete(id); },
  ConnectionService: { sendMouseEvent: (x, y, action) => events.push(action),
    sendMouseWheel: (x, y) => events.push(['scroll',x,y]),
    sendKeyEvent: code => events.push(['key', code]), sendShortcutKey: (key, mods) => events.push(['shortcut', key, mods]) },
  RustDeskNapi: { appendDiagnosticLog() {}, getInputCapabilities: () => 0, setOption(key, value) {
    assert.equal(key, 'remote-split-keyboard'); localPreference = value;
  } } };
const functions = ['applyFoldHoverLayout', 'releaseFoldHoverInputs', 'releaseFoldPadPointer', 'setFoldHoverPadOpen',
  'foldHoverCanInput', 'splitTrackpadCanInput', 'handleFoldHoverKey', 'syncFoldPadPointer', 'handleFoldPadButton', 'handleFoldPadTouch',
  'finishFoldPadGesture', 'clearFoldPadTap', 'canClickFoldPad', 'flushFoldPadTap', 'tapFoldPad', 'beginFoldPadContact', 'sendTouchScroll',
  'canUseManualSplitKeyboard', 'getSplitInputPageHeight', 'readManualSplitKeyboardLayout', 'toggleManualSplitKeyboard',
  'closeManualSplitKeyboard', 'handleTabletKey', 'handleTabletWheel', 'scheduleTabletWheel',
  'readFoldHoverLayout', 'refreshFoldHoverLayout'];
const constants = page.match(/^const FOLD_PAD_[A-Z_]+: number = \d+;/gm).join('\n');
vm.runInNewContext(ts.transpile(constants + '\nclass FoldPage {' + functions.map(method).join('\n') +
  '} globalThis.FoldPage = FoldPage;'), sandbox);
const wheelModel = { exports: {} };
vm.runInNewContext(ts.transpile(read('model/RemoteWheelNormalizer.ets')), wheelModel);
const p = Object.assign(new sandbox.FoldPage(), {
  foldHoverTop: 0, foldPadButton: 0, foldPadTouchId: -1, foldPadSecondId: -1, remoteWidth: 1920, remoteHeight: 1080,
  foldPadButtonTouchId: -1, foldPadTapTimer: -1,
  remoteSplitInputMode: 'none', remotePageVisible: true, foldHoverTimer: -1, pageWidth: 690, pageHeight: 658,
  keyboardLayoutHeight: 0, controlMenuKeyboardInset: 0, isHandheldDevice: () => true,
  foldHoverListening: true, foldAngles: [90], readHorizontalFoldLayout: () => layout, setControlMenu() {},
  getUIContext: () => ({ setKeyboardAvoidMode: mode => { avoidMode = mode; } }),
  openRemoteKeyboard() { imeOpenRequests++; this.showKeyboardPanel = true; },
  zoomScale: 1, connectionStatus: 1, lastAbsX: 30, lastAbsY: 20, updatePointerFromDelta() {},
  beginLocalPointerGesture() {}, endLocalPointerGesture() {}, ensurePointerInitialized() {},
  clearTapTimer() {}, clearLongPressTimer() {}, stopEdgeAutoPan() {}, releaseRemoteNavigationKeys() {},
  cancelActiveTouchGesture() {}, releaseVirtualModifiers() { this.virtualCtrlSelected = false; },
  closeRemoteKeyboard() { this.showKeyboardPanel = false; },
  sendLeftDown() { this.leftButtonHeld = true; events.push(1); },
  sendLeftUp() { this.leftButtonHeld = false; events.push(2); },
  sendLeftClick() { events.push(1, 2); },
  sendRightDown() { this.rightButtonHeld = true; events.push(3); },
  sendRightUp() { this.rightButtonHeld = false; events.push(4); },
  remoteWheel: new wheelModel.exports.RemoteWheelNormalizer(),
  getPrintableShortcutKeyCode(key) { return key.charCodeAt(0); },
  toggleVirtualModifier(code) { if (code === 17) this.virtualCtrlSelected = !this.virtualCtrlSelected; },
  getVirtualModifierMask() { return this.virtualCtrlSelected ? 1 : 0; },
  sendKeyboardTextSegment(key) { events.push(['text', key]); },
});
const e = (type, touches, changedTouches = touches) => ({ type: TouchType[type], touches, changedTouches, stopPropagation() {} });
const a = { id: 1, windowX: 30, windowY: 25 };
const b = { id: 2, windowX: 40, windowY: 25 };
const c = { id: 3, windowX: 40, windowY: 55 };
function advance(ms) {
  const until = now + ms;
  while (true) {
    const [next, time] = [...dueAt].filter(([id, time]) => timers.has(id) && time <= until)
      .sort((left, right) => left[1] - right[1])[0] ?? [];
    if (next === undefined) break;
    now = time;
    const callback = timers.get(next);
    timers.delete(next); dueAt.delete(next);
    callback();
  }
  now = until;
}
const tap = (point = a) => {
  p.handleFoldPadTouch(e('Down', [point]));
  advance(20);
  p.handleFoldPadTouch(e('Up', [], [point]));
};
const pair = () => {
  p.handleFoldPadTouch(e('Down', [a]));
  advance(35);
  p.handleFoldPadTouch(e('Down', [a, b], [b]));
};
function foldTo(angle) {
  p.foldAngles = [angle];
  p.refreshFoldHoverLayout();
}
foldTo(125);
advance(500);
assert.equal(p.remoteSplitInputMode, 'none', '125 degrees is excluded');
foldTo(124.9);
advance(299);
assert.equal(p.remoteSplitInputMode, 'none');
foldTo(125);
advance(300);
assert.equal(p.remoteSplitInputMode, 'none', 'returning to 125 cancels pending entry');
foldTo(90);
advance(300);
assert.equal(p.remoteSplitInputMode, 'hover');
assert.equal(p.foldHoverTop, layout.top);
assert.equal(p.foldHoverLowerStart, layout.lowerStart);
foldTo(45);
assert.equal(p.remoteSplitInputMode, 'hover', 'a smaller angle keeps the keyboard open');
foldTo(125);
assert.equal(p.remoteSplitInputMode, 'none', 'exit at the same threshold');
assert.equal(p.connectionStatus, 1);
foldTo(124.9);
advance(300);
assert.equal(p.remoteSplitInputMode, 'hover', 're-enter just below 125');
p.handleFoldHoverKey('A');
p.handleFoldHoverKey('Ctrl');
p.handleFoldHoverKey('C');
assert.deepEqual(events.splice(0), [['text', 'a'], ['shortcut', 67, 1]]);
p.setFoldHoverPadOpen(true);
tap();
advance(259);
assert.deepEqual(events.splice(0), [], 'wait for a possible second tap');
advance(1);
assert.deepEqual(events.splice(0), [0, 1, 2]);
tap();
advance(65);
tap({ ...a, windowX: 34 });
assert.deepEqual(events.splice(0), [0, 1, 2, 1, 2], 'double tap sends two balanced clicks immediately at one hotspot');
advance(300);
assert.deepEqual(events.splice(0), [], 'no delayed third click after a double tap');
tap();
advance(55);
tap({ ...a, windowX: 66 });
assert.deepEqual(events.splice(0), [0, 1, 2], 'far-apart taps resolve as independent singles');
advance(260);
assert.deepEqual(events.splice(0), [0, 1, 2]);
pair();
advance(35);
p.handleFoldPadTouch(e('Move', [{ ...a, windowY: 27 }, { ...b, windowY: 27 }]));
p.handleFoldPadTouch(e('Up', [a], [b]));
assert.deepEqual(events.splice(0), [], 'right click must wait for both fingers to lift');
p.handleFoldPadTouch(e('Up', [], [a]));
assert.deepEqual(events.splice(0), [0, 3, 4], 'minor jitter does not prevent two-finger right click');
p.handleFoldPadTouch(e('Down', [a, b], [a, b]));
p.handleFoldPadTouch(e('Up', [], [a, b]));
assert.deepEqual(events.splice(0), [0, 3, 4], 'batched touch edges also recognize a two-finger tap');
for (const interrupt of ['slide after first lifts', 'slide only at release', 'third finger', 'long hold', 'cancel', 'late second']) {
  p.handleFoldPadTouch(e('Down', [a]));
  advance(interrupt === 'late second' ? 155 : 25);
  p.handleFoldPadTouch(e('Down', [a, b], [b]));
  if (interrupt === 'third finger') {
    p.handleFoldPadTouch(e('Down', [a, b, c], [c]));
    p.handleFoldPadTouch(e('Up', [a, b], [c]));
  }
  if (interrupt === 'long hold') advance(310);
  if (interrupt === 'cancel') p.handleFoldPadTouch(e('Cancel', [], []));
  p.handleFoldPadTouch(e('Up', [b], [interrupt === 'slide only at release' ? { ...a, windowY: 42 } : a]));
  if (interrupt === 'slide after first lifts') p.handleFoldPadTouch(e('Move', [{ ...b, windowY: 42 }]));
  p.handleFoldPadTouch(e('Up', [], [b]));
  advance(275);
  assert.deepEqual(events.splice(0), [], interrupt + ' must not click or move the pointer');
}
for (const interrupt of ['blur', 'cancel', 'close']) {
  tap();
  const stale = timers.get(p.foldPadTapTimer);
  if (interrupt === 'blur') { p.virtualMouseWindowInactive = true; p.releaseFoldHoverInputs(); }
  if (interrupt === 'cancel') p.handleFoldPadTouch(e('Cancel', [], []));
  if (interrupt === 'close') p.setFoldHoverPadOpen(false);
  stale();
  advance(300);
  assert.deepEqual(events.splice(0), [], interrupt + ' must discard the pending tap');
  p.virtualMouseWindowInactive = false; p.setFoldHoverPadOpen(true);
}
p.handleFoldPadButton(1, e('Down', [c]));
p.handleFoldPadTouch(e('Down', [c, a], [a]));
p.handleFoldPadTouch(e('Move', [c, { ...a, windowX: 48 }]));
p.handleFoldPadTouch(e('Up', [c], [a]));
p.handleFoldPadButton(1, e('Up', [], [c]));
assert.deepEqual(events.splice(0), [0, 1, 0, 0, 2]);
p.handleFoldPadTouch(e('Down', [a]));
p.handleFoldPadTouch(e('Down', [a, b], [b]));
p.handleFoldPadTouch(e('Move', [{ ...a, windowY: 40 }, { ...b, windowY: 40 }]));
p.handleFoldPadTouch(e('Up', [b], [a]));
p.handleFoldPadTouch(e('Up', [], [b]));
assert.deepEqual(events.splice(0), [['scroll', 0, -1]]);
for (const distance of [11, 13]) {
  pair();
  for (let i=1; i<=distance; ++i) {
    advance(8);
    p.handleFoldPadTouch(e('Move', [a,b].map(f=>({...f, windowY:f.windowY+i}))));
  }
  p.handleFoldPadTouch(e('Up', [b], [a]));
  p.handleFoldPadTouch(e('Up', [], [b]));
  assert.deepEqual(events.splice(0), distance === 11 ? [] : [['scroll',0,-1]], 'no stale detents or right-click');
}
p.handleFoldPadButton(2, e('Down', [a]));
p.setFoldHoverPadOpen(false);
p.handleFoldPadButton(2, e('Up', [], [a]));
assert.deepEqual(events.splice(0), [0, 3, 4]);
p.setFoldHoverPadOpen(true);
p.handleFoldPadButton(2, e('Down', [a]));
foldTo(180);
assert.deepEqual(events.splice(0), [0, 3, 4]);
assert.equal(p.foldHoverTop, 0);
assert.equal(p.connectionStatus, 1);
p.readHorizontalFoldLayout = () => undefined;
p.toggleManualSplitKeyboard();
assert.equal(p.remoteSplitInputMode, 'manual');
assert.equal(p.foldHoverTop, 329);
assert.equal(localPreference, '1');
assert.equal(imeOpenRequests, 1);
p.controlMenuKeyboardInset = 430;
p.refreshFoldHoverLayout();
assert.equal(p.foldHoverTop, 228);
p.closeRemoteKeyboard();
p.refreshFoldHoverLayout();
assert.equal(p.foldHoverTop, 329);
assert.equal(imeOpenRequests, 1, 'resizing or restoring the saved setting must not open the IME');
p.handleFoldPadTouch(e('Down', [a]));
p.handleFoldPadTouch(e('Up', [], [a]));
advance(260);
assert.deepEqual(events.splice(0), [0, 1, 2], 'manual lower pane is an exposed touchpad');
p.readHorizontalFoldLayout = () => layout;
foldTo(120);
assert.equal(p.remoteSplitInputMode, 'manual', 'do not switch before the posture stabilizes');
advance(300);
assert.equal(p.remoteSplitInputMode, 'hover', 'stable physical posture wins');
p.toggleManualSplitKeyboard();
assert.equal(localPreference, '1', 'automatic hover cannot change the manual preference');
foldTo(125);
assert.equal(p.remoteSplitInputMode, 'manual');
p.readHorizontalFoldLayout = () => undefined;
assert.equal(imeOpenRequests, 1);
p.closeManualSplitKeyboard();
assert.equal(p.remoteSplitInputMode, 'none');
assert.equal(localPreference, '0');
assert.equal(p.foldHoverTop, 0, 'close restores the full viewport');
assert.equal(p.connectionStatus, 1, 'close keeps the remote connection');
p.closeManualSplitKeyboard();
assert.equal(localPreference, '0', 'stale close click cannot reopen split view');
p.showKeyboardPanel = true;
p.toggleManualSplitKeyboard();
assert.equal(p.remoteSplitInputMode, 'manual');
assert.equal(p.showKeyboardPanel, true, 'manual entry preserves existing composition');
assert.equal(avoidMode, 'none');
assert.equal(imeOpenRequests, 1);
p.remoteExternalDisplay = true;
p.refreshFoldHoverLayout();
assert.equal(p.remoteSplitInputMode, 'none', 'do not split external displays');
assert.equal(p.manualSplitKeyboardEnabled, true);
assert.equal(p.connectionStatus, 1);
assert(!method('applyFoldHoverLayout').match(/disconnect|reconnect|onSurfaceDestroy/i));
assert.equal((method('buildRemoteScreen').match(/buildRemoteViewportWithQualityMonitor/g) || []).length, 1);
assert.match(method('buildRemoteScreen'), /onCloseSplit: \(\) => \{ this\.closeManualSplitKeyboard\(\); \}/);
const widget = fs.readFileSync(path.join(root, 'entry/src/main/ets/widget/FoldHoverInput.ets'), 'utf8');
assert.match(widget, /Stack\(\{ alignContent: Alignment\.TopEnd \}\)[\s\S]*if \(this\.manual\)[\s\S]*\.id\('closeManualSplitKeyboard'\)[\s\S]*\.hitTestBehavior\(HitTestMode\.Block\)[\s\S]*this\.onCloseSplit\(\)/);
assert.match(page, /this\.foldHoverTop > 0 \? KeyboardAvoidMode\.NONE : KeyboardAvoidMode\.RESIZE/);
console.log('PASS fold layout and IME; single/double tap, two-finger right click vs scroll, button drag and safe release');

const { TabletGrid, tabletDockLeft, useTabletDeck } = tablet.exports;
for (const device of ['phone', '2in1', 'pc', 'desktop']) assert(!useTabletDeck(device, true, 552, 840));
assert(!useTabletDeck('tablet', true, 840, 552));
assert(!useTabletDeck('tablet', false, 552, 840));
for (const width of [320, 410, 412, 552, 768, 920, 1200]) {
  const g = new TabletGrid(width, width * 2800 / 1840 / 2);
  assert(Math.abs(g.padTop + g.padHeight - (g.keyTop + 4 * g.row + 3 * g.rowGap)) < 1e-6);
  assert.equal(g.covered(0, 1, 'abc', true), width <= 410);
  assert(!g.covered(4, 1, 'abc', true));
  for (let i = 0; i < 10; ++i) {
    assert.equal(g.covered(1, i, 'abc', true), i < 5);
    assert.equal(g.covered(1, i, 'symbols', false), i >= 5);
  }
  assert(g.covered(3, 8, 'abc', false));
  assert(!g.covered(3, 8, 'abc', true));
  assert(g.covered(2, 3, 'fn', false));
  assert(!tabletDockLeft(false, -g.travel * 0.2, g.travel));
  assert(tabletDockLeft(false, -g.travel * 0.3, g.travel));
  assert(!tabletDockLeft(true, g.travel * 0.3, g.travel));
}
sandbox.deviceInfo.deviceType = 'tablet';
Object.assign(p, { remoteExternalDisplay: false, showKeyboardPanel: false, pageWidth: 552, pageHeight: 840,
  foldHoverListening: false, readHorizontalFoldLayout: () => undefined, tabletDefaultSplit: true,
  sendVirtualMouseWheel(dir) { events.push(['wheel', dir]); } });
p.refreshFoldHoverLayout();
assert(p.tabletDeck);
assert.equal(p.foldHoverTop, 420);
assert.equal(p.foldHoverLowerHeight, 420);
assert.equal(p.foldHoverPadOpen, false);
assert.equal(p.splitTrackpadCanInput(), false);
events.length = 0;
p.handleTabletKey('Ctrl');
p.handleTabletKey('C');
p.handleTabletKey('A');
p.handleTabletKey('PgDn');
p.handleTabletKey('保存');
assert.deepEqual(events.splice(0), [['shortcut', 67, 1], ['text', 'a'], ['key', 34], ['shortcut', 83, 1]]);
p.tabletMac = true;
p.handleTabletKey('粘贴');
p.handleTabletKey('重做');
assert.deepEqual(events.splice(0), [['shortcut', 86, 8], ['shortcut', 90, 10]]);
p.setFoldHoverPadOpen(true);
const wheel = (type, dy = 0) => {
  const pt = { ...a, y: 8 + dy, windowY: 25 + dy };
  p.handleTabletWheel(e(type, type === 'Up' ? [] : [pt], [pt]), 44);
};
wheel('Down'); wheel('Up'); advance(550);
assert.deepEqual(events.splice(0), [0, 0, 5, 6]);
wheel('Down'); advance(449);
assert.deepEqual(events.splice(0), [0]);
advance(110); wheel('Up'); advance(500);
assert.deepEqual(events.splice(0), [['wheel', -1], ['wheel', -1]]);
wheel('Down'); wheel('Move', 13); wheel('Move', 2); wheel('Up', 2);
assert.deepEqual(events.splice(0), [0, ['wheel', 1], ['wheel', -1]]);
wheel('Down'); wheel('Cancel'); advance(650);
wheel('Down'); p.virtualMouseWindowInactive = true; advance(650);
p.virtualMouseWindowInactive = false;
wheel('Down'); p.setFoldHoverPadOpen(false); advance(650);
assert.deepEqual(events.splice(0), [0, 0, 0], 'no click or wheel on cancellation, blur or hide');
p.setFoldHoverPadOpen(true);
p.handleFoldPadTouch(e('Down', [a])); advance(540);
p.handleFoldPadTouch(e('Up', [], [a]));
assert.deepEqual(events.splice(0), [0, 3, 4]);
p.handleFoldPadTouch(e('Down', [a])); advance(410);
p.handleFoldPadTouch(e('Move', [{ ...a, windowX: 68 }]));
assert(p.leftButtonHeld);
p.pageWidth = 840; p.pageHeight = 552;
p.refreshFoldHoverLayout();
assert(!p.tabletDeck && !p.leftButtonHeld && !p.foldHoverTop);
assert.deepEqual(events.splice(0), [0, 1, 0, 2]);
p.pageWidth = 552; p.pageHeight = 840;
p.refreshFoldHoverLayout(); p.closeManualSplitKeyboard(); p.refreshFoldHoverLayout();
assert(!p.tabletDeck && !p.foldHoverTop && !p.manualSplitKeyboardEnabled);
assert.equal(localPreference, '0');
assert.equal(p.tabletWorkspace, true, 'collapsed workspace still has a launcher to reopen the keyboard');
p.toggleManualSplitKeyboard();
assert(p.tabletDeck && !p.showKeyboardPanel, 'tablet keyboard should not open system IME on entry');
assert.equal(p.tabletViewOpen, false);
assert.equal(p.foldHoverPadOpen, false, 'do not reveal the pad by default');
assert.equal(p.foldHoverTop, 420);
p.tabletViewOpen = true;
p.handleTabletKey('B');
assert.deepEqual(events.splice(0), [], 'view menu must not type through');
p.tabletViewOpen = false;
p.tabletToolbarWasCollapsed = true;
p.remoteToolbarCollapsed = false;
p.tabletMore = true;
p.closeManualSplitKeyboard();
assert(p.remoteToolbarCollapsed && !p.tabletMore, 'the full toolbar preference survives temporary expansion');
p.pageWidth = 840; p.pageHeight = 552;
p.refreshFoldHoverLayout();
assert(!p.tabletWorkspace, 'the portrait launchers disappear in landscape');
p.pageWidth = 552; p.pageHeight = 840;
p.refreshFoldHoverLayout();
assert(!p.tabletDeck, 'explicit opt-out is respected on rotation');
const deck = read('widget/TabletPortraitDeck.ets');
for (const id of new Set((deck + method('buildTabletLaunchers')).match(/deck_[a-z_]+/g))) {
  assert(fs.existsSync(path.join(root, 'entry/src/main/resources/base/media', id + '.svg')), id);
}
assert.equal(p.connectionStatus, 1);
console.log('PASS tablet portrait grid, overlays and dock gestures; shortcuts, middle button, drag, rotation, blur and IME');
