// Runs the actual ArkTS method bodies against deterministic platform mocks.
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const assert = require('node:assert/strict');
const ts = require(process.env.TYPESCRIPT_PATH || 'C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root = path.resolve(__dirname, '..');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
const modelContext = vm.createContext({exports:{}});
vm.runInContext(ts.transpileModule(read('entry/src/main/ets/model/InsecureConsent.ets'),
  {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2021}}).outputText, modelContext);
const insecureReasonForError = modelContext.exports.insecureReasonForError;
function slice(file, start, end) {
  const source = read(file);
  const a = source.indexOf(start), b = source.indexOf(end, a);
  assert(a >= 0 && b > a, `method boundaries: ${start}`);
  return source.slice(a, b);
}
let passed = 0;
function test(name, fn) { fn(); passed++; console.log(`PASS ${name}`); }
function subject(methods, mocks) {
  const context = vm.createContext(mocks);
  vm.runInContext(ts.transpileModule(`class Subject { ${methods} } globalThis.Subject = Subject;`,
    { compilerOptions: { target: ts.ScriptTarget.ES2021 } }).outputText, context);
  return context.Subject;
}
let now = 1000, raw = '', refresh = 0, fallback = 0, restart = 0, background = false;
const napi = { takePeerOnlineStates: () => { const result = raw; raw = ''; return result; },
  refreshVideo: () => { refresh++; return 0; }, fallbackVideoToVp9: () => { fallback++; return 0; },
  restartVideoDecoder: () => { restart++; return 0; },
  appendDiagnosticLog: () => {} };
const clock = { now: () => now };
const Online = subject(slice('entry/src/main/ets/pages/ConnectionPage.ets',
  '  pollPeerOnlineStates():', '  peerOnlineStateColor('), {
  Date: clock, RustDeskNapi: napi, PEER_STATE_QUERY_TIMEOUT_MS: 12000, PEER_STATE_REFRESH_MS: 30000,
  PEER_STATE_UNKNOWN: 3, PEER_STATE_ONLINE: 1, PEER_STATE_OFFLINE: 2,
});
const online = Object.assign(new Online(), { savedConnections: [{remoteId: 'a'}, {remoteId: 'b'}],
  peerOnlineQueryInFlight: true, peerOnlineQueryStartedAt: 1000, peerOnlineStatesVersion: 0,
  peerOnlineQueryEnabled: false, customServerHint: 'server', peerStateServer: 'server', peerOnlineStates: {} });
test('disabled online query does not mark a pending request as timed out', () => {
  now = 14000; online.pollPeerOnlineStates();
  assert.equal(online.peerOnlineQueryInFlight, true);
  assert.equal(online.peerOnlineStates.a, undefined);
  online.peerOnlineQueryEnabled = true;
});
test('timeout marks unknown without inventing offline', () => {
  now = 14000; online.pollPeerOnlineStates();
  assert.equal(online.peerOnlineQueryInFlight, false); assert.equal(online.peerOnlineStates.a, 3);
});
test('late successful response is consumed after UI timeout', () => {
  raw = JSON.stringify({server:'server', error:'', peers:[{id:'a',online:true},{id:'b',online:false}]});
  now = 19000; online.pollPeerOnlineStates();
  assert.equal(online.peerOnlineStates.a, 1); assert.equal(online.peerOnlineStates.b, 2);
});
test('old server response cannot override current states', () => {
  raw = JSON.stringify({server:'old-server', error:'', peers:[{id:'a',online:false}]});
  online.pollPeerOnlineStates(); assert.equal(online.peerOnlineStates.a, 1);
  assert.equal(online.nextPeerOnlineRefreshAt, 0);
});
test('malformed response remains unknown, not green', () => {
  raw = '{invalid'; online.pollPeerOnlineStates(); assert.equal(online.peerOnlineStates.a, 3);
});
const Video = subject(slice('entry/src/main/ets/pages/RemotePage.ets',
  '  checkFirstVideoHealth(', '  startRemoteCursorPolling('), {
  Date:clock, RustDeskNapi:napi, ConnectionStatus:{CONNECTED:2},
  ConnectionService:{retryDirectViaRelay:()=>false},
  RemoteSessionBackgroundTask:{isAppBackground:()=>background},
  hilog:{warn:()=>{},error:()=>{}}, LOG_DOMAIN:0,
});
const video = Object.assign(new Video(), {connectionStatus:2, hasVideo:false, surfaceRebindTimer:-1,
  firstVideoWaitStartedAt:0, firstVideoRecoveryStage:0, videoFallbackRequested:false,
  decoderHealthInitialized:false, decoderStallStartedAt:0, videoRecoveryRefreshRequested:false,
  videoCodecName:()=> 'H265'});
