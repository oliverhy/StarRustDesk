'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH ||
  'C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const compiled = fs.readFileSync(path.resolve(
  'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/widget/ServerConfigDialog.ts'), 'utf8');
const invocations = compiled.split(/\r?\n/).filter(line => line.includes('this.buildField.bind(this)('));
assert.equal(invocations.length, 4);
const begin = compiled.indexOf('    buildField($$: ServerFieldBuilderParams');
const end = compiled.indexOf('\n    rerender()', begin);
assert.ok(begin >= 0 && end > begin);
const fakeComponent = () => new Proxy({}, { get: () => () => {} });
const callbacks = [], rendered = [], changes = {};
// Keep the input methods explicit so compiled create/onChange can be observed.
const input = new Proxy({}, { get: (_target, key) => key === 'create' ?
  config => rendered.push({ ...config }) : key === 'onChange' ?
  fn => { changes[rendered[rendered.length - 1].placeholder] = fn; } : () => {} });
const context = {
  Column: fakeComponent(), Text: fakeComponent(), TextInput: input,
  HorizontalAlign: { Start: 0 }, RustDeskTheme: new Proxy({}, { get: () => '#000000' }),
  readableInputHeight: () => 44, translate: value => value,
  makeBuilderParameterProxy: (_name, getters) => new Proxy({}, { get: (_target, key) => getters[key]() })
};
const harness = 'class Harness {\n' + compiled.slice(begin, end) + '\n' +
  'emitFields() {\n' + invocations.join('\n') + '\n}\n}\nglobalThis.Harness = Harness;';
vm.runInNewContext(ts.transpileModule(harness, { compilerOptions: { target: ts.ScriptTarget.ES2021 } }).outputText, context);
const h = Object.assign(new context.Harness(), {
  idServer: '', relayServer: '', apiServer: '', serverKey: '', isDarkMode: false,
  uiLanguage: 'zh-Hans', uiFontScale: 1,
  observeComponentCreation2: (cb, component) => { cb(0, true); if (component === input) callbacks.push(cb); }
});
h.emitFields();
assert.equal(callbacks.length, 4);
Object.assign(h, { idServer: 'new.invalid', relayServer: 'relay.invalid', apiServer: 'api.invalid', serverKey: 'synthetic-key' });
callbacks.forEach(cb => cb(0, false));
assert.deepEqual(rendered.slice(-4).map(item => item.text), ['new.invalid', 'relay.invalid', 'api.invalid', 'synthetic-key']);
changes['ID Server']('edited.invalid');
changes.Key('edited-key');
assert.equal(h.idServer, 'edited.invalid');
assert.equal(h.serverKey, 'edited-key');
console.log('PASS compiled builder re-reads all four fields after import and writes manual edits back');

const profile = fs.readFileSync(path.resolve(
  'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/widget/RelayProfileManager.ts'), 'utf8');
const fields = profile.split(/\r?\n/).filter(line => line.includes('this.input.bind(this)('));
assert.equal(fields.length, 5);
const fieldStart = profile.indexOf('    private input($$: ProfileInput');
const fieldEnd = profile.indexOf('\n    initialRender(', fieldStart);
assert.ok(fieldStart >= 0 && fieldEnd > fieldStart);
context.settingsPalette = () => ({});
context.RELAY_NAME_LIMIT = 32;
const editor = 'class Editor {\n' + profile.slice(fieldStart, fieldEnd) +
  '\nshowFields() {\n' + fields.join('\n') + '\n}\n}\nglobalThis.Editor = Editor;';
vm.runInNewContext(ts.transpileModule(editor, { compilerOptions: { target: ts.ScriptTarget.ES2021 } }).outputText, context);
callbacks.length = 0;
rendered.length = 0;
const e = Object.assign(new context.Editor(), { observeComponentCreation2: h.observeComponentCreation2, full: true });
const keys = ['name', 'idServer', 'relay', 'api', 'publicKey'];
keys.forEach(k => { e[k] = 'initial-' + k; });
e.showFields();
assert.equal(callbacks.length, 5);
assert.deepEqual(rendered.map(x => x.text), keys.map(k => 'initial-' + k));
rendered.forEach((x, i) => changes[x.placeholder]('edited-' + keys[i]));
assert.deepEqual(keys.map(k => e[k]), keys.map(k => 'edited-' + k));
callbacks.forEach(cb => cb(0, false));
assert.deepEqual(rendered.slice(-5).map(x => x.text), keys.map(k => 'edited-' + k));
console.log('PASS compiled relay profile editor fields react to edits and refresh all five values');

