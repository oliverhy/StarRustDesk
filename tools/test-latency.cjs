'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const net = require('node:net');
const crypto = require('node:crypto');
const ts = require(process.env.TYPESCRIPT_PATH ||
  'C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const read = f => fs.readFileSync('entry/src/main/ets/' + f + '.ets', 'utf8').replace(/^import .*$/gm, '');
const service = read('service/ConnectionService');
const page = read('pages/ConnectionPage');
const remote = read('pages/RemotePage');
const cut = (source, start, end) => {
  const a = source.indexOf(start), b = source.indexOf(end, a + 1);
  assert.ok(a >= 0 && b > a, start);
  return source.slice(a, b);
};
const program = [
  read('model/EndpointTarget'), read('model/SavedConnectionEditing'), read('service/PeerLatency'),
  read('service/EndpointLatency'), read('service/PeerPreflight'),
  cut(read('widget/SavedQuickCheck'), 'const PUBLIC_BOOTSTRAP:', '  @Builder') + '}',
  cut(read('widget/SavedLatencyDialog'), '@CustomDialog', '  build()') + '}',
  cut(read('widget/RelayProfileManager'), '@Component', '  @Builder') + '}',
  'export class ConnectionService {' + cut(service, '  private static resetLatency()', '  static getConnectionStatus()') + '}',
  'export class Home {' + cut(page, '  private quickSnapshot(', '  private latencySubject:') +
    cut(page, '  private latencyItem(', '  private connectionEditorController:') +
    cut(page, '  connectSavedConnection(', '  savedConnectionForPassword()') + '}'
].join('\n').replace(/^@(?:Component|CustomDialog)$/gm, '')
  .replace(/@StorageLink\('[^']+'\)|@State\s/g, '').replace(/export struct /g, 'export class ');
const js = ts.transpileModule(program, {
  compilerOptions: { target: ts.ScriptTarget.ES2021, module: ts.ModuleKind.CommonJS }
}).outputText;
const tick = () => new Promise(r => setImmediate(r));
function setup(inject = {}) {
  const context = {
    exports: {}, setTimeout, clearTimeout, url: { URL }, ConnectionStatus:{DISCONNECTED:0, FAILED:3},
    PEER_STATE_ONLINE:1, PEER_STATE_OFFLINE:2,
    util: { TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value); } } },
    systemDateTime: { getUptime: () => Math.floor(performance.now()), TimeType: { STARTUP: 0 } },
    cryptoFramework: { createMd() {
      const h = crypto.createHash('sha256');
      return { updateSync({data}) { h.update(data); }, digestSync() { return { data: h.digest() }; } };
    } },
    RelayProfileStore: class {}, ServerConfigModel: class {}, translate: s => s, ...inject
  };
  vm.runInNewContext(js, context);
  return context.exports;
}
const addr = v => v && [v.host, v.port, v.family];
test('saved target parsing follows RustDesk roles; never resolve an opaque ID', () => {
  const { endpointTarget: server, directDeviceTarget: device, ID_TCP_PORT, RELAY_TCP_PORT } = setup();
  assert.deepEqual(addr(server('Hub.Example', ID_TCP_PORT)), ['hub.example', 21116, 0]);
  assert.deepEqual(addr(server('Hub.Example', RELAY_TCP_PORT)), ['hub.example', 21117, 0]);
  assert.deepEqual(addr(device('192.0.2.5')), ['192.0.2.5', 21118, 1]);
  assert.deepEqual(addr(device('my.example:32118')), ['my.example', 32118, 0]);
  assert.deepEqual(addr(device('2001:db8::1234')), ['2001:db8::1234', 21118, 2]);
  assert.deepEqual(addr(device('[2001:db8::2]:23456')), ['2001:db8::2', 23456, 2]);
  for (const id of ['123456789', 'name', 'example.com', '123:456', 'bad_host:1234', 'a:0', '10.0.0.256',
    '10.0.0.01', '[::1]:99999', 'https://host:8080', 'host:21117?a=b', 'host:123@site', 'id/r']) {
    assert.equal(device(id), undefined, id);
  }
});