const empty = {hasFrame:false,totalFrames:0,decodedFrames:0,codec:0};
test('no first frame requests refresh then bounded VP9 recovery', () => {
  now=1000; video.checkFirstVideoHealth(empty);
  now=5100; video.checkFirstVideoHealth(empty); assert.equal(refresh,1);
  now=11100; video.checkFirstVideoHealth(empty); assert.equal(fallback,1);
  now=21100; video.checkFirstVideoHealth(empty); assert.match(video.videoWaitingHint,/未发送/);
  now=41100; video.checkFirstVideoHealth(empty); assert.equal(fallback,1); assert.equal(refresh,1);
});
test('background and already rendered video never trigger first-frame fallback', () => {
  video.firstVideoRecoveryStage=0; video.firstVideoWaitStartedAt=1000;
  background=true; video.checkFirstVideoHealth(empty); assert.equal(video.firstVideoWaitStartedAt,0);
  background=false; video.hasVideo=true; video.checkFirstVideoHealth(empty);
  assert.equal(video.firstVideoWaitStartedAt,0); assert.equal(refresh,1);
});
test('single encoded frame with zero decoded output triggers recovery', () => {
  video.hasVideo=false; video.videoFallbackRequested=false;
  const stalled={hasFrame:false,totalFrames:1,decodedFrames:0,codec:5};
  now=1000; video.checkDecoderHealth(stalled);
  now=2400; video.checkDecoderHealth(stalled); assert.equal(refresh,2);
  now=5000; video.checkDecoderHealth(stalled); assert.equal(restart,1); assert.equal(fallback,1);
  now=8200; video.checkDecoderHealth(stalled); assert.equal(fallback,2);
  now=15000; video.checkDecoderHealth(stalled); assert.equal(restart,1); assert.equal(fallback,2);
});
test('decoded but unpresented frames also trigger decoder recovery', () => {
  video.decoderHealthInitialized=false; video.videoFallbackRequested=false;
  video.videoDecoderRestartRequested=false; video.decoderStallStartedAt=0;
  const stalled={hasFrame:false,totalFrames:5,decodedFrames:5,renderedFrames:0,codec:2};
  now=20000; video.checkDecoderHealth(stalled);
  now=24000; video.checkDecoderHealth(stalled); assert.equal(restart,2);
  now=30000; video.checkDecoderHealth(stalled); assert.equal(restart,2); assert.equal(fallback,2);
});
test('successful rendering re-arms bounded recovery for later resize stalls', () => {
  const progress={hasFrame:true,totalFrames:9,decodedFrames:9,renderedFrames:9,codec:2};
  video.videoDecoderRestartRequested=true; video.videoFallbackRequested=true;
  now=32000; video.checkDecoderHealth(progress);
  assert.equal(video.videoDecoderRestartRequested,false);
  assert.equal(video.videoFallbackRequested,false);
  const before=restart;
  now=34000; video.checkDecoderHealth({...progress,totalFrames:10});
  now=38000; video.checkDecoderHealth({...progress,totalFrames:10});
  assert.equal(restart,before+1);
  now=39000; video.checkDecoderHealth({...progress,totalFrames:10});
  assert.equal(restart,before+1);
});
test('static desktop with no new input frames does not restart a healthy decoder', () => {
  const idle={hasFrame:true,totalFrames:11,decodedFrames:11,renderedFrames:11,codec:2};
  now=40000; video.checkDecoderHealth(idle);
  const before=restart;
  now=140000; video.checkDecoderHealth(idle);
  assert.equal(restart,before);
});
function presentedSession() {
  const p = Object.assign(new Video(), {
    connectionStatus:2, hasVideo:true, decoderStallStartedAt:0, videoSurfaceRetryCount:0,
    videoInteractionSeq:0, videoQuietInputAt:0, videoQuietRefreshAt:0,
    remotePageVisible:true, desktopWindowVisible:true, surfaceRebindTimer:-1,
    componentWidth:900, componentHeight:600, lastBoundSurfaceId:'main', repairs:0,
    readCurrentSurfaceId:()=> 'main', videoCodecName:()=> 'H264',
    scheduleSurfaceRebindIfSizeChanged(force) { assert(force); this.repairs++; }
  });
  const frame = {hasFrame:true,totalFrames:1,decodedFrames:1,renderedFrames:1,
    codec:1,interactionSeq:0,surfaceReady:true};
  const tick = (at, changes={}) => {
    now = at;
    Object.assign(frame,changes);
    p.checkDecoderHealth(frame);
  };
  tick(1000);
  return {p,tick};
}
test('a quiet desktop probes only after input, with one bounded follow-up, never a codec change', () => {
  const {p,tick} = presentedSession();
  const r=refresh, d=restart, f=fallback;
  tick(90000); assert.equal(refresh,r);
  tick(91000,{interactionSeq:1}); tick(92000,{interactionSeq:2});
  tick(92499); assert.equal(refresh,r);
  tick(92500); assert.equal(refresh,r+1);
  tick(93500,{interactionSeq:3}); tick(95000); assert.equal(refresh,r+1);
  tick(98500); tick(101000); tick(121000); assert.equal(refresh,r+2);
  tick(122000,{interactionSeq:4}); tick(124000); assert.equal(refresh,r+3);
  assert.deepEqual([p.repairs,restart,fallback],[0,d,f]);
});
test('surface replacement invalidates old success until an actual new presentation', () => {
  const renderer=read('entry/src/main/cpp/core/video_render.cpp');
  const rebind=renderer.slice(renderer.indexOf('void VideoRender::rebindSurface('),renderer.indexOf('std::string VideoRender::getSurfaceId'));
  assert.match(rebind,/hasFrame_\s*=\s*false/);
  assert(!rebind.includes('renderedFrameCount_.store'));
  const {p,tick}=presentedSession(); const r=refresh,d=restart,f=fallback;
  tick(1250,{hasFrame:false}); tick(2600); tick(5250); tick(11000); tick(31000);
  assert.equal(refresh,r+2); assert.equal(restart,d); assert.equal(fallback,f);
  tick(31500,{hasFrame:true,totalFrames:2,decodedFrames:2,renderedFrames:2});
  tick(32000,{hasFrame:false}); tick(32300,{hasFrame:true,totalFrames:3,decodedFrames:3,renderedFrames:3});
  tick(80000); assert.equal(refresh,r+2);
});
test('first rebound sample distinguishes old totals, new input, decode and presentation', () => {
  const priorLog=napi.appendDiagnosticLog;
  try {
    for(const mode of ['decoded','input','later','idle','presented','legacy','second-rebind']) {
      const {p,tick}=presentedSession(), r=refresh, d=restart, f=fallback, logs=[];
      napi.appendDiagnosticLog=(_,line)=>logs.push(line);
      p.surfaceRebindTimer=1;
      tick(1250,{surfaceReady:false});
      p.surfaceRebindTimer=-1;
      const decoded=mode!=='input';
      const progress=mode==='legacy' ? {} : {surfaceRevision:1,
        surfaceHasInput:!['idle','later'].includes(mode),surfaceHasDecoded:decoded && !['idle','later'].includes(mode)};
      tick(1500,{surfaceReady:true,hasFrame:mode==='presented',totalFrames:3,decodedFrames:decoded?3:1,
        renderedFrames:mode==='presented'?3:2,...progress});
      if(mode==='later') tick(1625,{totalFrames:4,decodedFrames:4,surfaceHasInput:true,surfaceHasDecoded:true});
      if(mode==='second-rebind') tick(1625,{surfaceRevision:2,surfaceHasInput:false,surfaceHasDecoded:false});
      for(let t=1750;t<=17000;t+=250) tick(t);
      const idle=mode==='idle'||mode==='second-rebind', stalled=!idle && mode!=='presented';
      assert.deepEqual([p.repairs,restart-d,fallback-f], [+(stalled && decoded),+stalled,+stalled],mode);
      assert.equal(refresh-r,idle?2:+stalled,mode);
      assert.equal(logs.filter(line=>line.includes('no_new_video')).length,+idle,mode);
      if(stalled) assert.equal(logs.filter(line=>line.includes(
        decoded?'surface_wait state=decoded_not_presented':'surface_wait state=input_not_decoded')).length,1,mode);
    }
  } finally { napi.appendDiagnosticLog=priorLog; }
});
test('phone/tablet without PC visibility tracking still recover missing output and first frame', () => {
  assert.match(read('entry/src/main/ets/pages/RemotePage.ets'),/desktopWindowVisible: boolean \| undefined = undefined/);
  const {p,tick}=presentedSession(); const before=refresh;
  p.desktopWindowVisible=undefined;
  tick(1200,{totalFrames:2,decodedFrames:2}); tick(3500);
  assert.equal(p.repairs,1);
  p.firstVideoWaitStartedAt=0;p.firstVideoRecoveryStage=0;p.hasVideo=false;
  now=4000;p.checkFirstVideoHealth(empty);now=8200;p.checkFirstVideoHealth(empty);
  assert.equal(refresh,before+2);
});
test('hidden windows and transition time do not count as decoder failure', () => {
  for(const change of [{desktopWindowVisible:false},{displaySwitchActive:true},{remoteResolutionSwitch:{}},
    {surfaceRebindTimer:2},{pipSurfaceOwned:true}]) {
    const {p,tick}=presentedSession(); const r=refresh,d=restart,f=fallback;
    tick(1200,{totalFrames:2,decodedFrames:2}); Object.assign(p,change);
    tick(3000); tick(5000); tick(9100);
    Object.assign(p,{desktopWindowVisible:true,displaySwitchActive:false,remoteResolutionSwitch:undefined,
      surfaceRebindTimer:-1,pipSurfaceOwned:false});
    tick(14000);
    assert.deepEqual([refresh,restart,fallback,p.repairs],[r,d,f,0]);
  }
});
test('progress, background, PiP, screen changes and resizing cancel pending idle probes', () => {
  for (const reason of ['progress','background','pipSurfaceOwned','hidden','displaySwitchActive','resize','disconnect']) {
    const {p,tick}=presentedSession(); const r=refresh;
    tick(1100,{interactionSeq:1});
    if(reason==='background') background=true;
    if(reason==='hidden') p.desktopWindowVisible=false;
    if(reason==='disconnect') p.connectionStatus=0;
    if(reason==='resize') p.surfaceRebindTimer=4;
    if(reason==='pipSurfaceOwned'||reason==='displaySwitchActive') p[reason]=true;
    tick(1300,reason==='progress'?{totalFrames:2,decodedFrames:2,renderedFrames:2}:{});
    background=false;
    Object.assign(p,{desktopWindowVisible:true,connectionStatus:2,surfaceRebindTimer:-1,
      pipSurfaceOwned:false,displaySwitchActive:false});
    tick(5000); tick(9500); assert.equal(refresh,r,reason);
  }
});
test('running decoder with no presentation gets one surface repair before restart', () => {
  const {p,tick}=presentedSession(); const d=restart;
  tick(1300,{totalFrames:2,decodedFrames:2});
  tick(2600,{totalFrames:3,decodedFrames:3}); assert.equal(p.repairs,0);
  tick(3500); tick(4000); assert.equal(p.repairs,1);
  tick(4300,{renderedFrames:2}); tick(8600); assert.equal(restart,d);
  tick(8900,{totalFrames:4}); tick(12500);
  assert.equal(p.repairs,1); assert.equal(restart,d+1);
});
test('native window creation failures retry twice and rearm after a good bind', () => {
  const {p,tick}=presentedSession(); const d=restart;
  p.surfaceRebindTimer=7;
  tick(1500,{surfaceReady:false}); tick(4200); assert.equal(p.repairs,0);
  p.surfaceRebindTimer=-1;
  tick(4500); tick(5400); tick(5600); assert.equal(p.repairs,1);
  tick(8400); tick(20000); assert.equal(p.repairs,2);
  tick(21000,{surfaceReady:true}); tick(22000,{surfaceReady:false}); tick(23100);
  assert.equal(p.repairs,3); assert.equal(restart,d);
});
let route=1, status=2, forcedConnections=0, normalConnections=0, insecureConnections=0, disconnects=0, approvedReason=0;
let lastConnectionError='';
let serviceBackground=false;
const serviceNapi={getConnectionStatus:()=>status,getConnectionRoute:()=>route,
  getLastConnectionError:()=>lastConnectionError,
  disconnect:()=>{disconnects++;}, appendDiagnosticLog:()=>{},
  connectWithServer:(id,pw,rv,relay,forced,insecure=false,fileOnly,security,osPassword,reason=0)=>{
    if(insecure){assert.equal(forced,false);insecureConnections++;approvedReason=reason;}
    else if(forced){forcedConnections++;}
    else{normalConnections++;}
    return 0;
  },
  connect:(id,pw,insecure=false,fileOnly,security,osPassword,reason=0)=>{
    assert.equal(insecure,true);insecureConnections++;approvedReason=reason;return 0;}};
