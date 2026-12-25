#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const read = (relativePath) => fs.readFileSync(path.resolve(__dirname, '..', relativePath), 'utf8');
const page = read('entry/src/main/ets/pages/RemotePage.ets');
const service = read('entry/src/main/ets/service/ConnectionService.ets');
const napi = read('entry/src/main/ets/service/RustDeskNapi.ets');
const cpp = read('entry/src/main/cpp/napi_init.cpp');
const header = read('entry/src/main/cpp/core/rustdesk_ffi.h');
const rust = read('entry/src/main/rust/src/lib.rs');

for (const label of ['Ctrl', 'Alt', 'Shift', 'Win/Cmd', 'Fn', '更多', 'Del',
  'Ctrl+Shift+Del', 'Ctrl+Shift+Esc', 'Alt+F4', 'Ctrl+Alt+Del']) {
  assert(page.includes(`'${label}'`), `Missing mobile keyboard helper: ${label}`);
}

assert.match(page, /buildKeyboardShortcutOverlay\(\)/,
  'Keyboard helper overlay must be rendered while the soft keyboard is open');
assert.match(page, /setKeyboardAvoidMode\(KeyboardAvoidMode\.RESIZE\)/,
  'The available page area must resize so the shortcut bar stays above the software keyboard');
assert.match(page, /restoreKeyboardAvoidMode\(\)/,
  'The previous keyboard avoid mode must be restored after closing the panel');
assert.match(page, /keyboardToolsCollapsed/,
  'The shortcut bar must support a compact collapsed state');
assert.match(page, /@State keyboardToolsCollapsed: boolean = true;/,
  'Remote sessions must start with the shortcut overlay collapsed');
assert.match(page, /if \(this\.connectionStatus === ConnectionStatus\.CONNECTED && !this\.fileOnly &&\s*this\.foldHoverTop === 0 && !this\.tabletWorkspace && !this\.keyboardToolsCollapsed\) \{\s*this\.buildKeyboardShortcutOverlay\(\);\s*\}/,
  'Shortcut access must not depend on opening the local software keyboard');