test('real local TCP handshake, no payload, socket released on success and refusal', {timeout: 6000}, async t => {
  let connections = 0, closed = 0, bytes = 0, resolveEnd;
  const done = new Promise(resolve => { resolveEnd = resolve; });
  const srv = net.createServer(s => {
    connections++;
    s.on('data', b => { bytes += b.length; });
    s.on('end', resolveEnd);
  });
  t.after(() => { if (srv.listening) srv.close(); });
  await new Promise((resolve, reject) => srv.once('error', reject).listen(0, '127.0.0.1', resolve));
  const { EndpointLatency, directDeviceTarget } = setup({ socket: { constructTCPSocketInstance() {
    const s = new net.Socket();
    return {
      connect: ({address}) => new Promise((ok, fail) => {
        s.once('error', fail);
        s.connect(address.port, address.address, ok);
      }),
      close: async () => { closed++; s.destroy(); }
    };
  } } });
  const target = directDeviceTarget('127.0.0.1:' + srv.address().port);
  const probe = new EndpointLatency();
  const results = [];
  await probe.run([target, target], (_k, timing) => results.push(timing));
  assert.equal(results.length, 1);
  assert.equal(results[0].error, '');
  assert.ok(results[0].ms >= 0);
  await done;
  assert.equal(bytes, 0);
  assert.equal(connections, 1);
  assert.equal(closed, 1);
  await new Promise(resolve => srv.close(resolve));
  await probe.run([target], (_k, timing) => results.push(timing));
  assert.equal(results[1].error, '无法连接');
  assert.equal(results[1].ms, -1);
  assert.equal(closed, 2);
});

test('report successful TCP attempt only; never include DNS or a failed address', async () => {
  let ms = 1;
  const dialed = [], results = [];
  const {EndpointLatency, directDeviceTarget, timingText} = setup({
    systemDateTime: {getUptime: () => ms, TimeType: {STARTUP: 0}},
    connection: {getAddressesByName: async host => {
      ms += 60;
      if (host === 'missing.example') throw new Error('sensitive DNS details');
      return [{address:'2001:db8::1'}, {address:'2001:db8::4'}, {address:'192.0.2.10'}];
    }},
    socket: {constructTCPSocketInstance: () => ({
      connect: async ({address}) => {
        dialed.push([address.address, address.family, address.port]);
        if (address.family === 2) {ms += 130; throw new Error('sensitive network details');}
        ms += 12;
      }, close: async () => {}
    })}
  });
  const run = new EndpointLatency();
  const report = (_k,timing) => results.push(timingText(timing));
  await run.run([directDeviceTarget('dual.example:8888')], report);
  await run.run([directDeviceTarget('missing.example:1111')], report);
  assert.deepEqual(dialed, [['2001:db8::1', 2, 8888], ['192.0.2.10', 1, 8888]]);
  assert.deepEqual(results, ['12 ms', '解析失败']);
  assert.equal(timingText({ms:0,error:''}), '<1 ms');
});

test('cancel disposes in-flight sockets, stops queued work and ignores late completions', async () => {
  const pending = [], results = [];
  let closed = 0;
  const {EndpointLatency, directDeviceTarget} = setup({
    socket: {constructTCPSocketInstance: () => ({
      connect: () => new Promise(resolve => pending.push(resolve)), close: async () => { closed++; }
    })}
  });
  const run = new EndpointLatency();
  const targets = Array.from({length:10}, (_,i) => directDeviceTarget('192.0.2.' + (i+1)));
  const old = run.run(targets, k => results.push(k));
  await tick();
  assert.equal(pending.length, 3);
  run.stop();
  await old;
  assert.equal(closed, 3);
  assert.equal(pending.length, 3);
  const next = run.run([targets[6]], k => results.push(k));
  await tick();
  pending.forEach(f => f());
  await next;
  assert.deepEqual(results, ['192.0.2.7|21118']);
  assert.equal(closed, 4);
});