const serviceSource = 'entry/src/main/ets/service/ConnectionService.ets';
const Service = subject((slice(serviceSource, '  private static clearSubmittedPeerPassword():', '  private static finishPeerPassword():') +
  slice(serviceSource, '  private static resetLatency():', '  static observeLatency(') +
  slice(serviceSource, '  static disconnect():', '  static sendKeyEvent(')).replaceAll('ConnectionService','Subject'), {
  RustDeskNapi:serviceNapi,ConnectionStatus:{CONNECTING:1,CONNECTED:2,FAILED:3},insecureReasonForError,
  AccountSession:{getApi:()=>({sessionRevision:()=>1})},
  RemoteSessionBackgroundTask:{stop:()=>{},syncForConnectionStatus:()=>{},isAppBackground:()=>serviceBackground},
});
Object.assign(Service,{retryPeer:'test',retryPassword:'test-only',relayRetryUsed:false,
  cancelRecovery:()=>{},
  sessionSettings:'unchanged',sessionAccountRevision:1,authNetworkSnapshot:()=>'unchanged',insecureRetryReasons:[],
  releaseModifiers:()=>{},recordNetworkSnapshot:()=>{},resetTransientInputState:()=>{}});
test('direct retry forces relay exactly once',()=>{
  assert.equal(Service.retryDirectViaRelay('test'),true);
  assert.equal(Service.retryDirectViaRelay('test'),false);
  assert.equal(forcedConnections,1); assert.equal(disconnects,1);
});
test('manual authentication and login failure never automatically retry',()=>{
  Service.relayRetryUsed=false;
  for(status of [3,4,5,6]) assert.equal(Service.retryDirectViaRelay('test'),false);
  status=1;
  Service.usedInteractivePassword=true;
  assert.equal(Service.retryDirectViaRelay('test'),false);
  Service.usedInteractivePassword=false;
  assert.equal(forcedConnections,1);
});
test('explicit cancellation clears credentials and prevents delayed retry',()=>{
  Service.submittedPeerPassword='fixture-password';
  Service.saveSubmittedPeerPassword=true;
  Object.assign(Service,{latencySequence:42,latencyGeneration:7,latencyMonitorRequested:true,latencyKey:'test-scope'});
  status=2; Service.disconnect();
  assert.equal(Service.latencySequence,0); assert.equal(Service.latencyGeneration,-1);
  assert.equal(Service.latencyKey,''); assert.equal(Service.latencyMonitorRequested,false);
  assert.equal(Service.submittedPeerPassword,''); assert.equal(Service.saveSubmittedPeerPassword,false);
  assert.equal(Service.retryPassword,''); assert.equal(Service.retryDirectViaRelay('test'),false);
});
test('relay route never retries relay again',()=>{
  route=2; Service.retryPeer='test'; Service.relayRetryUsed=false;
  assert.equal(Service.retryDirectViaRelay('test'),false);
});