const homeCode = fs.readFileSync(path.resolve(
  'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/pages/ConnectionPage.ts'), 'utf8');
const dialogStart = homeCode.indexOf('this.latencyDialog = new CustomDialogController(');
const dialogEnd = homeCode.indexOf('this.connectionEditorController = new CustomDialogController(',dialogStart);
assert.ok(dialogStart >= 0 && dialogEnd > dialogStart);
const opened=[], dials=[], notices=[];
const view = { latencyItem: subject => subject === view.latencySubject ? subject : undefined,
  connectSavedConnection: (...args) => dials.push(args) };
const setup = 'function mount(){\n' + homeCode.slice(dialogStart,dialogEnd) + '\n}\nmount.call(view);';
vm.runInNewContext(ts.transpileModule(setup,{ compilerOptions:{target:ts.ScriptTarget.ES2021} }).outputText,{
  view, translate: s=>s, promptAction:{showToast:o=>notices.push(o.message)},
  CustomDialogController: class { constructor(params){this.open=params.builder;} },
  SavedLatencyDialog: class {constructor(_page,params){this.params=params;} setController(){}},
  ViewPU:{create:d=>opened.push(d.params)}
});
for (const remoteId of ['custom.name','192.0.2.1:21118']) {
  view.latencySubject={remoteId};
  view.latencyDialog.open();
}
assert.deepEqual(opened.map(o=>o.subject.remoteId),['custom.name','192.0.2.1:21118']);
assert.equal(dials.length,0);
opened[0].connect(opened[0].subject);
assert.equal(notices.length,1);
assert.equal(dials.length,0);
opened[1].connect(opened[1].subject);
assert.deepEqual(dials,[[view.latencySubject,false,true]]);
console.log('PASS compiled device latency dialog reopens with new selection, rejects stale connect and never auto-dials');

// Reuse the two mounted cards. Calling metric() again on each update would
// hide a by-value @Builder capture of the first "测试中…" strings.
const quick = fs.readFileSync(path.resolve(
  'entry/build/default/cache/default/default@CompileArkTS/esmodule/debug/entry/src/main/ets/widget/SavedQuickCheck.ts'), 'utf8');
const mountCalls = quick.split(/\r?\n/).filter(line => line.includes('this.metric.bind(this)('));
const metricStart = quick.indexOf('    private metric(');
const metricEnd = quick.indexOf('\n    initialRender(', metricStart);
assert.equal(mountCalls.length, 2);
assert.ok(metricStart >= 0 && metricEnd > metricStart);
const cardCode = 'class Cards {\n' + quick.slice(metricStart, metricEnd) +
  '\nmount(){\n' + mountCalls.join('\n') + '\n}\n}\nglobalThis.Cards = Cards;';
const labels = [], redraw = [];
const cardsContext = { ...context, Text: new Proxy({}, { get: (_, key) =>
  key === 'create' ? value => labels.push(value) : () => {} }) };
vm.runInNewContext(ts.transpileModule(cardCode, { compilerOptions: { target: ts.ScriptTarget.ES2021 } }).outputText,
  cardsContext);
const cards = Object.assign(new cardsContext.Cards(), {
  server: '测试中…', relay: '测试中…',
  observeComponentCreation2(cb, component) {
    cb(0, true);
    if (component === cardsContext.Text) redraw.push(cb);
  }
});
cards.mount();
assert.deepEqual(labels, ['ID 服务器', '测试中…', '中继服务器', '测试中…']);
function expectCards(server, relay) {
  Object.assign(cards, { server, relay });
  labels.length = 0;
  redraw.forEach(cb => cb(0, false));
  assert.deepEqual(labels, ['ID 服务器', server, '中继服务器', relay]);
}
expectCards('12 ms', '测试中…');
expectCards('12 ms', '无法连接');
expectCards('测试中…', '测试中…');
expectCards('测试中…', '42 ms');
expectCards('测试超时', '42 ms');
expectCards('解析失败', '自动分配');
console.log('PASS mounted quick-check cards refresh independently across results, failures and retries');
