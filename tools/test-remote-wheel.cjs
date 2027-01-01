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
  const sandbox = vm.createContext({Date: {now: () => 3000}, Math, Number, SourceTool: {TOUCHPAD: 5},
    AxisAction: {BEGIN: 1, UPDATE: 2, END: 3}, ConnectionStatus: {CONNECTED: 1},
    RustDeskNapi: {diagnosticsActive:()=>true,appendDiagnosticLog: (...v) => logs.push(v)},
    ConnectionService: {sendMouseWheel: (...v) => { sent.push(v); return 0; }}});
  vm.runInContext(ts.transpile('class Page {' + method('handleRemoteAxis') + method('dispatchPhysicalWheel') +
    method('resetPointerDiagnostics') + method('flushPointerDiagnostics') + '}; globalThis.Page = Page;'), sandbox);
  const p = Object.assign(new sandbox.Page(), {connectionStatus: 1, remoteWheel: new Normalizer(),
    syncModifiersFromPointerEvent: () => modifiers++, stopEdgeAutoPan() {}, clearLongPressTimer() {},
    clearTapTimer() {}, requestRemoteInputFocus() {}});
  const event = {action: 2, sourceTool: 7, deviceId: 1, scrollStep: 3,
    getHorizontalAxisValue: () => 0, getVerticalAxisValue: () => 1100};
  p.resetPointerDiagnostics();
  p.handleRemoteAxis(event); assert.deepEqual(sent, [[0, -1]]); assert.equal(modifiers, 1);
  p.flushPointerDiagnostics();
  assert.match(logs[0][1], /wheel_axis events=1 pad=0 contacts=0.*limited=1 queued=1 failed=0/);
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
    ConnectionStatus: {CONNECTED: 1}, RustDeskNapi: {
      diagnosticsActive:()=>p.diagnosticsEnabled, appendDiagnosticLog: (...v) => logs.push(v)},
    ConnectionService: {
      sendMouseWheel(...v) { packets.push(['wheel', ...v]); sent.push(v); return p.wheelResult ?? 0; },
      sendMouseEvent(...v) { packets.push(['mouse', ...v]); return p.moveResult; }
    } });
  const names = ['handleRemoteAxis','dispatchPhysicalWheel','handleRemoteTouch','handlePadContacts','touchGesturePoint',
    'resetPointerDiagnostics','flushPointerDiagnostics',
    'handleMultiTouch','finishMultiTouchGesture','cancelActiveTouchGesture','sendTouchScroll','syncOrdinaryMouseButtonPosition'];
  vm.runInContext(ts.transpile('class Page {'+names.map(method).join('\n')+'}; globalThis.Page=Page;'),ctx);
  const p = Object.assign(new ctx.Page(), {connectionStatus: 1, remoteWheel: new Normalizer(),
    inputMode: 'touch', zoomScale: 1, touchSequenceMaxFingers: 0, remoteWidth: 1000, remoteHeight: 600, moveResult: 0,
    updatePointerFromLocal(x,y) { return {x,y}; }, endLocalPointerGesture() {}, flushPendingTap() {},
    ensurePointerInitialized() {}, clampViewportOffset() {}, applyPinchTransform() { packets.push(['pinch']); },
    releaseHeldMouseButtons() {}, displaySwipe: {reset() {}}, discardViewportPanFrame() {},
    diagnosticsEnabled:true, shouldShowCursorOverlay:()=>false, suppressCompatibilityCursor:()=>false,
    touchMouseFollowBlockReason:()=>'none',
    syncModifiersFromPointerEvent() {}, stopEdgeAutoPan() {}, clearLongPressTimer() {}, clearTapTimer() {},
    handlePointerCompatibilityTouch(e) {buttons.push(e.type);}, requestRemoteInputFocus() {},
    sendLeftUp() {buttons.push('release'); this.leftButtonHeld=false;} });
  p.resetPointerDiagnostics();
  const axis = (dy, action=2, deviceId=17, tool=9, extra={}) => {
    now += 16;
    p.handleRemoteAxis({action, sourceTool:tool, deviceId,
      getHorizontalAxisValue:()=>0, getVerticalAxisValue:()=>dy, ...extra});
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
test('wheel diagnostics count a whole burst, separate rejection and never record raw motion or ids', () => {
  const h = padHarness();
  const rows = () => h.logs.filter(v=>v[1].startsWith('wheel_axis'));
  h.axis(0,1); h.axis(5); h.axis(8);
  h.p.wheelResult=-2; h.axis(201,2,829439);
  h.wait(2000); h.p.flushPointerDiagnostics();
  assert.equal(rows().length,1);
  assert.match(rows()[0][1],/events=4 pad=4 contacts=0 zero=1 duplicate=0 limited=1 queued=1 failed=1/);
  assert.doesNotMatch(rows()[0][1],/201|829439|raw|device|position/);
  h.p.diagnosticsEnabled=false; h.axis(16); h.wait(2000); h.p.flushPointerDiagnostics();
  h.p.diagnosticsEnabled=true; h.wait(2000); h.p.flushPointerDiagnostics();
  assert.equal(rows().length,1);
});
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
test('short pad bursts survive unlabelled END/BEGIN, missing identifiers and intermittent mouse labels', () => {
  for (const kind of ['boundary', 'tool', 'id', 'combined']) {
    const h = padHarness();
    for (let i = 0; i < 10; ++i) {
      const boundary = kind === 'boundary' || kind === 'combined';
      h.axis(0, 1, boundary ? -1 : 17, boundary ? 7 : 9);
      h.axis(2);
      h.axis(2, 2, kind === 'id' || kind === 'combined' ? -1 : 17, kind === 'tool' || kind === 'combined' ? 7 : 9);
      h.axis(2);
      h.axis(120, 3, boundary ? -1 : 17, boundary ? 0 : 9);
    }
    assert.deepEqual(h.sent, Array(4).fill([0,-1]), kind);
  }
});
test('a real mouse notch, explicit scrollStep, cancel or another physical device must not borrow pad motion', () => {
  for (const kind of ['new','step','cancel','pause','end-other','pinch']) {
    const h=padHarness();
    h.axis(10);
    if (kind==='new') h.axis(5,2,18);
    if (kind==='step') h.axis(5,2,17,7,{scrollStep:3});
    if (kind==='cancel') h.axis(10,4,-1,0);
    if (kind==='pause') h.wait(300);
    if (kind==='end-other') h.axis(20,3,18);
    if (kind==='pinch') h.axis(15,2,17,9,{getPinchAxisScaleValue:()=>1.12});
    h.axis(3);
    assert.deepEqual(h.sent,[],kind);
  }
  const h=padHarness();
  h.axis(10); h.axis(120,2,17,7); h.axis(3);
  assert.deepEqual(h.sent,[[0,-1]]);
  const fine = padHarness();
  for (let i=0;i<5;i++) { fine.axis(3,2,17,7); fine.axis(0,3,17,7); }
  assert.deepEqual(fine.sent,[[0,-1]]);
  const small = padHarness();
  for (let i=0;i<10;i++) {
    for (let j=0;j<3;j++) small.axis(2,2,17,7);
    small.axis(0,3,17,7);
  }
  assert.deepEqual(small.sent,Array(4).fill([0,-1]));
});
test('a late pad label recovers only sub-notch motion from the same device', () => {
  for (const device of [17,18]) {
    const h=padHarness();
    h.axis(6.25,2,17,7); h.axis(6.25,2,device,9);
    assert.deepEqual(h.sent,device===17?[[0,-1]]:[]);
  }
});
test('a mouse-labelled axis alongside actual contacts is one pad, not a second wheel', () => {
  const h=padHarness();
  h.touch(1,100,2,30,7); h.axis(15,2,17,7); h.touch(2,115,2,30,7);
  assert.deepEqual(h.sent,[[0,-1]]);
  h.axis(15,2,18,7);
  assert.equal(h.sent.length,2);
});
test('pad noise subtracts from progress without erasing it, deliberate reversals still respond immediately', () => {
  for (const path of ['touchpad', 'touchpad-contact']) {
    const n = new Normalizer();
    let y = 0, t = 0;
    for (let i = 0; i < 10; i++) {
      for (const d of [6,6,-0.1]) y += n.convert(0,d,path,17,t+=8).y;
    }
    assert.equal(y,9);
    assert.equal(n.convert(0,-12.5,path,17,t+=8).y,-1);
  }
});
test('mouse-labelled dual contacts scroll without a phantom click; a subsequent single mouse still clicks', () => {
  const h=padHarness();
  h.touch(1,100,2,30,7);
  h.touch(2,107,2,30,7);
  h.touch(2,113,2,30,9);
  h.touch(3,113,1,30,7);
  h.touch(3,113,0,30,7);
  assert.deepEqual(h.sent,[[0,-1]]);
  assert.deepEqual(h.buttons,[]);
  h.touch(1,120,1,30,7);
  h.touch(3,120,0,30,7);
  assert.deepEqual(h.buttons,[1,3]);
});
test('interleaved pad contacts match paired samples even with diagonal placement and swapped order', () => {
  for (const swap of [true,false]) {
    const h=padHarness();
    const pair=(y0,y1,type=2)=>{
      h.wait(8);
      const touches = [y0,y1+30].map((y,id)=>({id,windowX:id*30,windowY:y}));
      if (swap && y0!==y1) touches.reverse();
      h.p.handleRemoteTouch({type,sourceTool:9,source:2,deviceId:17,touches,stopPropagation(){}});
    };
    pair(0,0,1);
    for (let y=2;y<=60;y+=2) { pair(y,y-2); pair(y,y); }
    assert.deepEqual(h.sent,Array(4).fill([0,-1]));
    assert.deepEqual(h.buttons,[]);
    h.touch(4,60,0);
    pair(0,0,1);
    for (let y=2;y<=60;y+=2) { pair(-y,y-2); pair(-y,y); }
    assert.equal(h.sent.length,4,'alternating pinch');
    h.touch(4,60,0);
    pair(0,0,1); pair(60,0); h.wait(300); pair(60,60);
    assert.equal(h.sent.length,4,'stale single contact');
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