test('unclassified direct security failure does not trigger another retry',()=>{
  status=3; route=1; lastConnectionError='与远端安全握手失败';
  Object.assign(Service,{retryPeer:'test',retryPassword:'test-only',retryRendezvous:'server',retryRelay:'relay',
    relayRetryUsed:false,rendezvousRetryCount:0,relayFailureRetryCount:0});
  const before=forcedConnections;
  assert.equal(Service.retryRecoverableConnectionFailure(lastConnectionError),'');
  assert.equal(Service.relayRetryUsed,false);
  assert.equal(forcedConnections,before);
});
test('rendezvous retry preserves forced relay after direct secure failure',()=>{
  status=3; route=0; lastConnectionError='ID 服务器未响应';
  Object.assign(Service,{retryPeer:'test',relayRetryUsed:true,rendezvousRetryCount:0});
  const before=forcedConnections;
  assert.match(Service.retryRecoverableConnectionFailure(lastConnectionError),/1\/2/);
  assert.equal(forcedConnections,before+1);
});
test('rendezvous timeout retries twice with fresh normal connections',()=>{
  status=3; route=0; lastConnectionError='ID 服务器未响应';
  Object.assign(Service,{retryPeer:'test',rendezvousRetryCount:0,relayFailureRetryCount:0,relayRetryUsed:false});
  assert.match(Service.retryRecoverableConnectionFailure(lastConnectionError),/1\/2/);
  status=3;
  assert.match(Service.retryRecoverableConnectionFailure(lastConnectionError),/2\/2/);
  status=3;
  assert.equal(Service.retryRecoverableConnectionFailure(lastConnectionError),'');
  assert.equal(normalConnections,2);
});
test('relay failure requests one fresh forced-relay route',()=>{
  status=3; route=0; lastConnectionError='中继连接失败';
  Object.assign(Service,{retryPeer:'test',relayFailureRetryCount:0,relayRetryUsed:false});
  const before=forcedConnections;
  assert.match(Service.retryRecoverableConnectionFailure(lastConnectionError),/重新申请中继/);
  status=3;
  assert.equal(Service.retryRecoverableConnectionFailure(lastConnectionError),'');
  assert.equal(forcedConnections,before+1);
});
test('security failure on a relay route does not loop or downgrade',()=>{
  status=3; route=2; lastConnectionError='与远端安全握手失败';
  Object.assign(Service,{retryPeer:'test',relayRetryUsed:false});
  assert.equal(Service.retryRecoverableConnectionFailure(lastConnectionError),'');
  assert.equal(insecureConnections,0);
});

