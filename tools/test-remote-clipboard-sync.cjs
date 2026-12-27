'use strict';
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = path.join(__dirname, '..');
const read = file => fs.readFileSync(path.join(root, file), 'utf8').replace(/\r\n/g, '\n');
const source = read('entry/src/main/ets/pages/RemotePage.ets');
function method(name) {
  let start = source.indexOf('\n  ' + name + '(');
  if (start < 0) start = source.indexOf('\n  async ' + name + '(');
  assert(start >= 0, name);
  return source.slice(start, source.indexOf('\n  }', start) + 4);
}
const names = ['onPageHide', 'onPageShow', 'startClipboardSync', 'stopClipboardSync', 'pauseClipboardSync', 'ensureClipboardSyncRunning',
  'get clipboardShortcutActive', 'cancelClipboardShortcut', 'setControlMenu', 'drainNativeInputEvents',
  'clipboardCanAccess', 'clipboardScopeValid', 'clipboardSnapshot', 'clipboardSnapshotValid', 'queueClipboardText',
  'receiveClipboardSnapshot', 'clipboardCanFinishReceive', 'applyRemoteClipboard', 'logClipboardTiming',
  'refreshPcClipboardPermission', 'requestPcClipboardPermission',
  'recordClipboardDiagnostic', 'requestClipboardPoll', 'scheduleClipboardPoll',
  'syncClipboardFromUserPaste', 'pollClipboardSync', 'handlePcClipboardPasteKey', 'desktopPasteContextValid',
  'offerLocalClipboardFiles', 'offerFileFromAuthorizedPasteButton',
  'readBeforeDesktopPaste', 'waitForClipboardTransport', 'prepareTextPaste', 'syncBeforeDesktopPaste', 'dispatchDesktopPaste',
  'stagePendingKeyboardText', 'pasteMultilineKeyboardText', 'handleRemoteKeyboardPaste', 'handleDirectKeyboardChange',
  'handleRemoteKeyboardSubmit',
  'waitForDesktopClipboardWrite', 'deferDesktopKey', 'flushDesktopPasteKeys', 'isCurrentFileClipboardOfferReady',
  'handleNativeKeyInput', 'handleRemoteKey', 'handleDesktopWindowEvent', 'mapControlKeyCode', 'isModifierControlCode',
  'mapHarmonyKeyCodeToLetter', 'mapHarmonyKeyCodeToUsbHidCode'];
let receiptAges, receipt, waits;
let text, remote, results, sent, writes, logs, toasts, listener, peerWake, timers, nextTimer, background,
  pendingRead, pendingWrite, sequence, wire, modifierMask, fileStatus, fileUris, beforeSettle;
const napi = {
  observeClipboardChanges(cb) { assert(!listener, 'only one OS observer'); listener = cb; return true; },
  stopObservingClipboardChanges(cb) { assert.equal(cb, listener); listener = undefined; },
  takeRemoteClipboardText() { const value = remote; remote = ''; return value; },
  setClipboardWake(callback) { assert(!callback || !peerWake, 'only one native wake'); peerWake = callback; return true; },
  getInputCapabilities() { return 0; },
  getClipboardChangeCount() { return sequence; },
  getFileClipboardStatus() { return fileStatus; },
  getClipboardTextForSyncAsync() {
    if (pendingRead) return pendingRead.promise;
    if (results.length) return Promise.resolve(results.shift());
    return Promise.resolve({ text, failed: false, code: 0, containsFiles: fileUris.length > 0, fileUris });
  },
  async setClipboardTextAsync(value) {
    writes.push(value);
    if (pendingWrite) { const result = await pendingWrite.promise; if (result !== 0) return result; }
    text = value;
    fileUris = [];
    sequence++;
    if (listener) listener();
    return 0;
  },
  sendClipboardText(value) { sent.push(value); wire.push(['text', value]);
    const result = napi.sendResults.length ? napi.sendResults.shift() : 0;
    return result < 0 ? result : ++receipt; },
  getClipboardSendAgeMs(id) {
    if (id !== receipt) return -2;
    return receiptAges.length ? receiptAges.shift() : 0;
  },
  sendPhysicalKeyEvent(...args) { wire.push(['key', ...args]); return 0; },
  sendPrintableShortcutKey(...args) { wire.push(['chord', ...args]); return 0; },
  fileClipboardCommand(command, _data, session) { wire.push([command, session]); return 0; },
  sendResults: [],
  appendDiagnosticLog(category, state) { logs.push([category, state]); },
};
const context = vm.createContext({
  ConnectionStatus: { CONNECTED: 2 }, RustDeskNapi: napi, KEYBOARD_CAPTURE_SENTINEL: 'sentinel:',
  MODIFIER_MASK_META: 8, MODIFIER_MASK_CTRL: 1,
  ConnectionService: { getClipboardShortcutModifiers: mask => mask ?? modifierMask,
    getDeferredInputModifiers: mask => mask ?? 0 },
  RemoteSessionBackgroundTask: { isAppBackground: () => background },
  FileClipboardCommand: { REVOKE_OFFER: 'revoke', OFFER: 'offer' },
  MAX_FILE_CLIPBOARD_ROOTS: 512,
  setTimeout: (fn, delay) => {
    const id = ++nextTimer;
    timers.set(id, { fn, delay });
    if (delay > 0 && delay <= 300 && !String(fn).includes('pollClipboardSync')) {
      waits.push(delay);
      queueMicrotask(() => { if (timers.delete(id)) { beforeSettle?.(); fn(); } });
    }
    return id;
  },
  clearTimeout: id => timers.delete(id),
});
const navigationModel = read('entry/src/main/ets/model/RemoteNavigationKeys.ets').replace(/^export /gm, '');
const monitor = read('entry/src/main/ets/service/RemoteClipboardMonitor.ets')
  .replace(/^import .*$/gm, '').replace(/^export /gm, '');
vm.runInContext(ts.transpile(monitor + '\nglobalThis.RemoteClipboardMonitor = RemoteClipboardMonitor;'), context);
context.KeyType = { Down: 0, Up: 1 };
vm.runInContext(ts.transpile(navigationModel + '\nclass Page {' + names.map(method).join('\n') + '} globalThis.Page = Page;'), context);
function deferred() {
  let resolve;
  const promise = new Promise(r => { resolve = r; });
  return { promise, resolve };
}
let lastPage;
function create() {
  lastPage?.clipboardMonitor.detach();
  text = ''; remote = ''; results = []; sent = []; writes = []; logs = []; toasts = []; listener = undefined;
  peerWake = undefined;
  timers = new Map(); nextTimer = 0; background = false; pendingRead = undefined; pendingWrite = undefined;
  sequence = 0; wire = []; modifierMask = 1; fileStatus = { session: 1, enabled: false, outgoing: 'idle' }; fileUris = [];
  napi.sendResults = []; receipt = 0; receiptAges = []; waits = [];
  beforeSettle = undefined;
  return mount();
}
function mount() {
  const p = Object.assign(new context.Page(), {
    remotePageVisible: true, isLeavingAfterDisconnect: false, clipboardSyncEnabled: true,
    connectionStatus: 2, desktopWindowActive: true, clipboardTimer: -1, clipboardPolling: false,
    clipboardGeneration: 0, clipboardChangeRevision: 0, clipboardPollRequested: false,
    clipboardObservedSequence: -1, clipboardTextTicket: 0, delayMs: 0,
    clipboardSession: -1, clipboardWriteSequence: -1, clipboardInactiveAt: 0,
    clipboardRemoteRevision: 0, clipboardRemoteAt: 0, clipboardWakePending: false, desktopWindowVisible: true,
    clipboardLastLocalSequence: -1, clipboardLastLocalWasFile: false, clipboardFileOfferSequence: -1,
    clipboardPasteBusy: false, desktopPasteWorker: false, clipboardPasteKeyHeld: false,
    clipboardPasteReleaseAt: 0, clipboardPastePressSequence: -1,
    clipboardPasteReleaseSource: '', clipboardWriteInFlight: false, fileClipboardStatus: fileStatus,
    clipboardFilePublishedUris: [], refreshFileClipboardStatus: () => {},
    offerLocalClipboardFiles: async (uris, _sequence, current) => {
      if (!fileStatus.enabled || !current()) return false;
      wire.push(['files', ...uris]); fileStatus.outgoing = 'ready'; return true;
    },
    clipboardPendingRemoteText: '', lastLocalClipboardText: '', clipboardBaselineInitialized: false,
    clipboardReadDiagnostic: '', clipboardWriteDiagnostic: '', clipboardSendDiagnostic: '',
    clipboardMonitor: new context.RemoteClipboardMonitor(), clipboardPageHidden: false, clipboardCopyOrdinal: 0,
    waylandTextAllowed: true,
    isPcDevice: () => true, showFileToast: message => toasts.push(message),
  });
  p.clipboardMonitor.attach(() => p.pauseClipboardSync());
  lastPage = p;
  p.ensureClipboardSyncRunning();
  return p;
}
async function poll(p) {
  if (p.clipboardTimer !== -1) { timers.delete(p.clipboardTimer); p.clipboardTimer = -1; }
  await p.pollClipboardSync();
}
function copy(value) { text = value; fileUris = []; sequence++; if (listener) listener(); }
async function test(name, body) { await body(); console.log('PASS ' + name); }

