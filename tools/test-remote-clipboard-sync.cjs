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
const names = ['startClipboardSync', 'stopClipboardSync', 'pauseClipboardSync', 'ensureClipboardSyncRunning',
  'clipboardCanAccess', 'recordClipboardDiagnostic', 'requestClipboardPoll', 'scheduleClipboardPoll',
  'syncClipboardFromUserPaste', 'pollClipboardSync', 'handlePcClipboardPasteKey', 'desktopPasteContextValid',
  'readBeforeDesktopPaste', 'syncBeforeDesktopPaste', 'isCurrentFileClipboardOfferReady'];
let text, remote, results, sent, writes, logs, toasts, listener, timers, nextTimer, background,
  pendingRead, pendingWrite, sequence, wire, modifierMask, fileStatus, fileUris;
const napi = {
  observeClipboardChanges(cb) { listener = cb; return true; },
  stopObservingClipboardChanges(cb) { assert.equal(cb, listener); listener = undefined; },
  takeRemoteClipboardText() { const value = remote; remote = ''; return value; },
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
    return napi.sendResults.length ? napi.sendResults.shift() : 0; },
  sendPhysicalKeyEvent(...args) { wire.push(['key', ...args]); return 0; },
  sendResults: [],
  appendDiagnosticLog(category, state) { logs.push([category, state]); },
};
const context = vm.createContext({
  ConnectionStatus: { CONNECTED: 2 }, RustDeskNapi: napi,
  ConnectionService: { getClipboardShortcutModifiers: mask => mask ?? modifierMask },
  RemoteSessionBackgroundTask: { isAppBackground: () => background },
  setTimeout: (fn, delay) => { const id = ++nextTimer; timers.set(id, { fn, delay }); return id; },
  clearTimeout: id => timers.delete(id),
});
vm.runInContext(ts.transpile('class Page {' + names.map(method).join('\n') + '} globalThis.Page = Page;'), context);
function deferred() {
  let resolve;
  const promise = new Promise(r => { resolve = r; });
  return { promise, resolve };
}
function create() {
  text = ''; remote = ''; results = []; sent = []; writes = []; logs = []; toasts = []; listener = undefined;
  timers = new Map(); nextTimer = 0; background = false; pendingRead = undefined; pendingWrite = undefined;
  sequence = 0; wire = []; modifierMask = 1; fileStatus = { session: 1, enabled: false, outgoing: 'idle' }; fileUris = [];
  napi.sendResults = [];
  const p = Object.assign(new context.Page(), {
    remotePageVisible: true, isLeavingAfterDisconnect: false, clipboardSyncEnabled: true,
    connectionStatus: 2, desktopWindowActive: true, clipboardTimer: -1, clipboardPolling: false,
    clipboardGeneration: 0, clipboardChangeRevision: 0, clipboardPollRequested: false,
    clipboardLastLocalSequence: -1, clipboardLastLocalWasFile: false, clipboardFileOfferSequence: -1,
    clipboardPasteBusy: false, clipboardPasteKeyHeld: false, clipboardPasteReleaseAt: 0,
    clipboardPasteReleaseSource: '', clipboardWriteInFlight: false, fileClipboardStatus: fileStatus,
    offerLocalClipboardFiles: async (uris, _sequence, current) => {
      if (!fileStatus.enabled || !current()) return false;
      wire.push(['files', ...uris]); return true;
    },
    clipboardPendingRemoteText: '', lastLocalClipboardText: '', clipboardBaselineInitialized: false,
    clipboardReadDiagnostic: '', clipboardWriteDiagnostic: '', clipboardSendDiagnostic: '',
    clipboardListener: undefined, clipboardObserverAttempted: false, waylandTextAllowed: true,
    isPcDevice: () => true, showFileToast: message => toasts.push(message),
  });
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
    'readUnifiedFileClipboard', 'setLocalFileClipboard', 'getPlainTextFromRecord', 'htmlToText'];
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
      return { getRecordCount: () => state.pasted.length, getRecord: i => state.pasted[i] };
    },
    async getUnifiedData() {
      state.unifiedReads++;
      return { getRecords: () => state.unified };
    },
    async setUnifiedData(data) { state.writes.push(data); },
  };
  const ctx = vm.createContext({
    systemPasteboard, MAX_FILE_CLIPBOARD_ROOTS: 512,
    unifiedDataChannel: { File: ClipFile, Folder: ClipFolder, UnifiedData, ShareOptions: { CROSS_APP: 1 } },
    fileUri: { getUriFromPath: path => 'file://app' + path },
  });
  vm.runInContext(ts.transpile('class RustDeskNapi {' +
    methods.map(staticMethod).join('\n') + '} globalThis.Api = RustDeskNapi;'), ctx);
  return { api: ctx.Api, state, ClipFile, ClipFolder };
}

(async () => {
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
    p.pauseClipboardSync(); p.ensureClipboardSyncRunning(); pendingRead = deferred();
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
  await test('paste immediately after refocus queues the new text before exactly one key', async () => {
    const p = create(); copy('old'); await poll(p); wire = [];
    p.desktopWindowActive = false; copy('copied_in_other_app'); p.desktopWindowActive = true;
    await p.syncBeforeDesktopPaste(8);
    assert.deepEqual(wire, [['text', 'copied_in_other_app'], ['key', 25, 2, 8]]);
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
    assert.deepEqual(wire, [['text', 'new'], ['key', 25, 2, 1]]);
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
    assert.deepEqual(wire, [['text', 'new'], ['text', 'new'], ['key', 25, 2, 1]]);
  });
  await test('unchanged synchronized text does not require another OS read', async () => {
    const p = create(); copy('same'); await poll(p); wire = [];
    results.push({ text: '', failed: true, code: 201 });
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(wire, [['key', 25, 2, 1]]);
    assert.equal(results.length, 1);
  });
  await test('file URI is not sent as text and only an explicit authorized paste offers it', async () => {
    const p = create(); fileUris = ['file://docs/example']; sequence++;
    await poll(p); assert.deepEqual(wire, []);
    await p.syncBeforeDesktopPaste(1); assert.deepEqual(wire, []);
    fileStatus.enabled = true;
    await p.syncBeforeDesktopPaste(1);
    assert.deepEqual(wire, [['files', 'file://docs/example'], ['key', 25, 2, 1]]);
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
  console.log('23 clipboard regression groups passed');
})().catch(error => { console.error(error); process.exitCode = 1; });
