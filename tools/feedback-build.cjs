'use strict';

// Compile-time only: never route feedback using a remote desktop server setting.
function configureFeedback(ctx, env = process.env) {
  const origin = env.SESAME_FEEDBACK_ORIGIN || '';
  if (origin) {
    let valid = false;
    try {
      const url = new URL(origin);
      valid = url.protocol === 'https:' && url.origin === origin;
    } catch (_) { /* Do not log the configured URL. */ }
    if (!valid) throw new Error('SESAME_FEEDBACK_ORIGIN must be a canonical HTTPS origin');
  }
  const config = ctx.getBuildProfileOpt();
  const ark = config.buildOption.arkOptions ??= {};
  ark.buildProfileFields = { ...ark.buildProfileFields, FEEDBACK_ORIGIN: origin };
  ctx.setBuildProfileOpt(config);
}

module.exports = { configureFeedback };
