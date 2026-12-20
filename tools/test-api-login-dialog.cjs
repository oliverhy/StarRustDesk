'use strict';
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('C:/Program Files/Huawei/DevEco Studio/tools/ohpm/node_modules/typescript');
const root = path.resolve(__dirname, '..');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
const source = read('entry/src/main/ets/widget/ApiAccountDialog.ets');
const start = source.indexOf('  async pollWebLogin(');
const end = source.indexOf('  async initialize()', start);
assert(start >= 0 && end > start, 'real dialog polling method is available');
const snippet = `class DialogHarness { ${source.slice(start, end)} } globalThis.DialogHarness = DialogHarness;`;
const compiled = ts.transpileModule(snippet, { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText;
const policyStart = source.indexOf('  isOfficialPublic():');
const policyEnd = source.indexOf('  resetLoginOptions():', policyStart);
const initStart = source.indexOf('  async initialize():');
const initEnd = source.indexOf('  showError(', initStart);
assert(policyStart >= 0 && policyEnd > policyStart && initStart >= 0 && initEnd > initStart);
const policyCode = `class PolicyHarness { ${source.slice(policyStart, policyEnd)} ${source.slice(initStart, initEnd)} } globalThis.PolicyHarness = PolicyHarness;`;
const compiledPolicy = ts.transpileModule(policyCode, { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText;
class ApiFailure extends Error {
  constructor(message, kind, retryable) { super(message); this.kind = kind; this.retryable = retryable; }
}
const timers = [];
let customIdServer = '';
const options = new Map();
const native = {
  getOption: key => key === 'custom-rendezvous-server' ? customIdServer : options.get(key) || '',
  setOption: (key, value) => { options.set(key, value); return 0; }
};
const ApiConnectionPolicy = require('./api-connection-policy-fixture.cjs')(native);
const context = { ApiFailure, setTimeout: (fn, delay) => { timers.push({ fn, delay }); return timers.length; },
  RustDeskApiService: { PUBLIC_API: 'https://admin.rustdesk.com' },
  RustDeskNapi: native, ApiConnectionPolicy };
vm.runInNewContext(compiled, context);
vm.runInNewContext(compiledPolicy, context);
const Harness = context.DialogHarness;
const PolicyHarness = context.PolicyHarness;
function makeDialog(results) {
  const dialog = new Harness();
  Object.assign(dialog, { alive: true, webAttempt: 7, webRetryCount: 0, webWaiting: true, busy: true,
    loggedIn: false, message: '', webTimer: -1, challenge: '', stopped: false, errors: [], events: [], refreshed: 0 });
  dialog.api = {
    challenge: '', username: 'test-user',
    async pollWebLogin() { const item = results.shift(); if (item instanceof Error) throw item; return item; },
    recordWebRetry(error, attempt, delay) { dialog.events.push(['retry', error.kind, attempt, delay]); },
    recordWebRecovery(attempt) { dialog.events.push(['recovered', attempt]); }
  };
  dialog.stopWebLogin = () => { dialog.stopped = true; dialog.webAttempt++; dialog.webWaiting = false; };
  dialog.showError = error => dialog.errors.push(error);
  dialog.refreshBooks = async () => { dialog.refreshed++; };
  return dialog;
}
const flush = () => new Promise(resolve => setImmediate(resolve));
async function runTimer(expectedDelay) {
  const timer = timers.shift(); assert(timer, 'expected scheduled poll'); assert.equal(timer.delay, expectedDelay);
  timer.fn(); await flush();
}
(async () => {
  const network = new ApiFailure('private-network-detail', 'network', true);
  const busy = new ApiFailure('private-server-detail', 'server_busy', true);
  const dialog = makeDialog([network, busy, false, true]);
  await dialog.pollWebLogin(7);
  assert.equal(dialog.webRetryCount, 1); assert(!dialog.stopped); assert(!dialog.message.includes('private'));
  await runTimer(1000); assert.equal(dialog.webRetryCount, 2);
  await runTimer(2000); assert.equal(dialog.webRetryCount, 0); assert(!dialog.stopped);
  await runTimer(1000); assert(dialog.loggedIn); assert.equal(dialog.refreshed, 1); assert(!dialog.webWaiting);
  assert.deepEqual(dialog.events, [['retry', 'network', 1, 1000], ['retry', 'server_busy', 2, 2000], ['recovered', 2]]);
  assert.equal(timers.length, 0);

  const fatal = makeDialog([new ApiFailure('permission denied', 'permission_denied', false)]);
  await fatal.pollWebLogin(7); assert(fatal.stopped); assert.equal(fatal.errors.length, 1); assert.equal(timers.length, 0);

  let fail;
  const cancelling = makeDialog([]);
  cancelling.api.pollWebLogin = () => new Promise((_resolve, reject) => { fail = reject; });
  const pending = cancelling.pollWebLogin(7); cancelling.stopWebLogin(); fail(network); await pending;
  assert.equal(timers.length, 0, 'a cancelled in-flight attempt must not restart polling');
  assert.equal(cancelling.errors.length, 0);

  const capped = makeDialog(Array.from({ length: 5 }, () => network));
  for (const delay of [1000, 2000, 4000, 8000, 8000]) {
    await capped.pollWebLogin(7); const timer = timers.shift(); assert.equal(timer.delay, delay);
  }
  const providerButton = read('entry/src/main/ets/widget/ApiOAuthProviderButton.ets');
  assert(providerButton.includes('Button({ type: ButtonType.Normal })'), 'provider controls retain button semantics');
  assert(providerButton.includes('.accessibilityText('), 'provider names are available to assistive technology');
  for (const name of ['google', 'github', 'microsoft', 'gitlab']) {
    assert(providerButton.includes(`app.media.auth_${name}`), `${name} uses a local icon`);
  }
  assert(!providerButton.includes('Image(this.providerName)'), 'untrusted provider content is never loaded as an image');
  assert(source.includes('if (this.alive && !this.loggedIn && !this.message && this.isOfficialPublic()) await this.loadLoginOptions()'));
  assert(source.includes("this.loginOptionsState === 'loading'"));
  assert(source.includes('this.thirdPartyLoginSection()'));
  const policy = new PolicyHarness();
  Object.assign(policy, { server: 'https://admin.rustdesk.com', provider: 'official', loginMode: 'public', alive: true, loggedIn: false,
    busy: false, message: '', optionsLoads: 0, api: { isLoggedIn: () => false, restore: async () => false } });
  policy.loadLoginOptions = async () => { policy.optionsLoads++; };
  policy.showError = error => { policy.message = error.message; };
  assert(policy.isOfficialPublic()); assert(!policy.shouldOfferCustomAuthorization());
  customIdServer = 'synthetic-custom-server'; assert(!policy.shouldOfferCustomAuthorization(), 'public login must not bind tokens to the custom network');
  customIdServer = ''; await policy.initialize(); assert.equal(policy.optionsLoads, 1, 'public provider options load automatically');
  policy.server = 'https://synthetic-custom.test'; policy.loginMode = 'pro'; await policy.initialize();
  assert.equal(policy.optionsLoads, 1, 'custom API is not contacted until explicitly requested');
  policy.api.cancel = () => {};
  policy.resetLoginOptions = () => {};
  policy.proServerDraft = policy.server; policy.thirdPartyServerDraft = 'https://third.test';
  policy.password = 'do-not-carry'; policy.username = 'private-user'; policy.authorizeConnections = true;
  await policy.selectLoginMode('public');
  assert.equal(policy.server, 'https://admin.rustdesk.com'); assert.equal(policy.provider, 'official');
  assert.equal(policy.password, ''); assert.equal(policy.username, ''); assert.equal(policy.authorizeConnections, false);
  assert.equal(policy.optionsLoads, 2);
  await policy.selectLoginMode('thirdParty'); assert.equal(policy.server, 'https://third.test'); assert.equal(policy.provider, 'thirdParty');
  policy.server = 'https://edited-third.test';
  await policy.selectLoginMode('pro'); assert.equal(policy.server, 'https://synthetic-custom.test');
  await policy.selectLoginMode('thirdParty'); assert.equal(policy.server, 'https://edited-third.test');
  policy.busy = true; await policy.selectLoginMode('public'); assert.equal(policy.loginMode, 'thirdParty');
  policy.busy = false;
  const key = Buffer.from(Array.from({ length: 32 }, (_, i) => i)).toString('base64');
  options.set('key', key);
  customIdServer = 'desk.test:21116';
  policy.proServerDraft = 'https://desk.test:21114/api/';
  options.set('api-server', 'https://desk.test:21114');
  await policy.selectLoginMode('pro');
  assert.equal(policy.authorizationForLogin(), true, 'eligible first Pro login');
  policy.changeAuthorization(true);
  assert(!options.has('api-pro-connection-choices-v1'), 'programmatic checkbox events do not grant consent');
  policy.changeAuthorization(false);
  policy.refreshAuthorization(); assert.equal(policy.authorizationForLogin(), false);
  await policy.selectLoginMode('thirdParty');
  assert.equal(policy.authorizationForLogin(), false);
  policy.changeAuthorization(true);
  await policy.selectLoginMode('pro'); assert.equal(policy.authorizationForLogin(), false);
  policy.changeAuthorization(true);
  policy.refreshAuthorization(); assert.equal(policy.authorizationForLogin(), true);
  const persisted = options.get('api-pro-connection-choices-v1');
  assert.match(persisted, /^1[a-f0-9]{64}$/);
  await policy.selectLoginMode('thirdParty'); assert.equal(policy.authorizationForLogin(), false);
  await policy.selectLoginMode('pro'); assert.equal(policy.authorizationForLogin(), true);
  options.set('key', Buffer.alloc(32, 8).toString('base64'));
  assert.throws(() => policy.authorizationForLogin(), /配置已改变/);
  assert.equal(policy.authorizeConnections, false, 'a different valid key requires explicit consent');
  options.set('key', key);
  customIdServer = 'desk.test:22116';
  policy.refreshAuthorization(); assert.equal(policy.authorizeConnections, false);
  customIdServer = 'desk.test:21116';
  policy.refreshAuthorization(); assert.equal(policy.authorizeConnections, true);
  options.delete('api-server');
  options.delete('api-pro-connection-choices-v1');
  const check = (server, expected, http = false) => {
    policy.server = server; policy.allowHttp = http; policy.refreshAuthorization();
    assert.equal(policy.authorizationForLogin(), expected, server);
  };
  for (const value of ['http://desk.test', 'https://desk.test.evil.test', 'https://other.test',
    'https://desk.test@other.test', 'https://other@desk.test', 'https://desk.test/a',
    'https://desk.test?redirect=1', 'https://desk.test:0', 'https://desk.test:70000', '']) check(value, false);
  check('https://desk.test', false, true);
  check('https://DESK.test/api', true);
  for (const invalid of ['', 'malformed', 'A'.repeat(43) + '=', 'B'.repeat(43) + '=']) {
    options.set('key', invalid); check('https://desk.test', false);
  }
  options.set('key', key);
  for (customIdServer of ['', 'desk.test:0', 'desk.test:65536', 'desk.test/path', 'user@desk.test', 'sub.desk.test']) {
    check('https://desk.test', false);
  }
  customIdServer = '[2001:db8::1]:21116'; check('https://[2001:db8::1]:21114', true);
  customIdServer = 'admin.rustdesk.com'; check('https://admin.rustdesk.com', false);
  for (customIdServer of ['a..foo', 'bad-.test', '-desk.test', 'desk.test.']) check('https://' + customIdServer, false);
  customIdServer = 'desk.test';
  check('https://desk.test:', false);
  options.set('api-server', 'https://other.test'); check('https://desk.test', false);
  options.set('api-server', 'https://desk.test');
  options.set('api-pro-connection-choices-v1', 'broken');
  check('https://desk.test', false);
  console.log('PASS Pro secure defaults, opt-out, provider isolation, IPv6, digest-only preferences and stale networks');
  for (const label of ['官方公共服务器', '自建 Server Pro', '第三方 rustdesk-api']) assert(source.includes(`label: '${label}'`));
  console.log('PASS OIDC retry, recovery, fatal errors, cancellation, bounded delay and provider UI');
})().catch(error => { console.error(error); process.exitCode = 1; });
