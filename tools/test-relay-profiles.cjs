'use strict';
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.TYPESCRIPT_PATH ||
  'C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const read = p => fs.readFileSync('entry/src/main/ets/' + p + '.ets', 'utf8').replace(/^import .*$/gm, '');
const dialog = read('widget/ServerConfigDialog');
const manager = read('widget/RelayProfileManager');
const sources = [read('model/EndpointTarget'), read('service/EndpointLatency'), read('model/ServerConfigModel'),
  read('model/RelayProfileModel'), read('service/RelayProfileStore'),
  manager.slice(0, manager.indexOf('  @Builder')) + '\n}',
  dialog.slice(0, dialog.indexOf('  build()')) +
    dialog.slice(dialog.indexOf('  saveConfig()'), dialog.indexOf('  async exportServerConfigToClipboard')) + '\n}'];
const script = sources.join('\n').replace(/^@(?:Component|CustomDialog)$/gm, '')
  .replace(/@StorageLink\('[^']+'\)|@State\s/g, '').replace(/export struct /g, 'export class ');
const live = ['custom-rendezvous-server', 'relay-server', 'api-server', 'key'];
const option = 'local-relay-profiles-v1';
const publicKey = Buffer.alloc(32, 12).toString('base64');
const previous = ['id.home.test:21116', 'old.home.test:21117', 'https://api.home.test', publicKey];
const options = new Map(live.map((key, i) => [key, previous[i]]));
options.set('saved-connections', 'unrelated');
options.set('account-token', 'not-for-export');
const active = () => live.map(key => options.get(key));
const logs = [];
let writable = true, marks = 0, revision = 0, commits = 0, closed = 0;
const env = { exports: {}, url: { URL },
  CloudSyncService: { markLocalChanged: () => marks++ },
  AppStorage: { get: () => revision, set: (_k, n) => { revision = n; } },
  RustDeskNapi: {
    getOption: k => options.get(k) ?? '',
    setOption(k, v) {
      assert.equal(k, option);
      if (!writable) return -2;
      options.set(k, v);
      return 0;
    },
    setServerConfig(...args) {
      if (!writable) return -2;
      assert.equal(args.length, 4);
      args.forEach((v, i) => options.set(live[i], v));
      commits++;
      return 0;
    },
    appendDiagnosticLog: (...args) => logs.push(args)
  }
};
vm.runInNewContext(ts.transpileModule(script, {
  compilerOptions: { target: ts.ScriptTarget.ES2021, module: ts.ModuleKind.CommonJS }
}).outputText, env);
const { ServerConfigDialog, RelayProfileManager, RelayProfileStore, ServerConfigModel,
  RELAY_PROFILE_LIMIT, parseProfiles, profileError, makeRelayProfile } = env.exports;
function open() {
  const d = new ServerConfigDialog();
  d.controller = { close() { closed++; } };
  d.aboutToAppear();
  return d;
}
function library(d) {
  const m = new RelayProfileManager();
  m.draft = d.formFields();
  m.aboutToAppear();
  return m;
}

// Existing settings must stay intact even on first open, preview and dismissal.
let d = open();
assert.equal(d.profiles.length, 0);
assert(!options.has(option));
assert.deepEqual(active(), previous);
let m = library(d);
assert(m.editing && !m.full && m.relay === previous[1]);
m.name = '  家庭  ';
m.save();
assert.equal(m.error, '');
assert.equal(m.profiles[0].name, '家庭');
for (const hidden of [previous[0], previous[2], publicKey, 'not-for-export', 'unrelated']) {
  assert(!options.get(option).includes(hidden));
}
m.edit(-1);
m.name = '备用';
m.relay = '[2001:db8::18]:21117';
m.save();
assert.equal(m.profiles.length, 2);
assert.equal(commits + marks + revision, 0);
assert.equal(open().selection(), '家庭');
d = open();
d.showQr = true;
d.testResult = 'old';
d.selectProfile(d.profiles[0]);
assert.equal(d.selection(), '备用');
assert.equal(d.formFields().relayServer, '[2001:db8::18]:21117');
assert(!d.showQr && !d.testResult);
assert.deepEqual(active(), previous);
d.aboutToDisappear();
assert.equal(open().selection(), '家庭');
assert.equal(commits + marks + revision, 0);
d = open();
d.selectProfile(d.profiles[0]);
writable = false;
d.saveConfig();
assert.match(d.errorMsg, /原配置未更改/);
assert.equal(commits + marks + revision + closed, 0);
assert.deepEqual(active(), previous);
writable = true;
d.saveConfig();
assert.deepEqual([commits, marks, revision, closed], [1, 1, 1, 1]);
assert.deepEqual(active(), [previous[0], '[2001:db8::18]:21117', previous[2], publicKey]);
assert.equal(open().selection(), '备用');
console.log('PASS existing configuration, relay-only save, reload, preview, cancel and atomic apply');

d = open();
m = library(d);
m.edit(-1);
m.name = 'Office';
m.full = true;
m.idServer = 'corp.test';
m.relay = '';
m.api = 'https://api.corp.test/tenant';
m.publicKey = Buffer.alloc(32, 9).toString('base64');
m.save();
assert(!m.error);
const office = m.profiles[0];
assert.equal(office.idServer, 'corp.test');
assert.equal(open().selection(), '备用');
d.selectProfile(office);
d.selectProfile(d.profiles[2]);
assert.deepEqual([d.idServer, d.relayServer, d.apiServer, d.serverKey], previous,
  'a relay preview must not carry over another unconfirmed profile');
d.selectProfile(office);
assert.equal(d.selection(), 'Office');
assert.equal(d.relayServer, '');
assert.equal(d.apiServer, office.apiServer);
assert.equal(d.serverKey, office.serverKey);
assert.equal(d.idServer, office.idServer);
const exported = d.formFields().toQrPayload();
assert(!exported.includes('Office') && !exported.includes('2001:db8') && !exported.includes('not-for-export'));
d.saveConfig();
assert.equal(open().selection(), 'Office');
assert.deepEqual(active(), [office.idServer, '', office.apiServer, office.serverKey]);
assert.deepEqual([commits, marks, revision, closed], [2, 2, 2, 2]);
assert.equal(options.get('saved-connections'), 'unrelated');
assert.equal(options.get('account-token'), 'not-for-export');
console.log('PASS full profile, default relay, isolated configuration export and existing data');

d = open();
m = library(d);
const oldPicker = open(), otherWindow = library(d);
m.edit(0);
m.name = 'OFFICE 2';
m.relay = 'work.company.test';
writable = false;
const before = options.get(option);
m.save();
assert(m.error && m.editing);
assert.equal(options.get(option), before);
assert.equal(m.profiles[0].name, 'Office');
writable = true;
m.save();
assert(!m.error && !m.editing);
assert.equal(open().profiles[0].name, 'OFFICE 2');
assert.equal(open().selection(), '');
oldPicker.selectProfile(oldPicker.profiles[0]);
assert(oldPicker.errorMsg && !oldPicker.relayServer);
otherWindow.edit(0);
otherWindow.name = 'newer';
otherWindow.save();
assert.match(otherWindow.error, /变化/);
assert.equal(open().profiles[0].name, 'OFFICE 2');
m.remove(0);
assert.equal(open().profiles.length, 3, 'first tap cannot delete');
m.deleting = 0;
m.remove(0);
assert.equal(open().profiles.length, 2);
assert.deepEqual(active(), [office.idServer, '', office.apiServer, office.serverKey]);
assert.deepEqual([commits, marks, revision, closed], [2, 2, 2, 2]);
d = open();
d.selectProfile(d.profiles[0]);
options.set(live[0], 'other-window.test');
d.saveConfig();
assert(d.errorMsg && active()[0] === 'other-window.test');
assert.deepEqual([commits, marks, revision, closed], [2, 2, 2, 2]);
options.set(live[0], office.idServer);
for (const secret of [office.idServer, publicKey, office.serverKey, '备用', '2001:db8', 'Office']) {
  assert(!JSON.stringify(logs).includes(secret));
}
console.log('PASS edit, rollback, confirmed removal, concurrent changes and redacted logging');

const relay = address => makeRelayProfile('Route', false, new ServerConfigModel('', address));
for (const good of ['host', 'r.example.test:21117', '192.0.2.1', '192.0.2.1:1', '::1', '2001:db8::10',
  '[2001:db8::1]', '[::ffff:192.0.2.1]:65535']) {
  assert.equal(profileError(relay(good), [], -1), '', good);
}
for (const bad of ['', 'user@host', 'https://relay.test', 'host:0', 'host:65536', 'host:0x10', 'host:99.1',
  'host:abc', 'host/path', 'host:44#secret', 'host:80?x=42', 'host space', '127.0.0.999', '010.0.0.1',
  '[]:123', '[host]:123', '[::1]x', '::zz', '[::1]:', 'bad..domain', 'bad\nkey=x', '10.1.2.3\0k']) {
  assert(profileError(relay(bad), [], -1), bad);
}
const existing = relay('relay.test');
assert(profileError({ ...existing, name: 'route', relayServer: 'new.test' }, [existing], -1));
assert(profileError({ ...existing, name: 'other', relayServer: 'Relay.test' }, [existing], -1));
for (const name of ['', 'bad\nline', 'a\u202eb', 'x'.repeat(33)]) assert(profileError({ ...existing, name }, [], -1));
for (const apiServer of ['https://me:password@api.test', 'https://api.test?token=secret', 'ftp://api.test']) {
  assert(profileError({ ...office, apiServer }, [], -1));
}
assert(profileError({ ...office, serverKey: 'bad-key' }, [], -1));
console.log('PASS hostname, IPv4 and IPv6 literals, bad ports, duplicate names, unsafe fields');

const backup = options.get(option);
for (const bad of ['{', '[null]', '[]oops', '{}', '["x"]', '[{"full":"false"}]',
  JSON.stringify([{ ...existing, idServer: 'should.not.exist' }]), JSON.stringify([existing, existing])]) {
  options.set(option, bad);
  const invalid = new RelayProfileStore();
  assert.equal(invalid.load(), undefined);
  assert(invalid.save([]));
  assert.equal(options.get(option), bad);
  const form = open();
  assert(library(form).unavailable);
  assert.equal(form.idServer, office.idServer);
}
options.set(option, backup);
const fullList = Array.from({ length: RELAY_PROFILE_LIMIT }, (_, i) =>
  ({ ...relay('relay' + i + '.test'), name: 'route ' + i }));
assert.equal(parseProfiles(JSON.stringify(fullList)).length, RELAY_PROFILE_LIMIT);
assert(profileError(existing, fullList, -1));
assert.equal(profileError(existing, fullList, 0), '');
assert.equal(parseProfiles(JSON.stringify([...fullList, existing])), undefined);
const local = new RelayProfileStore();
assert(local.load());
assert.equal(local.save([{ ...existing, access_token: 'secret-token', password: 'secret-password' }]), '');
assert(!options.get(option).includes('secret'));
assert.equal(local.save([]), '');
assert.equal(open().profiles.length, 0);
assert.deepEqual(active(), [office.idServer, '', office.apiServer, office.serverKey]);
assert.equal(library(open()).editing, true);
console.log('PASS malformed versions preserved, capacity, allowed fields and empty list recovery');
