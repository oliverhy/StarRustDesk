const fs = require('node:fs');
const crypto = require('node:crypto');
const vm = require('node:vm');
const path = require('node:path');
const assert = require('node:assert/strict');
const ts = require('C:/Program Files/Huawei/DevEco Studio/tools/ohpm/node_modules/typescript');
const root = path.resolve(__dirname, '..');
const read = p => fs.readFileSync(path.join(root, p), 'utf8');
const options = new Map();
const state = new Map();
const storageState = { get: key => state.get(key) ?? 0, setOrCreate: (key, value) => state.set(key, value) };
let stored, sequence = 0, pending = [], calls = [], clearWait, loads = 0;
const vault = {
  load: async () => { loads++; return stored; },
  save: async value => { stored = value; },
  clear: async () => { if (clearWait) await clearWait; stored = undefined; }
};
let transportContext = '';
const diagnostics = [];
let digestAvailable = true;
const native = { getOption: key => options.get(key) || '', setOption: (key, value) => { options.set(key, value); return 0; }, getDeviceName: () => 'test device',
  diagnosticsActive: () => options.get('diagnostic-log-enabled') === '1',
  appendDiagnosticLog: (component, message) => diagnostics.push({ component, message }),
  setApiAccountContext: json => { transportContext = json; return 0; } };
class Request {
  constructor(url, method, headers, content, _cookies, _range, configuration) {
    Object.assign(this, { url, method, headers, content, configuration });
  }
}
const rcp = {
  Request,
  createSession: () => ({
    cancel() {}, close() {},
    async fetch(request) {
      calls.push(request);
      assert.equal(request.configuration.transfer.autoRedirect, false);
      assert.equal(request.configuration.tracing.verbose, false);
      const next = pending.shift();
      assert(next, `unexpected ${request.url}`);
      if (next.path) assert(request.url.endsWith(next.path), request.url);
      if (next.check) await next.check(request);
      const raw = next.raw !== undefined ? next.raw : JSON.stringify(next.body);
      const bytes = new TextEncoder().encode(raw);
      request.configuration.tracing.httpEventsHandler.onDataReceive(bytes.buffer);
      return { statusCode: next.status || 200 };
    }
  })
};
function load(file, extra = {}) {
  const js = ts.transpileModule(read(file), { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } }).outputText;
  const context = {
    exports: {}, Uint8Array, ArrayBuffer, AppStorage: storageState,
    setTimeout: (fn, ms) => setTimeout(fn, ms).unref(), clearTimeout,
    require: name => {
      if (name === '@kit.ArkTS') return { url: { URL }, util: {
        generateRandomUUID: () => `uuid-${++sequence}`,
        generateRandomBinaryUUID: () => Buffer.from(crypto.randomUUID().replaceAll('-', ''), 'hex'),
        Base64Helper: class {
          decodeSync(value) { return Buffer.from(value, 'base64'); }
          encodeToStringSync(value) { return Buffer.from(value).toString('base64'); }
        },
        TextEncoder: class { static create() { return new this(); } encodeInto(text) { return new TextEncoder().encode(text); } },
        TextDecoder: { create: () => ({ decodeToString: bytes => new TextDecoder().decode(bytes) }) }
      } };
      if (name === '@kit.RemoteCommunicationKit') return { rcp };
      if (name === './RustDeskNapi') return { RustDeskNapi: native };
      if (name === './ApiAccountStore') return { ApiAccountStore: vault };
      if (name === './CloudSyncService') return { CloudSyncService: { markLocalChanged: () => {} } };
      if (extra[name]) return extra[name];
      throw Error(name);
    }
  };
  vm.runInNewContext(js, context);
  return context.exports;
}
const policy = require('./api-connection-policy-fixture.cjs')(native, storageState,
  name => digestAvailable && name === 'SystemCapability.Security.CryptoFramework.MessageDigest');
const exported = load('entry/src/main/ets/service/RustDeskApiService.ets', { './ApiConnectionPolicy': { ApiConnectionPolicy: policy } });
const Api = exported.RustDeskApiService;
function respond(body, path, status) { pending.push({ body, path, status }); }
async function login(api, provider = 'official') {
  api.configure('https://example.test/api/', provider, false);
  respond({ type: 'access_token', access_token: 'private-token', user: { name: 'alice' } }, '/api/login');
  assert.equal(await api.login('alice', 'private-password', true), true);
}
async function checkWebProxy() {
  options.clear();
  stored = undefined;
  const start = diagnostics.length;
  const server = 'https://oidc-secret.example.test:21114/tenant';
  const idServer = 'oidc-secret.example.test:21116';
  const key = Buffer.alloc(32, 29).toString('base64');
  const api = new Api();
  options.set('diagnostic-log-enabled', '1');
  options.set('custom-rendezvous-server', idServer);
  options.set('api-server', server);
  options.set('key', key);
  api.configure(server, 'thirdParty', false);
  const proxied = [];
  const cancelled = [];
  let answer;
  const result = (body, status = 200, reason = 'response') => {
    const raw = JSON.stringify(body);
    return JSON.stringify({ status, body: raw, bytes: Buffer.byteLength(raw), reason });
  };
  native.oidcProxy = async (id, json) => {
    const request = JSON.parse(json);
    assert.equal(request.api, server);
    assert.equal(request.key, key);
    assert.equal(request.rendezvous, idServer);
    assert(!json.includes('Authorization'));
    assert(!json.includes('access_token'));
    proxied.push({ id, ...request });
    return typeof answer === 'function' ? answer(id) : answer;
  };
  native.cancelOidcProxy = id => cancelled.push(id);
  answer = result(['oidc/github']);
  respond('private-error', '/api/login-options', 503);
  assert.equal((await api.loginOptions())[0].name, 'github');
  assert.equal(proxied.at(-1).route, '/api/login-options');
  assert.equal(proxied.at(-1).body, '');
  const code = 'private-auth+/=&#';
  const loginUrl = 'https://private-provider.test/intent?state=private-state';
  answer = result({ code, url: loginUrl });
  pending.push({ status: 500, raw: '<html>private-gateway'.padEnd(169, 'x') });
  assert.equal(await api.startWebLogin('github', true, false), loginUrl);
  assert.equal(proxied.at(-1).route, '/api/oidc/auth');
  assert.equal(proxied.at(-1).body, calls.at(-1).content);
  const { id, uuid } = JSON.parse(proxied.at(-1).body);
  assert.match(Buffer.from(uuid, 'base64').toString('utf8'), /^[0-9a-f]{32}$/);
  assert.equal(transportContext, '');
  answer = result({ type: 'access_token', access_token: 'proxy-token', user: { name: 'proxy-name' } });
  pending.push({ check: () => { throw { code: 1007900007, message: 'private-connect' }; } });
  assert(await api.pollWebLogin());
  assert.equal(proxied.at(-1).route, '/api/oidc/auth-query?code=' + encodeURIComponent(code) +
    '&id=' + id + '&uuid=' + encodeURIComponent(uuid));
  assert.equal(api.connectionAuthorizationState(), 'book_only');
  assert.equal(proxied.length, 3);
  respond('no', '/api/ab', 500);
  await assert.rejects(api.request('/api/ab', 'GET'), e => e.status === 500);
  const next = new Api();
  next.configure(server, 'thirdParty', false);
  respond('no', '/api/login', 502);
  await assert.rejects(next.login('person', 'password', false), e => e.status === 502);
  for (const status of [301, 307, 400, 401, 403, 404, 408, 429]) {
    respond('refused', '/api/login-options', status);
    await assert.rejects(next.loginOptions(), e => e.status === status);
  }
  for (const code of [1007900035, 1007900060, 1007900992, 1007900999, 2300060]) {
    pending.push({ check: () => { throw { code }; } });
    await assert.rejects(next.loginOptions(), e => e.kind === 'network');
  }
  for (const [option, value] of [['key', ''], ['key', 'invalid'], ['allow-websocket', 'Y'],
    ['custom-rendezvous-server', 'different.test:21116'], ['custom-rendezvous-server', '']]) {
    const prev = options.get(option);
    options.set(option, value);
    respond('refused', '/api/login-options', 500);
    await assert.rejects(next.loginOptions(), e => e.status === 500);
    options.set(option, prev || '');
  }
  assert.equal(policy.webProxyBlock(Api.PUBLIC_API), 'public');
  assert.equal(policy.webProxyBlock('http://oidc-secret.example.test'), 'not_https');
  respond(['oidc/github']); await next.loginOptions();
  respond({ code, url: '' });
  await assert.rejects(next.startWebLogin('github', false, false), /未提供网页/);
  assert.equal(proxied.length, 3, 'no retry of malformed successes, refusals, other routes or insecure configurations');

  // Transport never outranks the existing server-status and browser checks.
  answer = result({ code, url: 'http://secret-unsafe.test' });
  respond('server private', '/api/oidc/auth', 500);
  await assert.rejects(next.startWebLogin('github', false, false), /HTTPS/);
  for (const status of [302, 403, 429, 500]) {
    const count = proxied.length;
    answer = result('not success', status);
    respond('private', '/api/oidc/auth', 500);
    await assert.rejects(next.startWebLogin('github', false, false), e => e.status === status);
    assert.equal(proxied.length, count + 1);
  }
  for (const [reason, kind] of [['identity', 'proxy_identity'], ['proxy_error', 'server_busy'],
    ['unexpected_message', 'server_busy'], ['cancelled', 'cancelled'], ['private-error-value', 'server_busy']]) {
    answer = result('private', 0, reason);
    respond('private', '/api/oidc/auth', 500);
    await assert.rejects(next.startWebLogin('github', false, false), e => e.kind === kind);
  }
  answer = requestId => {
    next.cancel();
    assert(cancelled.includes(requestId));
    return result({ code, url: loginUrl });
  };
  respond('private', '/api/oidc/auth', 500);
  await assert.rejects(next.startWebLogin('github', false, false), e => e.kind === 'cancelled');
  answer = () => {
    options.set('key', Buffer.alloc(32, 13).toString('base64'));
    return result({ code, url: loginUrl });
  };
  respond('private', '/api/oidc/auth', 500);
  await assert.rejects(next.startWebLogin('github', false, false), e => e.kind === 'cancelled');
  const log = diagnostics.slice(start).map(d => d.message).join('\n');
  for (const marker of ['web_proxy id=', 'via=tcp', 'http=500 error_code=0 bytes=169', 'trigger=transport',
    'reason=identity', 'reason=different_host', 'reason=invalid_key', 'outcome=cancelled', 'reason=bridge',
    'shape=markup_like']) {
    assert(log.includes(marker), marker);
  }
  for (const value of [code, encodeURIComponent(code), id, uuid, key, 'oidc-secret', 'proxy-token', 'proxy-name',
    'private-connect', 'private-error-value', 'secret-unsafe', 'private-state', 'private-provider', 'private-gateway']) {
    assert(!log.includes(value), 'proxy log exposed a secret');
  }
  delete native.oidcProxy; delete native.cancelOidcProxy;
  console.log('PASS HTTPS-first web login, one secure proxy retry, cancellations, binding and redaction');
}

