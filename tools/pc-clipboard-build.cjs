'use strict';

// This ACL must also be on the signing profile. Keep the regular multi-device
// package unchanged; opt in only for the separately authorized PC artifact.
function configurePcClipboard(ctx, env = process.env) {
  if (env.SESAME_PC_CLIPBOARD_ACL !== '1') return;
  const manifest = ctx.getModuleJsonOpt();
  const m = manifest.module;
  if (!m.deviceTypes.includes('2in1') || m.mainElement !== 'EntryAbility') {
    throw new Error('PC clipboard requires a 2in1 entry module');
  }
  m.deviceTypes = ['2in1'];
  const name = 'ohos.permission.READ_PASTEBOARD';
  if (!m.requestPermissions.some(p => p.name === name)) {
    m.requestPermissions.push({
      name, reason: '$string:permission_pc_clipboard_reason',
      usedScene: { abilities: ['EntryAbility'], when: 'inuse' }
    });
  }
  ctx.setModuleJsonOpt(manifest);
}
module.exports = { configurePcClipboard };