test('DNS and TCP deadline release workers, cancelled lookup never initiates a connection', async () => {
  let resolveLookup, opens=0, closes=0;
  const {EndpointLatency, directDeviceTarget} = setup({
    setTimeout: cb => setTimeout(cb, 12),
    connection: {getAddressesByName: () => new Promise(ok => {resolveLookup=ok;})},
    socket: {constructTCPSocketInstance: () => ({
      connect: () => { opens++; return new Promise(() => {}); }, close: async () => {closes++;}
    })}
  });
  const runner = new EndpointLatency();
  const results = [];
  await runner.run([directDeviceTarget('a.test:123'), directDeviceTarget('192.0.2.1')], (_k,v) => results.push(v.error));
  assert.deepEqual(results, ['测试超时', '测试超时']);
  const job = runner.run([directDeviceTarget('b.test:456')], () => assert.fail('after cancellation'));
  runner.stop();
  resolveLookup([{address:'192.0.2.2'}]);
  await job;
  assert.equal(opens, 1);
  assert.equal(closes, 1);
});

test('recent RTT: authenticated session only; finite freshness, distinct peer, relay and server scopes', () => {
  let now = 1200000, route = 1;
  const {PeerLatency, SavedConnectionEditing, ConnectionService: Service} = setup({
    RustDeskNapi: { getOption: k => k === 'key' ? 'key-1' : '' },
    Date: {now: () => now}
  });
  const scope = SavedConnectionEditing.network('id.test','key-1');
  const key = PeerLatency.key('123', scope, 'relay.test');
  const get = () => PeerLatency.latest(key);
  Service.resetLatency();
  Object.assign(Service, {sessionSettings:'before',authNetworkSnapshot:()=>'before',
    retryRendezvous:'id.test',retryRelay:'relay.test',retryPeer:'123',getConnectionRoute:()=>route});
  Service.observeLatency(1, 1, 42);
  assert.equal(get(), undefined, 'no login');
  Service.sessionAuthenticated = true;
  Service.observeLatency(1, 0, 42);
  Service.observeLatency(1, 1, 0);
  assert.equal(get(), undefined, 'no sample');
  Service.observeLatency(1, 1, 42);
  assert.deepEqual([get().ms,get().route,get().at], [42,1,now]);
  now++;
  Service.observeLatency(1, 1, 57);
  assert.equal(get().ms, 42, 'repeated sample');
  assert.equal(get().at, now-1, 'a stale sample cannot look fresh');
  route = 2;
  Service.observeLatency(1, 2, 60);
  assert.deepEqual([get().ms,get().route], [60,2]);
  assert.equal(PeerLatency.latest(PeerLatency.key('123', scope, 'relay-2.test')), undefined);
  assert.equal(PeerLatency.latest(PeerLatency.key('123', SavedConnectionEditing.network('id.test','other'), 'relay.test')), undefined);
  assert.equal(PeerLatency.latest(PeerLatency.key('456', scope, 'relay.test')), undefined);
  Service.resetLatency();
  Service.sessionSettings = 'changed';
  Service.observeLatency(2, 1, 44);
  assert.equal(get().ms,60,'scope mismatch');
  now += 1800000;
  assert.equal(get(),undefined);
  for (let i=0;i<80;i++) PeerLatency.record(String(i),1,1);
  assert.equal(PeerLatency.latest('0'),undefined);
  assert.equal(PeerLatency.latest('79').ms,1);
});

test('profile selection tests ID and relay separately; no implicit relay, no live config mutation', async () => {
  const dialed = [];
  const {RelayProfileManager} = setup({
    connection: {getAddressesByName: async host => [{address: host === 'hub.test' ? '192.0.2.10' : '192.0.2.20'}]},
    socket: {constructTCPSocketInstance: () => ({
      connect: async ({address}) => { dialed.push(address.address+':'+address.port); }, close: async () => {}
    })}
  });
  const mgr = new RelayProfileManager();
  mgr.profiles = [
    {full:true,idServer:'hub.test',relayServer:'relay.test',apiServer:'https://api.test',serverKey:'ignored'},
    {full:false,idServer:'',relayServer:'relay.test:21117'},
    {full:true,idServer:'hub.test:21120',relayServer:''}
  ];
  const baseline = JSON.stringify(mgr.profiles);
  await mgr.testProfiles(-1);
  assert.deepEqual(dialed.sort(), ['192.0.2.10:21116','192.0.2.10:21120','192.0.2.20:21117']);
  assert.equal(mgr.timings.length,3);
  assert.match(mgr.result('hub.test',21116), /ms/);
  assert.match(mgr.result('relay.test',21117), /ms/);
  assert.equal(mgr.result('',21117), '');
  assert.equal(mgr.testing,false);
  dialed.length=0;
  await mgr.testProfiles(2);
  assert.deepEqual(dialed,['192.0.2.10:21120']);
  assert.equal(mgr.timings.length,3);
  assert.equal(JSON.stringify(mgr.profiles),baseline);
});

