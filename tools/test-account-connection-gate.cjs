const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('C:/Program Files/Huawei/DevEco Studio/tools/ohpm/node_modules/typescript');
const source = fs.readFileSync(require('node:path').join(__dirname, '../entry/src/main/ets/service/ConnectionService.ets'), 'utf8');
const methods = source.slice(source.indexOf('  private static resetLatency()'), source.indexOf('  static observeLatency(')) +
  source.slice(source.indexOf('  static async connect('), source.indexOf('  static async recordNetworkSnapshot('));
const recovery = source.slice(source.indexOf('  private static restartConnection('), source.indexOf('  static retryUnstableGameUdp('));
const plaintext = source.slice(source.indexOf('  static canRetryWithoutEncryption('), source.indexOf('  static isRememberedInsecureSession('));
const passwordMethods = source.slice(source.indexOf('  static peerPasswordAttempt('), source.indexOf('  static isRecoveryPending('));
const password = 'sensitive-password-value';
const options = new Map(); let calls = 0, wait, status = 0, revision = 1;
const dialed = [], submitted = [], saved = [];
const statuses = { DISCONNECTED: 0, CONNECTING: 1, CONNECTED: 2, FAILED: 3, WAITING_2FA: 4, WAITING_PASSWORD: 5, WAITING_PEER_APPROVAL: 6 };
const diagnostics = [];
let acceptedSubmission = false;
const native = { getOption: k => options.get(k) || '', setPerformancePreset: () => {},
  setGameMode: () => {}, setHighPerformance: () => {},
  appendDiagnosticLog: (component, message) => diagnostics.push(message),
  getConnectionStatus: () => status, getConnectionTransport: () => 1,
  peerPasswordAccepted: () => acceptedSubmission,
  submitPeerPassword: candidate => { submitted.push(candidate); status = statuses.CONNECTING; return 0; },
  connect: (_peer, pass) => { dialed.push(pass); calls++; return 0; },
  connectWithServer: (_peer, pass) => { dialed.push(pass); calls++; return 0; } };
const context = { RustDeskNapi: native, ConnectionStatus: statuses, ApiFailure: Error,
  RemotePeerPreferences: class { get() { return ''; } dispose() {} },
  RemoteSessionBackgroundTask: { syncForConnectionStatus: () => {} },
  AccountSession: { getApi: () => ({ sessionRevision: () => revision, personalCredential: async () => undefined,
    prepareConnection: async () => { if (wait) await wait; } }) } };