test('peer login timeout gets one fresh encrypted relay attempt, then stops',()=>{
  status=3;route=2;
  Object.assign(Service,{retryPeer:'test',loginTimeoutRetryUsed:false,sessionAuthenticated:false,insecureRetryUsed:false,fileOnly:false});
  const before=forcedConnections,unsecured=insecureConnections;
  assert.match(Service.retryRecoverableConnectionFailure('远端登录超时'),/1\/1/);
  assert.equal(forcedConnections,before+1);assert.equal(insecureConnections,unsecured);
  assert.equal(Service.retryRecoverableConnectionFailure('远端登录超时'),'');
});
test('login timeout retry excludes authenticated, insecure, file-only, cancelled, 2FA and explicit rejection cases',()=>{
  for(const overrides of [{sessionAuthenticated:true},{insecureRetryUsed:true},{fileOnly:true},{retryPeer:''}]){
    Object.assign(Service,{retryPeer:'test',loginTimeoutRetryUsed:false,sessionAuthenticated:false,insecureRetryUsed:false,fileOnly:false},overrides);
    assert.equal(Service.retryRecoverableConnectionFailure('远端登录超时'),'');
  }
  Object.assign(Service,{retryPeer:'test',loginTimeoutRetryUsed:false,sessionAuthenticated:false,insecureRetryUsed:false,fileOnly:false});
  for(const error of ['远端登录失败','密码错误','需要两步验证','两步验证响应超时，请重试','服务器密钥无效','连接超时'])assert.equal(Service.retryRecoverableConnectionFailure(error),'');
  serviceBackground=true;assert.equal(Service.retryRecoverableConnectionFailure('远端登录超时'),'');serviceBackground=false;
  status=4;assert.equal(Service.retryRecoverableConnectionFailure('远端登录超时'),'');status=3;
  Service.disconnect();assert.equal(Service.loginTimeoutRetryUsed,true);assert.equal(Service.retryRecoverableConnectionFailure('远端登录超时'),'');
});

