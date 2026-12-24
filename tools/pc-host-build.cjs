'use strict';

// The production pack is built from two disjoint entry HAPs. The ordinary
// universal build and the isolated demo remain available for regression tests.
function configurePcHost(ctx, env = process.env) {
  const target = env.SESAME_RELEASE_DEVICE || '';
  if (!['','pc','mobile'].includes(target)) throw new Error('Unexpected device split');
  const beta = target === 'pc';
  if (target && (ctx.getBuildMode() !== 'release' || env.SESAME_PC_HOST_DEMO === '1' ||
    env.SESAME_PC_HOST_DESKTOP || env.SESAME_STREAM_TEST_BUILD === '1' || env.SESAME_PC_CLIPBOARD_ACL === '1')) {
    throw new Error('Device split requires an isolated release build');
  }
  if (target === 'mobile') {
    const manifest = ctx.getModuleJsonOpt();
    manifest.module.deviceTypes = manifest.module.deviceTypes.filter(d => d !== '2in1');
    ctx.setModuleJsonOpt(manifest);
    return;
  }
  const desktop = beta ? 'acl' : (env.SESAME_PC_HOST_DESKTOP || 'off');
  if (!beta && env.SESAME_PC_HOST_DEMO !== '1') {
    if (desktop !== 'off') throw new Error('Desktop control needs the dedicated PC host build');
    return;
  }
  if (!['off','session','acl'].includes(desktop)) throw new Error('Unexpected desktop authorization mode');
  if ((!beta && ctx.getBuildMode() !== 'debug') || env.SESAME_STREAM_TEST_BUILD === '1' ||
      env.SESAME_PC_CLIPBOARD_ACL === '1') {
    throw new Error('PC host demo requires an isolated debug build');
  }
  const p = ctx.getBuildProfileOpt();
  const t = p.targets.find(target => target.name === 'default');
  const native = p.buildOption.externalNativeOptions;
  const filters = p.buildOption.nativeLib.filter;
  const exclude = '**/libsesame_lan_host.so';
  const flag = beta ? '-DSESAME_PC_HOST_BETA:BOOL=OFF' : '-DSESAME_PC_HOST_DEMO:BOOL=OFF';
  const m = ctx.getModuleJsonOpt();
  if (!t || !filters.excludes.includes(exclude) || !native.arguments.split(/\s+/).includes(flag) ||
      m.module.pages !== '$profile:main_pages' || !m.module.deviceTypes.includes('2in1')) {
    throw new Error('Unexpected PC host build configuration');
  }
  const dirs = t.resource?.directories;
  t.resource = { ...t.resource, directories: [...(dirs?.length ? dirs : ['./src/main/resources']), './src/pcHost/resources'] };
  native.arguments = native.arguments.replace(flag, flag.replace('=OFF', '=ON')) +
    ' -DSESAME_PC_DESKTOP:STRING=' + desktop;
  native.abiFilters = ['arm64-v8a'];
  filters.excludes = filters.excludes.filter(item => item !== exclude);
  if (beta) {
    const release = p.buildOptionSet.find(o => o.name === 'release').nativeLib.filter;
    release.excludes = release.excludes.filter(item => item !== exclude);
    t.resource.directories.push('./src/pcBeta/resources');
  }
  m.module.deviceTypes = ['2in1'];
  m.module.pages = desktop === 'off' ? '$profile:pc_host_pages' : '$profile:pc_desktop_pages';
  if (desktop === 'acl') {
    t.resource.directories.push('./src/pcHome/resources');
    for (const permission of ['CUSTOM_SCREEN_RECORDING', 'CONTROL_DEVICE', 'READ_PASTEBOARD']) {
      m.module.requestPermissions.push({
        name: 'ohos.permission.' + permission,
        reason: '$string:pc_host_' + permission.toLowerCase(),
        usedScene: { abilities: ['EntryAbility'], when: 'always' }
      });
    }
  }
  ctx.setBuildProfileOpt(p);
  ctx.setModuleJsonOpt(m);
}
// Both builds use the 'entry' module for upgrade compatibility. Give the
// distributable HAPs distinct package names *before* the SDK packs them.
function prepareDevicePackInfo(root, env = process.env) {
  const device = env.SESAME_RELEASE_DEVICE;
  if (!device) return;
  const fs = require('fs');
  const file = require('path').join(root, 'build/default/outputs/default/pack.info');
  const info = JSON.parse(fs.readFileSync(file, 'utf8'));
  const packages = info.packages;
  const expected = device === 'pc' ? '2in1' : 'phone,tablet';
  if (packages.length !== 1 || packages[0].deviceType.slice().sort().join(',') !== expected ||
      info.summary.modules.length !== 1 || info.summary.modules[0].distro.moduleName !== 'entry') {
    throw new Error('Incorrect release device assignment');
  }
  packages[0].name = 'entry-' + device;
  fs.writeFileSync(file, JSON.stringify(info));
}
module.exports = { configurePcHost, prepareDevicePackInfo };
