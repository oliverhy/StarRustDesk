'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {execFileSync} = require('node:child_process');
const {createHash} = require('node:crypto');
const dir = path.join(__dirname,'..','build','pc-beta');
const app = path.join(dir, 'StarRustDesk-pc-beta-unsigned.app');
const tar = (...args) => execFileSync('tar', args, {maxBuffer: 300 * 1024 * 1024});
const json = (file, key) => JSON.parse(tar('-xOf', file, key).toString());
const digest = bytes => createHash('sha256').update(bytes).digest('hex');
const pack = json(app,'pack.info');
const meta = JSON.parse(fs.readFileSync(path.join(__dirname,'..','AppScope/app.json5'),'utf8')).app;
const kinds = ['mobile','pc'];
const restricted = ['ohos.permission.CONTROL_DEVICE','ohos.permission.CUSTOM_SCREEN_RECORDING','ohos.permission.READ_PASTEBOARD'];
let mobilePermissions;
assert.equal(pack.summary.app.bundleName, meta.bundleName);
assert.equal(pack.summary.app.version.code, meta.versionCode);
assert.equal(pack.summary.app.version.name, meta.versionName);
assert.equal(pack.summary.modules.length, 2);
assert.equal(pack.packages.length, 2);
assert.deepEqual(tar('-tf', app).toString().trim().split(/\r?\n/).sort(), ['entry-mobile.hap','entry-pc.hap','pack.info']);
for (const kind of kinds) {
  const name = 'entry-' + kind;
  const filename = name + '.hap';
  const hap = path.join(dir, filename);
  const types = kind === 'pc' ? ['2in1'] : ['phone','tablet'];
  const manifest = json(hap,'module.json');
  assert.equal(manifest.app.bundleName,meta.bundleName);
  assert.equal(manifest.app.versionCode,meta.versionCode);
  assert.equal(manifest.app.versionName,meta.versionName);
  assert(!manifest.app.debug);
  assert.deepEqual(manifest.module.deviceTypes.sort(), types);
  const moduleInfo = json(hap,'pack.info');
  assert.deepEqual(moduleInfo,pack);
  assert.deepEqual(pack.packages.find(p=>p.name===name).deviceType.slice().sort(),types);
  assert.deepEqual(pack.summary.modules.find(m=>m.deviceType.includes(types[0])).deviceType.slice().sort(),types);
  const pc = kind === 'pc';
  const acl = manifest.module.requestPermissions.map(p=>p.name).filter(n=>/CONTROL_DEVICE|CUSTOM_SCREEN_RECORDING|READ_PASTEBOARD/.test(n));
  assert.deepEqual(acl.sort(),pc?restricted:[]);
  const permissions = manifest.module.requestPermissions.map(p=>p.name).sort();
  if (!pc) mobilePermissions = permissions;
  else assert.deepEqual(permissions, [...mobilePermissions, ...restricted].sort(), 'unexpected PC/mobile permission difference');
  const files=tar('-tf',hap).toString().split(/\r?\n/);
  assert.deepEqual(files.filter(f=>f.endsWith('libsesame_lan_host.so')),pc?['libs/arm64-v8a/libsesame_lan_host.so']:[]);
  assert.equal(manifest.module.pages,pc?'$profile:pc_desktop_pages':'$profile:main_pages');
  // EntryAbility and Settings contain a guarded URL on all devices. Check the
  // actual packaged router and native call sites, not that literal URL.
  const routes = json(hap, 'resources/base/profile/' + (pc?'pc_desktop_pages':'main_pages') + '.json').src;
  assert.equal(routes.includes('pages/PcHostPage'), pc);
  assert(routes.includes('pages/HomePage') && routes.includes('pages/RemotePage'));
  const code = tar('-xOf',hap,'ets/modules.abc');
  for (const api of ['pc-inbox','allowFiles','desktopPresence']) {
    assert.equal(code.includes(api),pc,kind + ' unexpected host code: ' + api);
  }
  assert.equal(digest(tar('-xOf',app,filename)),digest(fs.readFileSync(hap)));
}
console.log('Verified unsigned PC and mobile delivery:',meta.versionName);
