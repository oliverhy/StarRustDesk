const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const read = name => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/widget', name), 'utf8');
const dialog = read('ApiAccountDialog.ets');
const action = read('ApiAccountAction.ets');
// Builder value parameters captured the initial busy=true state on-device.
// Every stateful button must instead receive reactive component props.
assert(!dialog.includes('this.action('));
for (const prop of ['label: string', 'selected: boolean', 'isEnabled: boolean']) {
  assert(action.includes('@Prop ' + prop), prop);
}
assert(action.includes('isEnabled: this.isEnabled'));
assert(action.includes('SettingsAction({ label: translate(this.label, this.uiLanguage)'));
assert(action.includes('if (this.isEnabled) this.onAction()'));
assert.equal((dialog.match(/ApiAccountAction\(\{/g) || []).length, 20);
assert(dialog.includes("label: '重新验证', isEnabled: !this.busy") && dialog.includes('this.accountStatusPanel();'));
for (const label of ['官方公共服务器', '自建 Server Pro', '第三方 rustdesk-api']) {
  assert(dialog.includes(`label: '${label}'`), `missing account mode ${label}`);
}
assert(dialog.includes("label: this.busy ? '取消请求' : '关闭'"));
assert(dialog.includes("label: '登录', selected: true, isEnabled: !this.busy"));
assert(dialog.includes('isEnabled: !this.busy && this.selected.length > 0'));
assert.match(dialog, /label: '连接', isEnabled: !this.busy,\s*onAction: \(\) => \{ this\.connectAddressBookPeer\(peer\);/);
assert.match(dialog, /items: this\.bookOptions\(\), selected:/);
assert.match(dialog, /this\.books\.findIndex\(\(book: ApiBook\) => this\.bookKey\(book\) === key\)/);
assert.match(dialog, /if \(this\.busy \|\| !this\.books\[this\.bookIndex\]\?\.writable\) return/);
assert.match(dialog, /this\.confirmDeletePeer\(peer\)/, 'the menu keeps the deletion confirmation');
// ArkUI can emit onChange when select() changes programmatically. Replaying
// that notification must not invert the selection again or trigger a loop.
const checkbox = dialog.match(/Checkbox\(\{ name: peer\.id \}\)[\s\S]*?\.onChange\(\(value: boolean\) => \{([\s\S]*?)\}\)/);
assert(checkbox, 'address-book checkbox handler must be covered');
const makeHandler = vm.runInNewContext(`(function(peer) { return function(value) { ${checkbox[1]} }; })`);
const state = { selected: [], changes: 0, toggle(id) {
  this.changes++;
  this.selected = this.selected.includes(id) ? this.selected.filter(v => v !== id) : this.selected.concat(id);
} };
const notify = makeHandler({ id: 'device' }).bind(state);
state.selected = ['device']; notify(true); assert.equal(state.changes, 0, 'select-all does not toggle back');
notify(false); assert.equal(state.changes, 1); assert.deepEqual(state.selected, []);
notify(false); assert.equal(state.changes, 1, 'state-driven uncheck is idempotent');
notify(true); assert.equal(state.changes, 2); assert.deepEqual(state.selected, ['device']);
console.log('PASS account buttons: three modes, address-book connect, reactive labels, selected state and click guards');