test('ID and linked address never dial a port; device test follows normal saved connection and validation', async () => {
  let probes = 0, opened=0;
  const {SavedLatencyDialog,Home,SavedConnectionEditing} = setup({
    RustDeskNapi: {getOption:()=>''},
    socket: {constructTCPSocketInstance: () => {probes++;throw new Error('no probe for IDs');}}
  });
  const scope = SavedConnectionEditing.network('host.test','key');
  const item = {id:'row',name:'test',serverScope:scope,remoteId:'192.0.2.1',linkedDeviceId:'123',password:'not-exposed'};
  const home = new Home();
  Object.assign(home,{homeTabActive:true,savePageActive:true,serverConfigVersion:4,savedConnections:[item],
    latencyDialog:{open:()=>opened++},savedConnectionsCurrent:()=>true,currentConnectionScope:()=>scope,
    ensureSavedNetwork:row=>row.serverScope===scope});
  home.showDeviceLatency(item);
  assert.equal(opened,1);
  const subject = home.latencySubject;
  assert.equal(Object.hasOwn(subject,'password'),false);
  const dialog = new SavedLatencyDialog();
  dialog.current = () => true;
  dialog.subject = subject;
  dialog.aboutToAppear();
  dialog.subject = {...subject,remoteId:'123',linkedDeviceId:undefined};
  dialog.testPort();
  await tick();
  assert.equal(probes,0);
  assert.equal(home.latencyItem(subject),item);
  let request;
  home.onConnect = (fileOnly,r) => {assert.equal(fileOnly,false);request=r;};
  home.requestForSavedConnection = row => ({savedId:row.id});
  home.connectSavedConnection(item,false,true);
  assert.equal(request.measureLatency,true);
  assert.equal(request.savedId,'row');
  home.serverConfigVersion++;
  assert.equal(home.latencyItem(subject),undefined);
  home.serverConfigVersion--;
  item.linkedDeviceId='456';
  assert.equal(home.latencyItem(subject),undefined);
  assert.match(page,/ConnectionService\.latencyMonitorRequested = request\.measureLatency === true/);
  assert.match(remote,/if \(ConnectionService\.latencyMonitorRequested\) \{\s*this\.showQualityMonitor = true/);
});

test('direct address dialog retests only on demand and stops as soon as it closes', async () => {
  let count=0,closed=0;
  const {SavedLatencyDialog} = setup({socket:{constructTCPSocketInstance: () => ({
    connect: async ({address}) => {
      assert.equal(address.port, 24444);
      if (++count === 2) await new Promise(() => {});
    },
    close: async () => { closed++; }
  })}});
  const dlg = new SavedLatencyDialog();
  dlg.subject={remoteId:'192.0.2.2:24444',key:'local'};
  dlg.current=()=>true;
  dlg.aboutToAppear();
  await tick();
  assert.equal(dlg.testing,false);
  assert.match(dlg.detail,/ms$/);
  dlg.testPort();
  dlg.testPort();
  await tick();
  assert.equal(count,2);
  assert.equal(dlg.testing,true);
  dlg.aboutToDisappear();
  await tick();
  assert.equal(closed,2);
  assert.equal(dlg.detail,'测试中…', 'no late callback after the component disappears');
});

test('stop during a batch, then retest a single profile without stale writes from the old batch', async () => {
  let late;
  const {RelayProfileManager} = setup({
    socket:{constructTCPSocketInstance: () => ({
      connect: ({address})=> address.port===9999 ? new Promise(r=>{late=r;}) : Promise.resolve(),
      close: async () => {}
    })}
  });
  const mgr = new RelayProfileManager();
  mgr.profiles=[{full:false,relayServer:'192.0.2.1:9999'}, {full:false,relayServer:'192.0.2.2'}];
  const batch = mgr.testProfiles(-1);
  await tick();
  assert.equal(mgr.testing,true);
  assert.match(mgr.result('192.0.2.1:9999',21117),/测试中/);
  assert.match(mgr.result('192.0.2.2',21117),/ms/);
  mgr.stopTesting();
  assert.equal(mgr.result('192.0.2.1:9999',21117),'');
  await mgr.testProfiles(1);
  late();
  await batch;
  assert.equal(mgr.testing,false);
  assert.equal(mgr.timings.length,1);
  assert.match(mgr.result('192.0.2.2',21117),/ms/);
  mgr.store.save = () => '';
  mgr.commit([mgr.profiles[0]]);
  assert.equal(mgr.timings.length,0);
});

function preflightFixture(overrides = {}) {
  const requests=[], stopped=[];
  const api = {sessionRevision: () => 8, prepareConnection: async()=>{}, connectionAuthorizationState: () => 'ready'};
  const native = {
    getOption(key){return ({ 'custom-rendezvous-server':'id.test',key:'public-key','relay-server':'relay.test' })[key]||''},
    getConnectionStatus:()=>0,
    peerPreflight:async(id,json)=>{requests.push(JSON.parse(json));return JSON.stringify({route:2,ms:56,reason:'ok'})},
    cancelPeerPreflight:id=>stopped.push(id), ...overrides
  };
  return {...setup({RustDeskNapi:native,AccountSession:{getApi:()=>api}}),requests,stopped,api,native};
}

test('opening a saved ID is passive; an explicit probe only passes the linked ID, never logs in or poisons history', async()=>{
  const {SavedLatencyDialog,PeerLatency,requests,stopped}=preflightFixture();
  const dialog=new SavedLatencyDialog();
  dialog.current=()=>true;
  dialog.subject={remoteId:'192.0.2.1',linkedDeviceId:'123456789',key:'recent',relayOnly:true,password:'not-sent'};
  dialog.connect=()=>assert.fail('must not log in');
  PeerLatency.record('recent',1,9);
  dialog.aboutToAppear();
  assert.equal(requests.length,0);
  await Promise.all([dialog.measure(),dialog.measure()]);
  assert.deepEqual(requests,[{peer:'123456789',server:'id.test',key:'public-key',relay_only:true,account_required:true}]);
  assert.equal(dialog.report,'56 ms · 中继');
  assert.equal(PeerLatency.latest('recent').ms,9);
  assert.equal(dialog.probing,false);
  assert.equal(stopped.length,1);
});

test('stale authorization, dismissal and queued cancellation cannot start a later measurement',async()=>{
  const {PeerPreflight,api,native,requests}=preflightFixture();
  const job=new PeerPreflight();
  let ready;
  api.prepareConnection=()=>new Promise(resolve=>{ready=resolve});
  const old=job.run('1234',false,()=>true);
  job.stop();
  assert.equal((await old).reason,'cancelled');
  ready(); await tick();
  assert.equal(requests.length,0);
  api.prepareConnection=async()=>{};
  api.connectionAuthorizationState=()=> 'rejected';
  assert.equal((await job.run('1234',false,()=>true)).reason,'account');
  native.getConnectionStatus=()=>1;
  assert.equal((await job.run('1234',false,()=>true)).reason,'busy');
  native.getConnectionStatus=()=>0;
  for (const id of ['127.0.0.1','[::1]:21118','x:555','123@other','id/r','']) {
    assert.equal((await job.run(id,false,()=>true)).reason,'cancelled');
  }
  assert.equal(requests.length,0);
});

test('old jobs, forced relay mismatches and invalid latency do not produce positive UI readings',async()=>{
  const {SavedLatencyDialog,PeerPreflight,api,native,stopped}=preflightFixture();
  const dialog=new SavedLatencyDialog();
  dialog.current=()=>true;
  dialog.subject={remoteId:'123456789',key:'latest'};
  let late;
  native.peerPreflight=()=>new Promise(resolve=>{late=resolve});
  const value=dialog.measure();
  await tick();
  dialog.aboutToDisappear();
  await value;
  late(JSON.stringify({ms:100,route:2,reason:'ok'}));
  await tick();
  assert.equal(dialog.report,'');
  assert.equal(stopped.length,1);
  native.peerPreflight=async()=>JSON.stringify({ms:12,route:1,reason:'ok'});
  const job=new PeerPreflight();
  assert.equal((await job.run('id',true,()=>true)).reason,'invalid');
  for(const ms of [0, 2.5, -1, 3601]) {
    native.peerPreflight=async()=>JSON.stringify({ms,route:1,reason:'ok'});
    assert.equal((await job.run('id',false,()=>true)).reason,'invalid');
  }
  native.peerPreflight=async()=>{api.sessionRevision=()=>9;return JSON.stringify({route:1,ms:23,reason:'ok'})};
  assert.equal((await job.run('id',false,()=>true)).reason,'cancelled');
});

test('quick check reports each endpoint as it settles and resets both on retry', async () => {
  const pending = new Map();
  let now = 100;
  const { SavedQuickCheck } = setup({
    systemDateTime: { getUptime: () => now, TimeType: { STARTUP: 0 } },
    socket: { constructTCPSocketInstance: () => ({
      connect: ({ address }) => new Promise((resolve, reject) => {
        pending.set(address.port, { resolve, reject });
      }),
      close: async () => {}
    }) }
  });
  const dialog = new SavedQuickCheck();
  dialog.snapshot = () => ({ server: '192.0.2.1', relay: '192.0.2.1', rows: [], enabled: false, pending: false });
  const state = () => [dialog.server, dialog.relay, dialog.running];
  const first = dialog.start();
  await tick();
  now += 12;
  pending.get(21116).resolve();
  await tick();
  assert.deepEqual(state(), ['12 ms', '测试中…', true]);
  pending.get(21117).reject(new Error('refused'));
  await first;
  assert.deepEqual(state(), ['12 ms', '无法连接', false]);

  pending.clear();
  const retry = dialog.start();
  await tick();
  assert.deepEqual(state(), ['测试中…', '测试中…', true]);
  now += 42;
  pending.get(21117).resolve();
  await tick();
  assert.deepEqual(state(), ['测试中…', '42 ms', true]);
  now += 4000;
  pending.get(21116).resolve();
  await retry;
  assert.deepEqual(state(), ['测试超时', '42 ms', false]);
});

test('quick check excludes foreign networks and IPs, honors privacy and never dials a saved peer',async()=>{
  const dialed=[];
  let refreshed=0;
  const {SavedQuickCheck,Home,PeerLatency,SavedConnectionEditing}=setup({
    RustDeskNapi:{getOption:k=> k==='relay-server'?'192.0.2.3':'192.0.2.4'},
    socket:{constructTCPSocketInstance:()=>({
      connect:async({address})=>{dialed.push(address.address+':'+address.port)},close:async()=>{}
    })}
  });
  const page=new Home();
  const scope=SavedConnectionEditing.network('192.0.2.4','key');
  const record={name:'local',remoteId:'111111',serverScope:scope,password:'never-read'};
  Object.assign(page,{savePageActive:true,homeTabActive:true,savedConnectionsCurrent:()=>true,
    currentConnectionScope:()=>scope,peerStateScope:scope,peerStateServer:'192.0.2.4',
    peerOnlineQueryEnabled:false,peerOnlineStates:{111111:1},peerOnlineQueryInFlight:false,
    savedConnections:[record,{...record,remoteId:'192.0.2.11:123'}, {...record,serverScope:'other'}],
    refreshSavedConnectionOnlineStates:()=>refreshed++,isDirectPeerEndpoint:id=>id.includes(':')});
  PeerLatency.record(PeerLatency.key(record.remoteId,scope,'192.0.2.3'),1,34);
  const dlg=new SavedQuickCheck();
  dlg.snapshot=refresh=>page.quickSnapshot(refresh);
  await dlg.start();
  assert.equal(dlg.queryEnabled,false);
  assert.equal(refreshed,0);
  assert.deepEqual(dialed.sort(),['192.0.2.3:21117','192.0.2.4:21116']);
  assert.equal(dlg.list.length,1);
  assert.equal(dlg.list[0].recent,'34 ms · 直连');
  assert.ok(!JSON.stringify(dlg.list).includes('never-read'));
  page.peerOnlineQueryEnabled=true;
  await dlg.start();
  assert.equal(refreshed,1);
  assert.equal(dlg.list[0].status,'在线');
  page.peerStateScope='wrong';
  assert.equal(page.quickSnapshot(true),undefined);
  assert.equal(refreshed,1);
});