vm.createContext(context);
vm.runInContext(ts.transpileModule(`class ConnectionService { ${methods} ${passwordMethods} ${recovery} ${plaintext} }
  globalThis.Service = ConnectionService;`, { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText, context);
const S = context.Service;
S.preparationGeneration = 0; S.resetTransientInputState = () => {}; S.recordNetworkSnapshot = () => {};
S.cancelRecovery = () => {};
S.isReconnecting = () => false;
S.isDirectAddress = peer => peer.includes(':') || /^(\d+\.){3}\d+$/.test(peer);
(async () => {
  let release; wait = new Promise(resolve => { release = resolve; });
  const first = S.connect('123', password); assert.equal(calls, 0); release(); await first; assert.equal(calls, 1);
  wait = new Promise(resolve => { release = resolve; });
  const canceled = S.connect('123', password); S.cancelPendingConnection(); release();
  await assert.rejects(canceled, /取消/); assert.equal(calls, 1);
  wait = new Promise(resolve => { release = resolve; });
  const changed = S.connect('123', password); options.set('custom-rendezvous-server', 'new.test'); release();
  await assert.rejects(changed, /配置/); assert.equal(calls, 1);
  wait = Promise.reject(Error('auth unavailable')); wait.catch(() => {});
  await assert.rejects(S.connect('123', password), /auth/); assert.equal(calls, 1);
  await S.connect('192.0.2.1', password); assert.equal(calls, 2, 'direct IP does not require account network');
  wait = undefined;
  await S.connect('123', '', 'smooth', false, undefined, '', false, undefined, 'normal', async value => { saved.push(value); });
  assert.equal(calls, 3);
  assert.equal(S.shouldRememberPeerPassword(), false);
  assert.equal(dialed.at(-1), '', 'authorize even when no device password is stored');
  assert.equal(S.peerPasswordAttempt(), -1);
  assert.notEqual(S.submitPeerPassword(password, true, S.preparationGeneration), 0);
  status = statuses.WAITING_PEER_APPROVAL;
  assert.notEqual(S.submitPeerPassword(password, true, S.preparationGeneration), 0);
  status = statuses.WAITING_PASSWORD;
  assert.notEqual(S.submitPeerPassword(password, true, S.peerPasswordAttempt() - 1), 0);
  revision++;
  assert.notEqual(S.submitPeerPassword(password, true, S.peerPasswordAttempt()), 0);
  revision--;
  const rejected = 'sensitive-rejected-value';
  assert.equal(S.submitPeerPassword(rejected, true, S.peerPasswordAttempt()), 0);
  status = statuses.WAITING_PASSWORD;
  S.observeSession(status);
  assert.deepEqual(saved, []);
  assert.equal(S.shouldRememberPeerPassword(), true, 'keep explicit choice during this retry');
  assert.equal(S.submitPeerPassword(password, true, S.peerPasswordAttempt()), 0);
  status = statuses.WAITING_2FA;
  S.observeSession(status);
  assert.deepEqual(saved, [], 'device password is not saved before second factor completes');
  acceptedSubmission = true;
  status = statuses.CONNECTED;
  S.observeSession(status);
  S.observeSession(status);
  assert.deepEqual(submitted, [rejected, password]);
  assert.deepEqual(saved, [password]);
  assert.equal(calls, 3, 'password submissions must not dial a new connection');
  const store = async value => { saved.push(value); };
  acceptedSubmission = false;
  await S.connect('123', rejected, 'smooth', false, undefined, '', false, undefined, 'normal', store, true);
  status = statuses.WAITING_PASSWORD;
  S.observeSession(status);
  assert.equal(S.shouldRememberPeerPassword(), true, 'a rejected saved password defaults to update');
  assert.equal(S.retryPassword, '', 'never automatically retry the rejected credential');
  assert.equal(S.submitPeerPassword('012340', false, S.peerPasswordAttempt()), 0);
  status = statuses.WAITING_PASSWORD;
  S.observeSession(status);
  assert.equal(S.shouldRememberPeerPassword(), false, 'opt-out survives re-prompt');
  assert.equal(S.submitPeerPassword('001234', true, S.peerPasswordAttempt()), 0);
  // Rejection and remote click can both arrive in the gap between UI polls.
  status = statuses.CONNECTED;
  S.observeSession(status);
  assert.deepEqual(saved, [password]);
  assert.equal(S.retryPassword, '');
  await S.connect('456', '', 'smooth', false, undefined, '', false, undefined, 'normal', store);
  assert.equal(S.shouldRememberPeerPassword(), false, 'other devices do not inherit a choice');
  status = statuses.WAITING_PASSWORD;
  S.observeSession(status);
  status = statuses.CONNECTED;
  S.observeSession(status);
  assert.deepEqual(saved, [password], 'remote approval without a submission never saves');
  await S.connect('123', rejected, 'smooth', false, undefined, '', false, undefined, 'normal', store, true);
  status = statuses.WAITING_PASSWORD;
  S.observeSession(status);
  assert.equal(S.submitPeerPassword('000712', S.shouldRememberPeerPassword(), S.peerPasswordAttempt()), 0);
  acceptedSubmission = true;
  status = statuses.CONNECTED;
  S.observeSession(status);
  assert.deepEqual(saved, [password, '000712'], 'replacement retains leading zeroes');
  await S.connect('456', '', 'smooth', false, undefined, '', false, undefined, 'normal', store);
  status = statuses.WAITING_PASSWORD;
  assert.equal(S.submitPeerPassword(password, false, S.peerPasswordAttempt()), 0);
  status = statuses.CONNECTED;
  S.observeSession(status);
  assert.deepEqual(saved, [password, '000712'], 'unchecked means session only');
  let stops = 0;
  const initial = calls;
  const pc = (peer, releaseHost, files=false) => S.connect(peer, password, 'smooth', files,
    {lockAfterDisconnect:true,privacyMode:true,autoUnlock:true}, 'unused', false, undefined, 'normal',
    undefined, false, true, true, releaseHost);
  const ready = () => { ++stops; return true; };
  wait = Promise.reject(Error('auth unavailable')); wait.catch(() => {});
  await assert.rejects(pc('456', ready), /auth unavailable/);
  wait = new Promise(resolve => { release = resolve; });
  const replaced = pc('456', ready); options.set('relay-server','replacement.test'); release();
  await assert.rejects(replaced, /配置/);
  await assert.rejects(pc('192.0.2.1', ready), /中继/);
  await assert.rejects(pc('456', ready, true), /仅观看/);
  await assert.rejects(pc('456', () => false), /被控状态/);
  assert.equal(stops,0); assert.equal(calls,initial);
  await pc('456',ready);
  assert.equal(calls,initial+1);assert.equal(stops,1);
  assert.equal(native.pcObserver,true); assert.equal(S.pcRelayLocked,true);
  assert(!S.retryOsPassword && !S.retrySecurity.autoUnlock && !S.retrySecurity.privacyMode && !S.retrySecurity.lockAfterDisconnect);
  const retryCalls = [];
  native.getConnectionRoute = () => 2;
  native.getLastConnectionError = () => 'synthetic';
  context.insecureReasonForError = () => 1;
  native.disconnect = () => {};
  S.releaseModifiers = () => {};
  const previous = native.connectWithServer;
  native.connectWithServer = (...params) => {
    retryCalls.push([params[4], params[5], native.pcObserver, params[8]]);
    return 0;
  };
  status = statuses.FAILED;
  assert.equal(S.canRetryWithoutEncryption(),false);
  assert.equal(S.restartConnection(false,'test_retry',1,1),true);
  assert.deepEqual(retryCalls, [[true,false,true,'']]);
  native.connectWithServer = previous;
  await S.connect('456',password);
  assert.equal(native.pcObserver,false);assert.equal(S.pcRelayLocked,false);
  // A fresh cross-server login must not turn an empty password into an
  // automatic personal address-book lookup, even on retry.
  let prepared=0,lookups=0;
  const api=context.AccountSession.getApi();
  api.prepareConnection=async()=>{prepared++};
  api.personalCredential=async()=>{lookups++;return undefined};
  context.AccountSession.getApi=()=>api;
  context.SavedConnectionEditing={validDeviceId:id=>/^[A-Za-z0-9_-]+$/.test(id)};
  const cleanDial=(id='456',pw='',book=undefined,before=()=>true)=>
    S.connect(id,pw,'smooth',false,undefined,'',false,book,'fresh',store,false,false,false,before);
  const prior=calls;
  await assert.rejects(cleanDial('192.0.2.1'),/无效/);
  await assert.rejects(cleanDial('456',password),/Unexpected/);
  await assert.rejects(cleanDial('456','',{}),/Unexpected/);
  assert.equal(prepared,0);assert.equal(calls,prior);
  await assert.rejects(cleanDial('456','',undefined,()=>false),/状态已变化/);
  assert.equal(prepared,1);assert.equal(calls,prior);
  await cleanDial();
  assert.equal(prepared,2);assert.equal(lookups,0);assert.equal(calls,prior+1);
  assert.equal(dialed.at(-1),'');assert.equal(S.verifiedIdOnly,true);assert.equal(S.canRetryWithoutEncryption(),false);
  assert.equal(S.retryPersonal,false);assert.equal(S.retryAddressBook,undefined);
  assert.equal(S.shouldRememberPeerPassword(),false);
  await S.connect('456','');
  assert.equal(lookups,1,'ordinary login still uses scoped credentials');assert.equal(S.verifiedIdOnly,false);
  const routeCalls=[], enrolled=[], proof='9'.repeat(64)
  options.set('custom-rendezvous-server','new.test')
  options.set('key','server-public-key')
  native.verifiedRouteProof=()=>proof
  native.connectWithServer=(...args)=>{routeCalls.push(args);return 0}
  const login=(mode,pw='',alias='')=>S.connect('456',pw,'smooth',false,undefined,'',false,undefined,
    mode,async(...data)=>{enrolled.push(data)},!!pw,false,false,undefined,alias)
  await login('normal',password)
  S.observeSession(statuses.WAITING_2FA);assert.equal(enrolled.length,0)
  S.observeSession(statuses.CONNECTED);S.observeSession(statuses.CONNECTED)
  assert.deepEqual(enrolled,[[password,proof,true]])
  await login('normal',password)
  S.observeSession(statuses.WAITING_PEER_APPROVAL);S.observeSession(statuses.CONNECTED)
  assert.equal(enrolled.length,1)
  await assert.rejects(login('normal','','asset-ref'),/Unexpected/)
  await assert.rejects(login('route',password,'asset-ref'),/Unexpected/)
  await login('fresh','','asset-ref')
  assert.equal(lookups,1);assert.equal(S.canRetryWithoutEncryption(),false)
  assert.equal(S.restartConnection(true,'test_retry',1,1),true)
  for(const args of routeCalls.slice(-2)){
    assert.equal(args[1],'');assert.equal(args[5],false);assert.equal(args[8],'');assert.equal(args[12],'asset-ref')
  }
  S.observeSession(statuses.WAITING_PASSWORD)
  assert.equal(S.routeAlias,'');assert.equal(S.shouldRememberPeerPassword(),false)
  api.personalCredential=async()=>({kind:1,value:'local-book'})
  api.addressBookScopeCurrent=()=>true
  await login('route','','asset-ref')
  assert.equal(routeCalls.at(-1)[11].value,'local-book');assert.equal(routeCalls.at(-1)[12],'')
  await login('normal',password)
  assert.equal(routeCalls.at(-1)[12],'')
  const log = diagnostics.join('\n');
  for (const secret of [proof,'asset-ref','local-book'])assert(!log.includes(secret))
  for (const secret of ['012340', '001234', '000712']) assert(!log.includes(secret));
  for (const event of ['gate_start', 'gate_ready', 'gate_cancelled', 'gate_failed', 'direct_ip=true', 'network_changed=true']) assert(log.includes(event));
  for (const secret of [password, rejected, 'new.test', '192.0.2.1', 'auth unavailable']) assert(!log.includes(secret));
  console.log('PASS account gate, direct IP, stale/password-only challenges, same-session retry, and post-2FA opt-in storage');
})().catch(e => { console.error(e); process.exitCode = 1; });
