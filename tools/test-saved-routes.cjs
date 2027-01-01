'use strict';
const fs = require('node:fs');
const vm = require('node:vm');
const crypto = require('node:crypto');
const assert = require('node:assert/strict');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH ||
  'C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const read = path => fs.readFileSync('entry/src/main/ets/' + path + '.ets', 'utf8')
  .replace(/\r\n/g, '\n').replace(/^import .*$/gm, '');
const page = read('pages/ConnectionPage');
const dialog = read('widget/ServerConfigDialog');
function method(name) {
  const start = page.search(new RegExp('^  (?:private )?' + name + '\\(', 'm'));
  const end = page.indexOf('\n  }', start);
  assert.ok(start >= 0 && end > start, name);
  return page.slice(start, end + 4);
}
const methods = ['indexSavedRoutes', 'routeMembers', 'routeLabel', 'recentRouteText', 'otherRouteAction', 'openRouteConfig',
  'refreshRouteDirectory', 'savedCardCount', 'pcSavedRows', 'groupSavedRows', 'matchesSavedConnectionSearch',
  'savedConnectionForPassword', 'connectionPasswordForUse', 'connectSavedConnection', 'ensureSavedNetwork', 'requestForSavedConnection',
  'connectionsForGroup', 'compareSavedConnections', 'compareSavedConnectionIds', 'savedConnectionOnlineRank'];
const source = [
  read('model/EndpointTarget'), read('model/ServerConfigModel'), read('model/RelayProfileModel'),
  read('model/SavedConnectionEditing'), read('model/SavedConnectionRoutes'), read('service/PeerLatency'),
  read('service/SavedRouteDirectory'), read('service/RelayProfileStore'),
  dialog.slice(0, dialog.indexOf('  build()')) +
    dialog.slice(dialog.indexOf('  saveConfig()'), dialog.indexOf('  async exportServerConfigToClipboard')) +
    dialog.slice(dialog.indexOf('  async importServerConfigFromClipboard'), dialog.indexOf('  @Builder\n  buildField')) + '}',
  'export class Home {\n' + methods.map(method).join('\n').replace('builder: ServerConfigDialog(', 'builder: (') + '\n}'
].join('\n').replace(/^@CustomDialog$/gm, '').replace(/@StorageLink\('[^']+'\)|@State\s/g, '')
  .replace(/export struct /g, 'export class ');
const js = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2021, module: ts.ModuleKind.CommonJS }
}).outputText;

const library = 'local-relay-profiles-v1';
const options = ['custom-rendezvous-server', 'relay-server', 'api-server', 'key'];
function setup() {
  const state = { commits: 0, digests: 0, values: new Map(), now: 100000000 };
  const env = {
    exports: {}, url: { URL }, translate: s => s,
    PEER_STATE_ONLINE: 1, PEER_STATE_OFFLINE: 2, PEER_STATE_CHECKING: 0,
    ConnectionStatus: { DISCONNECTED:0, FAILED:3 },
    RemoteSecurityStore: { options:id=>({ autoUnlock:id === 'row-0' }) },
    Date: class extends Date { static now() { return state.now; } },
    util: { TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s); } } },
    cryptoFramework: { createMd() {
      state.digests++;
      const hash = crypto.createHash('sha256');
      return { updateSync({data}) { hash.update(data); }, digestSync() { return { data: hash.digest() }; } };
    } },
    CustomDialogController: class {
      constructor({builder}) { this.builder = builder; }
      open() { state.opened = this.builder; }
    },
    OperationDiagnostic: class { event() {} end() {} },
    RustDeskNapi: {
      getConnectionStatus: () => state.status ?? 0,
      getOption: key => state.values.get(key) ?? '',
      setServerConfig(...values) {
        state.commits++;
        options.forEach((k, i) => state.values.set(k, values[i]));
        return 0;
      },
      getClipboardTextForImportAsync: async () => ({failed: false, text: state.clipboard})
    }
  };
  vm.runInNewContext(js, env);
  const { Home, SavedConnectionEditing: editing, ServerConfigModel: Config,
    makeRelayProfile: profile, SavedRouteDirectory, ServerConfigDialog } = env.exports;
  const key = Buffer.alloc(32, 12).toString('base64');
  const a = new Config('vpn.test', 'relay-a.test', '', key);
  const b = new Config('frp.test', 'relay-b.test', '', key);
  const scope = c => editing.network(c.idServer, c.serverKey);
  const profiles = [profile('VPN', true, a), profile('FRP', true, b), profile('Relay', false, a)];
  state.values.set(library, JSON.stringify(profiles));
  options.forEach((k, i) => state.values.set(k, [a.idServer, a.relayServer, '', key][i]));
  const rows = [a,b].map((c, i) => ({ remoteId:'12345678', name:'Office', groupId:'g',
    id:'row-' + i, password:'fake-' + i, serverScope:scope(c) }));
  const home = Object.assign(new Home(), {
    homeTabActive:true, savePageActive:true, savedConnectionsVersion:1, serverConfigVersion:1,
    savedConnectionsCurrent:()=>true, savedConnectionSortAscending:true, savedConnectionSort:'online',
    peerOnlineQueryEnabled:true, peerOnlineStates:{'12345678':1}, validGroupId:g=>g,
    peerStateScope:scope(a), peerStateServer:a.idServer, savedConnections:rows,
    remoteId:rows[0].remoteId, password:'', passwordEditMode:'keep', normalizeRemoteId:id=>id,
    currentConnectionScope:()=>home.peerStateScope,
    onConnect:(_, request)=>{ state.dial = request; }, offerCurrentServerConnection:()=>{ state.prompt = true; },
    routeDirectory:new SavedRouteDirectory(), routeRevision:0
  });
  home.indexSavedRoutes();
  home.refreshRouteDirectory();
  const open = () => {
    home.openRouteConfig(rows[1].id, scope(b));
    const d = Object.assign(new ServerConfigDialog(), state.opened);
    d.aboutToAppear();
    return d;
  };
  return { ...env.exports, state, home, profiles, open, a, b, scope, rows };
}