for (const endpoint of ['192.168.2.123', '192.168.2.123:21118', '[2001:db8::1]:21118', '::1']) {
  test(`IP direct connection never retries through ID relay: ${endpoint}`,()=>{
    route=1; status=2; Service.retryPeer=endpoint; Service.relayRetryUsed=false;
    assert.equal(Service.retryDirectViaRelay('test'),false);
  });
}
test('invalid server key downgrade requires explicit one-time retry',()=>{
  status=3; route=2; lastConnectionError='服务器密钥无效';
  Object.assign(Service,{retryPeer:'test-peer',retryPassword:'test-only',retryRendezvous:'server',
    retryRelay:'relay',insecureRetryUsed:false,insecureRetryReasons:[]});
  assert.equal(Service.canRetryWithoutEncryption(),true);
  assert.equal(Service.retryWithoutEncryption(),true);
  assert.equal(Service.canRetryWithoutEncryption(),false);
  assert.equal(Service.retryWithoutEncryption(),false);
  assert.equal(insecureConnections,1);
  assert.equal(approvedReason,1);
  assert.equal(Service.retryPassword,'test-only');
});
test('other handshake errors never offer insecure downgrade',()=>{
  status=3; lastConnectionError='与远端安全握手失败'; Service.insecureRetryUsed=false;
  assert.equal(Service.canRetryWithoutEncryption(),false);
});
for (const message of ['远端身份签名缺失，无法建立加密连接', '直连无法验证远端身份，连接未加密']) {
  test(`${message}: explicit consent is required once`,()=>{
    status=3; lastConnectionError=message;
    Object.assign(Service,{retryPeer:'test-peer',retryPassword:'test-only',retryRendezvous:'server',
      retryRelay:'relay',insecureRetryUsed:false,insecureRetryReasons:[]});
    const before=insecureConnections;
    assert.equal(Service.canRetryWithoutEncryption(),true);
    assert.equal(Service.retryRecoverableConnectionFailure(message),'');
    assert.equal(insecureConnections,before);
    assert.equal(Service.retryWithoutEncryption(),true);
    assert.equal(insecureConnections,before+1);
    assert.equal(approvedReason,insecureReasonForError(message));
    assert.equal(Service.retryWithoutEncryption(),false);
  });
}
test('linked IP entry refuses remembered and explicit plaintext consent for all reasons',()=>{
  const before=insecureConnections;
  Object.assign(Service,{verifiedIdOnly:true,retryPeer:'LinkedID',insecureRetryReasons:[],sessionSettings:'unchanged',sessionAccountRevision:1});
  status=3;
  for(const message of ['服务器密钥无效','远端身份签名缺失，无法建立加密连接']){
    lastConnectionError=message;
    assert.equal(Service.insecureConsentScope(),undefined);
    assert.equal(Service.retryWithoutEncryption(0,true),false);
    assert.equal(Service.retryWithoutEncryption(0,false),false);
  }
  assert.equal(insecureConnections,before);Service.verifiedIdOnly=false;
});
test('changed network or account cannot reuse an earlier insecure approval',()=>{
  status=3; lastConnectionError='远端身份签名缺失，无法建立加密连接';
  Object.assign(Service,{retryPeer:'test-peer',insecureRetryUsed:false,insecureRetryReasons:[],sessionSettings:'different',sessionAccountRevision:1});
  const before=insecureConnections;
  assert.equal(Service.retryWithoutEncryption(),false); assert.equal(insecureConnections,before);
  assert.equal(Service.manualRetryError,'服务器配置或账号已改变，请返回首页重新连接');
  Object.assign(Service,{sessionSettings:'unchanged',sessionAccountRevision:2});
  assert.equal(Service.retryWithoutEncryption(),false); assert.equal(insecureConnections,before);
  Object.assign(Service,{sessionAccountRevision:1,manualRetryError:''});
});
test('reason change after an approved retry requires a separate approval',()=>{
  status=3; lastConnectionError='服务器密钥无效';
  Object.assign(Service,{retryPeer:'test-peer',retryRendezvous:'server',insecureRetryUsed:true,insecureRetryReasons:[2]});
  const before=insecureConnections;
  assert.equal(Service.canRetryWithoutEncryption(),true);
  assert.equal(Service.retryWithoutEncryption(2,true),false);
  assert.equal(insecureConnections,before);
  assert.equal(Service.retryWithoutEncryption(1,false),true);
  assert.equal(approvedReason,1);
});
test('scope validation rejects peer, risk, network, account and attempt changes',()=>{
  status=3; lastConnectionError='远端身份签名缺失，无法建立加密连接';
  Object.assign(Service,{retryPeer:'test-peer',insecureRetryUsed:false,insecureRetryReasons:[],
    sessionSettings:'unchanged',sessionAccountRevision:1,preparationGeneration:7});
  const scope=Service.insecureConsentScope(); assert(scope); assert.equal(scope.reason,2);
  assert.equal(Service.isInsecureConsentScopeCurrent(scope),true);
  Service.retryPeer='another'; assert.equal(Service.isInsecureConsentScopeCurrent(scope),false); Service.retryPeer='test-peer';
  lastConnectionError='服务器密钥无效'; assert.equal(Service.isInsecureConsentScopeCurrent(scope),false);
  lastConnectionError='远端身份签名缺失，无法建立加密连接';
  Service.preparationGeneration++; assert.equal(Service.isInsecureConsentScopeCurrent(scope),false); Service.preparationGeneration--;
  Service.sessionSettings='changed'; assert.equal(Service.isInsecureConsentScopeCurrent(scope),false); Service.sessionSettings='unchanged';
  Service.sessionAccountRevision=2; assert.equal(Service.isInsecureConsentScopeCurrent(scope),false); Service.sessionAccountRevision=1;
});
let riskPrompt, approvals=0, rejections=0, returns=0, currentRisk=true;
const Prompt = subject(slice('entry/src/main/ets/pages/RemotePage.ets',
  '  showInsecureFallbackPrompt(scope:', '  async acceptInsecureConnection('), {
  InsecureConnectionDialog:value=>value,
  CustomDialogController:class { constructor(options){riskPrompt=options.builder;} open(){} },
  ConnectionService:{requiresExplicitDiscoveryConsent:()=>false,isInsecureConsentScopeCurrent:()=>currentRisk},
  INSECURE_DIRECT_ENDPOINT:3,INSECURE_MISSING_SIGNATURE:2,DialogAlignment:{Center:0},
  RustDeskNapi:{appendDiagnosticLog:()=>{rejections++;}},
});
test('security prompt distinguishes direct and missing-signature paths; cancel never approves',()=>{
  const page=Object.assign(new Prompt(),{uiLanguage:'zh',remotePageVisible:true,isLeavingAfterDisconnect:false,
    acceptInsecureConnection:()=>{approvals++;},disconnectSession:()=>{returns++;}});
  page.showInsecureFallbackPrompt({reason:2});
  assert.equal(riskPrompt.title,'无法验证远端身份');
  assert.match(riskPrompt.message,/文件可能被窃听或篡改/);
  riskPrompt.onCancel(); assert.equal(rejections,1); assert.equal(returns,1); assert.equal(approvals,0);
  currentRisk=false; riskPrompt.onCancel(); assert.equal(returns,1); assert.equal(rejections,1); currentRisk=true;
  page.isLeavingAfterDisconnect=true; riskPrompt.onCancel(); assert.equal(returns,1);
  page.isLeavingAfterDisconnect=false; page.remotePageVisible=false; riskPrompt.onCancel(); assert.equal(returns,1);
  page.remotePageVisible=true;
  page.showInsecureFallbackPrompt({reason:3});
  assert.equal(riskPrompt.title,'直连未加密');
  assert.match(riskPrompt.message,/信任网络及远端设备/);
  riskPrompt.onContinue(true); assert.equal(approvals,1);
});
test('file-only signature failures reach the same consent prompt without a success race',()=>{
  const cpp=read('entry/src/main/cpp/napi_init.cpp');
  const branch=cpp.slice(cpp.indexOf('text == "file-only session security_signature_missing"'),
    cpp.indexOf('text == "file-only session security_key_invalid"'));
  assert.match(branch,/远端身份签名缺失，无法建立加密连接/);
  assert.match(branch,/g_lastConnectionResult\.store\(-34\)/);
  assert.match(branch,/g_connectionStatus\.store\(3\)/);
  const start=cpp.indexOf('"rust_connect_finished generation="');
  const result=cpp.slice(start,cpp.indexOf('}).detach();',start));
  assert.match(result,/if \(result != 0\)\s*\{\s*g_lastConnectionResult\.store\(result\)/);
});
test('account-server handshake and exhausted identity refresh never allow downgrade',()=>{
  const cpp = read('entry/src/main/cpp/napi_init.cpp');
  for (const code of [-29, -30, -31, -32, -33, -38]) {
    const message = cpp.match(new RegExp(`case ${code}: return "([^"]+)";`))?.[1];
    assert(message, `missing handshake result ${code}`);
    status=3; lastConnectionError=message; Service.insecureRetryUsed=false;
    assert.equal(Service.canRetryWithoutEncryption(),false, `unsafe retry for ${code}`);
    if(code===-38) assert.equal(Service.retryRecoverableConnectionFailure(message),'');
  }
});
test('rendezvous license mismatch has a distinct message and cannot downgrade',()=>{
  const cpp = read('entry/src/main/cpp/napi_init.cpp');
  const message = cpp.match(/case -10: return "([^"]+)";/)?.[1];
  assert.equal(message, 'ID 服务器密钥不匹配');
  status=3; lastConnectionError=message; Service.insecureRetryUsed=false;
  assert.equal(Service.canRetryWithoutEncryption(),false);
});
test('all connection error codes have Chinese messages',()=>{
  const cpp = read('entry/src/main/cpp/napi_init.cpp');
  const mapping = cpp.slice(cpp.indexOf('static std::string ConnectionResultToMessage('),
    cpp.indexOf('static napi_value Connect(', cpp.indexOf('static std::string ConnectionResultToMessage(')));
  const cases = [...mapping.matchAll(/case (-\d+): return "([^"]+)";/g)];
  assert.equal(cases.length, 37);
  assert.match(mapping, /case -38: return "无法验证远端身份/);
  assert.match(mapping, /case -37: return "无法安全使用地址簿凭证/);
  for (const [, code, message] of cases) {
    assert.match(message, /[\u4e00-\u9fff]/, `code ${code}`);
  }
  assert.match(mapping, /default: return "连接失败（错误码："/);
  assert.match(cpp, /else if \(result == -17\)/);
});
let polledFrame={generation:1,security:0,hasFrame:true,width:1280,height:720}, scheduled;
let sampleFails=false, scheduledDelay=0;
const pollLog=[], pendingLayout=[];
const Poller = subject(slice('entry/src/main/ets/pages/RemotePage.ets',
  '  startFramePolling():', '  onAppForegroundEpochChanged():') +
  slice('entry/src/main/ets/pages/RemotePage.ets',
  '  resetRemoteViewportForSession():', '  checkFirstVideoHealth('), {
  RustDeskNapi:{getVideoFrame:()=>{ if(sampleFails) throw Error('not logged'); return polledFrame; },
    appendDiagnosticLog:(_kind,line)=>pollLog.push(line)},
  ConnectionService:{isRememberedInsecureSession:()=>false},
  RemoteDisplayControlInfo: class {},
  setTimeout:(fn,ms)=>{if(ms===0) pendingLayout.push(fn); else {scheduled=fn;scheduledDelay=ms;} return 1;},
  ConnectionStatus:{CONNECTED:2},
});
const poller=Object.assign(new Poller(),{framePollGeneration:0,videoSessionGeneration:-1,
  stopFramePolling(){this.framePollGeneration++;}, resetViewportTransform(){},
  physicalMouseDeduplicator:{clear(){}},remoteWheel:{reset(){}},resetPointerDiagnostics(){},clearKeyboardInputAnchor(){},
  gameModePolicy:{reset(){}},gameTransportHealth:{reset(){}},updateGameModePolicy(){},updateGameTransportHealth(){},
  checkFirstVideoHealth(){},checkDecoderHealth(){},updateStats(){},
  scheduleSurfaceRebindIfSizeChanged(){},pollDisplayResolution(){}});
test('new session resets old successful frame and statistics',()=>{
  poller.startFramePolling(); scheduled(); assert.equal(poller.hasVideo,true);
  poller.lastStatsFrames=9000; poller.lastStatsBytes=99000;
  polledFrame={generation:2,security:0,hasFrame:false,width:0,height:0,totalFrames:0};
  scheduled(); assert.equal(poller.hasVideo,false);
  assert.equal(poller.lastStatsFrames,0); assert.equal(poller.lastStatsBytes,0);
});
test('transient frame poll errors back off, recover, and never resurrect stopped polling',()=>{
  pollLog.length=0; poller.startFramePolling();
  sampleFails=true; scheduled(); scheduled();
  assert.equal(scheduledDelay,1000);
  assert.deepEqual(pollLog,['poll_failed retry_ms=1000']);
  sampleFails=false; scheduled(); assert.equal(scheduledDelay,250);
  assert(pollLog.includes('poll_resumed'));
  poller.stopFramePolling(); const old=scheduled; scheduled=undefined; old(); assert.equal(scheduled,undefined);
});
test('first presented dimensions reuse the surface; subsequent resolution changes can force rebind',()=>{
  const forces=[]; pendingLayout.length=0;
  poller.connectionStatus=2; poller.scheduleSurfaceRebindIfSizeChanged=force=>forces.push(force);
  polledFrame={generation:9,security:0,hasFrame:true,width:1920,height:1080};
  poller.startFramePolling(); scheduled(); pendingLayout.shift()();
  polledFrame.width=1600; polledFrame.height=900; scheduled(); pendingLayout.shift()();
  assert.deepEqual(forces,[false,true]);
});
test('encoded input alone does not make UI display success',()=>{
  polledFrame={generation:10,security:0,hasFrame:false,width:0,height:0,totalFrames:1,decodedFrames:0,renderedFrames:0};
  poller.startFramePolling();
  scheduled(); assert.equal(poller.hasVideo,false);
});
const Stats = subject(slice('entry/src/main/ets/pages/RemotePage.ets',
  '  updateStats(frame:', '  videoCodecName('), {Date:clock});
test('FPS counts presented frames while speed counts received bytes',()=>{
  const stats=Object.assign(new Stats(),{lastStatsTime:0,smoothFps:0,smoothKbps:0,
    videoCodecStatus:()=>'',videoCodecName:()=>'',videoDecoderName:()=>'',videoDynamicRangeStatus:()=>''});
  now=1000; stats.updateStats({totalFrames:100,renderedFrames:10,totalBytes:1024});
  now=2000; stats.updateStats({totalFrames:200,renderedFrames:20,totalBytes:2048});
  assert.equal(stats.fpsText,'10.0 fps'); assert.equal(stats.speedText,'1 KB/s');
});
const remotePageSource=fs.readFileSync(path.resolve(__dirname,'..','entry/src/main/ets/pages/RemotePage.ets'),'utf8');
test('connection quality panel can be hidden and restored',()=>{
  assert.match(remotePageSource, /@State showQualityMonitor: boolean = false/);
  assert.match(remotePageSource, /this\.setQualityMonitorExpanded\(false\)/);
  assert.match(remotePageSource, /buildStatsPanelRestoreButton\(\)/);
  assert.match(remotePageSource, /this\.setQualityMonitorExpanded\(true\)/);
});
test('quality monitor drag preserves anchor, clamps bounds and suppresses drag clicks',()=>{
  const methods = slice('entry/src/main/ets/pages/RemotePage.ets',
    '  getQualityMonitorWidth():', '  @Builder');
  const clock = { now:()=>1000 };
  const Panel = subject(methods, {Date:clock});
  const panel = new Panel();
  Object.assign(panel,{qualityViewportWidth:800,qualityViewportHeight:400,showQualityMonitor:false,
    qualityMonitorX:-1,qualityMonitorY:-1,qualityLastDragAt:0,isFullScreen:false});
  assert.equal(panel.getQualityMonitorWidth(),64);
  panel.qualityDragStartX=100; panel.qualityDragStartY=80;
  panel.updateQualityMonitorDrag(50,20);
  assert.equal(panel.getQualityMonitorX(),150); assert.equal(panel.getQualityMonitorY(),100);
  panel.setQualityMonitorExpanded(true);
  assert.equal(panel.showQualityMonitor,false,'drag release must not trigger expansion');
  clock.now=()=>1300;
  panel.setQualityMonitorExpanded(true);
  assert.equal(panel.showQualityMonitor,true);
  assert.equal(panel.getQualityMonitorX(),150); assert.equal(panel.getQualityMonitorY(),100);
  panel.updateQualityMonitorDrag(2000,2000);
  assert.equal(panel.getQualityMonitorX(),598);
  assert.equal(panel.getQualityMonitorY(),panel.qualityViewportHeight-panel.getQualityMonitorHeight()-8);
  panel.qualityViewportWidth=320; panel.qualityViewportHeight=240;
  assert.equal(panel.getQualityMonitorX(),118);
  assert.equal(panel.getQualityMonitorY(),panel.qualityViewportHeight-panel.getQualityMonitorHeight()-8);
  panel.updateQualityMonitorDrag(-2000,-2000);
  assert.equal(panel.getQualityMonitorX(),8); assert.equal(panel.getQualityMonitorY(),8);
});
const device = {sdkApiVersion:22};
const bg = {BackgroundTaskMode:{MODE_MULTI_DEVICE_CONNECTION:6,MODE_AV_PLAYBACK_AND_RECORD:12,
  MODE_AUDIO_PLAYBACK:2,MODE_DATA_TRANSFER:1}, BackgroundTaskSubmode:{
  SUBMODE_VIDEO_BROADCAST_NORMAL_NOTIFICATION:10,SUBMODE_NORMAL_NOTIFICATION:2,
  SUBMODE_AVSESSION_AUDIO_PLAYBACK:5,SUBMODE_LIVE_VIEW_NOTIFICATION:3},
  ContinuousTaskRequest:class { isModeSupported() {
    assert.equal(this.backgroundTaskModes.length,this.backgroundTaskSubmodes.length);
    if(this.backgroundTaskSubmodes.includes(10)) throw {code:9800005};
    return true;
  } }};
const Bg = subject(slice('entry/src/main/ets/service/RemoteSessionBackgroundTask.ets',
  '  private static createRequest(', '  private static scheduleReconcile(')
  .replaceAll('RemoteSessionBackgroundTask', 'Subject'), {backgroundTaskManager:bg, deviceInfo:device,RustDeskNapi:napi,
    RemoteTaskRequestError:class extends Error {constructor(error){super(error.message);this.code=error.code;}}});
for (const api of [21,22]) for (const audio of [false,true]) for (const transfer of [false,true]) {
  test(`background matching submodes api=${api} audio=${audio} transfer=${transfer}`, () => {
    device.sdkApiVersion=api; Bg.audioPlaybackActive=audio; Bg.dataTransferActive=transfer; Bg.taskId=7;
    const result=Bg.supportedRequest({},true);
    assert.equal(result.backgroundTaskSubmodes[0],2); assert.equal(result.continuousTaskId,7);
    assert.equal(result.backgroundTaskModes.length,1+Number(audio)+Number(transfer));
  });
}
test('background permission error is not bypassed by fallback', () => {
  bg.ContinuousTaskRequest.prototype.isModeSupported=function(){throw {code:201};};
  assert.throws(()=>Bg.supportedRequest({},false),error=>error.code===201);
});
console.log(`${passed} regression checks passed`);
