#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const page = fs.readFileSync(
  path.resolve(__dirname, '..', 'entry/src/main/ets/pages/ConnectionPage.ets'), 'utf8')
  .replace(/\r\n/g, '\n');
const homePage = fs.readFileSync(
  path.resolve(__dirname, '..', 'entry/src/main/ets/pages/HomePage.ets'), 'utf8')
  .replace(/\r\n/g, '\n');
const settingsPage = fs.readFileSync(
  path.resolve(__dirname, '..', 'entry/src/main/ets/pages/SettingsPage.ets'), 'utf8')
  .replace(/\r\n/g, '\n');

const between = (start, end) => {
  const a = page.indexOf(start);
  const b = page.indexOf(end, a);
  assert(a >= 0 && b > a, `missing section ${start}`);
  return page.slice(a, b);
};

const build = between('  build() {', '  @Builder\n  buildPageHeader()');
const desktop = build.indexOf('if (this.pcPane)');
const wide = build.indexOf('if (this.isWideDeviceLayout())');
const tablet = build.indexOf('} else if (this.pageWidth >= 820', wide);
const phoneStart = build.indexOf('} else {', tablet);
assert(desktop >= 0 && wide > desktop && tablet > wide && phoneStart > tablet);
assert.match(build.slice(desktop, wide), /this\.pcConnection\(\)\s*\} else \{/);
assert.match(build.slice(wide, tablet), /this\.buildWideQuickConnect\(\)[\s\S]*this\.buildSavedConnections\(\)/);
const phone = build.slice(phoneStart);
assert(phone.includes('this.buildConnectionForm()') && phone.indexOf('this.buildConnectionForm()') < phone.indexOf('this.buildSavedConnections()'),
  'phone layout must place new connection before saved connections');

const form = between('  buildConnectionForm() {', '  @Builder\n  buildUpdateBanner()');
assert.match(page, /@State connectionFormExpanded: boolean = false/,
  'advanced connection fields should start collapsed');
assert(form.indexOf('this.buildRemoteIdInput()') < form.indexOf('if (this.connectionFormExpanded)'),
  'the ID input must stay visible while options underneath are collapsed');
assert(form.includes('this.buildQuickConnectionToggle()'), 'module needs an explicit expand action');
assert.match(form, /this\.buildQuickConnectionMenu\(\)/,
  'quick connect uses a compact menu, separate from saved device management');
for (const builder of ['buildConnectionNameInput', 'buildConnectionGroupSelector', 'buildConnectionEditActions']) {
  assert(!form.includes(`this.${builder}()`), 'quick connect cannot contain saved-record editing fields');
}
assert.match(page, /accessibilityText\(translate\('新增连接'[\s\S]*openNewSavedConnection\(\)/,
  'saved devices need an independent add action');
assert.match(form, /TransitionEffect\.OPACITY[\s\S]*TransitionEffect\.translate\(\{ y: -8 \}\)[\s\S]*duration: 220/,
  'advanced connection fields should animate while expanding and collapsing');
assert.match(page, /placeholder: translate\('远端 ID \/ IP', this\.uiLanguage\)/,
  'compact form must state that IDs and IP addresses are accepted');

const saved = between('  buildSavedConnections() {', '  @Builder\n  buildConnectionStatusLegend()');
assert.match(saved, /Text\(translate\(`\$\{this\.savedCardCount\(\)\}`, this\.uiLanguage\)\)/,
  'visible device count should sit beside the title, not count extra routes');
assert.match(saved, /this\.buildConnectionStatusLegend\(\)/,
  'compact list needs a status legend');
assert.match(saved, /if \(this\.peerOnlineQueryEnabled && this\.savedConnections\.length > 0 &&[\s\S]*?this\.buildConnectionStatusLegend\(\)/,
  'status legend should appear only when online querying is enabled');
assert.match(saved, /toggleSavedConnectionsExpanded\(\)[\s\S]*duration: 240/,
  'saved connection section should animate while expanding and collapsing');

const group = between('  buildSavedConnectionGroup(', '  @Builder\n  buildGroupNameDialog()');
assert.match(group, /Button\(translate\('连接', this\.uiLanguage\)\)[\s\S]*CONTROL_SELECTED_BG/,
  'saved rows should use a pale-blue connection button');
assert.match(group, /Button\('⋯'\)[\s\S]*value: translate\('移动到分组', this\.uiLanguage\)[\s\S]*value: translate\('修改连接', this\.uiLanguage\)[\s\S]*value: translate\('删除连接', this\.uiLanguage\)/,
  'compact more menu must retain move, edit and delete');
assert.doesNotMatch(group, /\bText\([^\n]*peerOnlineStateHint\(item\.remoteId\b/,
  'saved rows should stay at two text lines');
assert.match(group, /if \(this\.peerOnlineQueryEnabled\) \{\s*Row\(\)[\s\S]*?peerOnlineStateColor\(item\.remoteId, item\.serverScope \?\? ''\)/,
  'saved device status dot should appear only when online querying is enabled');
assert.match(group, /TransitionEffect\.translate\(\{ y: -6 \}\)[\s\S]*duration: 210/,
  'saved connection groups should animate their rows');

assert.match(page, /toggleConnectionGroup\(groupId: string\): void \{[\s\S]*getUIContext\(\)\.animateTo\(\{ duration: 210/,
  'group toggles should drive their transition through animateTo');
assert.match(page, /TransitionEffect\.translate\(\{ x: -8 \}\)[\s\S]*savedConnectionSearchExpanded = !this\.savedConnectionSearchExpanded/,
  'search expansion should animate without shifting the toolbar');

assert.match(homePage, /Stack\(\{ alignContent: Alignment\.TopStart \}\) \{[\s\S]*\.backgroundColor\(Color\.Transparent\)[\s\S]*\.backgroundEffect\(\{[\s\S]*radius: 14,[\s\S]*color: this\.isDarkMode \? '#0C1B2638' : '#04F4F8FF'/,
  'floating home navigation should use a dedicated low-tint background blur layer');
assert.match(homePage, /tabBarWidth[\s\S]*this\.currentTabIndex \* \(\(this\.tabBarWidth - 18\) \/ 2 \+ 6\)[\s\S]*duration: 280/,
  'selected home tab highlight should slide between tabs');
assert.match(homePage, /this\.isDarkMode \? '#2823466F' : '#18DCEBFF'/,
  'sliding home tab highlight should retain the translucent selected color');
assert.doesNotMatch(homePage, /\.padding\(\{ bottom: 78 \}\)/,
  'home pages should render behind the floating navigation surface');
assert.equal((page.match(/\.padding\(\{ bottom: 94 \}\)/g) || []).length, 4,
  'connection scroll areas should preserve a tappable bottom safe space');
assert.match(homePage, /SettingsPage\(\{ settingsCategory: \$settingsCategory, tabBarInset: this\.tabItemHeight\(\) \+ 40 \}\)/,
  'Settings uses the measured font-aware navigation height plus its margins');
assert.match(settingsPage, /bottom: category === 'home' \? this\.tabBarInset : 16/,
  'the Settings landing list leaves room for the bottom navigation without wasting space in detail pages');

console.log('PASS compact reference home layout and preserved actions');