assert.match(page, /this\.tabletWorkspace &&\s*!this\.tabletMore && !this\.showKeyboardPanel &&[^{}]+\{\s*this\.buildTabletLaunchers\(\);/,
  'The portrait workspace must have a launcher even without the system IME');
const launchers = page.slice(page.indexOf('  buildTabletLaunchers() {'), page.indexOf('  tabletLauncherSize():'));
assert.match(launchers, /if \(keyboard\) \{[^{}]*this\.toggleManualSplitKeyboard\(\);/);
assert(!launchers.includes('openRemoteKeyboard()'), 'Restoring the tablet keyboard must not open the IME');
const tablet = read('entry/src/main/ets/widget/TabletPortraitDeck.ets');
assert.match(tablet, /this\.tool\('快捷键',/);
assert.match(tablet, /this\.onKey\(command\)/);
assert.match(page, /this\.toggleControlMenu\(category\)/,
  'Unified keyboard button must open the paged shortcut popup without opening the IME');
assert.match(page, /if \(this\.showKeyboardPanel && this\.connectionStatus === ConnectionStatus\.CONNECTED\) \{\s*this\.buildKeyboardCapture\(this\.remoteKeyboardFocusGeneration\);/,
  'The IME capture must remain opt-in instead of opening on connection');
const close = page.slice(page.indexOf('  closeRemoteKeyboard():'), page.indexOf('  applyKeyboardResizeMode():'));
assert(!close.includes('this.keyboardToolsCollapsed ='), 'Closing software keyboard preserves the independent shortcut panel');
assert.match(page, /beginKeyboardToolsDrag\(\)/,
  'The shortcut bar must expose a drag start handler');
assert.match(page, /updateKeyboardToolsDrag\(event\.offsetX, event\.offsetY\)/,
  'The shortcut bar and its compact button must be draggable');
assert.match(page, /Text\(translate\('键', this\.uiLanguage\)\)/,
  'The collapsed shortcut bar must remain available as a small transparent button');
assert.match(page, /this\.setFloatingPanelCollapsed\(keyboard, true\)/,
  'The expanded shortcut bar must provide a collapse action');
assert.match(page, /getKeyboardToolsBaseY\(\): number \{\s*return 8;/,
  'The shortcut bar must start at the top of the resized remote area');
assert.doesNotMatch(page, /padding\(\{ bottom: this\.getKeyboardReservedHeight\(\) \}\)/,
  'The remote picture must not be shortened a second time after keyboard resize');
assert.match(page, /keyboardMainButtonWidth\(54, 46\)/,
  'The phone layout must keep the More button visible');
assert.match(page, /showKeyboardFunctionKeys = !this\.showKeyboardFunctionKeys/,
  'Fn row must be expandable');
assert.match(page, /showKeyboardMoreKeys = !this\.showKeyboardMoreKeys/,
  'More-key row must be expandable');
assert.match(page, /this\.keyboardToolSelected\(label, selected\) \? this\.controlSelectedBackgroundColor\(\)/,
  'Selected keyboard controls must use live state and the pale-blue palette');
assert.match(page, /sendPresetShortcut\(46, MODIFIER_MASK_CTRL \| MODIFIER_MASK_SHIFT/,
  'Ctrl+Shift+Del preset must use a modifier snapshot');
for (const label of ['Ctrl+Shift+Esc', 'Ctrl+Shift+Del', 'Alt+F4', 'Ctrl+Alt+Del']) {
  const escaped = label.replace(/[+]/g, '\\+');
  assert.match(page, new RegExp(`buildKeyboardToolButton\\('${escaped}'[\\s\\S]*?\\}, false, item, 'keyboardMore'\\)`),
    `${label} must not refocus the hidden input and reopen the software keyboard`);
}
assert.match(page, /KEYBOARD_CAPTURE_SENTINEL/,
  'The hidden input needs sentinel text so Backspace works when the field appears empty');
assert.match(page, /sendKeyboardTextSegment\(text: string, editId: number = 0\)/,
  'Committed text must be routed separately from control keys');
assert.match(page, /modifierMask !== 0 && keyCode > 0/,
  'Printable soft-keyboard shortcuts must preserve latched toolbar modifiers');
const textStart = page.indexOf('  sendKeyboardText(text: string, editId: number = 0):');
assert(textStart >= 0, 'Find the real IME text handler');
const textEnd = page.indexOf('\n  }', textStart);
const sendTextMethod = page.slice(textStart, textEnd);
assert.match(sendTextMethod, /return this\.sendKeyboardTextSegment\(text, editId\)/,
  'The editable text route must preserve the input method edit identifier');
assert.match(sendTextMethod, /text\.includes\('\\n'\).*text\.includes\('\\r'\)/,
  'Text containing a newline must not be treated as manual Enter');
assert.doesNotMatch(sendTextMethod, /sendControlKey\(13\)/,
  'Text input must not automatically emit remote Enter events');
assert.match(page, /if \(this\.canSendCtrlAltDel\)/,
  'Ctrl+Alt+Del should follow the peer capability reported by RustDesk');

assert.match(service, /RustDeskNapi\.sendKeyEvent\(keyCode, 2, modifierMask\)/,
  'Preset shortcuts must use one press event with explicit modifiers');
assert.match(napi, /static sendCtrlAltDel\(\): number/,
  'ArkTS NAPI facade must expose Ctrl+Alt+Del');
assert.match(cpp, /rust_send_ctrl_alt_del\(\)/,
  'C++ bridge must call the dedicated Rust shortcut API');
assert.match(header, /int rust_send_ctrl_alt_del\(void\);/,
  'Native FFI header must declare the dedicated shortcut API');
assert.match(rust, /ControlKey::CtrlAltDel/,
  'Windows secure attention sequence must use RustDesk ControlKey::CtrlAltDel');
assert.match(rust, /PEER_SAS_ENABLED\.store\(info\.sas_enabled/,
  'Windows shortcut visibility must use the peer SAS capability');

const ts = require('C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const stateStart = page.indexOf('  keyboardToolSelected(');
assert.match(page, /buildKeyboardToolButton\('释放', vertical \? 96 : 48, false, false, true, \(\) => \{\s*this\.releaseVirtualModifiers\(\);\s*\}, false, item\)/,
  'Release clears modifiers without collapsing or refocusing the IME');
assert.match(page, /\(label === '释放' \? 11 : \(label.length > 10 \? 10 : 12\)\)/,
  'The two-character release label must fit in its fixed-width control');
assert.match(page, /backgroundColor\(this\.isDarkMode \? '#A61B2638' : '#A6FFFFFF'\)/,
  'Expanded shortcut background must remain translucent in both themes');
const stateEnd = page.indexOf('  toggleVirtualModifier(', stateStart);
assert(stateStart >= 0 && stateEnd > stateStart);
const js = ts.transpileModule(`class Selection { ${page.slice(stateStart, stateEnd)} }`,
  { compilerOptions: { target: ts.ScriptTarget.ES2021 } }).outputText;
const Selection = new Function(`${js}; return Selection;`)();
const selection = new Selection();
for (const [label, field] of [['Ctrl', 'virtualCtrlSelected'], ['Shift', 'virtualShiftSelected'],
  ['Alt', 'virtualAltSelected'], ['Win/Cmd', 'virtualMetaSelected'],
  ['Fn', 'showKeyboardFunctionKeys'], ['更多', 'showKeyboardMoreKeys']]) {
  selection[field] = true;
  assert.equal(selection.keyboardToolSelected(label, false), true, `${label}: stale false must not mask selection`);
  selection[field] = false;
  assert.equal(selection.keyboardToolSelected(label, true), false, `${label}: release must clear stale selection`);
}
console.log('PASS responsive keyboard helper, live modifier selection and dedicated Ctrl+Alt+Del path');

const collapseStart = page.indexOf('  setFloatingPanelCollapsed(');
const collapseEnd = page.indexOf('  @Builder', collapseStart);
const collapseMethod = page.slice(collapseStart, collapseEnd);
assert.match(collapseMethod, /duration: 200, curve: Curve.EaseOut/);
assert.doesNotMatch(collapseMethod, /releaseVirtualModifiers\(|refocusRemoteKeyboard\(|requestRemoteInputFocus\(/);
assert.ok((page.match(/\.transition\(this\.floatingPanelTransition\(\)\)/g) || []).length >= 4,
  'Both expanded panels and both collapsed capsules must animate in every orientation');
assert.match(page, /buildFloatingCollapseButton\(true\)/);
assert.match(page, /buildFloatingCollapseButton\(false\)/);
for (const name of ['RemoteToolbar', 'KeyboardTools']) {
  for (const axis of ['X', 'Y']) {
    const start = page.indexOf(`  clamp${name}Offset${axis}(`);
    const end = page.indexOf('\n  }', start);
    assert.match(page.slice(start, end), /CurrentWidth|CurrentHeight/,
      'Collapsed controls must use their compact bounds so they can move anywhere on screen');
  }
}
console.log('PASS consistent floating-panel transitions and stable anchors');
assert.match(page, /const FLOATING_LAUNCHER_HEIGHT: number = 46;/);
for (const name of ['RemoteToolbar', 'KeyboardTools']) {
  const size = name === 'RemoteToolbar' ? 'FLOATING_LAUNCHER_HEIGHT' : '54';
  assert.match(page, new RegExp(`get${name}CollapsedSize\\(\\): number \\{\\s*return ${size};`));
  assert.match(page, new RegExp(`\\.width\\(this.get${name}CurrentWidth\\(\\)\\)`),
    'A persistent outer panel must animate its width instead of swapping two backgrounds');
}
assert.match(page, /getRemoteToolbarHeight\(\): number \{\s*return this\.getRemoteToolbarButtonHeight\(\) \+ 22;/,
  'The main control toolbar stays one compact horizontal row in every orientation');
const inputModeBuilder = page.slice(page.indexOf('  buildInputModeButton(buttonWidth:'),
  page.indexOf('  buildGestureHelpOverlay()'));
const legacyInputMode = inputModeBuilder.slice(0, inputModeBuilder.indexOf('\n  selectInputModeChoice('));
const horizontalInputMode = legacyInputMode.slice(legacyInputMode.lastIndexOf('} else {'));
assert.doesNotMatch(horizontalInputMode, /buildInputModeIcon/,
  'The narrow horizontal button must use a centered text label without an offset icon');
assert.match(horizontalInputMode, /textAlign\(TextAlign.Center\)/);
assert.match(page, /viewPort\(\{ x: 0, y: 0, width: 22, height: 22 \}\)/);
console.log('PASS matching panel heights, continuous width container and compact mouse label');