async function checkDeviceIdentity() {
  options.clear();
  options.set('diagnostic-log-enabled', '1');
  const initialLog = diagnostics.length;
  const origin = 'https://oidc-private.test/prefix';
  const oldId = 'harmony-device-private', oldUuid = 'legacy-uuid-private';
  options.set('client-id', oldId);
  options.set('api-client-uuid', oldUuid);
  options.set('api-server', origin);
  stored = { server: origin, provider: 'thirdParty', token: 'private-old-token', username: 'prior', allowHttp: false };
  const key = 'api-client-identity-v2';
  const api = new Api();
  api.configure(origin, 'thirdParty', false);
  respond(['oidc/old', 'common-oidc/[{"name":"GitHub"},{"name":"GitHub"}]', 'common-oidc/[{"name":"ignored"}]']);
  assert.deepEqual(Array.from(await api.loginOptions(), v => v.name), ['GitHub']);
  await assert.rejects(api.startWebLogin('old', true, false), /刷新/);
  await assert.rejects(api.startWebLogin('github', true, false), /刷新/);
  respond({ code: 'denied-private', url: '' });
  await assert.rejects(api.startWebLogin('GitHub', true, false), /未提供网页登录地址/);
  assert.equal(stored.token, 'private-old-token');
  const first = JSON.parse(calls.at(-1).content);
  const { id, uuid } = first;
  assert.match(id, /^1\d{9}$/);
  assert.equal(Buffer.from(uuid, 'base64').length, 32);
  assert.equal(Buffer.from(uuid, 'base64').toString('base64'), uuid);
  assert.deepEqual(first, { op: 'GitHub', id, uuid, apiDomain: origin,
    deviceInfo: { name: 'test device', os: 'harmonyos', type: 'client' } });
  assert.equal(calls.at(-1).headers['Content-Type'], 'application/json');
  assert.equal(calls.at(-1).headers.Authorization, undefined);
  assert.equal(options.get('client-id'), oldId);
  assert.equal(options.get('api-client-uuid'), oldUuid);
  const restored = new Api();
  respond({ name: 'prior' }, '/api/currentUser'); assert(await restored.restore());
  assert.deepEqual(JSON.parse(calls.at(-1).content), { id: oldId, uuid: oldUuid });
  options.delete('api-client-uuid');
  const count = calls.length;
  await assert.rejects(new Api().restore(), e => e.kind === 'device_identity');
  assert.equal(calls.length, count, 'never try the new identity on an old account token');
  respond({}, '/api/logout'); await restored.logout();
  assert.deepEqual(JSON.parse(calls.at(-1).content), { id: oldId, uuid: oldUuid });
  options.set('api-client-uuid', oldUuid);
  assert.equal(transportContext, '');
  const record = options.get(key);
  respond({ code: 'private+/=?', url: '/auth' });
  assert.equal(await api.startWebLogin('GitHub', true, false), 'https://oidc-private.test/auth');
  assert.deepEqual(JSON.parse(calls.at(-1).content), first);
  options.delete(key);
  respond({ type: 'tfa_check', secret: 'private-2fa', user: { name: 'private-user' } });
  assert(!await api.pollWebLogin());
  assert.deepEqual(Object.fromEntries(new URL(calls.at(-1).url).searchParams), { code: 'private+/=?', id, uuid });
  assert.equal(calls.at(-1).headers.Authorization, undefined);
  await assert.rejects(api.pollWebLogin(), /取消/);
  respond({ type: 'access_token', access_token: 'private-web-token' });
  assert(await api.verify('681309'));
  const verification = JSON.parse(calls.at(-1).content);
  assert.equal(verification.uuid, uuid); assert.equal(verification.id, id);
  assert.equal(transportContext, '', 'address-book-only must remain unbound');
  const again = new Api();
  respond({ name: 'private-user' }, '/api/currentUser'); assert(await again.restore());
  assert.deepEqual(JSON.parse(calls.at(-1).content), { id, uuid });
  respond({}, '/api/logout'); await again.logout();
  assert.deepEqual(JSON.parse(calls.at(-1).content), { id, uuid });
  options.set(key, record);
  respond({ type: 'access_token', access_token: 'private-password-token' });
  await again.login('private-user', 'private-pw', false);
  const login = JSON.parse(calls.at(-1).content);
  assert.equal(login.id, id); assert.equal(login.uuid, uuid);
  options.delete(key);
  const setOption = native.setOption;
  try {
    native.setOption = (name, value) => name === key ? -1 : setOption(name, value);
    const before = calls.length;
    await assert.rejects(again.login('private-user', 'private-pw', false), e => e.kind === 'device_identity');
    assert.equal(calls.length, before, 'do not send a password with an ephemeral identity');
  } finally { native.setOption = setOption; }
  options.set('client-id', '1493830142');
  respond({ type: 'access_token', access_token: 'private-password-token' });
  await again.login('private-user', 'private-pw', false);
  assert.equal(JSON.parse(calls.at(-1).content).id, '1493830142');
  assert.equal(options.get('client-id'), '1493830142');
  assert.equal(options.get('api-client-uuid'), oldUuid);
  const log = diagnostics.slice(initialLog).map(e => e.message).join('\n');
  for (const value of [id, uuid, 'private', '681309', 'GitHub', 'test device', '1493830142']) assert(!log.includes(value));
  console.log('PASS stable RustDesk mobile identity, exact op, original saved credentials and web-to-2FA continuity');
}
async function checkSctgWebIdentity() {
  options.clear();
  const initial = diagnostics.length;
  const server = 'https://sctg-private.test/tenant';
  const key = 'api-client-identity-v2';
  const original = { id: '1750134678', uuid: Buffer.from(
    'fa86c118961f4f0cb57834bf20bbb71fca30e4754757471794dd833383fe35ec', 'hex').toString('base64') };
  options.set(key, JSON.stringify(original));
  options.set('diagnostic-log-enabled', '1');
  options.set('api-server', server);
  const prior = { server, provider: 'thirdParty', token: 'private-saved', username: 'prior',
    allowHttp: false, clientIdentity: original };
  stored = prior;
  const api = new Api();
  api.configure(server, 'thirdParty', false);
  respond(['oidc/github'], '/api/login-options'); await api.loginOptions();
  const code = 'private-code+/=';
  const url = 'https://github.test/authorize?state=private-state';
  respond({ code, url }, '/api/oidc/auth');
  assert.equal(await api.startWebLogin('github', true, false), url);
  const { id, uuid } = JSON.parse(calls.at(-1).content);
  assert.equal(id, original.id);
  const bytes = Buffer.from(uuid, 'base64');
  assert.equal(bytes.length, 32);
  assert.equal(bytes.toString('base64'), uuid);
  // SCTGDesk decodes standard Base64 then calls String::from_utf8 on these bytes.
  const text = new TextDecoder('utf-8', { fatal: true }).decode(bytes);
  assert.match(text, /^[0-9a-f]{32}$/);
  assert.equal(text, crypto.createHash('sha256').update(JSON.stringify(['oidc-text-v1', server, original.uuid]))
    .digest('hex').slice(0, 32), 'the device tag must be stable across releases');
  assert.equal(options.get(key), JSON.stringify(original));
  api.cancel();
  assert.equal(stored, prior);
  const before = calls.length;
  digestAvailable = false;
  try {
    await assert.rejects(api.startWebLogin('github', true, false), e => e.kind === 'device_identity');
    assert.equal(calls.length, before, 'never send another identity when the selected format is unavailable');
    assert.equal(stored, prior);
  } finally { digestAvailable = true; }
  for (const address of ['', url]) {
    const count = calls.length;
    respond({ code: 'UUID_ERROR', url: address }, '/api/oidc/auth');
    await assert.rejects(api.startWebLogin('github', true, false),
      e => !e.retryable && /服务器不接受当前登录设备标识/.test(e.message));
    await assert.rejects(api.pollWebLogin(), /取消/);
    assert.equal(calls.length, count + 1, 'no blind retry with a different identity');
    assert.equal(stored, prior);
  }
  const old = new Api();
  respond({ name: 'prior' }, '/api/currentUser'); assert(await old.restore());
  assert.deepEqual(JSON.parse(calls.at(-1).content), original);
  respond({}, '/api/logout'); await old.logout();
  assert.deepEqual(JSON.parse(calls.at(-1).content), original);

  respond({ code, url }, '/api/oidc/auth');
  assert.equal(await api.startWebLogin('github', true, false), url);
  assert.equal(JSON.parse(calls.at(-1).content).uuid, uuid);
  respond(null); assert.equal(await api.pollWebLogin(), false);
  assert.deepEqual(Object.fromEntries(new URL(calls.at(-1).url).searchParams), { code, id, uuid });
  respond({ type: 'access_token', access_token: 'private-token', user: { name: 'private-name' },
    tfa_type: '', secret: '' });
  assert(await api.pollWebLogin());
  assert.equal(stored.clientIdentity.uuid, uuid);
  assert.equal(transportContext, '');
  const restored = new Api();
  respond({ name: 'private-name' }, '/api/currentUser'); assert(await restored.restore());
  assert.deepEqual(JSON.parse(calls.at(-1).content), { id, uuid });
  respond({}, '/api/logout'); await restored.logout();
  assert.deepEqual(JSON.parse(calls.at(-1).content), { id, uuid });
  assert.equal(options.get(key), JSON.stringify(original));

  // A challenge must not re-read the installation identity or send the
  // original binary tag. A malformed local record blocks only new logins.
  respond({ code, url }); await api.startWebLogin('github', true, false);
  respond({ type: 'tfa_check', secret: 'private-secret', user: { name: 'private-user' } });
  assert.equal(await api.pollWebLogin(), false);
  options.set(key, JSON.stringify({ id, uuid: Buffer.alloc(32).toString('base64') }));
  respond({ type: 'access_token', access_token: 'private-tfa-token' }, '/api/login');
  assert(await api.verify('037921'));
  const verified = JSON.parse(calls.at(-1).content);
  assert.equal(verified.id, id);
  assert.equal(verified.uuid, uuid);
  const saved = stored;
  const count = calls.length;
  await assert.rejects(api.startWebLogin('github', true, false), e => e.kind === 'device_identity');
  assert.equal(calls.length, count);
  assert.equal(stored, saved);
  respond({ name: 'private-user' }, '/api/currentUser'); assert(await restored.restore());
  assert.deepEqual(JSON.parse(calls.at(-1).content), { id, uuid });
  respond({}, '/api/logout'); await restored.logout();
  const log = diagnostics.slice(initial).map(e => e.message).join('\n');
  assert.match(log, /web_identity mode=text_derived raw_redacted=true/);
  assert.match(log, /web_identity mode=unavailable raw_redacted=true/);
  assert.match(log, /web_start_rejected reason=uuid_rejected raw_redacted=true/);
  for (const value of [id, uuid, text, original.uuid, 'private', 'github', '037921', 'test device']) assert(!log.includes(value));
  console.log('PASS SCTGDesk GitHub UTF-8 identity, null polling, cancellation and both saved session formats');
}
async function checkWebIdentityScope() {
  options.clear();
  const key = 'api-client-identity-v2';
  const origin = 'https://private.test';
  const api = new Api();
  const begin = async (server, provider, offered, op = 'GitHub') => {
    api.configure(server, provider, false);
    respond(offered); await api.loginOptions();
    respond({ code: 'private', url: '/authorize' });
    await api.startWebLogin(op, false, false);
    const request = JSON.parse(calls.at(-1).content);
    assert.equal(request.op, op);
    return request.uuid;
  };
  const quiet = diagnostics.length;
  const legacy = ['oidc/GitHub'];
  const first = await begin(origin, 'thirdParty', legacy);
  const v2 = JSON.parse(options.get(key));
  assert.notEqual(first, v2.uuid);
  assert.equal(await begin(origin + '/api/', 'thirdParty', legacy), first);
  assert.notEqual(await begin(origin + '/other', 'thirdParty', legacy), first);
  assert.equal(await begin(origin, 'official', legacy), v2.uuid);
  assert.equal(await begin(Api.PUBLIC_API, 'thirdParty', legacy), v2.uuid);
  assert.equal(await begin(origin, 'thirdParty', ['oidc/GitHub', 'common-oidc/[{"name":"GitHub"}]']), v2.uuid);
  assert.equal(await begin(origin, 'thirdParty', ['oidc/github-other'], 'github-other'), v2.uuid);
  assert.equal(diagnostics.length, quiet);
  api.cancel();
  options.set('diagnostic-log-enabled', '1');
  const printable = Buffer.from('AA>AA?'.padEnd(32, 'x')).toString('base64');
  options.set(key, JSON.stringify({ id: v2.id, uuid: printable }));
  assert.equal(await begin(origin, 'thirdParty', legacy), printable);
  assert(diagnostics.slice(quiet).some(d => d.message.includes('web_identity mode=text_existing')));
  assert(!diagnostics.slice(quiet).some(d => d.message.includes(printable)));
  api.cancel();
  console.log('PASS legacy GitHub scoping, install stability, printable tag reuse and disabled logging');
}
async function checkWebQueryEncoding() {
  const api = new Api();
  const identity = { id: '1700000013', uuid: Buffer.alloc(32, 0xfb).toString('base64') };
  options.set('api-client-identity-v2', JSON.stringify(identity));
  api.configure('https://private.test', 'thirdParty', false);
  respond(['oidc/gitlab']); await api.loginOptions();
  respond({ code: 'private-code', url: '/login' });
  await api.startWebLogin('gitlab', false, false);
  respond({}); await api.pollWebLogin();
  const query = new URL(calls.at(-1).url);
  assert.equal(query.searchParams.get('uuid'), identity.uuid);
  assert(query.search.includes('%2B') && query.search.includes('%2F') && query.search.includes('%3D'));
  assert(!diagnostics.some(d => d.message.includes(identity.uuid) || d.message.includes(identity.id)));
  api.cancel();
}
async function checkWebHandoff(viaProxy = false) {
  // Exercise the actual button -> account service -> Want -> poll sequence
  // together. Only RCP, the system browser, storage and the next screen are mocked.
  const src = read('entry/src/main/ets/widget/ApiAccountDialog.ets');
  const methods = (a, b) => {
    const start = src.indexOf('  ' + a), end = src.indexOf('  ' + b, start);
    assert(start >= 0 && end > start);
    return src.slice(start, end);
  };
  const dialogCode = 'class WebDialog {' + methods('stopWebLogin():', 'isOfficialPublic():') +
    methods('async loadLoginOptions(', 'async initialize(') + '} globalThis.Dialog = WebDialog;';
  const timers = [], opened = [], errors = [];
  const ctx = { ApiFailure: exported.ApiFailure, clearTimeout: () => {},
    setTimeout: fn => { timers.push(fn); return timers.length; } };
  vm.runInNewContext(ts.transpileModule(dialogCode, { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText, ctx);
  const dialog = new ctx.Dialog();
  const api = new Api();
  const origin = 'https://private-gateway.test/tenant';
  let proxyCalls = 0;
  if (viaProxy) {
    options.set('custom-rendezvous-server', 'private-gateway.test:21116');
    options.set('api-server', origin);
    options.set('key', Buffer.alloc(32, 7).toString('base64'));
    native.oidcProxy = async (id, json) => {
      proxyCalls++;
      assert.equal(JSON.parse(json).route, '/api/oidc/auth');
      const body = JSON.stringify({ code: 200, data: {
        code: 'private-confirmation', auth_url: 'login/github?state=private%2F%3D'
      } });
      return JSON.stringify({ reason: 'response', status: 200, bytes: Buffer.byteLength(body), body });
    };
  }
  Object.assign(dialog, { api, alive: true, busy: false, loggedIn: false, webAttempt: 0,
    remember: false, server: origin, provider: 'thirdParty', allowHttp: false, webTimer: -1,
    authorizationForLogin: () => false, showError: e => errors.push(e),
    refreshBooks: async () => {}, isOfficialPublic: () => false,
    getUIContext: () => ({ getHostContext: () => ({ startAbility: async want => { opened.push(want); } }) }) });
  respond(['oidc/github']);
  await dialog.loadLoginOptions();
  const op = dialog.loginOptions[0].name;
  respond({ code: '401', msg: 'private-rejection' });
  await dialog.webLogin(op);
  assert.equal(errors[0].kind, 'web_rejected');
  assert(!errors[0].message.includes('private')); assert.equal(opened.length, 0); assert.equal(timers.length, 0);
  if (viaProxy) pending.push({ raw: '<html>'.padEnd(169), status: 500 });
  else respond({ code: 200, data: { code: 'private-confirmation', auth_url: 'login/github?state=private%2F%3D' } });
  respond({ error: 'No authed oidc is found' });
  await Promise.all([dialog.webLogin(op), dialog.webLogin(op)]);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(errors.length, 1); assert.equal(opened.length, 1); assert.equal(timers.length, 1);
  assert.equal(opened[0].action, 'ohos.want.action.viewData');
  assert.equal(opened[0].uri, origin + '/login/github?state=private%2F%3D');
  respond({ code: 0, data: { type: 'access_token', access_token: 'private-token', user: { name: 'test-user' } } });
  timers.shift()(); await new Promise(resolve => setImmediate(resolve));
  assert(dialog.loggedIn && !dialog.busy && !dialog.webWaiting && api.isLoggedIn());
  assert.equal(dialog.username, 'test-user'); assert.equal(transportContext, '');
  assert.equal(opened.length, 1); assert.equal(timers.length, 0);
  if (viaProxy) {
    assert.equal(proxyCalls, 1);
    delete native.oidcProxy;
    console.log('PASS GitHub 500 -> single TCP recovery -> one browser Want -> successful HTTPS polling');
  } else console.log('PASS dialog + account handoff: rejection, retry, single browser Want and successful polling');
}
async function checkWebEnvelopes() {
  const initial = diagnostics.length;
  const api = new Api();
  const server = 'https://private-server.test/area';
  const url = '/github?state=private%2B%2F%3D';
  const code = 'private-confirmation';
  const ok = { code, url };
  api.configure(server, 'thirdParty', false);
  respond({ code: 0, data: ['oidc/github', 'oidc/github'] });
  assert.equal((await api.loginOptions()).length, 1);
  respond({ success: false, data: ['oidc/github'] });
  await assert.rejects(api.loginOptions(), e => e.kind === 'web_rejected');
  await assert.rejects(api.startWebLogin('github', false, false), /刷新/);
  let release;
  pending.push({ body: ['oidc/private-stale'], check: () => new Promise(resolve => { release = resolve; }) });
  const late = api.loginOptions();
  respond(['oidc/github']); await api.loginOptions();
  release(); await assert.rejects(late, /取消/);
  await assert.rejects(api.startWebLogin('private-stale', false, false), /刷新/);
  const start = async body => {
    respond(body, '/api/oidc/auth');
    return api.startWebLogin('github', false, false);
  };
  const reject = async (body, kind) => {
    await assert.rejects(start(body), e => e.kind === kind && !e.retryable && !e.message.includes('private'));
    await assert.rejects(api.pollWebLogin(), /取消/);
    assert(!api.isLoggedIn()); assert.equal(transportContext, '');
  };
  // Same HTTP status and byte count as the report, intentionally different meanings.
  for (const [body, kind] of [
    [{ code: 'abcdefghij', url: '' }, 'invalid_response'],
    [{ code: 'aaaaaaaaaaaaaaaaaaa' }, 'invalid_response'],
    [{ code: '401', msg: 'invalid' }, 'web_rejected']
  ]) {
    assert.equal(Buffer.byteLength(JSON.stringify(body)), 30);
    await reject(body, kind);
  }
  const short = { code: 'abcdefgh', url: '/p' };
  assert.equal(Buffer.byteLength(JSON.stringify(short)), 30);
  assert.equal(await start(short), 'https://private-server.test/p');
  assert.equal(await start({ code: 200, msg: 'ok', data: { code: '432151', url: '/p' } }),
    'https://private-server.test/p', 'outer status does not change the meaning of an inner code');
  await reject({ code: '401', msg: 'private-denial', url }, 'web_rejected');
  await reject({ code: 403, message: 'private-denial', url }, 'web_rejected');
  await reject({ code: '200', message: 'ok', url }, 'invalid_response');
  for (const body of [{ code: 0, data: ok }, { code: '200', data: ok }, { data: ok }, { success: true, data: ok },
    { code, auth_url: url }, { code, authUrl: url }, { code, authorization_url: url }, { code, authorizationUrl: url }]) {
    assert.equal(await start(body), 'https://private-server.test' + url);
    respond({ code: 0, data: { error: 'No authed oidc is found' } });
    assert(!await api.pollWebLogin());
    assert.equal(new URL(calls.at(-1).url).searchParams.get('code'), code);
    assert.equal(calls.at(-1).headers.Authorization, undefined);
  }
  for (const body of [{ success: false, data: ok }, { status: 403, ...ok }, { code: 401, data: ok },
    { code: '401', msg: 'private-do-not-show' }, { error: 'private-error', data: ok }, { data: { ...ok, success: false } }]) {
    await reject(body, 'web_rejected');
  }
  for (const body of [{ code, url: '', authUrl: url }, { code, url, auth_url: url }, { data: { code }, url },
    { code, redirect_uri: url }, { code, auth_url: '//private-host.test' }, { code, authorizationUrl: 'javascript:private' },
    { data: { code, url: 'http://private.test' } }, { url, data: ok }, { code: 200, data: [] },
    { data: { ...ok, access_token: 'private-invalid' } }, { code: 0, data: { url } }]) {
    await reject(body, 'invalid_response');
  }
  assert.equal(await start({ code: 0, data: ok }), 'https://private-server.test' + url);
  const token = { type: 'access_token', access_token: 'private-web-token', user: { name: 'private-user' } };
  respond({ code: 0, data: token });
  assert(await api.pollWebLogin()); assert.equal(api.username, 'private-user');
  assert.equal(transportContext, '');
  respond({}, '/api/logout'); await api.logout();
  for (const response of [{ code: 401, data: token }, { data: { access_token: 'private' } },
    { code: 200, data: { ...token, secret: 'private-2fa' } },
    { success: false, data: token }, { ...token, data: token }, { error: 'private', ...token }]) {
    await start(ok); respond(response);
    await assert.rejects(api.pollWebLogin(), e => !e.retryable && !e.message.includes('private'));
    assert(!api.isLoggedIn()); assert.equal(transportContext, '');
  }
  await start(ok);
  pending.push({ body: token, check: () => { api.oidcDeadline = 0; } });
  await assert.rejects(api.pollWebLogin(), /超时/);
  assert(!api.isLoggedIn());
  api.configure(server, 'official', false);
  respond({ code: 0, data: ['oidc/github'] });
  await assert.rejects(api.loginOptions(), /不兼容/);
  respond(['oidc/github']); await api.loginOptions();
  await reject({ data: ok }, 'invalid_response');
  await reject({ code, auth_url: url }, 'invalid_response');
  respond(['oidc/github', 'common-oidc/not-json']);
  await assert.rejects(api.loginOptions(), /不兼容/);
  await assert.rejects(api.startWebLogin('github', false, false), /刷新/);
  const log = diagnostics.slice(initial).map(e => e.message).join('\n');
  for (const tag of ['shape=flat', 'shape=data', 'url_kind=absent', 'url_kind=empty', 'url_field=alternate',
    'url_field=multiple', 'has_message=true', 'failure_kind=web_rejected']) assert(log.includes(tag), tag);
  assert(!/github|private|https?:|abcdefgh|invalid\b|aaaaaaaaaaa|state=|redirect_uri/i.test(log));
  console.log('PASS 30-byte replies, scoped third-party formats, reject mixed/error responses, late results and privacy');
}
async function checkAuthorizationUrls() {
  const start = diagnostics.length;
  const origin = 'https://login-private.test:8443';
  const api = new Api();
  api.configure(origin + '/tenant/api/', 'thirdParty', false);
  respond(['oidc/github'], '/api/login-options');
  await api.loginOptions();
  const signed = '?state=private-state%2B%2F%3D&redirect_uri=https%3A%2F%2Fcb.test%2F%3Fa%3D1&n=1&n=2#private-fragment';
  const code = 'private-confirmation+/=';
  const provider = 'https://github.com/login/oauth/authorize';
  for (const [url, expected, kind] of [
    ['/relative', origin + '/relative', 'root_relative'],
    ['login/github', origin + '/tenant/login/github', 'path_relative'],
    ['login/a%2Fb', origin + '/tenant/login/a%2Fb', 'path_relative'],
    [provider + '/a%2Fb', provider + '/a%2Fb', 'absolute'],
    ['/login/😀', origin + '/login/%F0%9F%98%80', 'root_relative'],
    ['./login/%E7%99%BB%E5%BD%95', origin + '/tenant/login/%E7%99%BB%E5%BD%95', 'path_relative'],
    ['../login', origin + '/login', 'path_relative'],
    [provider, provider, 'absolute']
  ]) {
    respond({ code, url: url + signed }, '/tenant/api/oidc/auth');
    const address = await api.startWebLogin('github', false, false);
    assert.equal(address, expected + signed, 'preserve provider parameters, port and API base');
    assert.equal(JSON.parse(calls.at(-1).content).apiDomain, origin + '/tenant');
    assert.equal(calls.at(-1).headers.Authorization, undefined);
    assert(diagnostics.at(-1).message.includes('url_kind=' + kind));
    respond({ error: 'No authed oidc is found' });
    assert.equal(await api.pollWebLogin(), false);
    assert(calls.at(-1).url.startsWith(origin + '/tenant/api/oidc/auth-query?code=' + encodeURIComponent(code) + '&id='));
  }
  const reject = async (body, reason, text) => {
    respond(body, '/api/oidc/auth');
    await assert.rejects(api.startWebLogin('github', false, false), error =>
      error.kind === 'invalid_response' && !error.retryable && text.test(error.message) && !error.message.includes('private'));
    assert(diagnostics.at(-1).message.endsWith('web_start_rejected reason=' + reason + ' raw_redacted=true'));
    const before = calls.length;
    await assert.rejects(api.pollWebLogin(), /取消/);
    assert.equal(calls.length, before, 'invalid response must not start or resume a poll');
  };
  for (const url of [undefined, null, '', '   ']) await reject({ code, url }, 'missing_url', /未提供网页登录地址/);
  for (const url of [true, {}, 42, '?state=private', '#fragment', '/foo%z', '/login?' + 'a'.repeat(8180),
    '/login?state=\ud800', 'https://private.test:99999/path', 'https://[broken/']) await reject({ code, url }, 'invalid_url', /格式无效/);
  for (const url of ['//other.test/path', '//login-private.test:8443/', '///host', '\\\\host', '/\\host', ' https://other.test/',
    'http://other.test/', 'javascript:alert(1)', 'data:text/html,private', 'file:///tmp/', 'intent://test', 'https:/host',
    'https:other.test', 'https:///other.test/', 'https://@other.test/', 'https://user:private@other.test/', '/%2fother.test',
    '/login/..//other.test', '%2f%2fother.test', '/a/../%2fother.test', '/log%09in',
    '/a%5cb', '/log\nin', '/a?state=%0D%0a', '/login\u202e', '/a%00b']) await reject({ code, url }, 'unsafe_url', /HTTPS/);
  for (const value of [undefined, 42, null, '', '   ', 'a\nb', '\ud800', 'a'.repeat(16385)]) {
    await reject({ code: value, url: provider }, 'invalid_code', /确认码/);
  }
  api.configure('http://192.0.2.1:21114', 'thirdParty', true);
  respond(['oidc/github']); await api.loginOptions();
  await reject({ code, url: '/login' }, 'unsafe_url', /HTTPS/);
  api.configure('https://[2001:db8::1]:21114/api/', 'thirdParty', false);
  respond(['oidc/github']); await api.loginOptions();
  respond({ code, url: '/login' });
  assert.equal(await api.startWebLogin('github', false, false), 'https://[2001:db8::1]:21114/login');
  let release;
  pending.push({ body: { code, url: provider }, check: () => new Promise(resolve => { release = resolve; }) });
  const late = api.startWebLogin('github', false, false);
  api.cancel(); release();
  await assert.rejects(late, /取消/);
  await assert.rejects(api.pollWebLogin(), /取消/);
  const previousServer = options.get('api-server');
  const switchServer = () => options.set('api-server', 'https://different-private.test');
  const restoreServer = () => previousServer === undefined ? options.delete('api-server') : options.set('api-server', previousServer);
  pending.push({ body: { code, url: '/login' }, check: switchServer });
  await assert.rejects(api.startWebLogin('github', false, false), /服务器配置已改变/);
  restoreServer();
  await assert.rejects(api.pollWebLogin(), /取消/);
  respond({ code, url: '/login' });
  await api.startWebLogin('github', false, false);
  pending.push({ body: { type: 'access_token', access_token: 'private-late-token' }, check: switchServer });
  await assert.rejects(api.pollWebLogin(), /服务器配置已改变/);
  restoreServer();
  assert(!api.isLoggedIn());
  assert.equal(transportContext, '');
  const write = native.appendDiagnosticLog;
  try {
    native.appendDiagnosticLog = () => { throw Error('private diagnostic failure'); };
    respond({ code, url: provider });
    assert.equal(await api.startWebLogin('github', false, false), provider);
    api.recordWebLaunch('start', 7);
    api.cancel();
  } finally { native.appendDiagnosticLog = write; }
  for (const phase of ['start', 'complete', 'authorization', 'browser', 'private-injected-phase']) {
    api.recordWebLaunch(phase, 8);
  }
  const log = diagnostics.slice(start).map(e => e.message).join('\n');
  for (const phase of ['web_browser_open_start', 'web_browser_open_complete', 'phase=browser', 'phase=authorization']) {
    assert(log.includes(phase));
  }
  assert(!/private|github|https?:|state=|tenant|2001:db8|redirect_uri/i.test(log), 'never log providers, URLs, codes or parameters');
  options.set('diagnostic-log-enabled', '0');
  const size = diagnostics.length;
  api.recordWebLaunch('browser', 9);
  respond({ code, url: '' }); await assert.rejects(api.startWebLogin('github', false, false));
  assert.equal(diagnostics.length, size);
  options.set('diagnostic-log-enabled', '1');
  console.log('PASS GitHub HTTPS/relative authorization, origin and state preservation, rejection, cancellation and redaction');
}
(async () => {
  assert.equal(Api.normalizeServer('https://example.test/api/', false), 'https://example.test');
  for (const bad of ['http://example.test', 'https://user:pass@example.test', 'https://example.test?q=1', 'file:///tmp/x']) {
    assert.throws(() => Api.normalizeServer(bad, false));
  }
  assert.equal(Api.normalizeServer('http://192.168.1.2:21114/', true), 'http://192.168.1.2:21114');
  const anonymous = new Api();
  options.set('custom-rendezvous-server', '[2001:db8::1]:21116');
  const loadsBeforeSkip = loads;
  await anonymous.prepareConnection();
  assert.equal(loads, loadsBeforeSkip, 'custom IPv6 ID server without API/account skips secure-store restoration');
  options.set('api-session-disabled', '0');
  await anonymous.prepareConnection();
  assert.equal(loads, loadsBeforeSkip + 1, 'remembered account still restores when the API field is empty');
  options.delete('api-session-disabled');
  options.set('api-server', 'https://pro.test');
  await anonymous.prepareConnection();
  assert.equal(loads, loadsBeforeSkip + 2, 'explicit API keeps account preparation enabled');
  options.delete('api-server');
  options.delete('custom-rendezvous-server');
  options.set('relay-server', 'relay.test');
  await anonymous.prepareConnection();
  assert.equal(loads, loadsBeforeSkip + 3, 'relay alone does not identify an anonymous custom ID network');
  options.delete('relay-server');
  const api = new Api(); await login(api);
  assert.equal(diagnostics.length, 0, 'account diagnostics disabled by default');
  options.set('diagnostic-log-enabled', '1');
  options.set('custom-rendezvous-server', '[2001:db8::1]:21116');
  options.delete('api-server');
  const beforeActivePreparation = diagnostics.length;
  await api.prepareConnection();
  assert(diagnostics.slice(beforeActivePreparation).some(event => event.message.includes('prepare_complete')),
    'active account still prepares even when the API field was cleared');
  options.delete('custom-rendezvous-server');
  options.set('api-server', 'https://example.test');
  assert.equal(stored.token, 'private-token');
  assert(!JSON.stringify([...options]).includes('private-token'));
  assert(!JSON.stringify(stored).includes('private-password'));
  respond({ guid: 'personal' }, '/api/ab/personal');
  respond({ total: 0, data: [{ guid: 'team', name: 'Team', rule: 1 }] }, '/api/ab/shared/profiles?current=1&pageSize=100');
  const books = await api.books(); assert.equal(books.length, 2);
  const rows = Array.from({ length: 100 }, (_, i) => ({ id: String(100000000 + i), alias: `PC ${i}` }));
  respond({ total: 101, data: rows }); respond({ total: 101, data: [{ id: '200000000', alias: '中文电脑', password: 'secret', hash: 'secret-hash' }] });
  const peers = await api.peers(books[1]); assert.equal(peers.length, 101);
  assert.equal(peers[100].name, '中文电脑'); assert(!JSON.stringify(peers).includes('secret'));
  assert(calls.at(-1).url.includes('current=2'));
  assert.equal(calls.at(-1).headers.Authorization, 'Bearer private-token');
  const third = new Api(); await login(third, 'thirdParty');
  respond({}, '/api/ab/personal', 404); respond({}, undefined, 404);
  const legacy = await third.books(); assert.equal(legacy[0].legacy, true);
  respond({ data: JSON.stringify({ peers: [{ id: '123456789', alias: '第三方', tags: ['home'] }] }) });
  assert.equal((await third.peers(legacy[0]))[0].name, '第三方');
  respond({}); await assert.rejects(third.peers(legacy[0], true), /明确/);
  respond({ data: JSON.stringify({ peers: [{ id: 'bad id' }] }) });
  await assert.rejects(third.peers(legacy[0], true), /无效|重复/);
  respond({ data: [{ id: 'bad id' }] });
  await assert.rejects(api.peers({ guid: 'personal', legacy: false }, true), /无效|重复/);
  const writableBook = { guid: 'personal', legacy: false, writable: true };
  respond({}, '/api/ab/peer/add/personal');
  await api.writePeer(writableBook, { id: '123', name: 'renamed', tags: ['work'], platform: '' }, true);
  assert.deepEqual(JSON.parse(calls.at(-1).content), { id: '123', alias: 'renamed', tags: ['work'] });
  assert.equal(calls.at(-1).method, 'POST');
  respond({}, '/api/ab/peer/personal'); await api.deletePeer(writableBook, '123');
  assert.equal(calls.at(-1).method, 'DELETE'); assert.deepEqual(JSON.parse(calls.at(-1).content), ['123']);
  await assert.rejects(api.deletePeer({ ...writableBook, writable: false }, '123'), /只读/);
  const legacyData = JSON.stringify({ peers: [{ id: '123', alias: 'old', hash: 'existing-hash' }], tags: ['work'], custom: 7 });
  respond({ data: legacyData }); respond({ data: legacyData }); respond({});
  await third.writePeer(legacy[0], { id: '123', name: 'new', tags: ['work'], platform: '' }, false);
  const savedLegacy = JSON.parse(JSON.parse(calls.at(-1).content).data);
  assert.equal(savedLegacy.custom, 7); assert.equal(savedLegacy.peers[0].hash, 'existing-hash');
  assert.equal(savedLegacy.peers[0].alias, 'new');
  respond({ data: [] }); await assert.rejects(third.deletePeer(legacy[0], '123'), /格式不兼容/);
  const auth = new Api(); auth.configure('https://two.test', 'official', false);
  respond({ type: 'tfa_check', secret: 'challenge-secret', user: { name: 'alice' } });
  assert.equal(await auth.login('alice', 'password', false), false);
  pending.push({ body: { type: 'access_token', access_token: 'otp-token' }, check: request => {
    const body = JSON.parse(request.content); assert.equal(body.tfaCode, '123456');
    assert.equal(body.type, 'email_code'); assert.equal(body.secret, 'challenge-secret'); assert.equal(body.password, undefined);
  } });
  assert.equal(await auth.verify('123456'), true);
  assert.equal(stored, undefined);
  const officialTotp = new Api(); officialTotp.configure('https://two.test', 'official', false);
  respond({ type: 'email_check', tfa_type: 'tfa_check', secret: 'official-totp-secret', user: { name: 'alice' } });
  assert.equal(await officialTotp.login('alice', 'password', false), false);
  assert.equal(officialTotp.challenge, 'totp', 'official email_check envelope must respect tfa_type');
  respond({}, undefined, 401);
  await assert.rejects(officialTotp.verify('654321'), error => error.kind === 'verification_rejected');
  assert.equal(officialTotp.challenge, 'totp', 'a rejected verification code can be retried');
  pending.push({ body: { type: 'access_token', access_token: 'official-totp-token' }, check: request => {
    const body = JSON.parse(request.content);
    assert.equal(body.type, 'email_code'); assert.equal(body.tfaCode, '654321');
    assert.equal(body.verificationCode, '654321'); assert.equal(body.password, undefined);
  } });
  assert.equal(await officialTotp.verify('654321'), true);
  const officialEmail = new Api(); officialEmail.configure('https://two.test', 'official', false);
  respond({ type: 'email_check', tfa_type: 'email_check', secret: 'official-email-secret' });
  assert.equal(await officialEmail.login('alice', 'password', false), false);
  assert.equal(officialEmail.challenge, 'email');
  pending.push({ body: { type: 'access_token', access_token: 'official-email-token' }, check: request => {
    const body = JSON.parse(request.content); assert.equal(body.verificationCode, '112233'); assert.equal(body.tfaCode, undefined);
  } });
  assert.equal(await officialEmail.verify('112233'), true);
  const oldEmail = new Api(); oldEmail.configure('https://two.test', 'official', false);
  respond({ type: 'email_check', secret: 'legacy-email-secret' });
  assert.equal(await oldEmail.login('alice', 'password', false), false);
  assert.equal(oldEmail.challenge, 'email', 'legacy email challenge has no tfa_type');
  const unsupported = new Api(); unsupported.configure('https://two.test', 'official', false);
  respond({ type: 'email_check', tfa_type: 'future-private-kind', secret: 'unsupported-secret' });
  await assert.rejects(unsupported.login('alice', 'password', false), /不支持的二次验证/);
  respond({}, undefined, 302); await assert.rejects(auth.books(), /跳转/);
  respond({}, undefined, 401); await assert.rejects(api.books(), /过期/); assert.equal(api.isLoggedIn(), false);
  await login(api);
  pending.push({ raw: 'x'.repeat(2 * 1024 * 1024 + 1) }); await assert.rejects(api.books(), /安全/);
  respond({ total: 2, data: [{ id: '123' }] }); respond({ total: 2, data: [{ id: '123' }] });
  await assert.rejects(api.peers({ guid: 'broken', legacy: false }, true), /分页/);
  let release; const waitLogin = new Promise(resolve => { release = resolve; });
  const oldRemembered = stored;
  pending.push({ body: { type: 'access_token', access_token: 'cancelled-token' }, check: async () => waitLogin });
  const before = calls.length; const canceled = api.login('alice', 'password', false); api.cancel(); release();
  await assert.rejects(canceled, /取消/); assert.equal(calls.length, before + 1);
  assert.equal(stored, oldRemembered, 'cancelling a new login retains the prior remembered session');
  respond({ error: 'wrong password' });
  await assert.rejects(api.login('alice', 'incorrect-password', false), error => error.kind === 'credentials_rejected');
  assert.equal(stored, oldRemembered, 'failed login retains the prior remembered session');
  const oneTime = new Api(); oneTime.configure('https://one-time.test', 'official', false);
  respond({ type: 'access_token', access_token: 'not-remembered-token' });
  assert.equal(await oneTime.login('alice', 'password', false), true);
  assert.equal(stored, undefined, 'successful non-remembered login removes an older saved session');
  const fixture = require('./address-book-fixture.cjs');
  native.commitCloudRestore = fixture.commit(options);
  const Import = load('entry/src/main/ets/service/ApiAddressBookImport.ets', { './RustDeskApiService': exported,
    '../model/SavedConnectionEditing': fixture.editing() }).ApiAddressBookImport;
  options.set('saved-connections', JSON.stringify([{ id: 'old', remoteId: '123', name: 'keep', credentialAlias: 'old' }]));
  assert.equal(Import.importSelected({ name: 'Team' }, [{ id: '123', name: 'overwrite' }, { id: '456', name: 'new' }]), 1);
  const savedRows = JSON.parse(options.get('saved-connections')); assert.equal(savedRows[0].name, 'keep'); assert.equal(savedRows[0].credentialAlias, 'old');
  options.set('saved-connections', 'invalid');
  assert.throws(() => Import.importSelected({ name: 'Team' }, [{ id: '999' }]));
  assert.equal(options.get('saved-connections'), 'invalid');
  // Account transport is opt-in and only restored for the same API/network.
  const pro = new Api(); pro.configure('https://pro.test', 'official', false);
  assert.equal(pro.connectionAuthorizationHint(), '');
  await assert.rejects(pro.login('alice', 'password', false, true), /公钥/);
  options.set('api-server', 'https://pro.test');
  options.set('custom-rendezvous-server', 'id.pro.test'); options.set('key', 'public-key');
  respond({ type: 'access_token', access_token: 'address-book-only-token' });
  await pro.login('alice', 'password', false, false);
  assert.match(pro.connectionAuthorizationHint(), /仅|未启用连接认证/);
  assert.equal(transportContext, '', 'a login hint must not silently bind or send a token');
  respond({ type: 'access_token', access_token: 'pro-token' });
  await pro.login('alice', 'password', true, true);
  assert.equal(JSON.parse(transportContext).token, 'pro-token');
  assert.equal(JSON.parse(transportContext).rendezvous, 'id.pro.test');
  assert.match(pro.connectionAuthorizationHint(), /未通过当前账号的连接校验/);
  assert.equal(stored.boundRendezvous, 'id.pro.test');
  const restored = new Api(); respond({ name: 'alice' });
  assert.equal(await restored.restore(), true);
  options.set('api-server', 'https://another.test');
  assert.equal(await new Api().restore(), false);
  options.set('api-server', 'https://pro.test');
  options.set('custom-rendezvous-server', 'other-id.test');
  assert.match(pro.connectionAuthorizationHint(), /配置不匹配/);
  const changedNetwork = new Api(); respond({ name: 'alice' });
  assert.equal(await changedNetwork.restore(), true);
  assert.equal(transportContext, ''); assert.match(changedNetwork.warning, /配置已改变/);
  respond({}); await pro.logout();
  assert.equal(transportContext, ''); assert.equal(stored, undefined);
  options.delete('api-server'); options.delete('custom-rendezvous-server'); options.delete('key');
  assert.equal(Api.defaultServer(), 'https://admin.rustdesk.com');
  options.set('custom-rendezvous-server', '[2001:db8::1]:21116');
  assert.equal(Api.defaultServer(), 'http://[2001:db8::1]:21114');
  options.delete('custom-rendezvous-server');
  const publicApi = new Api(); publicApi.configure(Api.defaultServer(), 'official', false);
  respond({ type: 'access_token', access_token: 'official-token', user: { name: 'alice' } });
  await publicApi.login('alice', 'pw', true);
  assert.equal(JSON.parse(transportContext).rendezvous, '@public');
  assert.equal(JSON.parse(transportContext).key, '', 'native layer resolves pinned built-in public key');
  const publicSaved = { ...stored };
  options.set('api-server', Api.PUBLIC_API + '/api/');
  const networkFailure = new Api(); respond({}, undefined, 503);
  await assert.rejects(networkFailure.prepareConnection(), /恢复/);
  assert.equal(stored.token, 'official-token', 'transient API outage must not erase remembered credential');
  assert.equal(transportContext, '');
  respond({ name: 'alice' }); await networkFailure.prepareConnection();
  assert.equal(JSON.parse(transportContext).token, 'official-token');
  options.set('client-id', 'harmony-legacy-device');
  options.set('api-client-uuid', 'legacy-device-uuid');
  stored = { server: 'https://book.test', provider: 'official', token: 'book-token', username: 'alice',
    allowHttp: false, boundRendezvous: '', boundKey: '' };
  options.set('api-server', 'https://book.test'); respond({}, undefined, 503);
  await new Api().prepareConnection();
  assert.equal(stored.token, 'book-token', 'address-book-only outage retains account and does not block anonymous control');
  options.set('api-server', Api.PUBLIC_API);
  options.set('custom-rendezvous-server', 'other.test');
  await networkFailure.prepareConnection(); assert.equal(transportContext, '', 'public token never follows custom network');
  options.delete('custom-rendezvous-server');
  stored = { ...publicSaved, boundRendezvous: '' };
  respond({ name: 'alice' }); await new Api().prepareConnection();
  assert.equal(JSON.parse(transportContext).rendezvous, '@public', 'old official sessions acquire safe public binding');
  const expired = new Api(); respond({}, undefined, 401);
  await assert.rejects(expired.prepareConnection(), /恢复/); assert.equal(stored, undefined);
  await checkAuthorizationUrls();
  const web = new Api(); web.configure(Api.PUBLIC_API, 'official', false);
  respond(['oidc/obsolete', 'common-oidc/[{"name":"company"},{"name":"github"}]', 'oidc/github']);
  const webOptions = await web.loginOptions(); assert.equal(webOptions.length, 2);
  await assert.rejects(web.startWebLogin('unlisted', false, false), /刷新/);
  respond({ code: 'one-time-secret', url: 'https://identity.example.test/auth' }, '/api/oidc/auth');
  assert.equal(await web.startWebLogin('github', true, false), 'https://identity.example.test/auth');
  const oidcBody = JSON.parse(calls.at(-1).content);
  assert.equal(oidcBody.apiDomain, Api.PUBLIC_API); assert.equal(oidcBody.op, 'github');
  assert.equal(calls.at(-1).headers.Authorization, undefined);
  respond({ error: 'No authed oidc is found' }); assert.equal(await web.pollWebLogin(), false);
  assert(calls.at(-1).url.includes('/api/oidc/auth-query?code=one-time-secret'));
  assert.equal(calls.at(-1).headers.Authorization, undefined);
  respond({ type: 'access_token', access_token: 'web-token', user: { name: 'web-user' } });
  assert.equal(await web.pollWebLogin(), true); assert.equal(stored.token, 'web-token');
  assert.equal(JSON.parse(transportContext).token, 'web-token');
  respond({ code: 's', url: 'http://identity.example.test/' });
  await assert.rejects(web.startWebLogin('github', false, false), /HTTPS/);
  assert.equal(stored.token, 'web-token', 'rejected authorization URL must not clear the saved session');
  respond({ code: 's', url: 'https://identity.example.test/' });
  await web.startWebLogin('github', false, false);
  let releasePoll; const waitPoll = new Promise(resolve => { releasePoll = resolve; });
  pending.push({ body: { type: 'access_token', access_token: 'late-secret' }, check: async () => waitPoll });
  const late = web.pollWebLogin(); web.cancel(); releasePoll();
  await assert.rejects(late, /取消/); assert.equal(transportContext, ''); assert.equal(stored.token, 'web-token');
  respond({ code: 's', url: 'https://identity.example.test/' });
  await web.startWebLogin('github', false, false); web.oidcDeadline = 0;
  await assert.rejects(web.pollWebLogin(), /超时/);
  // Exercise unsampled pending polls, failed HTTP/transport/JSON and hostile raw text.
  respond({ code: 'private-poll-code', url: 'https://identity.example.test/private-url' });
  await web.startWebLogin('github', false, false);
  const beforePolling = diagnostics.length;
  for (let i = 0; i < 16; i++) { respond({}); assert.equal(await web.pollWebLogin(), false); }
  const pollLog = diagnostics.slice(beforePolling).map(v => v.message).join('\n');
  assert.equal((pollLog.match(/request_start/g) || []).length, 2, 'pending polling sampled first and every 15 attempts');
  respond({}, undefined, 503); await assert.rejects(web.pollWebLogin(), error => error.kind === 'server_busy' && error.retryable);
  respond({}, undefined, 429); await assert.rejects(web.pollWebLogin(), error => error.kind === 'rate_limited' && error.retryable);
  respond({}, undefined, 403); await assert.rejects(web.pollWebLogin(), error => error.kind === 'permission_denied' && !error.retryable);
  pending.push({ check: () => { throw Object.assign(Error('sensitive-network-secret'), { code: 2300006 }); } });
  await assert.rejects(web.pollWebLogin(), error => error.kind === 'network' && error.retryable);
  pending.push({ check: () => { throw Object.assign(Error('sensitive-network-secret'), { code: 'sensitive-error-code' }); } }); await assert.rejects(web.pollWebLogin());
  pending.push({ check: () => { throw null; } }); await assert.rejects(web.pollWebLogin(), /网络请求失败/);
  pending.push({ raw: 'sensitive-invalid-json' }); await assert.rejects(web.pollWebLogin());
  respond({ error: 'sensitive-server-refusal' }); await assert.rejects(web.pollWebLogin());
  respond({ error: 'Invalid verification code sensitive-refusal-code' });
  await assert.rejects(web.pollWebLogin(), error => error.kind === 'verification_rejected' && !error.message.includes('sensitive-refusal-code'));
  web.recordWebRetry({ kind: 'untrusted-kind-secret' }, 2, 2000);
  web.recordWebRetry({ kind: 'network' }, 3, 4000);
  web.recordWebRecovery(3);
  const priorSession = { server: 'https://old.test', provider: 'official', token: 'prior-token', username: 'prior-user', allowHttp: false };
  stored = priorSession;
  respond({}, undefined, 401); await assert.rejects(web.pollWebLogin(), error => error.kind === 'unauthorized' && !error.retryable);
  assert.equal(stored, priorSession, 'an unauthenticated web request must not delete an unrelated remembered session');
  options.set('api-server', 'https://preserved-pro.test'); options.set('api-account-provider', 'official');
  options.set('custom-rendezvous-server', 'preserved-id.test'); options.set('relay-server', 'preserved-relay.test'); options.set('key', 'preserved-public-key');
  const endpointsBefore = ['custom-rendezvous-server', 'relay-server', 'key'].map(key => options.get(key));
  const publicSwitch = new Api(); publicSwitch.configure(Api.PUBLIC_API, 'official', false);
  respond({ type: 'access_token', access_token: 'public-switch-token' }); await publicSwitch.login('alice', 'password', false);
  assert.equal(Api.defaultCustomServer('official'), 'https://preserved-pro.test');
  assert.deepEqual(['custom-rendezvous-server', 'relay-server', 'key'].map(key => options.get(key)), endpointsBefore);
  options.set('api-custom-third-party-server', 'https://preserved-third.test');
  assert.equal(Api.defaultCustomServer('thirdParty'), 'https://preserved-third.test');
  assert(Api.isPublicServer(Api.PUBLIC_API + '/api/'));
  const log = diagnostics.map(v => v.message).join('\n');
  for (const event of ['restore_start', 'restore_complete', 'restore_failed', 'restore_skip reason=api_changed',
    'prepare_bypass', 'prepare_failed', 'transport_auth_ready mode=public', 'transport_auth_skipped mode=public',
    'credential_invalidated', 'login_challenge', 'web_pending', 'web_complete', 'web_timeout',
    'phase=cancelled', 'phase=response_limit', 'phase=transport', 'phase=response_format', 'phase=server_result', 'http=503', 'error_code=2300006',
    'login_response kind=email_check', 'web_retry kind=temporary', 'web_retry kind=network', 'web_retry_recovered', 'failure_kind=verification_rejected']) {
    assert(log.includes(event), `missing diagnostic ${event}`);
  }
  for (const secret of ['private-token', 'private-password', 'official-token', 'book-token', 'challenge-secret',
    'one-time-secret', 'late-secret', 'web-token', 'web-user', 'alice', '123456', 'identity.example.test',
    'private-poll-code', 'private-url', 'sensitive-network-secret', 'sensitive-error-code', 'sensitive-invalid-json', 'sensitive-server-refusal',
    'official-totp-secret', 'official-totp-token', 'official-email-secret', 'official-email-token', 'legacy-email-secret',
    'not-remembered-token', 'unsupported-secret', 'future-private-kind', 'cancelled-token', 'incorrect-password',
    '654321', '112233', 'sensitive-refusal-code', 'untrusted-kind-secret', 'prior-token', 'prior-user', 'public-switch-token',
    'preserved-pro.test', 'preserved-id.test', 'preserved-relay.test', 'preserved-public-key', 'preserved-third.test', 'Bearer ', 'https://']) {
    assert(!log.includes(secret), `sensitive diagnostic content: ${secret}`);
  }
  options.set('diagnostic-log-enabled', '0');
  const disabledCount = diagnostics.length; web.cancel(); await web.restore();
  assert.equal(diagnostics.length, disabledCount, 'disabling diagnostics takes effect immediately');
  console.log('PASS staged diagnostics, request correlation, polling throttle, failure classification, redaction and diagnostic switch');
  console.log('PASS public API defaults/binding, restore failure/retry/expiry, old session migration, SSO polling/cancel/timeout and safe browser URLs');
  const storage = read('entry/src/main/ets/service/ApiAccountStore.ets');
  assert(storage.includes('asset.SyncType.NEVER'));
  assert(storage.includes("getOption('api-session-disabled') === '1'"));
  const assets = new Map(); let removalFails = false;
  const asset = {
    Tag: { ALIAS: 1, SECRET: 2, RETURN_TYPE: 3, ACCESSIBILITY: 4, SYNC_TYPE: 5 },
    ReturnType: { ALL: 1 }, Accessibility: { DEVICE_FIRST_UNLOCKED: 1 }, SyncType: { NEVER: 0 },
    add: async attrs => { assert(attrs.get(2).length <= 1024); assets.set(new TextDecoder().decode(attrs.get(1)), attrs); },
    query: async query => { const found = assets.get(new TextDecoder().decode(query.get(1))); return found ? [found] : []; },
    remove: async query => { if (removalFails) throw Error('storage locked'); assets.delete(new TextDecoder().decode(query.get(1))); }
  };
  const Store = load('entry/src/main/ets/service/ApiAccountStore.ets', { '@kit.AssetStoreKit': { asset } }).ApiAccountStore;
  const longSession = { server: 'https://pro.test', username: '中文账号', provider: 'official', token: 'long-token'.repeat(800), allowHttp: false };
  await Store.save(longSession); assert.equal((await Store.load()).token, longSession.token);
  assert(assets.size > 2);
  const deviceBound = { ...longSession, clientIdentity: { id: '1700000013', uuid: Buffer.alloc(32, 0xfb).toString('base64') } };
  await Store.save(deviceBound);
  const loaded = await Store.load();
  assert.equal(loaded.clientIdentity.id, deviceBound.clientIdentity.id);
  assert.equal(loaded.clientIdentity.uuid, deviceBound.clientIdentity.uuid);
  assert.equal(loaded.token, longSession.token);
  for (const entry of assets.values()) assert.equal(entry.get(asset.Tag.SYNC_TYPE), asset.SyncType.NEVER);
  removalFails = true; await Store.clear(); assert.equal(await Store.load(), undefined);
  removalFails = false;
  const saving = Store.save(longSession); const clearing = Store.clear();
  await Promise.all([saving, clearing]); assert.equal(await Store.load(), undefined);

  options.clear();
  options.set('client-id', 'harmony-legacy-device');
  options.set('api-client-uuid', 'legacy-device-uuid');
  const server = 'https://same.test:21114';
  const idServer = 'same.test:21116';
  const key = Buffer.alloc(32, 7).toString('base64');
  options.set('api-server', server); options.set('custom-rendezvous-server', idServer); options.set('key', key);
  const old = { server, username: 'alice', provider: 'official', token: 'saved-only', allowHttp: false,
    boundRendezvous: '', boundKey: '' };
  const restoreAs = async snapshot => {
    stored = { ...snapshot };
    const api = new Api(); respond({ name: 'alice' }, '/api/currentUser');
    assert.equal(await api.restore(), true); return api;
  };
  const notice = 'showProConnectionNotice';
  await restoreAs({ ...old, provider: 'thirdParty' });
  assert.equal(state.get(notice), false);
  await restoreAs({ ...old, boundRendezvous: idServer, boundKey: key });
  assert.equal(state.get(notice), false); assert.equal(JSON.parse(transportContext).token, old.token);
  const restoredOnly = await restoreAs(old);
  assert.equal(state.get(notice), true); assert.equal(transportContext, '');
  assert.deepEqual(stored, old, 'restore does not migrate address book permissions');
  assert.equal(options.has('api-pro-connection-notice-v1'), false, 'do not consume notice before display');
  policy.noticeShown();
  const scope = policy.proScope(server, false); assert(scope);
  await restoredOnly.prepareConnection(); assert.equal(transportContext, '');
  await restoreAs(old);
  assert.equal(state.get(notice), false, 'old session prompted only once');
  options.delete('api-pro-connection-notice-v1');
  const fresh = new Api();
  fresh.configure(server, 'official', false);
  respond({ type: 'access_token', access_token: 'only-book' });
  await fresh.login('alice', 'password', true, false);
  assert.equal(policy.preselect(scope), false);
  await restoreAs(stored); assert.equal(state.get(notice), false, 'fresh opt-out is not a migration');
  assert.equal(transportContext, '');
  assert.equal(policy.remember(scope, true), true);
  await restoreAs(stored); assert.equal(transportContext, '', 'saved preference cannot upgrade a restored session');
  fresh.configure(server, 'official', false);
  respond({ type: 'tfa_check', secret: 'fake' });
  assert.equal(await fresh.login('alice', 'password', false, true), false);
  options.set('key', Buffer.alloc(32, 9).toString('base64'));
  const beforeVerify = calls.length;
  await assert.rejects(fresh.verify('123456'), /配置已改变/);
  assert.equal(calls.length, beforeVerify, 'no new verification request to a changed network');
  assert.equal(fresh.isLoggedIn(), false); assert.equal(transportContext, '');
  assert.equal(stored.token, 'only-book');
  options.set('key', key);
  const loginWithBrowser = new Api();
  loginWithBrowser.configure(server, 'official', false);
  respond(['oidc/pro']); await loginWithBrowser.loginOptions();
  respond({ code: 'fake', url: 'https://login.test/' });
  await loginWithBrowser.startWebLogin('pro', false, policy.preselect(scope));
  pending.push({ body: { type: 'access_token', access_token: 'must-not-bind' },
    check: () => options.set('api-server', 'https://other.test') });
  await assert.rejects(loginWithBrowser.pollWebLogin(), /配置已改变/);
  assert.equal(transportContext, ''); assert.equal(stored.token, 'only-book');
  assert.equal(options.get('api-server'), 'https://other.test');
  options.set('api-server', server);
  const noCrossBinding = new Api(); noCrossBinding.configure(Api.PUBLIC_API, 'official', false);
  await assert.rejects(noCrossBinding.login('alice', 'password', false, true), /官方账号/);
  assert.equal(transportContext, '');
  fresh.configure(server, 'official', false);
  respond({ type: 'access_token', access_token: 'new-session' });
  await fresh.login('alice', 'password', false, policy.preselect(scope));
  assert.equal(JSON.parse(transportContext).token, 'new-session');
  respond({}); await fresh.logout();
  assert.equal(stored, undefined); assert.equal(transportContext, '');
  assert(policy.preselect(scope), 'remembering the checkbox is independent of remembering credentials');
  assert.equal(options.get('api-pro-connection-choices-v1'), '1' + scope);
  console.log('PASS one-time upgrade notice, explicit consent, restored sessions, changing key during 2FA and logout');
  const interruptedRestore = new Api();
  stored = { ...old, boundRendezvous: idServer, boundKey: key };
  pending.push({ body: { name: 'alice' }, check: () => interruptedRestore.cancel() });
  await assert.rejects(interruptedRestore.restore(), /取消/);
  assert(!interruptedRestore.isLoggedIn());
  assert.equal(transportContext, ''); assert.equal(stored.token, old.token);
  const active = exported.AccountSession.getApi();
  stored = { ...old };
  respond({ name: 'alice' }); await active.restore();
  assert.equal(active.connectionAuthorizationState(), 'book_only');
  const draft = active.beginReverification();
  draft.configure(server, 'official', false);
  respond({}, '/api/login', 401);
  await assert.rejects(draft.login('alice', 'wrong', true, true), /登录验证/);
  assert(active.isLoggedIn()); assert.equal(transportContext, ''); assert.deepEqual(stored, old);
  respond({ type: 'email_check', secret: 'challenge-fixture' });
  assert(!await draft.login('alice', 'password', true, true));
  assert.equal(exported.AccountSession.getApi(), active);
  assert.equal(transportContext, ''); assert.deepEqual(stored, old);
  respond({ type: 'access_token', access_token: 'fixture-reverified' });
  assert(await draft.verify('654321'));
  assert.equal(exported.AccountSession.getApi(), draft);
  assert.equal(draft.connectionAuthorizationState(), 'ready');
  assert(!active.isLoggedIn()); assert.equal(stored.boundKey, key);
  const canceledLogin = draft.beginReverification();
  canceledLogin.configure(server, 'official', false);
  respond({ type: 'tfa_check', secret: 'challenge-fixture' });
  assert(!await canceledLogin.login('alice', 'password', true, false));
  canceledLogin.cancel();
  assert.equal(JSON.parse(transportContext).token, 'fixture-reverified');
  assert.equal(stored.boundRendezvous, idServer);
  const setContext = native.setApiAccountContext;
  native.setApiAccountContext = json => json ? -1 : setContext('');
  await assert.rejects(draft.prepareConnection(), e => e.kind === 'transport_rejected');
  assert.equal(draft.connectionAuthorizationState(), 'rejected');
  assert.match(draft.connectionAuthorizationHint(), /本机.*公钥/);
  assert(!draft.addressBookScopeCurrent(draft.sessionRevision()));
  assert.equal(await draft.personalCredential('777001'), undefined);
  assert.equal(transportContext, '');
  native.setApiAccountContext = setContext;
  await draft.prepareConnection();
  assert.equal(draft.connectionAuthorizationState(), 'ready');
  assert.equal(draft.warning, '');
  console.log('PASS native rejection is not remote denial; upgrade preserves previous account until full verification');
  // Use both real services; only the HTTP transport, secure store, and final native dial are fakes.
  {
    const dials = [];
    const fixture = {
      exports: {}, AccountSession: exported.AccountSession, ApiFailure: exported.ApiFailure,
      RemotePeerPreferences: class { get() { return ''; } dispose() {} },
      RemoteSessionBackgroundTask: { syncForConnectionStatus() {} },
      ConnectionStatus: { CONNECTING: 1, CONNECTED: 2, WAITING_PASSWORD: 5 },
      RustDeskNapi: { ...native, setGameMode() {}, setHighPerformance() {}, setPerformancePreset() {},
        getConnectionTransport: () => 1, connectWithServer(...args) { dials.push(args); return 0; } }
    };
    const src = read('entry/src/main/ets/service/ConnectionService.ets').replace(/^import .*\r?\n/gm, '');
    vm.runInNewContext(ts.transpileModule(src, { compilerOptions: {
      target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS
    } }).outputText, fixture);
    const gate = fixture.exports.ConnectionService;
    gate.resetTransientInputState = gate.recordNetworkSnapshot = () => {};
    options.set('diagnostic-log-enabled', '1');
    const hash = Buffer.alloc(32, 11).toString('base64');
    const id = '777001';
    const book = { guid: 'personal', legacy: false, shared: false };
    const dial = (book, password = '', peer = id) => gate.connect(peer, password, 'smooth', false, undefined, '', false, book);
    const queuePersonal = rows => {
      respond({ guid: 'personal' }, '/api/ab/personal');
      respond({ data: rows, total: rows.length }, '/api/ab/peers?current=1&pageSize=100&ab=personal');
    };
    const initial = calls.length;
    await dial(undefined, 'typed-or-stored'); await dial(undefined, '', '192.0.2.9:21118');
    assert.equal(calls.length, initial); assert.equal(dials[0][1], 'typed-or-stored');
    assert(!dials[0][11] && !dials[1][11]);
    queuePersonal([{ id, hash }]); await dial();
    assert.equal(dials.at(-1)[11].kind, 1); assert.equal(dials.at(-1)[11].value, hash);
    assert.equal(dials.at(-1)[1], ''); assert(gate.verifiedIdOnly);
    gate.observeSession(2); assert(!gate.addressBookCredential);
    await dial(book); assert.equal(calls.length, initial + 2, 'warm personal hit skips repeated requests');
    gate.observeSession(5); assert(!draft.personalHash);
    queuePersonal([{ id }]); await dial(book);
    assert.equal(dials.at(-1)[11], undefined); assert(gate.verifiedIdOnly);
    assert.equal(dials.at(-1)[5], false, 'no insecure fallback for an explicit book without a password');
    queuePersonal([]); await dial(); assert.equal(dials.at(-1)[11], undefined);
    assert(dials.every(args => args[12] === ''), 'address book and normal dials have no route reference');
    const count = dials.length;
    queuePersonal([]); await assert.rejects(dial(book), /不可用/);
    queuePersonal([{ id, same_server: false, hash }]); await assert.rejects(dial(), /不属于/);
    queuePersonal([{ id, hash: 'invalid' }]); await assert.rejects(dial(), /没有可用/);
    respond({}, '/api/ab/personal', 403); await assert.rejects(dial(), e => e.kind === 'permission_denied');
    assert.equal(dials.length, count);
    const beforeJoin = calls.length;
    queuePersonal([{ id, hash }]);
    const both = await Promise.all([draft.personalCredential(id), draft.personalCredential(id)]);
    assert.equal(calls.length, beforeJoin + 2); assert(both.every(x => x.value === hash));
    draft.personalHash.created -= 15001;
    queuePersonal([{ id, hash }]); await dial(); assert.equal(calls.length, beforeJoin + 4);
    respond({}, '/api/ab/peers?current=1&pageSize=100&ab=personal', 403);
    await assert.rejects(draft.browsePeers(book), /权限/); assert(!draft.personalHash);
    queuePersonal([{ id, hash }]); await dial();
    const snapshot = JSON.stringify([...options.entries()]) + JSON.stringify(stored) + JSON.stringify(diagnostics);
    assert(!snapshot.includes(hash) && !snapshot.includes('typed-or-stored'));
    options.set('key', 'new-key'); draft.onNetworkChanged();
    assert(!draft.personalHash); assert.equal(transportContext, '');
    assert.equal(draft.connectionAuthorizationState(), 'changed');
    assert.equal(await draft.personalCredential(id), undefined);
    options.set('key', key); draft.onNetworkChanged();
    queuePersonal([{ id, hash }]); await dial();
    respond({}, '/api/ab/personal', 401);
    await assert.rejects(draft.personalCredential('888002'), /过期/);
    assert(!draft.isLoggedIn() && !draft.personalHash); assert.equal(transportContext, '');
    assert.equal(pending.length, 0);
    console.log('PASS real login and connection gates, password priority, personal-only cache and protected empty challenge');
  }
  assert.equal(pending.length, 0);
  await checkDeviceIdentity();
  await checkSctgWebIdentity();
  await checkWebIdentityScope();
  await checkWebEnvelopes();
  await checkWebHandoff();
  await checkWebHandoff(true);
  await checkWebQueryEncoding();
  await checkWebProxy();
  assert.equal(pending.length, 0);
  console.log('PASS official/third-party API login, 2FA, legacy/shared/pagination, HTTPS, redirects, tokens, cancellation and safe import');
})().catch(error => { console.error(error); process.exitCode = 1; });