function clipboardApiHarness() {
  const apiSource = read('entry/src/main/ets/service/RustDeskNapi.ets');
  const methods = ['getClipboardTextForSyncAsync', 'isFileClipboardType', 'hasTypedFileClipboard',
    'readUnifiedFileClipboard', 'setClipboardTextAsync', 'sendClipboardText', 'setLocalFileClipboard', 'getPlainTextFromRecord', 'htmlToText'];
  function staticMethod(name) {
    const line = new RegExp('\\n  (?:private )?static (?:async )?' + name + '\\(').exec(apiSource);
    assert(line, name);
    return apiSource.slice(line.index, apiSource.indexOf('\n  }', line.index) + 4);
  }
  class ClipFile {
    getType() { return 'general.file'; }
  }
  class ClipFolder extends ClipFile {
    getType() { return 'general.folder'; }
  }
  class UnifiedData {
    records = [];
    properties = {};
    addRecord(record) { this.records.push(record); }
    getRecords() { return this.records; }
  }
  const state = { types: [], reads: 0, unifiedReads: 0, pasted: [], unified: [], writes: [] };
  const systemPasteboard = {
    hasDataType: type => state.types.includes(type),
    async getData() {
      state.reads++;
      return { getRecordCount: () => state.pasted.length, getRecord: i => state.pasted[i],
        getProperty: () => state.property ?? {} };
    },
    async setData(data) { state.property = data.getProperty(); state.pasted = [data.record]; },
    async getUnifiedData() {
      state.unifiedReads++;
      return { getRecords: () => state.unified };
    },
    async setUnifiedData(data) { state.writes.push(data); },
  };
  const ctx = vm.createContext({
    systemPasteboard, MAX_FILE_CLIPBOARD_ROOTS: 512,
    rustdeskNapi: { sendClipboardText: value => { wire.push(['text', value]); return ++receipt; } },
    REMOTE_CLIPBOARD_TAG: apiSource.match(/const REMOTE_CLIPBOARD_TAG: string = '([^']+)'/)[1],
    pasteboard: { ShareOption: { LOCALDEVICE: 1 }, MIMETYPE_TEXT_PLAIN: 'text/plain',
      createData: (mimeType, plainText) => {
        let property = {};
        return { record: { mimeType, plainText }, getProperty: () => property, setProperty: p => { property = p; } };
      } },
    unifiedDataChannel: { File: ClipFile, Folder: ClipFolder, UnifiedData, ShareOptions: { CROSS_APP: 1 } },
    fileUri: { getUriFromPath: path => 'file://app' + path },
  });
  vm.runInContext(ts.transpile('class RustDeskNapi {' +
    methods.map(staticMethod).join('\n') + '} globalThis.Api = RustDeskNapi;'), ctx);
  return { api: ctx.Api, state, ClipFile, ClipFolder };
}

function keyboardPastePage(caps) {
  const p=create();
  napi.getInputCapabilities=()=>caps;
  Object.assign(p, {
    peerSecurityState: 1, showKeyboardPanel:true, keyboardInput:'sentinel:', directKeyboardCommittedText:'sentinel:',
    keyboardEditId:0, keyboardComposing:false, pendingKeyboardText:'', pendingKeyboardRevision:0,
    getVirtualModifierMask:()=>0, isPcDevice:()=>false, closeRemoteKeyboard(){this.showKeyboardPanel=false;},
    showPendingKeyboardTextDialog(){this.review=true;}
  });
  const paste=p.pasteMultilineKeyboardText.bind(p);
  p.pasteMultilineKeyboardText=revision=>(p.done=paste(revision));
  return p;
}

