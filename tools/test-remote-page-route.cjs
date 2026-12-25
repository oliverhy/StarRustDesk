'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require('C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const read = file => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8').replace(/\r/g, '');
const home = read('pages/ConnectionPage'), dialog = read('widget/ApiAccountDialog');
function method(src, name) {
  const at = src.indexOf('\n  ' + name + '(');
  assert(at >= 0, name);
  return src.slice(at, src.indexOf('\n  }', at) + 4);
}
const source = read('service/RemotePageRoute').replace(/^import .*$/gm, '').replace('export class', 'class') +
  '\nclass Home {' + method(home, 'startStatusPolling') + method(home, 'async openRemotePage') +
  '} class Book {' + method(dialog, 'async connectAddressBookPeer') + '} globalThis.Home=Home; globalThis.Book=Book;';
const code = ts.transpile(source, {target: ts.ScriptTarget.ES2021});
function fixture() {
  let top = 'Index', background = false;
  const transitions = [], calls = [], logs = [];
  const ctx = vm.createContext({
    router: { RouterMode: { Single: 1 }, getState: () => ({name:top}), pushUrl(opts, mode) {
      assert.equal(opts.url, 'pages/RemotePage');
      assert.equal(mode, 1);
      return new Promise((resolve, reject) => transitions.push({resolve, reject}));
    } },
    RemoteSessionBackgroundTask: {isAppBackground: () => background},
    ConnectionService: {connect: async () => 1, disconnect: () => calls.push('disconnect')},
    AppStorage: {setOrCreate() {}}, RustDeskNapi: {appendDiagnosticLog: (...args) => logs.push(args)},
    ConnectionStatus: { CONNECTING:1, CONNECTED:2, WAITING_2FA:4, WAITING_PASSWORD:5, WAITING_PEER_APPROVAL:6 },
    ApiFailure: class extends Error {}, RustDeskTheme: {ERROR:1}, setTimeout: () => 1,
  });
  vm.runInContext(code, ctx);
  const pane = () => Object.assign(new ctx.Home(), {homeTabActive:true,savePageActive:true,lanPeers:[],
    pollPeerOnlineStates(){},syncConnectionState:()=>2});
  const book = Object.assign(new ctx.Book(), {alive:true, books:[{}], bookIndex:0, controller:{close:()=>calls.push('close')},
    showError:()=>calls.push('error')});
  return {pane, book, calls, logs, transitions, setTop:name=>{ top=name; }, setBackground:v=>{ background=v; }};
}

(async () => {
  assert(![home, dialog].some(src => /pushUrl\(\{\s*url:\s*['"]pages\/RemotePage/.test(src)));
  for (const bookFirst of [true, false]) {
    const f = fixture(), pane = f.pane();
    const handoff = f.book.connectAddressBookPeer({id:'fixture'});
    if (bookFirst) await Promise.resolve();
    pane.startStatusPolling();
    const pressed = pane.openRemotePage();
    await new Promise(setImmediate);
    assert.equal(f.transitions.length, 1);
    f.setTop('RemotePage');
    f.transitions[0].resolve();
    await Promise.all([pressed, handoff]);
    assert.deepEqual(f.calls, ['close']);
    f.pane().startStatusPolling(); // parent reconstructed after a resize
    assert.equal(f.transitions.length, 1);
    f.setTop('Index');
    const next = pane.openRemotePage();
    assert.equal(f.transitions.length, 2);
    f.transitions[1].resolve(); await next;
  }
  for (const mode of ['hidden', 'disposed', 'background']) {
    const f = fixture(), pane = f.pane();
    if (mode === 'hidden') pane.homeTabActive = false;
    if (mode === 'disposed') pane.savePageActive = false;
    if (mode === 'background') f.setBackground(true);
    pane.startStatusPolling();
    assert.equal(f.transitions.length, 0, mode);
  }
  const f = fixture(), pane = f.pane();
  const first = pane.openRemotePage(), book = f.book.connectAddressBookPeer({id:'fixture'});
  await new Promise(setImmediate);
  f.transitions[0].reject(new Error('private failure'));
  await Promise.all([first, book]);
  assert.deepEqual(f.calls, ['disconnect','error']);
  assert.deepEqual(f.logs, [['remote-page', 'open=failed']]);
  const retry = pane.openRemotePage();
  assert.equal(f.transitions.length, 2);
  f.transitions[1].resolve(); await retry;
  console.log('PASS remote route: concurrent dial/poll/address book, resize, hidden panes, failure and retry');
})().catch(e => { console.error(e); process.exitCode = 1; });
