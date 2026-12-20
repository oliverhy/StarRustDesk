const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.env.TYPESCRIPT_PATH || 'C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/RemotePage.ets'), 'utf8').replace(/\r/g, '');
const start = source.indexOf('  private peerPasswordPanelHeight():');
const end = source.indexOf('  @Builder', start);
assert(start >= 0 && end > start);
const compiled = ts.transpileModule(`class Subject { ${source.slice(start, end)} } globalThis.Subject=Subject;`,
  { compilerOptions: { target: ts.ScriptTarget.ES2021 } }).outputText;
const sandbox = vm.createContext({});
vm.runInContext(compiled, sandbox);
const page = new sandbox.Subject();

for (const [viewport, scale] of [[744, 1], [440, 1], [280, 1], [240, 1.5], [180, 2], [720, 2]]) {
  page.pageHeight = viewport;
  page.uiFontScale = scale;
  const height = page.peerPasswordPanelHeight();
  assert(height > 0 && height <= viewport - 16, `dialog exceeds visible area: ${viewport}/${scale}`);
}
page.pageHeight = 0;
page.uiFontScale = 1;
assert.equal(page.peerPasswordPanelHeight(), 310);
page.uiFontScale = Number.NaN;
assert.equal(page.peerPasswordPanelHeight(), 310);

const builder = source.slice(end, source.indexOf('  @Builder\n  buildTwoFactorView()', end));
assert.match(builder, /Scroll\(\)\s*\{[\s\S]*TextInput\(\{ placeholder: translate\('连接密码'/);
assert.match(builder, /\.id\('remotePeerPasswordInput'\)\s*\.defaultFocus\(true\)\s*\.type\(InputType\.Password\)/);
assert.match(builder, /requestFocus\('remotePeerPasswordInput'\)/);
assert.match(builder, /\.scrollBar\(BarState\.Auto\);\s*Row\(\{ space: 12 \}\)\s*\{\s*Button\(translate\('取消'/);
assert.match(builder, /Button\(translate\('连接'[\s\S]*this\.submitPeerPassword\(\)/);
assert.match(builder, /\.height\(this\.peerPasswordPanelHeight\(\)\)/);
assert.match(source, /this\.pageHeight = newValue\.height as number/);
const avoidanceStart = source.indexOf('  private syncPeerPasswordInput(');
const avoidanceEnd = source.indexOf('  private submitPeerPassword():', avoidanceStart);
assert(avoidanceStart >= 0 && avoidanceEnd > avoidanceStart);
const avoidanceCompiled = ts.transpileModule(`class Avoidance { ${source.slice(avoidanceStart, avoidanceEnd)} } globalThis.Avoidance=Avoidance;`,
  { compilerOptions: { target: ts.ScriptTarget.ES2021 } }).outputText;
const avoidanceSandbox = vm.createContext({ KeyboardAvoidMode: { RESIZE: 1 }, ConnectionStatus: { WAITING_PASSWORD: 5 },
  ConnectionService: { peerPasswordAttempt: () => 4, shouldRememberPeerPassword: () => true,
    getLastConnectionError: () => '远端密码错误' } });
vm.runInContext(avoidanceCompiled, avoidanceSandbox);
let mode = 0;
const modes = [];
const avoidance = Object.assign(new avoidanceSandbox.Avoidance(), {
  getUIContext: () => ({ getKeyboardAvoidMode: () => mode, setKeyboardAvoidMode: value => { mode = value; modes.push(value); } }),
});
avoidance.syncPeerPasswordInput(5);
assert.equal(avoidance.rememberPeerPassword, true);
avoidance.peerPasswordDraft = '00123';
avoidance.rememberPeerPassword = false;
avoidance.syncPeerPasswordInput(5);
assert.equal(avoidance.peerPasswordDraft, '00123', 'foreground or duplicate poll preserves edits');
assert.equal(avoidance.rememberPeerPassword, false);
assert.deepEqual(modes, [1]);
assert.equal(avoidance.peerPasswordError, '远端密码错误');
avoidance.peerPasswordDraft = 'test secret';
avoidance.rememberPeerPassword = true;
avoidance.syncPeerPasswordInput(2);
avoidance.clearPeerPasswordInput();
assert.deepEqual(modes, [1, 0]);
assert.equal(avoidance.peerPasswordDraft, '');
assert.equal(avoidance.rememberPeerPassword, false);
assert.equal(avoidance.peerPasswordAttemptId, -1);
assert.match(source, /aboutToDisappear\(\): void \{\s*this\.remotePageVisible = false;\s*this\.clearPeerPasswordInput\(\)/);
console.log('PASS password dialog fits the live viewport and keeps actions outside the scroll area');