test('grouping is only a view; search, rank, password and dial follow the active network', () => {
  const {home, state, rows, b, scope} = setup();
  const original = JSON.stringify(rows);
  assert.equal(home.savedCardCount(), 1);
  assert.equal(home.pcSavedRows()[0], rows[0]);
  assert.equal(home.groupSavedRows('g').length, 1);
  assert.equal(home.routeMembers(rows[0])[1], rows[1]);
  assert.equal(home.routeLabel(rows[0], 0), '当前入口 · VPN');
  assert.equal(home.routeLabel(rows[1], 1), 'FRP');
  assert.equal(home.otherRouteAction(rows[0]), '');
  assert.equal(home.otherRouteAction(rows[1]), '切换入口 · FRP');
  assert.equal(home.otherRouteAction({...rows[1], remoteId:'192.0.2.1'}), '');
  assert.equal(home.connectionPasswordForUse(), 'fake-0');
  assert.equal(home.savedConnectionOnlineRank('12345678', scope(b)), 2);
  home.savedConnectionSearch = '1234 5678';
  assert.equal(home.pcSavedRows().length, 1);
  home.savedConnectionSearch = 'missing';
  assert.equal(home.groupSavedRows('g').length, 0);
  home.savedConnectionSearch = 'office';
  home.connectSavedConnection(rows[1]);
  assert.ok(state.prompt);
  assert.equal(state.dial, undefined);
  home.peerStateScope = scope(b);
  home.indexSavedRoutes();
  assert.equal(home.groupSavedRows('g')[0], rows[1]);
  assert.equal(home.pcSavedRows()[0], rows[1]);
  assert.equal(home.connectionPasswordForUse(), 'fake-1');
  home.connectSavedConnection(rows[1]);
  assert.equal(state.dial.savedId, rows[1].id);
  assert.equal(state.dial.serverScope, scope(b));
  assert.equal(state.dial.draft.password, 'fake-1');
  assert.equal(state.dial.draft.autoUnlock, false);
  home.peerStateScope = scope({ ...b, serverKey:'' });
  home.indexSavedRoutes();
  assert.equal(home.connectionPasswordForUse(), '');
  assert.equal(home.routeMembers(home.pcSavedRows()[0]).length, 2);
  assert.equal(JSON.stringify(rows), original);
});

test('do not fold ambiguous rows, direct IPs, linked endpoints, unknown or legacy credentials', () => {
  const {rows, home} = setup();
  const [a, b] = rows;
  function count(...items) {
    home.savedConnections = items;
    home.indexSavedRoutes();
    return home.savedCardCount();
  }
  for (const change of [{name:'Work'}, {groupId:'g2'}, {linkedDeviceId:'id'}, {serverScope:undefined},
    {serverScope:'network-v1-0000000000000000'}, {serverScope:'network-invalid'}, {serverScope:a.serverScope}]) {
    assert.equal(count(a, {...b, ...change}), 2);
  }
  for (const remoteId of ['192.0.2.1', '[::1]:21118', 'ID@host', '']) {
    assert.equal(count({...a, remoteId}, {...b, remoteId}), 2);
  }
  assert.equal(count({...a, remoteId:'MyPc'}, {...b, remoteId:'mypc'}), 2);
  assert.equal(count(a, b, {...a, id:'third'}), 3);
  assert.equal(count(a, b), 1);
  home.expandedRouteId = a.id;
  assert.equal(count(b), 1);
  assert.equal(home.expandedRouteId, '');
  assert.equal(home.routes.multiple(b.id), false);
});

test('targeted switch previews, checks and commits only the chosen full configuration without dialing', () => {
  const {state, open, b} = setup();
  const d = open();
  assert.equal(d.selection(), 'FRP');
  assert.equal(d.profileChoices().length, 2);
  assert.equal(d.idServer, b.idServer);
  assert.equal(state.commits, 0);
  d.saveConfig();
  assert.equal(state.commits, 1);
  assert.equal(state.values.get('relay-server'), b.relayServer);
  assert.equal(state.dial, undefined);
});