(async () => {
  const raw='multiline-test\r\n\r\n测试🙂\n'.repeat(12);
  await test('mobile paste and IME commit send exact multiline text then one desktop paste; no Enter, OS write or replay', async () => {
    for (const [caps,mask] of [[24,8],[18,1],[16,1]]) for (const ime of [false,true]) {
      const p=keyboardPastePage(caps);
      text='unrelated'; receiptAges=[-1,0,200,200];
      const commit=()=>p.handleDirectKeyboardChange('sentinel:'+raw,{value:''});
      if (ime) commit(); else p.handleRemoteKeyboardPaste(raw,{preventDefault(){}});
      commit(); p.handleRemoteKeyboardSubmit();
      assert.deepEqual(wire,[['text',raw]]);
      await p.done;
      assert.deepEqual(wire,[['text',raw],['chord',86,mask]]);
      assert.equal(p.pendingKeyboardText,''); assert.equal(p.clipboardTextTicket,0);
      assert.deepEqual(writes,[]); assert.equal(text,'unrelated');
      assert(!p.clipboardPasteBusy && !p.multilinePasteActive && !p.review);
      assert(!JSON.stringify(logs).includes('multiline-test'));
    }
  });
  await test('an explicit IME edit supersedes old copies without publishing unrelated local text after the shortcut', async () => {
    for (const count of [7, -1]) {
      const p=keyboardPastePage(24);
      sequence=count; text='unrelated'; remote='old inbox'; p.clipboardPendingRemoteText='old pending';
      beforeSettle=()=>{remote=raw;};
      p.handleDirectKeyboardChange('sentinel:'+raw,{value:''});
      await p.done; beforeSettle=undefined; await poll(p);
      assert.deepEqual(wire,[['text',raw],['chord',86,8]]);
      assert.equal(p.pendingKeyboardText,''); assert.deepEqual(writes,[]);
      assert.equal(text,'unrelated');
      copy('next'); await poll(p);
      assert.deepEqual(sent,[raw,'next']);
    }
  });
  await test('mobile pending multiline never sends keys after revoke, supersession, focus loss or failed transport', async () => {
    for (const change of [
      p=>p.stopClipboardSync(), p=>p.desktopWindowActive=false, p=>p.peerSecurityState=2,
      p=>p.localPointerInputRevision=1, p=>p.cancelClipboardShortcut(), p=>p.currentDisplay=1,
      p=>p.showKeyboardSettings=true, p=>p.controlMenu='display', p=>p.showGestureHelp=true,
      ()=>fileStatus.textBlocked=true, ()=>fileStatus.textRevision=1, ()=>fileStatus.session++,
      ()=>background=true, ()=>sequence++, ()=>remote='changed', ()=>receiptAges=[-2]
    ]) {
      const p=keyboardPastePage(24);
      beforeSettle=()=>change(p);
      p.handleRemoteKeyboardPaste(raw,{preventDefault(){}});
      await p.done;
      assert.deepEqual(wire,[['text',raw]],String(change));
      assert.equal(p.pendingKeyboardText,raw);
      assert(!p.multilinePasteActive && !p.clipboardPasteBusy);
    }
  });
  await test('local review remains available when automatic multiline paste is unsafe or fails', async () => {
    for (const disable of [
      p=>p.stopClipboardSync(), p=>p.peerSecurityState=2, p=>p.keyboardComposing=true,
      p=>p.keyboardSubmitPending=true, p=>p.getVirtualModifierMask=()=>2,
      ()=>fileStatus.textBlocked=true, ()=>napi.getInputCapabilities=()=>0,
      ()=>napi.getInputCapabilities=()=>1, p=>p.clipboardWriteInFlight=true,
      p=>{napi.getInputCapabilities=()=>20; p.waylandTextAllowed=false;}
    ]) {
      const p=keyboardPastePage(24);
      disable(p); p.handleRemoteKeyboardPaste(raw,{preventDefault(){}});
      await p.done;
      assert.deepEqual(wire,[]); assert.equal(p.pendingKeyboardText,raw); assert(p.review);
    }
    for (const fail of [()=>napi.sendResults.push(-3),()=>receiptAges=Array(36).fill(-1)]) {
      const p=keyboardPastePage(24);
      fail(); p.handleRemoteKeyboardPaste(raw,{preventDefault(){}});
      await p.done;
      assert.deepEqual(wire,[['text',raw]]); assert.equal(p.pendingKeyboardText,raw); assert(p.review);
    }
    napi.getInputCapabilities=()=>0;
  });
  await test('rejected shortcut retains the complete IME edit without a second chord or an Enter', async () => {
    const p=keyboardPastePage(24), original=napi.sendPrintableShortcutKey;
    const edit='甲\r\n乙\n'.repeat(34)+'末行🙂';
    assert.equal(edit.length,174);
    napi.sendPrintableShortcutKey=(...args)=>{original(...args);return -1;};
    try {
      p.handleDirectKeyboardChange('sentinel:'+edit,{value:''});
      await p.done; p.handleRemoteKeyboardSubmit();
      assert.deepEqual(wire,[['text',edit],['chord',86,8]]);
      assert.equal(p.pendingKeyboardText,edit);
      assert.equal(p.pendingKeyboardReason,'paste_interrupted'); assert(p.review);
      assert(!JSON.stringify(logs).includes('末行'));
    } finally {napi.sendPrintableShortcutKey=original; napi.getInputCapabilities=()=>0;}
  });
  await test('two mounted remote pages share one owner through either refocus order and late teardown', async () => {
    for (const oldFirst of [true, false]) {
      const old = create(), oldWake = peerWake, oldChange = listener;
      const active = mount(), newWake = peerWake, newChange = listener;
      assert(!old.clipboardMonitor.current && active.clipboardMonitor.started);
      assert.equal(old.clipboardTimer, -1);
      old.ensureClipboardSyncRunning();
      old.onPageHide(); old.onPageShow();
      assert.equal(old.clipboardTimer, -1);
      copy('fixture-1'); oldChange();
      for (const p of oldFirst ? [old, active] : [active, old]) await poll(p);
      await active.syncBeforeDesktopPaste(1);
      assert.deepEqual(wire, [['text','fixture-1'],['chord',86,1]]);
      old.stopClipboardSync(); old.clipboardMonitor.detach();
      assert.equal(peerWake, newWake); assert.equal(listener, newChange);
      remote = 'fixture-2'; oldWake();
      assert.equal(remote, 'fixture-2');
      newWake(); await new Promise(setImmediate);
      assert.deepEqual(writes, ['fixture-2']);
      assert(logs.some(([,v]) => v === 'monitor=handoff'));
    }
  });
  await test('handoff cancels pending paste and a hidden page cannot publish or resume a pending key', async () => {
    const old = create(); copy('old'); const read = pendingRead = deferred();
    const pressing = old.syncBeforeDesktopPaste(1);
    const active = mount();
    read.resolve({ text:'old',failed:false,containsFiles:false }); pendingRead = undefined;
    await pressing; await poll(active);
    assert.deepEqual(wire, []);
    copy('new'); await poll(active);
    beforeSettle = () => active.onPageHide();
    await active.syncBeforeDesktopPaste(1);
    copy('newer'); await poll(active); await active.syncBeforeDesktopPaste(8);
    for (const source of ['ark', 'native']) {
      assert(old.handlePcClipboardPasteKey(25, 0, source, 1));
      assert(active.handlePcClipboardPasteKey(25, 0, source, 8));
    }
    assert.deepEqual(wire, [['text','new']]);
    active.onPageShow(); beforeSettle = undefined;
    await poll(active); await active.syncBeforeDesktopPaste(8);
    assert.deepEqual(wire, [['text','new'],['text','newer'],['chord',86,8]]);
  });
  await test('consecutive copies and duplicate notifications: one publish per revision and one key per press', async () => {
    const p = create(); const expected = [];
    sequence = 12345670;
    for (let i = 0; i < 40; i++) {
      const value = 'sample-' + Math.floor(i / 2);
      p.desktopWindowActive = false; copy(value); listener();
      p.desktopWindowActive = true; p.requestClipboardPoll();
      if (i % 2) await poll(p);
      const pressing = p.syncBeforeDesktopPaste(i % 2 ? 1 : 8);
      listener(); listener();
      await pressing; await poll(p);
      expected.push(['text',value], ['chord',86,i % 2 ? 1 : 8]);
    }
    assert.deepEqual(wire, expected);
    assert(logs.some(([,s]) => s === 'read=duplicate_notice'));
    assert.equal(logs.filter(([,s]) => /^source=\w+ copy=\d+$/.test(s)).length, 40);
    assert(!/sample-|123456/.test(JSON.stringify(logs)));
  });
  await test('a superseded refocus receipt refreshes once before one Ctrl or Command+V', async () => {
    for (const modifiers of [1, 8]) {
      const p = create(); copy('local-copy'); await poll(p);
      receipt++; // The cached receipt was invalid before the user pressed V.
      const run = p.syncBeforeDesktopPaste(modifiers);
      await p.syncBeforeDesktopPaste(modifiers); await run;
      assert.deepEqual(wire, [['text','local-copy'],['text','local-copy'],['chord',86,modifiers]]);
      assert.equal(logs.filter(([,s]) => s === 'source=recheck copy=1').length, 1);
      assert.equal(toasts.length, 0);
      assert(!JSON.stringify(logs).includes('local-copy'));
    }
  });
  await test('a second invalidation cannot loop or publish a shortcut', async () => {
    const p = create(); copy('one'); await poll(p); receipt++;
    beforeSettle = () => { receipt++; };
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(wire, [['text','one'],['text','one']]);
    assert.equal(toasts.length, 1);
    assert.equal(p.clipboardTextTicket, 0);
  });
  await test('recheck never crosses focus, ownership, consent, content, file or session changes', async () => {
    for (const mode of ['blur','hidden','otherPage','permission','regrant','session','local','silent','remote',
      'inbox','content','tag','file','readDenied','localPermission','cancel','background','timeout']) {
      const p = create(); copy('private-1'); await poll(p); receipt++;
      const read = pendingRead = deferred();
      const run = p.syncBeforeDesktopPaste(1);
      await Promise.resolve();
      const result = { text:'private-1', failed:false, containsFiles:false, fileUris:[] };
      if (mode === 'blur') p.desktopWindowActive = false;
      if (mode === 'hidden') p.onPageHide();
      if (mode === 'otherPage') mount();
      if (mode === 'permission') fileStatus.textBlocked = true;
      if (mode === 'regrant') fileStatus.textRevision = 2;
      if (mode === 'session') fileStatus.session++;
      if (mode === 'local') copy('private-2');
      if (mode === 'silent') sequence++;
      if (mode === 'remote') { remote = 'private-2'; peerWake(); }
      if (mode === 'inbox') remote = 'private-2';
      if (mode === 'content') result.text = 'private-2';
      if (mode === 'tag') result.remoteOrigin = true;
      if (mode === 'file') result.containsFiles = true;
      if (mode === 'readDenied') result.failed = true;
      if (mode === 'localPermission') p.pcClipboardPermission = 'needs_grant';
      if (mode === 'cancel') p.cancelClipboardShortcut();
      if (mode === 'background') background = true;
      if (mode === 'timeout') p.desktopPaste.started -= 1000;
      read.resolve(result); pendingRead = undefined; await run;
      assert.deepEqual(wire, [['text','private-1']], mode);
      assert(!JSON.stringify(logs).includes('private-'));
    }
  });
  await test('PC observer never subscribes, reads or publishes clipboard in either direction', async () => {
    napi.pcObserver = true;
    try {
      const p = create();
      assert(!listener && !peerWake);
      remote = 'peer fixture';
      copy('local fixture');
      await poll(p);
      await p.syncBeforeDesktopPaste(1);
      assert(!p.receiveClipboardSnapshot());
      p.clipboardPendingRemoteText = 'pending';
      p.desktopWindowActive = false; p.clipboardInactiveAt = Date.now();
      await p.applyRemoteClipboard(sequence, p.clipboardGeneration, 1);
      p.startClipboardSync();
      assert(!p.clipboardSyncEnabled && !listener && !peerWake);
      assert.equal(sent.length + writes.length + wire.length, 0);
      assert.equal(remote, 'peer fixture');
    } finally { napi.pcObserver = false; }
  });
  function pressPaste(p, mask = 1, source = 'native') {
    assert(p.handlePcClipboardPasteKey(25, 0, source, mask));
    assert(p.handlePcClipboardPasteKey(25, 1, source, 0));
  }
  await test('rapid focus round trip keeps the fresh paste and Enter in order while old work drains', async () => {
    const svc = context.ConnectionService;
    const events = {WINDOW_INACTIVE:1, WINDOW_ACTIVE:2, WINDOW_HIDDEN:3, WINDOW_DESTROYED:4, WINDOW_SHOWN:5};
    context.window = {WindowEventType:events};
    context.ConnectionService = { ...svc, releaseModifiers(){},
      sendHardwareControlKey: (code, action) => wire.push(['control',code,action]) };
    napi.takeNativeInputEvents = () => [];
    try {
      for (const mode of ['read', 'transport', 'again', 'no-press', 'blur', 'revoked', 'disconnect', 'session']) {
        const p = Object.assign(create(), {finishRemoteToolbarDrag(){}, cancelPcToolbarAutoCollapse(){},
          cancelRemoteKeyboardRefocus(){}, cancelPointerHoverExit(){}, releaseVirtualMouseButtons(){},
          cancelActiveTouchGesture(){}, releaseRemoteNavigationKeys(){}, physicalMouseDeduplicator:{clear(){}},
          setSystemPointerHidden(){}, refreshPcClipboardPermission(){}, refreshDesktopDensity(){}, syncDesktopViewScale(){}});
        const restore = () => {
          p.handleDesktopWindowEvent(events.WINDOW_INACTIVE);
          copy('fresh-sample');
          p.handleDesktopWindowEvent(events.WINDOW_ACTIVE);
          if (mode === 'no-press') return;
          pressPaste(p, 8);
          if (mode === 'again') { copy('latest-sample'); pressPaste(p); }
          for (const action of [0,1]) p.handleNativeKeyInput({keyCode:2054,action,deviceId:7,source:1});
          if (mode === 'blur') p.handleDesktopWindowEvent(events.WINDOW_INACTIVE);
          if (mode === 'revoked') fileStatus.textRevision = 2;
          if (mode === 'disconnect') p.connectionStatus = 0;
          if (mode === 'session') fileStatus.session++;
        };
        copy('old-sample');
        if (mode === 'transport') {
          beforeSettle = () => { beforeSettle = undefined; restore(); };
          pressPaste(p);
        } else {
          const old = pendingRead = deferred();
          pressPaste(p); pendingRead = undefined; restore();
          old.resolve({text:'old-sample',failed:false,containsFiles:false,fileUris:[]});
        }
        await new Promise(setImmediate);
        const expected = mode === 'transport' ? [['text','old-sample']] : [];
        if (['read','transport','again'].includes(mode)) {
          expected.push(['text',mode==='again'?'latest-sample':'fresh-sample'],['chord',86,mode==='again'?1:8],
            ['control',13,0],['control',13,1]);
        }
        assert.deepEqual(wire,expected,mode);
        assert.equal(p.clipboardPasteBusy,false);
        assert.equal(p.desktopPasteWorker,false);
        if (mode === 'read' || mode === 'transport') {
          assert(logs.some(([,line]) => line === 'paste=handoff_pending'));
          assert(logs.some(([,line]) => /^stage=handoff_wait elapsed_ms=\d+$/.test(line)));
        }
        assert(!JSON.stringify(logs).includes('-sample'));
      }
    } finally { context.ConnectionService = svc; delete napi.takeNativeInputEvents; delete context.window; }
  });
  await test('a late read cannot clear, restart or submit the new session worker', async () => {
    const p = create();
    const old = pendingRead = deferred();
    copy('old-sample');
    pressPaste(p);
    p.cancelClipboardShortcut();
    copy('cancelled-sample');
    pressPaste(p);
    p.pauseClipboardSync();
    fileStatus.session++;
    p.ensureClipboardSyncRunning();
    const fresh = pendingRead = deferred();
    copy('fresh-sample');
    pressPaste(p, 8, 'ark');
    const request = p.desktopPaste;
    old.resolve({text:'old-sample',failed:false,containsFiles:false,fileUris:[]});
    await new Promise(setImmediate);
    assert.equal(p.desktopPaste,request);
    assert.equal(p.desktopPasteWorker,true);
    assert.deepEqual(wire,[]);
    fresh.resolve({text:'fresh-sample',failed:false,containsFiles:false,fileUris:[]});
    await new Promise(setImmediate);
    assert.deepEqual(wire,[['text','fresh-sample'],['chord',86,8]]);
    assert.equal(p.desktopPasteWorker,false);
    assert(!JSON.stringify(logs).includes('-sample'));
  });
  await test('real Ark and native keys stay behind paste, including paired releases, without delaying Ctrl up', async () => {
    const old = context.ConnectionService;
    try {
      context.ConnectionService = { ...old, syncNativeModifierState() {},
        sendHardwareControlKey: (code, action) => wire.push(['control',code,action]),
        sendLetterKeyEvent: (_, hid, action) => wire.push(['letter',hid,action]) };
      for (const route of ['native','ark','both','blur','failed','newSession','cancel','pasteTimeout']) {
        const p = Object.assign(create(), { syncModifiersFromKeyEvent(){}, drainNativeInputEvents(){},
          getKeyEventText: () => '', forwardRemoteNavigationKey: (code, down) => wire.push(['nav',code,down]) });
        copy('not-in-diagnostics');
        if (route === 'failed') napi.sendResults = [-1];
        if (route === 'pasteTimeout') receiptAges = Array(35).fill(-1);
        const key = (keyCode, action) => {
          if (route !== 'ark') p.handleNativeKeyInput({ keyCode, action, deviceId: 7, source: 1 });
          if (route === 'ark' || route === 'both') p.handleRemoteKey({ keyCode, type: action, deviceId:7 });
        };
        pressPaste(p);
        // Modifier deduplication lives in ConnectionService (mocked here).
        if (route === 'both') p.handleNativeKeyInput({keyCode:2072,action:1,deviceId:7,source:1});
        else key(2072, 1);
        for (const code of [2049,2017,2054,2013]) { key(code,0); key(code,1); }
        if (route === 'blur') p.desktopWindowActive = false;
        if (route === 'newSession') fileStatus.session++;
        if (route === 'cancel') p.cancelClipboardShortcut();
        const expected = [['control',17,1]];
        assert.deepEqual(wire, expected);
        await new Promise(setImmediate);
        if (['native','ark','both','failed','pasteTimeout'].includes(route)) expected.push(['text','not-in-diagnostics']);
        if (['native','ark','both'].includes(route)) expected.push(['chord',86,1],['control',9,0],['control',9,1],
          ['letter',4,0],['letter',4,1],['control',13,0],['control',13,1],['nav',40,true],['nav',40,false]);
        assert.deepEqual(wire, expected, route);
        assert(!JSON.stringify(logs).includes('not-in-diagnostics'));
        assert.equal(p.desktopPaste, undefined);
      }
    } finally { context.ConnectionService = old; }
  });
  await test('cross-route release is balanced; changed modifiers or cancelled paste cannot submit', async () => {
    const old = context.ConnectionService;
    try {
      context.ConnectionService = { ...old,
        sendHardwareControlKey: (code, action, _, source) => wire.push([code,action,source]) };
      for (const mode of ['paired','changed','cancel','duplicate','late-duplicate','repeat']) {
        const p = create(); copy('sample'); pressPaste(p);
        assert.equal(p.deferDesktopKey(2054, 13, 0, 1, 'ark', 7), false);
        assert(p.deferDesktopKey(2054,13,0,0,'native',7,mode==='changed'?2:0));
        if(mode==='duplicate') assert(p.deferDesktopKey(2054,13,0,0,'ark',7));
        assert(p.deferDesktopKey(2054,13,0,1,'ark',7));
        if(mode==='late-duplicate' || mode==='repeat') {
          for (const action of [0,1]) assert(p.deferDesktopKey(2054,13,0,action,mode==='repeat'?'native':'ark',7));
        }
        if(mode==='cancel') p.cancelClipboardShortcut();
        await new Promise(setImmediate);
        const expected = mode==='cancel' ? [] : [['text','sample'],['chord',86,1]];
        if(!['changed','cancel'].includes(mode)) expected.push([13,0,'native'],[13,1,'native']);
        if(mode==='repeat') expected.push([13,0,'native'],[13,1,'native']);
        assert.deepEqual(wire, expected, mode);
      }
    } finally { context.ConnectionService = old; }
  });
  await test('a short in-flight peer write completes one explicit paste without another keypress', async () => {
    const p = create(); pendingWrite = deferred(); remote = 'incoming'; peerWake();
    pressPaste(p); pressPaste(p);
    assert.deepEqual(wire, []);
    pendingWrite.resolve(0);
    await new Promise(setImmediate);
    assert.deepEqual(wire, [['chord', 86, 1]]);
    assert.equal(p.clipboardPasteBusy, false);
    assert(!JSON.stringify(logs).includes('incoming'));
  });
  await test('failed, changed or abandoned clipboard writes never issue a deferred shortcut', async () => {
    for (const reason of ['failure', 'changed', 'timeout', 'blur', 'cancel', 'new-session', 'revoke', 'peer']) {
      const p = create(); pendingWrite = deferred(); remote = 'incoming'; peerWake();
      pressPaste(p);
      if (reason === 'changed') copy('later');
      if (reason === 'timeout') await new Promise(setImmediate);
      if (reason === 'blur') p.desktopWindowActive = false;
      if (reason === 'cancel') p.cancelClipboardShortcut();
      if (reason === 'new-session') fileStatus.session++;
      if (reason === 'revoke') fileStatus.textRevision = 4;
      if (reason === 'peer') { remote = 'other'; peerWake(); }
      pendingWrite.resolve(reason === 'failure' ? -1 : 0);
      await new Promise(setImmediate);
      assert.deepEqual(wire, [], reason);
      assert.equal(p.clipboardPasteBusy, false);
    }
  });
  await test('only a fresh press on the newer local version replaces a pending paste', async () => {
    for (const reason of ['newer','newest','same','just-copy','blur','revoke','menu']) {
      const p = create(); copy('one');
      beforeSettle = () => {
        beforeSettle = undefined;
        if (reason !== 'same') copy('two');
        if (reason !== 'just-copy') pressPaste(p, 8);
        if (reason === 'newest') { copy('three'); pressPaste(p); }
        if (reason === 'blur') p.desktopWindowActive = false;
        if (reason === 'revoke') fileStatus.textRevision = 1;
        if (reason === 'menu') p.cancelClipboardShortcut();
      };
      pressPaste(p); await new Promise(setImmediate);
      const expected = [['text', 'one']];
      if (reason === 'newer') expected.push(['text','two'],['chord',86,8]);
      if (reason === 'newest') expected.push(['text','three'],['chord',86,1]);
      if (reason === 'same') expected.push(['chord',86,1]);
      assert.deepEqual(wire, expected, reason);
      assert.equal(p.clipboardPasteBusy, false);
    }
  });
  await test('UI taking focus or queue reset cannot leave a stuck C/V or issue a delayed paste', async () => {
    const saved = { ...napi }, release = context.ConnectionService.releaseModifiers;
    try {
      napi.getInputCapabilities = () => 8;
      context.ConnectionService.releaseModifiers = () => {};
      napi.takeNativeInputEvents = () => [{ reset: true }];
      for (const via of ['menu','queue']) {
        const p = Object.assign(create(), { controlMenu: '', controlMenuAnimationEpoch: 0,
          cancelPcToolbarAutoCollapse(){}, handleNonRemoteHover(){}, releaseVirtualMouseButtons(){},
          cancelActiveTouchGesture(){}, releaseHeldMouseButtons(){}, releaseRemoteNavigationKeys(){} });
        copy('interrupted'); pendingRead = deferred();
        assert(p.handlePcClipboardPasteKey(6, 0, 'native', 8));
        assert(p.handlePcClipboardPasteKey(25, 0, 'native', 8));
        assert(p.clipboardShortcutActive);
        if (via === 'queue') p.drainNativeInputEvents();
        else { p.setControlMenu('input'); p.controlMenu = ''; }
        pendingRead.resolve({ failed: false, text: 'interrupted', containsFiles: false }); pendingRead = undefined;
        await new Promise(setImmediate);
        assert(!p.clipboardShortcutActive); assert.deepEqual(wire, [['chord', 67, 8]]);
        assert(!p.handlePcClipboardPasteKey(6, 0, 'native', 0));
        assert(!p.handlePcClipboardPasteKey(25, 0, 'native', 0));
        copy('fresh'); assert(p.handlePcClipboardPasteKey(25, 0, 'native', 8));
        await new Promise(setImmediate);
        assert.deepEqual(wire, [['chord', 67, 8], ['text', 'fresh'], ['chord', 86, 8]]);
      }
    } finally {
      Object.assign(napi, saved); delete napi.takeNativeInputEvents;
      context.ConnectionService.releaseModifiers = release;
    }
  });
  await test('peer denial stops both directions, discards pre-grant data and never replays a paste', async () => {
    const p = create(); await poll(p); const stale = peerWake;
    copy('pending'); pendingRead = deferred(); const paste = p.syncBeforeDesktopPaste(8);
    fileStatus.textBlocked = true; fileStatus.textRevision = 1;
    pendingRead.resolve({ text: 'pending', failed: false, fileUris: [] }); await paste;
    pendingRead = undefined; p.ensureClipboardSyncRunning();
    assert.equal(peerWake, undefined); copy('while-disabled'); remote = 'unexpected'; stale();
    await p.syncBeforeDesktopPaste(8); await p.syncClipboardFromUserPaste(); await poll(p);
    assert.equal(text, 'while-disabled'); assert.deepEqual(wire, []);
    assert(logs.some(([, state]) => state === 'paste=peer_disabled'));
    remote = ''; fileStatus.textBlocked = false; fileStatus.textRevision++;
    p.ensureClipboardSyncRunning(); await poll(p); assert.deepEqual(wire, []);
    copy('fresh'); await p.syncBeforeDesktopPaste(8);
    assert.deepEqual(wire, [['text', 'fresh'], ['chord', 86, 8]]);
  });
  await test('short revoke and regrant while a paste is queued invalidates the pending chord', async () => {
    const p = create(); copy('one');
    beforeSettle = () => { fileStatus.textRevision = 2; };
    await p.syncBeforeDesktopPaste(8);
    assert.deepEqual(wire, [['text', 'one']]); p.ensureClipboardSyncRunning();
    await poll(p); assert.deepEqual(wire, [['text', 'one']]);
  });
  await test('non-representable text never sends a partial clipboard or paste key', async () => {
    const p = create(); const { api } = clipboardApiHarness();
    const original = napi.sendClipboardText;
    try {
      napi.sendClipboardText = api.sendClipboardText;
      copy('prefix\0suffix'); await p.syncBeforeDesktopPaste(8);
      assert.deepEqual(wire, []); assert(!p.clipboardTextSynchronized);
      copy('中文 📝'); await p.syncBeforeDesktopPaste(8);
      assert.deepEqual(wire, [['text', '中文 📝'], ['chord', 86, 8]]);
      remote = 'received_value'; peerWake(); await new Promise(setImmediate);
      for (const stage of ['read', 'queue', 'paste', 'write', 'receive']) {
        assert(logs.some(([category, line]) => category === 'clipboard-sync' &&
          new RegExp('^stage=' + stage + ' elapsed_ms=[0-9]+$').test(line)), stage);
      }
      assert(!/prefix|suffix|中文|received_value/.test(JSON.stringify(logs)));
    } finally { napi.sendClipboardText = original; }
  });
  await test('native wake applies immediately without reading local data and coalesces pending snapshots', async () => {
    const p = create();
    pendingRead = deferred(); // must not wait for, or require, an OS read
    pendingWrite = deferred();
    remote = 'first'; peerWake();
    assert.deepEqual(writes, ['first']);
    remote = 'next'; peerWake(); remote = 'last'; peerWake();
    pendingWrite.resolve(0); pendingWrite = undefined;
    await new Promise(setImmediate);
    assert.equal(timers.get(p.clipboardTimer).delay, 0);
    await poll(p);
    assert.deepEqual(writes, ['first', 'last']); assert.deepEqual(wire, []);
    assert.equal(text, 'last'); assert.equal(timers.size, 1);
    assert(!JSON.stringify(logs).includes('first'));
  });
  await test('quick app switch is receive-only; a newer local version, hide or background blocks it', async () => {
    const nativeRead = napi.getClipboardTextForSyncAsync;
    try {
      let reads = 0;
      napi.getClipboardTextForSyncAsync = () => { reads++; return nativeRead(); };
      for (const mode of ['switch', 'newCopy', 'background', 'hidden', 'timeout', 'unknown']) {
        const p = create();
        p.desktopWindowActive = false; p.clipboardInactiveAt = Date.now();
        if (mode === 'newCopy') copy('local');
        if (mode === 'background') background = true;
        if (mode === 'hidden') p.desktopWindowVisible = false;
        if (mode === 'timeout') p.clipboardInactiveAt -= 1500;
        if (mode === 'unknown') sequence = -1;
        remote = 'remote'; peerWake(); await new Promise(setImmediate);
        assert.equal(text, mode === 'switch' ? 'remote' : mode === 'newCopy' ? 'local' : '', mode);
        assert.equal(reads, 0); assert.deepEqual(wire, []);
        if (mode === 'switch') {
          p.desktopWindowActive = true; await poll(p);
          assert.deepEqual(wire, []); assert.deepEqual(writes, ['remote']);
        }
      }
    } finally { napi.getClipboardTextForSyncAsync = nativeRead; }
  });
  await test('a local copy between system write and Promise resolution cannot inherit the peer version', async () => {
    const p = create(); await poll(p);
    const original = napi.setClipboardTextAsync;
    napi.setClipboardTextAsync = async (value, fromPeer) => {
      const result = await original(value); copy('just-copied'); return result;
    };
    try { remote = 'peer'; peerWake(); await new Promise(setImmediate); }
    finally { napi.setClipboardTextAsync = original; }
    assert.notEqual(p.clipboardLastLocalSequence, sequence); assert.equal(text, 'just-copied');
    await p.syncBeforeDesktopPaste(8);
    assert.deepEqual(wire, [['text', 'just-copied'], ['chord', 86, 8]]);
  });
  await test('stopped and replaced listeners cannot consume clipboard from a newer session', async () => {
    const p = create(); const old = peerWake;
    p.pauseClipboardSync(); assert.equal(peerWake, undefined);
    fileStatus.session++; p.ensureClipboardSyncRunning();
    remote = 'new'; old(); assert.equal(remote, 'new'); assert.deepEqual(writes, []);
    peerWake(); await new Promise(setImmediate);
    assert.deepEqual(writes, ['new']); assert.deepEqual(wire, []);
  });
  await test('Mac copy and paste consume a full duplicated Ark/native key cycle exactly once', async () => {
    const p = create(); copy('local'); napi.getInputCapabilities = () => 8;
    try {
      for (const hid of [6, 25]) {
        for (const source of ['native', 'ark']) {
          assert.equal(p.handlePcClipboardPasteKey(hid, 0, source, 8), true);
          assert.equal(p.handlePcClipboardPasteKey(hid, 1, source, 0), true);
          await new Promise(setImmediate);
        }
      }
      assert.deepEqual(wire, [['chord', 67, 8], ['text', 'local'], ['chord', 86, 8]]);
      assert.equal(p.handlePcClipboardPasteKey(6, 0, 'native', 1), false);
      assert.equal(p.handlePcClipboardPasteKey(6, 0, 'native', 0), false);
      napi.getInputCapabilities = () => 0;
      assert.equal(p.handlePcClipboardPasteKey(6, 0, 'native', 8), false);
    } finally { napi.getInputCapabilities = () => 0; }
  });
  await test('a quick echo of the focus sync cannot block a paste with an unnecessary OS write', async () => {
    const p = create(); copy('echo-sync'); await poll(p);
    remote = 'echo-sync'; peerWake();
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(writes, []);
    assert.deepEqual(wire, [['text', 'echo-sync'], ['chord', 86, 1]]);
  });
  await test('an identical text echo during the same paste does not cancel it or rewrite the clipboard', async () => {
    const p = create(); copy('echo-test');
    beforeSettle = () => { remote = 'echo-test'; peerWake(); };
    await p.syncBeforeDesktopPaste(1);
    await poll(p);
    assert.deepEqual(wire, [['text','echo-test'], ['chord',86,1]]);
    assert.deepEqual(writes, []);
    assert(!JSON.stringify(logs).includes('echo-test'));
  });
  await test('a fresh peer update during the paste wait cancels the key and drains the new text', async () => {
    const p = create(); copy('before');
    beforeSettle = () => { remote = 'later'; peerWake(); };
    await p.syncBeforeDesktopPaste(8);
    assert.deepEqual(wire, [['text', 'before']]);
    await poll(p); assert.equal(text, 'later');
    assert(!JSON.stringify(logs).includes('later'));
  });
  await test('only incoming text gets a local-device provenance marker; tagged items never auto-upload', async () => {
    const { api, state } = clipboardApiHarness();
    assert.equal(await api.setClipboardTextAsync('from_peer', true), 0);
    assert.equal(state.property.shareOption, 1); assert(!state.property.tag.includes('from_peer'));
    const read = await api.getClipboardTextForSyncAsync(); assert.equal(read.remoteOrigin, true);
    assert.equal(read.text, 'from_peer');
    const p = create(); copy(read.text); results.push(read); await poll(p); assert.deepEqual(sent, []);
    assert.equal(await api.setClipboardTextAsync('local'), 0);
    assert.equal((await api.getClipboardTextForSyncAsync()).remoteOrigin, false);
    copy('from_peer'); await poll(p); assert.deepEqual(sent, ['from_peer']);
  });
  await test('fallback poll still works when no native listener is available', async () => {
    const register = napi.setClipboardWake;
    napi.setClipboardWake = () => false;
    try {
      const p = create(); assert.equal(peerWake, undefined); remote = 'fallback'; await poll(p);
      assert.equal(text, 'fallback'); assert.deepEqual(sent, []);
      assert(logs.some(x => x[1] === 'remote=poll_fallback'));
    } finally { napi.setClipboardWake = register; }
  });
  await test('same local value can be sent again after a remote copy', async () => {
    const p = create(); copy('local_A'); await poll(p);
    remote = 'remote_B'; await poll(p); assert.equal(text, 'remote_B');
    copy('local_A'); await poll(p); assert.deepEqual(sent, ['local_A', 'local_A']);
    assert.deepEqual(writes, ['remote_B']);
  });
  await test('failed initial and subsequent enqueue retry without changing the baseline', async () => {
    const p = create(); napi.sendResults = [-1, 0, -2, 0]; copy('first'); await poll(p);
    assert.equal(p.clipboardBaselineInitialized, false); await poll(p); assert.equal(p.lastLocalClipboardText, 'first');
    copy('next'); await poll(p); assert.equal(p.lastLocalClipboardText, 'first'); await poll(p);
    assert.equal(p.lastLocalClipboardText, 'next'); assert.deepEqual(sent, ['first', 'first', 'next', 'next']);
  });
  await test('failed read is not mistaken for an empty clipboard and later recovers', async () => {
    const p = create(); results.push({ text: '', failed: true, code: 201 }); await poll(p);
    assert.equal(p.clipboardBaselineInitialized, false); copy('read_recovered'); await poll(p);
    assert.deepEqual(sent, ['read_recovered']);
  });
  await test('remote to local remains available when system clipboard reads are denied', async () => {
    const p = create(); remote = 'remote_text'; results.push({ text: '', failed: true, code: 201 });
    await poll(p); assert.equal(text, 'remote_text'); assert.deepEqual(writes, ['remote_text']);
    assert.equal(p.lastLocalClipboardText, 'remote_text'); assert.deepEqual(sent, []);
  });
  await test('a failed remote write is retried and only then becomes the baseline', async () => {
    const p = create(); copy('old'); await poll(p); remote = 'new_remote';
    pendingWrite = deferred(); const running = poll(p); await Promise.resolve(); pendingWrite.resolve(-1); await running;
    assert.equal(p.lastLocalClipboardText, 'old'); assert.equal(p.clipboardPendingRemoteText, 'new_remote');
    pendingWrite = undefined; await poll(p); assert.equal(text, 'new_remote'); assert.equal(p.lastLocalClipboardText, 'new_remote');
  });
  await test('a newer local copy takes priority over a pending remote update', async () => {
    const p = create(); copy('old'); await poll(p); copy('local_new'); remote = 'remote_old'; await poll(p);
    assert.equal(text, 'local_new'); assert.deepEqual(writes, []); assert.deepEqual(sent, ['old', 'local_new']);
  });
  await test('clipboard updates during an async read invalidate the stale result', async () => {
    const p = create(); pendingRead = deferred(); const running = poll(p); copy('new_value');
    pendingRead.resolve({ text: 'stale_value', failed: false, code: 0 }); await running;
    assert.deepEqual(sent, []); assert.equal(p.clipboardPollRequested, true);
    pendingRead = undefined; await poll(p); assert.deepEqual(sent, ['new_value']);
  });
  await test('focus loss, background and disconnected generation prevent stale sends', async () => {
    for (const mode of ['focus', 'background', 'stop']) {
      const p = create(); pendingRead = deferred(); const running = poll(p);
      if (mode === 'focus') { p.desktopWindowActive = false; p.clipboardChangeRevision++; }
      if (mode === 'background') background = true;
      if (mode === 'stop') p.pauseClipboardSync();
      pendingRead.resolve({ text: 'stale', failed: false, code: 0 }); await running;
      assert.deepEqual(sent, []); assert.deepEqual(writes, []);
      if (mode === 'stop') assert.equal(listener, undefined);
    }
  });
  await test('an old async poll cannot clear or enqueue into a replacement session', async () => {
    const p = create(); pendingRead = deferred(); const oldRead = pendingRead; const running = poll(p);
    p.pauseClipboardSync(); p.ensureClipboardSyncRunning(); copy('new_session'); pendingRead = deferred();
    const current = poll(p); assert.equal(p.clipboardPolling, true);
    oldRead.resolve({ text: 'old_session', failed: false, code: 0 }); await running;
    assert.equal(p.clipboardPolling, true); assert.deepEqual(sent, []);
    pendingRead.resolve({ text: 'new_session', failed: false, code: 0 }); await current;
    assert.deepEqual(sent, ['new_session']); assert.equal(p.clipboardPolling, false);
  });
  await test('a remote write completing after focus loss does not commit its baseline', async () => {
    const p = create(); copy('before_focus_loss'); await poll(p); remote = 'pending_remote';
    pendingWrite = deferred(); const running = poll(p); await Promise.resolve();
    p.desktopWindowActive = false; p.clipboardChangeRevision++;
    pendingWrite.resolve(0); await running; pendingWrite = undefined;
    assert.equal(p.lastLocalClipboardText, 'before_focus_loss');
    p.desktopWindowActive = true; copy('copied_while_away'); await poll(p);
    assert.equal(text, 'copied_while_away'); assert.equal(sent.at(-1), 'copied_while_away');
  });
  await test('authorized user action can resend identical text without generating a paste key', async () => {
    const p = create(); copy('manual'); await poll(p); await p.syncClipboardFromUserPaste();
    assert.deepEqual(sent, ['manual', 'manual']); assert(toasts.includes('已请求同步，请在远端粘贴'));
    assert(!/sendKey|sendPresetShortcut/.test(method('syncClipboardFromUserPaste')));
  });
  await test('manual read failure and concurrent change never enqueue stale data', async () => {
    const p = create(); results.push({ text: '', failed: true, code: 201 }); await p.syncClipboardFromUserPaste();
    assert.deepEqual(sent, []); assert(toasts.includes('无法读取剪贴板，请检查系统权限后重试'));
    pendingRead = deferred(); const running = p.syncClipboardFromUserPaste(); copy('newer');
    pendingRead.resolve({ text: 'stale', failed: false, code: 0 }); await running;
    assert.deepEqual(sent, []); assert(toasts.includes('剪贴板内容已变化，请重新同步'));
  });
  await test('updates in background do not read the system clipboard and logging excludes contents', async () => {
    const p = create(); background = true; copy('private_synthetic_value'); await poll(p);
    assert.deepEqual(sent, []); assert.deepEqual(writes, []);
    background = false; await poll(p); assert.deepEqual(sent, ['private_synthetic_value']);
    assert(!JSON.stringify(logs).includes('private_synthetic_value'));
  });
  await test('permission fallback is a genuine system PasteButton with success-only sync', async () => {
    const ui = read('entry/src/main/ets/widget/RemoteGlassMenu.ets');
    assert(ui.includes('PasteButton({ text: PasteDescription.PASTE'));
    assert(ui.includes("result === PasteButtonOnClickResult.SUCCESS ? 'clipboard-paste-authorized' : 'clipboard-paste-denied'"));
    const handler = method('handleGlassMenuAction');
    assert(handler.includes("case 'clipboard-paste-authorized': this.syncClipboardFromUserPaste()"));
    assert(handler.includes("case 'clipboard-paste-denied': this.showFileToast"));
  });
  await test('a slow transport starts the bounded peer grace period only after write, even on refocus', async () => {
    const p = create(); copy('new'); await poll(p);
    assert.equal(p.clipboardTextSynchronized, false);
    p.delayMs = 44;
    receiptAges = [-1, -1, -1, 7, 194];
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(waits, [22, 22, 22, 187]);
    assert.deepEqual(wire, [['text', 'new'], ['chord', 86, 1]]);
    assert(p.clipboardTextSynchronized);
    waits = []; receiptAges = [600, 600];
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(waits, []);
    assert.equal(wire.length, 3);
  });
  await test('a delayed write coalesces repeat input and never auto-replays on timeout', async () => {
    const p = create(); copy('first'); receiptAges = Array(35).fill(-1);
    p.handlePcClipboardPasteKey(25, 0, 'native', 1);
    p.handlePcClipboardPasteKey(25, 1, 'native', 1);
    p.handlePcClipboardPasteKey(25, 0, 'native', 1);
    p.handlePcClipboardPasteKey(25, 1, 'native', 1);
    await new Promise(setImmediate);
    assert.deepEqual(wire, [['text', 'first']]);
    assert(logs.some(([, state]) => state === 'paste=transport_timeout'));
    assert.equal(p.clipboardPasteBusy, false);
    receiptAges = [500, 500];
    await poll(p); assert.equal(wire.length, 1);
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(wire, [['text', 'first'], ['chord', 86, 1]]);
  });
  await test('stale transport receipt, incoming copy or lost focus cannot dispatch a delayed key', async () => {
    for (const action of ['superseded', 'peer_copy', 'blur', 'regrant', 'session']) {
      const p = create(); copy('secret'); receiptAges = [-1, 0];
      beforeSettle = () => {
        if (action === 'superseded') receipt++;
        if (action === 'peer_copy') { remote = 'other'; peerWake(); }
        if (action === 'blur') p.desktopWindowActive = false;
        if (action === 'regrant') fileStatus.textRevision = 2;
        if (action === 'session') fileStatus.session++;
      };
      await p.syncBeforeDesktopPaste(8);
      assert.deepEqual(wire, [['text', 'secret']], action);
      assert(!/secret|other/.test(JSON.stringify(logs)));
    }
  });
  await test('paste immediately after refocus queues the new text before exactly one key', async () => {
    const p = create(); copy('old'); await poll(p); wire = [];
    p.desktopWindowActive = false; copy('copied_in_other_app'); p.desktopWindowActive = true;
    await p.syncBeforeDesktopPaste(8);
    assert.deepEqual(wire, [['text', 'copied_in_other_app'], ['chord', 86, 8]]);
    assert(!JSON.stringify(logs).includes('copied_in_other_app'));
  });
  await test('native and Ark paths consume duplicate paste down and up without reissuing the chord', async () => {
    const p = create(); copy('new');
    assert.equal(p.handlePcClipboardPasteKey(25, 0, 'native', 1), true);
    assert.equal(p.handlePcClipboardPasteKey(25, 0, 'ark', 1), true);
    assert.equal(p.handlePcClipboardPasteKey(25, 1, 'native', 0), true);
    assert.equal(p.handlePcClipboardPasteKey(25, 1, 'ark', 0), true);
    assert.equal(p.handlePcClipboardPasteKey(6, 0, 'ark', 1), false);
    await new Promise(setImmediate);
    assert.deepEqual(wire, [['text', 'new'], ['chord', 86, 1]]);
  });
  await test('a new clipboard version can cross input routes within the duplicate window', async () => {
    for (const first of ['native', 'ark']) {
      for (const mode of ['new', 'same-text', 'between', 'duplicate', 'held', 'own-write', 'unknown']) {
        const p = create(), second = first === 'native' ? 'ark' : 'native';
        copy('first-sample');
        const old = pendingRead = deferred();
        p.handlePcClipboardPasteKey(25, 0, first, 1);
        pendingRead = undefined;
        if (mode === 'between') copy('second-sample');
        if (mode !== 'held') p.handlePcClipboardPasteKey(25, 1, first, 0);
        if (mode === 'unknown') sequence = -1;
        if (['held', 'new', 'own-write'].includes(mode)) copy('second-sample');
        if (mode === 'same-text') copy('first-sample');
        if (mode === 'own-write') p.clipboardWriteSequence = sequence;
        pressPaste(p, 8, second);
        old.resolve({text:'first-sample',failed:false,containsFiles:false,fileUris:[]});
        await new Promise(setImmediate);
        const expected = mode === 'duplicate' ? [['text','first-sample'],['chord',86,1]] :
          ['new','same-text','between'].includes(mode) ? [['text',text],['chord',86,8]] : [];
        assert.deepEqual(wire, expected, first + ':' + mode);
        if (['new', 'same-text', 'between'].includes(mode)) {
          assert(logs.some(([,line]) => line === 'paste=cross_route_new_copy'));
        } else if (mode !== 'held') {
          assert(logs.some(([,line]) => line === 'paste=duplicate_route'));
        }
        assert(!JSON.stringify(logs).includes('-sample'));
      }
    }
  });
  await test('new shortcut cannot take ownership from a manual or file paste', async () => {
    for (const busy of ['clipboardFileWriting', 'clipboardPasteBusy']) {
      const p = create();
      p[busy] = true;
      copy('ignored-sample');
      pressPaste(p);
      await new Promise(setImmediate);
      assert.equal(p.desktopPaste, undefined);
      assert.equal(p[busy], true);
      assert.deepEqual(wire, []);
    }
  });
  await test('changed clipboard, focus loss, suspension and read failures never paste stale text', async () => {
    for (const reason of ['changed', 'focus', 'disconnect', 'native_session_replaced', 'denied']) {
      const p = create(); copy('seed'); pendingRead = deferred();
      const active = p.syncBeforeDesktopPaste(1);
      if (reason === 'changed') copy('newer');
      if (reason === 'focus') { p.desktopWindowActive = false; p.clipboardChangeRevision++; }
      if (reason === 'disconnect') p.pauseClipboardSync();
      if (reason === 'native_session_replaced') fileStatus.session++;
      pendingRead.resolve({ text: 'stale', failed: reason === 'denied', code: 201 });
      await active;
      assert.deepEqual(wire, [], reason);
      if (reason === 'denied') assert(toasts.some(s => s.includes('手动同步')));
    }
  });
  await test('failed text enqueue does not send the paste hotkey and keeps retry possible', async () => {
    const p = create(); copy('new'); napi.sendResults = [-2, 0];
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(wire, [['text', 'new']]);
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(wire, [['text', 'new'], ['text', 'new'], ['chord', 86, 1]]);
  });
  await test('unchanged synchronized text does not require another OS read', async () => {
    const p = create(); copy('same'); await poll(p); wire = [];
    results.push({ text: '', failed: true, code: 201 });
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(wire, [['chord', 86, 1]]);
    assert.equal(results.length, 1);
  });
  await test('file URI is not sent as text and only an explicit authorized paste offers it', async () => {
    const p = create(); fileUris = ['file://docs/example']; sequence++;
    await poll(p); assert.deepEqual(wire, []);
    await p.syncBeforeDesktopPaste(1); assert.deepEqual(wire, []);
    fileStatus.enabled = true;
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(wire, [['files', 'file://docs/example'], ['chord', 86, 1]]);
    assert(!JSON.stringify(logs).includes('file://docs/'));
  });
  await test('typed folder detection does not read payloads while polling', async () => {
    const { api, state } = clipboardApiHarness();
    state.types = ['general.folder'];
    const result = await api.getClipboardTextForSyncAsync();
    assert.equal(result.containsFiles, true);
    assert.equal(result.fileUris.length, 0);
    assert.equal(state.reads, 0);
    assert.equal(state.unifiedReads, 0);
  });
  await test('authorized folder reads resolve complete local URI selections only', async () => {
    const { api, state, ClipFolder, ClipFile } = clipboardApiHarness();
    state.pasted = [{ uri: '', mimeType: 'general.folder' }];
    const file = Object.assign(new ClipFile(), { uri: 'file://docs/safe.txt' });
    const folder = Object.assign(new ClipFolder(), { folderUri: 'file://docs/folder' });
    const unifiedUri = { getType: () => 'general.file-uri',
      getValue: () => ({ oriUri: 'file://docs/typed' }) };
    state.unified = [folder, file, unifiedUri];
    const result = await api.getClipboardTextForSyncAsync(true);
    assert.deepEqual(Array.from(result.fileUris), ['file://docs/folder', 'file://docs/safe.txt', 'file://docs/typed']);
    assert.equal(state.unifiedReads, 1);
    file.uri = 'content://unusable/item';
    assert.equal((await api.getClipboardTextForSyncAsync(true)).fileUris.length, 0);
  });
  await test('received folders are published as one typed entry and stay on the local device', async () => {
    const { api, state, ClipFolder, ClipFile } = clipboardApiHarness();
    assert.deepEqual(Array.from(await api.setLocalFileClipboard(['/cache/a', '/cache/b'], ['/cache/a'])),
      ['file://app/cache/a', 'file://app/cache/b']);
    const [published] = state.writes;
    assert(published.records[0] instanceof ClipFolder);
    assert(published.records[1] instanceof ClipFile && !(published.records[1] instanceof ClipFolder));
    assert.equal(published.properties.shareOptions, 1);
    const oversized = Array.from({ length: 513 }, (_, i) => '/cache/item_' + i);
    assert.equal((await api.setLocalFileClipboard(oversized, ['/cache/item_0'])).length, 0);
    assert.equal(state.writes.length, 1);
  });
  await test('quick release delivers a complete chord even after the real modifier has gone up', async () => {
    const src = read('entry/src/main/ets/service/ConnectionService.ets').replace(/^import .*\n/gm, '');
    const oldService = context.ConnectionService;
    for (const mac of [false, true]) {
      const scope = { exports: {}, RustDeskNapi: napi, hilog: { info() {} } };
      vm.runInNewContext(ts.transpileModule(src, { compilerOptions: { target: ts.ScriptTarget.ES2020,
        module: ts.ModuleKind.CommonJS } }).outputText, scope);
      const svc = context.ConnectionService = scope.exports.ConnectionService;
      napi.getInputCapabilities = () => mac ? 8 : 0;
      napi.sendKeyEvent = (_key, act) => { wire.push([act === 0 ? 'down' : 'up']); return 0; };
      const mod = mac ? 91 : 17, physical = mac ? 2076 : 2072, mask = mac ? 8 : 1;
      const p = create(); copy('new'); pendingRead = deferred();
      svc.sendKeyEvent(mod, 0, physical); svc.syncNativeModifierState(mask);
      assert(p.handlePcClipboardPasteKey(25, 0, 'native', mask));
      assert(p.handlePcClipboardPasteKey(25, 1, 'native', mask));
      svc.sendKeyEvent(mod, 1, physical); svc.syncNativeModifierState(0);
      listener(); // delayed notification for the same OS sequence
      pendingRead.resolve({ text: 'new', containsFiles: false, failed: false, fileUris: [] });
      await new Promise(setImmediate);
      assert.deepEqual(wire, [['down'], ['up'], ['text', 'new'], ['chord', 86, mask]]);
    }
    context.ConnectionService = oldService;
    napi.getInputCapabilities = () => 0;
  });
  await test('re-copy with the same value beats older remote data; own writes never echo', async () => {
    const p = create(); copy('same'); await poll(p); remote = 'older'; copy('same'); await poll(p);
    assert.deepEqual(sent, ['same', 'same']); assert.deepEqual(writes, []);
    remote = 'from_peer'; await poll(p); listener(); await poll(p);
    assert.deepEqual(sent, ['same', 'same']); assert.deepEqual(writes, ['from_peer']);
    copy('from_peer'); await poll(p); assert.equal(sent.at(-1), 'from_peer');
  });
  await test('neither an empty clipboard nor an unsupported format pastes stale text', async () => {
    const p = create(); copy('old'); await poll(p); wire = []; copy('');
    await p.syncBeforeDesktopPaste(1); await poll(p); await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(wire, []); assert(toasts.length > 0);
  });
  await test('during the peer write interval revalidate clipboard, focus, menu and session', async () => {
    for (const action of ['copy', 'focus', 'menu', 'session', 'disconnect']) {
      const p = create(); copy('before');
      beforeSettle = () => {
        if (action === 'copy') sequence++;
        if (action === 'focus') p.desktopWindowActive = false;
        if (action === 'menu') p.controlMenu = 'input';
        if (action === 'session') fileStatus.session++;
        if (action === 'disconnect') p.pauseClipboardSync();
      };
      await p.syncBeforeDesktopPaste(1); assert.deepEqual(wire, [['text', 'before']], action);
    }
  });
  await test('do not paste a revoked file selection, including a silent change of OS sequence', async () => {
    for (const reason of ['change', 'rejected', 'disabled']) {
      const p = create(); fileStatus.enabled = true; fileUris = ['file://docs/private-test']; sequence++;
      p.offerLocalClipboardFiles = async () => {
        if (reason === 'change') sequence++;
        fileStatus.outgoing = reason === 'rejected' ? 'rejected' : 'ready';
        if (reason === 'disabled') fileStatus.enabled = false;
        return true;
      };
      await p.syncBeforeDesktopPaste(1);
      assert.deepEqual(wire, [['revoke', 1]]); assert(!JSON.stringify(logs).includes('private-test'));
    }
  });
  await test('a new PC session does not publish a pre-existing clipboard until explicit paste', async () => {
    const p = create(); text = 'pre_existing'; await poll(p); await poll(p); assert.deepEqual(wire, []);
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(wire, [['text', 'pre_existing'], ['chord', 86, 1]]);
    assert(!JSON.stringify(logs).includes(text));
  });
  await test('older OS without sequence support still invalidates a changed pending read', async () => {
    const p = create(); sequence = -1; pendingRead = deferred();
    const active = p.syncBeforeDesktopPaste(1); listener();
    pendingRead.resolve({ text: 'old', failed: false, containsFiles: false });
    await active; assert.deepEqual(wire, []);
  });
  await test('a failed identical enqueue must retry, not advance the revision', async () => {
    const p = create(); copy('same'); await poll(p); copy('same'); napi.sendResults = [-1, 0];
    await poll(p); await poll(p); assert.deepEqual(sent, ['same', 'same', 'same']);
  });
  await test('only the opted-in PC artifact declares foreground clipboard access', async () => {
    const { configurePcClipboard } = require('./pc-clipboard-build.cjs');
    const manifest = { module: { deviceTypes: ['phone', 'tablet', '2in1'], mainElement: 'EntryAbility',
      requestPermissions: [{ name: 'ohos.permission.INTERNET' }] } };
    const ctx = { getModuleJsonOpt: () => manifest, setModuleJsonOpt: m => assert.equal(m, manifest) };
    configurePcClipboard(ctx, {}); assert.equal(manifest.module.requestPermissions.length, 1);
    assert.deepEqual(manifest.module.deviceTypes, ['phone', 'tablet', '2in1']);
    for (let i = 0; i < 2; i++) configurePcClipboard(ctx, { SESAME_PC_CLIPBOARD_ACL: '1' });
    assert.deepEqual(manifest.module.deviceTypes, ['2in1']);
    assert.equal(manifest.module.requestPermissions.length, 2);
    assert.deepEqual(manifest.module.requestPermissions[1], { name: 'ohos.permission.READ_PASTEBOARD',
      reason: '$string:permission_pc_clipboard_reason', usedScene: { abilities: ['EntryAbility'], when: 'inuse' } });
    manifest.module.deviceTypes = ['phone']; assert.throws(() => configurePcClipboard(ctx, { SESAME_PC_CLIPBOARD_ACL: '1' }));
  });
  await test('permission requires an explicit PC action and never replays a pending paste', async () => {
    const name = 'ohos.permission.READ_PASTEBOARD';
    const info = { reqPermissionDetails: [], permissionGrantStates: [] };
    let prompted = 0;
    context.bundleManager = { BundleFlag: { GET_BUNDLE_INFO_WITH_REQUESTED_PERMISSION: 16 },
      getBundleInfoForSelfSync: () => info, PermissionGrantState: { PERMISSION_GRANTED: 0 } };
    context.getContext = () => ({});
    context.abilityAccessCtrl = { createAtManager: () => ({
      async requestPermissionsFromUser(_ctx, permissions) {
        assert.deepEqual(Array.from(permissions), [name]); prompted++;
      } }) };
    const p = create(); assert.equal(p.pcClipboardPermission, 'undeclared');
    await p.requestPcClipboardPermission(); assert.equal(prompted, 0);
    info.reqPermissionDetails.push({ name }); info.permissionGrantStates.push(-1);
    p.refreshPcClipboardPermission(); assert.equal(p.pcClipboardPermission, 'needs_grant');
    assert.equal(prompted, 0); p.isPcDevice = () => false;
    await p.requestPcClipboardPermission(); assert.equal(prompted, 0);
    p.isPcDevice = () => true; await p.requestPcClipboardPermission();
    assert.equal(prompted, 1); assert(toasts.at(-1).includes('手动同步'));
    info.permissionGrantStates[0] = 0; p.refreshPcClipboardPermission();
    assert.equal(p.pcClipboardPermission, 'granted');
    await p.requestPcClipboardPermission(); assert.equal(prompted, 1); assert.deepEqual(wire, []);
  });
  await test('real offer loop releases descriptors and only pastes a confirmed selection', async () => {
    let now = 1000;
    context.Date = { now: () => now };
    context.getContext = () => ({ abilityInfo: { bundleName: 'app' } });
    for (const mode of ['ready', 'timeout', 'focus', 'rejected', 'different_copy', 'manual']) {
      const p = create(); delete p.offerLocalClipboardFiles;
      const closed = [];
      context.fileIo = {
        OpenMode: { READ_ONLY: 0 }, async open() { return { fd: 9, name: 'secret-fixture' }; },
        closeSync(f) { closed.push(f.fd); }
      };
      fileStatus.enabled = true; fileStatus.outgoing = 'preparing'; fileUris = ['file://docs/secret-fixture']; sequence++;
      beforeSettle = () => {
        now += mode === 'timeout' ? 16000 : 80;
        if (mode === 'focus') p.desktopWindowActive = false;
        if (mode === 'different_copy') sequence++;
        if (mode === 'rejected') fileStatus.outgoing = 'rejected';
        if (mode === 'ready' || mode === 'manual') { fileStatus.outgoing = 'ready'; listener(); }
      };
      if (mode === 'manual') {
        await p.offerFileFromAuthorizedPasteButton();
        assert.deepEqual(wire, [['offer', 1]]); assert.equal(p.clipboardFileOfferSequence, sequence);
      }
      await p.syncBeforeDesktopPaste(1);
      assert.deepEqual(closed, [9], mode);
      assert.deepEqual(wire, [['offer', 1], ['manual','ready'].includes(mode) ?
        ['chord', 86, 1] : ['revoke', 1]], mode);
      assert(!JSON.stringify(logs).includes('secret-fixture'));
    }
    context.Date = Date;
  });
  await test('a queued remote value cannot overwrite a copy after a focus race or denied read', async () => {
    for (const mode of ['paste', 'manual', 'denied']) {
      const p = create(); copy('seed'); await poll(p); wire = [];
      p.desktopWindowActive = false; remote = 'old-peer'; copy('new-local'); p.desktopWindowActive = true;
      if (mode === 'paste') await p.syncBeforeDesktopPaste(1);
      if (mode === 'manual') await p.syncClipboardFromUserPaste();
      if (mode === 'denied') results.push({ failed: true, code: 201, text: '' });
      await poll(p); assert.equal(text, 'new-local'); assert.deepEqual(writes, []);
      remote = 'next-peer'; await poll(p);
      if (mode !== 'denied') assert.equal(text, 'next-peer');
    }
  });
  await test('a denied local read does not permanently disable remote-to-local copy', async () => {
    const p = create(); copy('before'); await poll(p); copy('protect'); p.pcClipboardPermission = 'needs_grant';
    remote = 'old'; await poll(p); assert.equal(text, 'protect');
    remote = 'new'; await poll(p); assert.equal(text, 'new');
    assert.deepEqual(writes, ['new']);
  });
  await test('a missing file record cannot leak fallback text or share a subset', async () => {
    const { api, state } = clipboardApiHarness();
    state.types = ['general.file']; state.pasted = [{ uri: 'file://docs/test' }, undefined];
    const read = await api.getClipboardTextForSyncAsync(true);
    assert.equal(read.failed, true); assert.equal(read.text, ''); assert.equal(read.fileUris.length, 0);
  });
  console.log('Clipboard regression groups passed');
})().catch(error => { console.error(error); process.exitCode = 1; });
