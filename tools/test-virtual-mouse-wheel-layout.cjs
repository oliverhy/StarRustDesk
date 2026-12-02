'use strict';
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert/strict');
const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/RemotePage.ets'), 'utf8');
const overlayStart = source.indexOf('  buildVirtualMouseOverlay()');
const overlay = source.slice(overlayStart, source.indexOf('\n  @Builder', overlayStart));
const side = overlay.slice(overlay.indexOf('// The middle click'));
const wheel = side.slice(side.indexOf('// The whole rail'));
const middle = side.slice(0, side.indexOf('// The whole rail'));
const bounds = /\.width\((\d+)\)\.height\((\d+)\)[\s\S]*?\.position\(\{ x: (\d+), y: (\d+) \}\)/;
const rect = match => match.slice(-4).map(Number);
const regions = [...wheel.matchAll(new RegExp('buildVirtualMouseWheelIcon\\((-?\\d)\\)[\\s\\S]*?' + bounds.source, 'g'))];
assert.deepEqual(regions.map(r => Number(r[1])), [-1, 0, 1]);
const rail = rect(wheel.slice(wheel.lastIndexOf('.width(52).height(158)')).match(bounds));
const click = rect(middle.match(bounds));
assert(click[0] >= 44 && click[1] >= 44 && rail[2] - click[2] - click[0] >= 12,
  'middle button is a large, separate target with a gutter');
assert(rail[2] + rail[0] <= Number(source.match(/VIRTUAL_MOUSE_WIDTH: number = (\d+)/)[1]));
assert(rail[3] + rail[1] <= Number(source.match(/VIRTUAL_MOUSE_HEIGHT: number = (\d+)/)[1]));
let end = 1;
for (const r of regions) {
  const [w, h, x, y] = rect(r);
  assert(w === rail[0] && h >= 44 && x === 0 && y === end, 'rail has contiguous, generous targets');
  end = y + h;
}
assert.equal(end, rail[1] - 1, 'rail ends one unit before the outer border');
assert(!overlay.includes('ReadableButtonModifier'));
assert(!wheel.includes('.fontSize(') && !wheel.includes('minHeight'), 'wheel geometry is font-independent');
assert(wheel.includes('.clip(true)'));
for (const [zone, label] of [[-1, '向上滚动'], [1, '向下滚动']]) {
  assert(wheel.includes(`.accessibilityText(translate('${label}'`));
  assert(wheel.includes(`handleVirtualMouseWheelTouch(${zone}, event)`));
}
assert(wheel.includes('handleVirtualMouseWheelTouch(2, event)'));
assert(!wheel.includes('handleVirtualMouseWheelTouch(3, event)'));
assert(middle.includes("Button(translate('中键'") && middle.includes('handleVirtualMouseWheelTouch(3, event)'));
const icon = source.slice(source.indexOf('  buildVirtualMouseWheelIcon('), overlayStart);
for (const name of ['up', 'down', 'grip']) {
  assert(icon.includes(`$r('app.media.virtual_mouse_wheel_${name}')`));
  const svg = fs.readFileSync(path.join(__dirname, `../entry/src/main/resources/base/media/virtual_mouse_wheel_${name}.svg`), 'utf8');
  assert(svg.includes('viewBox="0 0 12 12"') && svg.includes('fill="none"'));
  assert(!/text|font|href|script/.test(svg), 'SVG must not depend on fonts or external content');
}
assert(icon.includes('.objectFit(ImageFit.Contain)') && icon.includes('.hitTestBehavior(HitTestMode.None)'));
assert(overlay.includes('.position({ x: 0, y: 69 })'), 'pointer movement handle remains available');
console.log('PASS virtual mouse: separate hit targets and font-independent rail geometry');