test('a public-network switch clears every custom field, only after confirmation', () => {
  const {home, rows, state, scope, ServerConfigDialog} = setup();
  const target = scope({idServer:'', serverKey:''});
  rows[1].serverScope = target;
  home.indexSavedRoutes();
  home.openRouteConfig(rows[1].id, target);
  const d = Object.assign(new ServerConfigDialog(), state.opened);
  d.aboutToAppear();
  assert.equal(d.errorMsg, '');
  assert.equal(state.values.get('custom-rendezvous-server'), 'vpn.test');
  assert.equal(state.commits, 0);
  d.saveConfig();
  assert.equal(state.commits, 1);
  assert.ok(options.every(key => state.values.get(key) === ''));
  assert.equal(state.dial, undefined);
});

test('reject stale switches, changed keys, stale or relay-only replacements', () => {
  for (const invalidate of [
    (d, s) => { s.home.savedConnectionsVersion++; },
    (d, s) => { s.home.serverConfigVersion++; },
    (d, s) => { s.home.isConnecting = true; },
    (d, s) => { s.state.status = 2; },
    (d, s) => { s.home.hasOpenedRemotePage = true; },
    (d, s) => { s.state.values.set('api-server', 'https://changed.test'); },
    d => { d.serverKey = ''; d.chosen = ''; },
    d => { d.aboutToDisappear(); },
    (d, s) => { s.state.values.set(library, JSON.stringify([s.makeRelayProfile('FRP', false, s.b)])); }
  ]) {
    const s = setup(), d = s.open();
    invalidate(d, s);
    d.saveConfig();
    assert.equal(s.state.commits, 0);
    assert.ok(d.errorMsg);
  }
});

test('ambiguous profiles are never guessed; clipboard import is only a draft', async () => {
  const {state, profiles, home, open, b, rows} = setup();
  state.values.set(library, JSON.stringify([...profiles, {...profiles[1], name:'FRP2', relayServer:'other.test'}]));
  home.refreshRouteDirectory();
  assert.equal(home.routeLabel(rows[1], 1), '其他入口 2');
  const d = open();
  assert.equal(d.idServer, '');
  assert.equal(d.relayServer, '');
  assert.equal(d.serverKey, '');
  assert.equal(d.apiServer, '');
  assert.equal(d.chosen, '');
  d.saveConfig();
  assert.equal(state.commits, 0);
  state.clipboard = JSON.stringify({ host:b.idServer, key:b.serverKey, relay:b.relayServer });
  await d.importServerConfigFromClipboard();
  assert.equal(d.idServer, b.idServer);
  assert.equal(state.commits, 0);
  d.saveConfig();
  assert.equal(state.commits, 1);
});

test('recent measured latency checks the full scope, relay and peer; expires at 30 min', () => {
  const {home, state, rows, PeerLatency:p, a, b, scope} = setup();
  const peer = rows[0].remoteId;
  const rev = p.listRevision();
  assert.equal(home.recentRouteText(rows[0]), '');
  p.record(p.key(peer, scope(a), a.relayServer), 1, 9, peer);
  p.record(p.key(peer, scope(b), b.relayServer), 2, 41, peer);
  assert.match(home.recentRouteText(rows[0]), /^9 ms · 直连 · \d\d:\d\d$/);
  assert.match(home.recentRouteText(rows[1]), /^41 ms · 中继/);
  assert.equal(p.forList(peer, scope(a), b.relayServer), undefined);
  assert.equal(p.forList(peer, scope(a), 'unknown.test'), undefined);
  p.record(p.key('Aa', scope(a), ''), 1, 10, 'Aa');
  assert.equal(p.forList('BB', scope(a), ''), undefined, 'colliding hints are not enough');
  const digests = state.digests;
  for (let i = 0; i < 5000; i++) home.recentRouteText({...rows[0], remoteId:'device' + i});
  assert.equal(state.digests, digests);
  const next = p.listRevision();
  assert.ok(next > rev);
  state.now += 1800000;
  assert.ok(p.listRevision() > next);
  assert.equal(home.recentRouteText(rows[0]), '');
  assert.equal(home.recentRouteText(rows[1]), '');
});

test('relay changes invalidate the current measurement; manual switches retain only exact recent matches', () => {
  const {state, rows, a, b, scope, home, PeerLatency:p} = setup();
  const peer = rows[0].remoteId;
  p.record(p.key(peer, scope(a), a.relayServer), 2, 29, peer);
  home.routeDirectory.refresh([], b, scope(b));
  assert.match(home.recentRouteText(rows[0]), /^29 ms · 中继/);
  assert.equal(home.recentRouteText(rows[1]), '');
  home.routeDirectory.refresh([], {...a, relayServer:'different.test'}, scope(a));
  assert.equal(home.recentRouteText(rows[0]), '');
  home.routeDirectory.refresh([], a, scope(a));
  assert.match(home.recentRouteText(rows[0]), /^29 ms · 中继/);
  state.now -= 10;
  p.listRevision();
  state.now += 15;
  assert.equal(home.recentRouteText(rows[0]), '');
});
