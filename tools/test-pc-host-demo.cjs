'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const {configurePcHost} = require('./pc-host-build.cjs');
const ts = require('C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const read = name => fs.readFileSync(path.join(__dirname, '..', 'entry', 'src', name), 'utf8');
function ark(file, scope = {}, transform = s => s) {
  const code = transform(read('main/ets/' + file + '.ets'));
  const loaded = { exports: {}, ...scope };
  const js = ts.transpileModule(code, {compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
  }}).outputText;
  vm.runInNewContext(js, loaded);
  return loaded.exports;
}
const policy = ark('model/PcHostPolicy');
test('pairing, capture and keyboard grants have separate states and safe failure reasons', () => {
  assert.match(policy.pcHostState(1,false,21), /已加密连接，等待输入配对码/);
  assert.match(policy.pcHostState(2,false,21), /等待本机确认/);
  assert.match(policy.pcHostState(5,false,21), /仅观看/);
  assert.match(policy.pcHostState(5,true,21), /仅演示窗口/);
  assert.match(policy.pcHostState(5,true,21,true), /主屏桌面/);
  assert.match(policy.pcHostState(5,false,21,true), /仅观看/);
  assert.match(policy.pcHostReason(41), /录制权限/);
  const reasons=[17,18,19,20,21,22,23,24].map(policy.pcHostReason);
  assert.equal(new Set(reasons).size,reasons.length);
  assert.match(policy.pcHostReason(22),/配对码不匹配/);
  assert.match(policy.pcHostReason(24),/配对码超时/);
});
test('fixed ID distinguishes password, local code, enrollment and verified view', () => {
  const fixed = (state, phase, access=1) => policy.pcHostState(state,false,phase,true,access);
  assert.match(fixed(1,17), /固定 ID 已上线/);
  assert.match(fixed(1,21), /等待永久密码/);
  assert.match(fixed(1,25), /等待验证主控/);
  assert.match(fixed(2,25,2), /等待本机确认/);
  assert.match(fixed(2,21,3), /可信设备已验证/);
  assert.match(fixed(3,21,3), /系统弹窗/);
  assert.match(fixed(5,21,3), /仅观看/);
  assert.match(policy.pcHostReason(22,true), /永久密码/);
  assert.match(policy.pcHostReason(26,true), /验证码/);
  assert.match(policy.pcHostReason(61,true), /未覆盖/);
  assert.match(policy.pcHostReason(64,true), /已拒绝/);
});

test('trusted view requires a live foreground session even after asynchronous unlock check', async () => {
  async function check(options={}) {
    const calls=[];
    const {View} = ark('pages/PcHostPage',{
      screenLock:{async isScreenLocked(){if(options.fail) throw Error();return options.locked;}},
      power:{isActive:()=>!options.sleep},
      PcHostDemo:{mayOpen:()=>!options.hidden,stage:{getMainWindowSync:()=>({isFocused:()=>!options.blur})}},
      native:{status:()=>({state:options.state ?? 2,access:options.access ?? 3})}
    }, src=>'export class View {\n'+src.slice(src.indexOf('  private async trustedShare('),
      src.indexOf('  private async requestDesktop('))+'}');
    const view=Object.assign(new View(),{
      ticket:7,attached:!options.gone,fixedMode:!options.ephemeral,
      sameServer:()=>!options.changed,confirm:()=>calls.push('request-system-capture')
    });
    const pending=view.trustedShare(7);
    if(options.cancel) view.ticket++;
    await pending;
    return calls;
  }
  assert.deepEqual(await check({locked:false}),['request-system-capture']);
  assert.deepEqual(await check(),[]);
  for(const opt of [{locked:true},{fail:true},{sleep:true},{hidden:true},{blur:true},{cancel:true},
    {gone:true},{ephemeral:true},{changed:true},{access:0},{access:1},{access:2},{state:5},{state:8}]) {
    assert.deepEqual(await check({locked:false,...opt}),[],JSON.stringify(opt));
  }
});

test('invitation requires two private, distinct addresses on the same /24', () => {
  assert(policy.validPcPair('192.168.2.10', '192.168.2.1'));
  assert(policy.validPcPair('10.1.20.1', '10.1.20.20'));
  assert(policy.validPcPair('172.31.0.1', '172.31.0.254'));
  for (const peer of ['192.168.2.10', '192.168.3.1', '192.168.2.0','192.168.2.255',
    '192.168.2.256','192.168.2.01', '127.0.0.1','::1','host.name','192.168.2.1:1234']) {
    assert(!policy.validPcPair('192.168.2.10', peer));
  }
  for (const prefix of ['172.32', '172.15', '169.254', '8.8', '224.0']) {
    assert(!policy.validPcPair(prefix + '.0.1', prefix + '.0.2'));
  }
});

function host({debug=true, api=26, type='2in1', marker=true, beta=false, name='com.yinhe.starrustdesk'}={}) {
  let advertised;
  const {PcHostDemo:h} = ark('service/PcHostDemo', {
    require: () => ({ deviceInfo: {sdkApiVersion: api, deviceType: type} }),
    AppStorage: {setOrCreate(k,v){assert.equal(k,'pcHostAvailable');advertised=v;}}
  });
  h.initialize({applicationInfo:{name,debug},resourceManager:{getBooleanByName(k) {
    if(k==='pc_host_beta') return beta;
    assert.equal(k,'pc_host_demo');
    if(marker === null) throw Error('no demo resource');
    return marker;
  }}});
  assert(!h.mayOpen());
  h.stage = {};
  h.resume();
  assert.equal(h.mayOpen(),advertised);
  return h;
}
test('missing marker, wrong bundle, phone, tablet, release and old PCs stay disabled', () => {
  for(const cfg of [{debug:false},{type:'phone'},{type:'tablet'},{api:25},{marker:false},{marker:null},{name:'other'}]) {
    assert(!host(cfg).mayOpen());
  }
  assert(host().mayOpen());
  assert(host({debug:false,beta:true}).mayOpen());
  for(const type of ['phone','tablet'])assert(!host({debug:false,beta:true,type}).mayOpen());
});
test('WAN requires explicit opt-in and a single canonical public IPv4',()=>{
  const valid=(peer,grant=true)=>policy.validHostPair('192.168.1.21',peer,grant);
  assert(valid('23.1.2.3'));
  assert(!valid('23.1.2.3',false));
  for(const p of ['192.168.1.10','0.0.0.0','255.255.255.255','127.0.0.1','1.1.01.1',
    '198.18.1.2','203.0.113.1','224.0.0.1','169.254.1.2','100.64.0.1','host','::1'])assert(!valid(p));
});
test('PC Beta starts offline and disabling disarms every mode without deleting trust',()=>{
  const actions=[];
  const api={attach:()=>true,mayOpen:()=>true};
  const {Page}=ark('pages/PcHostPage',{
    PcHostDemo:api,clearInterval:()=>{},setInterval:()=>1,
    native:{fixed(){throw Error('must not enroll or register on page open');}}
  },s=>'export class Page { '+s.slice(s.indexOf('  aboutToAppear()'),s.indexOf('  aboutToDisappear()'))+' }');
  const page=Object.assign(new Page(),{
    hostEnabled:false,desktop:{mode:2,stopMonitoring:()=>actions.push('off')},
    standby:{stop:()=>actions.push('stopStandby')},takeover:{close:()=>actions.push('unwatch')},
    stop:()=>actions.push('stop'),clearPassword:()=>actions.push('clear'),refresh:()=>actions.push('refresh'),
    detectLocal:()=>actions.push('detect'),loadProfile:()=>actions.push('read')
  });
  page.aboutToAppear();
  assert(page.attached && !page.hostEnabled);
  assert.deepEqual(actions,[]);
  page.enableHost(true);
  assert(page.hostEnabled && page.fixedMode);
  assert.deepEqual(actions,['refresh','detect','read']);
  Object.assign(page,{internet:true,peer:'23.1.1.1',pin:'fixture',standbyPrompt:true});
  page.enableHost(false);
  assert(!page.internet && !page.standbyPrompt && !page.hostEnabled && !page.peer && !page.pin);
  assert.deepEqual(actions.slice(3),['stopStandby','stop','clear','unwatch','off']);
  page.enableHost(false);
  assert.equal(actions.length,8);
});
test('one owner; resume never enables input, stale pages cannot stop the new session', () => {
  const h=host(), calls=[];
  const end=()=>calls.push('end'), suspend=()=>calls.push('hide');
  assert(h.attach(end,suspend));
  assert(!h.attach(()=>{},suspend));
  h.background();
  assert(!h.mayOpen());
  assert.deepEqual(calls,['hide']);
  h.resume();
  h.detach(end);
  assert(h.attach(()=>calls.push('new'),suspend));
  h.detach(end);
  assert.deepEqual(calls,['hide','end']);
  h.destroy();
  h.destroy();
  h.resume();
  assert(!h.mayOpen());
  assert.deepEqual(calls,['hide','end','new']);
});

test('explicit demo opt-in cannot combine with release, streaming or clipboard ACL', () => {
  const demo = {SESAME_PC_HOST_DEMO:'1'};
  const p = JSON.parse(read('../build-profile.json5').replace(/,\s*(?=[}\]])/g,''));
  const m = {module: {pages:'$profile:main_pages',deviceTypes:['2in1','phone','tablet']}};
  const ctx = {getBuildMode:()=> 'debug',getBuildProfileOpt:()=>p,getModuleJsonOpt:()=>m,
    setBuildProfileOpt:()=>{},setModuleJsonOpt:()=>{}};
  configurePcHost(ctx,{});
  assert.equal(m.module.pages, '$profile:main_pages');
  assert(p.buildOption.nativeLib.filter.excludes.includes('**/libsesame_lan_host.so'));
  assert.throws(()=>configurePcHost({...ctx,getBuildMode:()=> 'release'},demo));
  for (const flag of ['SESAME_STREAM_TEST_BUILD','SESAME_PC_CLIPBOARD_ACL']) {
    assert.throws(()=>configurePcHost(ctx,{...demo,[flag]:'1'}));
  }
  configurePcHost(ctx,demo);
  assert.equal(m.module.pages, '$profile:pc_host_pages');
  assert.deepEqual(m.module.deviceTypes,['2in1']);
  assert.deepEqual(p.buildOption.externalNativeOptions.abiFilters,['arm64-v8a']);
  assert(p.buildOption.externalNativeOptions.arguments.includes('SESAME_PC_HOST_DEMO:BOOL=ON'));
  assert(p.buildOptionSet.find(t=>t.name==='release').nativeLib.filter.excludes.includes('**/libsesame_lan_host.so'));
  const pages = file => JSON.parse(read(file+'/resources/base/profile/'+(file==='main'?'main':'pc_host')+'_pages.json')).src;
  assert.deepEqual(pages('pcHost'), [...pages('main'),'pages/PcHostPage','pages/PcHostEditor']);
});

function editor() {
  let focus=true, rectX=50, pendingTask, enabled=false, permission=2;
  const events=[];
  const native = {
    inputRequest(){events.push('request');return 0;},
    inputAuthorization(){return permission;},
    inputStatus(){return {enabled:enabled?1:0};},
    inputEnable(){events.push('enable');return enabled=true;},
    inputDisable(){events.push('stop');enabled=false;},
    inputPump(){events.push('pump');},
    status(){return {state:5};}
  };
  const kits = {
    '@kit.ArkUI':{display:{getDefaultDisplaySync:()=>({id:0,width:1800,height:1200})}},
    'libsesame_lan_host.so':{default:native},
    '../service/PcHostDemo':{PcHostDemo:{mayOpen:()=>true}}
  };
  const {PcHostEditor} = ark('pages/PcHostEditor',{
    require:n=>kits[n]||{},setTimeout:(f)=>{pendingTask=f;}
  },s=>s.split('  build()')[0].replace('@Entry','').replace('@Component','')
       .replace('struct PcHostEditor','export class PcHostEditor')
       .replace(/@State |@StorageLink\('isDarkMode'\) /g,'')+'}');
  const e=new PcHostEditor();
  e.live=e.sharing=true;
  e.target={isFocused:()=>focus,getWindowProperties:()=>({
    id:55,displayId:0,windowRect:{left:0,top:0,width:800,height:600}
  })};
  e.getUIContext=()=>({getComponentUtils:()=>({getRectangleById:()=>({
    screenOffset:{x:rectX,y:50},size:{width:400,height:300}
  })})});
  return {e,events,finish:()=>pendingTask(),blur:()=>{focus=false;},move:()=>{rectX++;},
    deny:()=>{permission=-1;}};
}
test('local grant plus system authorization and focused editor required; cancel invalidates pending focus', () => {
  const {e,events,finish}=editor();
  e.forward();
  e.confirmFromEditor();
  assert.deepEqual(events,[]);
  e.request();
  e.confirmFromEditor();
  assert.deepEqual(events,['request']);
  e.refresh();
  e.editing=true;
  e.confirmFromEditor();
  e.disarm(51);
  finish();
  e.forward();
  assert.deepEqual(events,['request','stop']);
});
test('denied keyboard grant and inactive window never forward events', () => {
  const {e,events,blur,deny}=editor();
  e.request();
  deny();
  e.refresh();
  blur();
  e.request();
  e.forward();
  assert.deepEqual(events,['request','stop']);
});
test('window focus loss and movement each disarm before another pump', () => {
  for (const action of ['blur','move']) {
    const f=editor(),{e,events}=f;
    e.request();
    e.refresh();
    e.editing=true;
    e.confirmFromEditor();
    f.finish();
    e.forward();
    f[action]();
    e.forward();
    e.forward();
    assert.deepEqual(events,['request','enable','pump','stop']);
  }
});

test('desktop builds are explicit, isolated, PC only and never enable clipboard', () => {
  const make = () => {
    const p=JSON.parse(read('../build-profile.json5').replace(/,\s*(?=[}\]])/g,''));
    const m={module:{pages:'$profile:main_pages',deviceTypes:['2in1','phone'],requestPermissions:[]}};
    return {getBuildMode:()=> 'debug', getBuildProfileOpt:()=>p, getModuleJsonOpt:()=>m,
      setBuildProfileOpt:()=>{},setModuleJsonOpt:()=>{}};
  };
  assert.throws(()=>configurePcHost(make(),{SESAME_PC_HOST_DESKTOP:'acl'}));
  assert.throws(()=>configurePcHost(make(),{SESAME_PC_HOST_DEMO:'1',SESAME_PC_HOST_DESKTOP:'auto'}));
  for(const desktop of ['session','acl']) {
    const env={SESAME_PC_HOST_DEMO:'1',SESAME_PC_HOST_DESKTOP:desktop};
    assert.throws(()=>configurePcHost({...make(),getBuildMode:()=> 'release'},env));
    for(const flag of ['SESAME_PC_CLIPBOARD_ACL','SESAME_STREAM_TEST_BUILD']) {
      assert.throws(()=>configurePcHost(make(),{...env,[flag]:'1'}));
    }
    const ctx=make();
    configurePcHost(ctx,env);
    const m=ctx.getModuleJsonOpt().module;
    assert.equal(m.pages,'$profile:pc_desktop_pages');
    assert.deepEqual(m.deviceTypes,['2in1']);
    assert.deepEqual(m.requestPermissions.map(p=>p.name),desktop==='acl'?
      ['ohos.permission.CUSTOM_SCREEN_RECORDING','ohos.permission.CONTROL_DEVICE']:[]);
    assert(ctx.getBuildProfileOpt().buildOption.externalNativeOptions.arguments
      .includes('-DSESAME_PC_DESKTOP:STRING='+desktop));
  }
  const pages=JSON.parse(read('pcHost/resources/base/profile/pc_desktop_pages.json')).src;
  assert(pages.includes('pages/PcHostPage') && !pages.includes('pages/PcHostEditor'));
});

function desktop(mode=1) {
  const events=[], handlers={}, ticks=[];
  const state={focused:true,shown:true,x:20,permissions:3,auth:1,frames:2,enabled:false,visible:true,
    now:1000,width:1800,active:true,locked:false,mode:4};
  const target={
    on(k,f){handlers[k]=f;},off(k){delete handlers[k];},
    isWindowShowing:()=>state.shown,isFocused:()=>state.focused,
    getWindowProperties:()=>({id:185,displayId:1,windowRect:{left:state.x,top:80,width:640,height:500}}),
    getWindowStatus:()=>state.mode,
    async minimize(){
      if(state.reject) throw Error('unsupported');
      if(state.hang) return;
      state.mode=3; state.shown=false; state.focused=false; state.visible=!!state.keepForeground;
      handlers.windowEvent(3); if(!state.noHideEvent) handlers.windowEvent(4);
    },
    async restore(){state.restores=(state.restores??0)+1;state.shown=true;state.mode=4;state.visible=true;}
  };
  const native={
    desktopMode:()=>mode,desktopPermissions:()=>state.permissions,
    status:()=>({state:state.stage??5,frames:state.frames,access:state.access??0,reason:state.reason??0}),
    inputAuthorization:()=>state.auth,
    inputStatus:()=>({enabled:state.enabled?1:0}),
    inputRequest(){events.push('request');return 0;},
    desktopEnable(...rect){events.push(rect);return state.enabled=!state.deny;},
    desktopPresence(v){state.presence=v;},
    desktopPump(focused){events.push('pump:'+focused);},
    inputDisable(){events.push('stop');state.enabled=false;}
  };
  const kits={
    '@kit.ArkUI':{display:{getDefaultDisplaySync:()=>({width:state.width,height:1200,id:1})},
      window:{WindowStatusType:{MINIMIZE:3},WindowEventType:{WINDOW_SHOWN:1,WINDOW_HIDDEN:4,WINDOW_ACTIVE:2,WINDOW_INACTIVE:3,WINDOW_DESTROYED:7}}},
    '@kit.BasicServicesKit':{power:{isActive:()=>state.active},screenLock:{isScreenLocked:async()=>state.locked}},
    '@kit.PerformanceAnalysisKit':{hilog:{info(){}}},
    'libsesame_lan_host.so':{default:native},
    './PcHostDemo':{PcHostDemo:{mayOpen:()=>state.visible,stage:{getMainWindowSync:()=>target}}}
  };
  const {PcDesktopControl}=ark('service/PcDesktopControl',{
    require:k=>kits[k],setInterval:fn=>ticks.push(fn),clearInterval:()=>{},Date:{now:()=>state.now}
  });
  const c=new PcDesktopControl();
  function grant(){state.auth=2;c.request();state.now+=600;c.refresh(true);c.confirm();assert(c.enabled);}
  return {c,grant,events,handlers,ticks,state,kits,target,native};
}

function taskFixture(){
  const events={}, released=[], state={id:42,supported:true,suspended:false};
  const bg={
    on:(name,fn)=>{events[name]=fn;},
    off:(name,fn)=>{assert.equal(events[name],fn);delete events[name];},
    ContinuousTaskRequest:class {isModeSupported(){return state.supported;}},
    BackgroundTaskMode:{MODE_MULTI_DEVICE_CONNECTION:1},BackgroundTaskSubmode:{SUBMODE_NORMAL_NOTIFICATION:9},
    async startBackgroundRunning(ctx,req){
      state.request=req;
      if(state.late)await state.late;
      return {continuousTaskId:state.id};
    },
    async stopBackgroundRunning(ctx,id){released.push(id);},
    async getAllContinuousTasks(){return [{continuousTaskId:state.id,suspendState:state.suspended}];}
  };
  const wantAgent={getWantAgent:async o=>o,OperationType:{START_ABILITY:2},WantAgentFlags:{UPDATE_PRESENT_FLAG:3}};
  const {PcHostBackground}=ark('service/PcHostBackground',{
    require:k=>k==='@kit.AbilityKit'?{wantAgent}:{backgroundTaskManager:bg}
  });
  const task=new PcHostBackground();
  const start=()=>task.acquire({abilityInfo:{bundleName:'test.app',name:'entry'}},()=>task.close());
  return {state,events,start,task,released};
}
test('background lease has a notification and only cancels the current PC host task',async()=>{
  for(const event of ['suspend','cancel']){
    const {state,events,start,task,released}=taskFixture();
    assert(await start());assert(await task.valid());
    assert.deepEqual([...state.request.backgroundTaskModes],[1]);
    assert.deepEqual([...state.request.backgroundTaskSubmodes],[9]);
    assert.equal(state.request.combinedTaskNotification,false);
    assert.equal(state.request.wantAgent.wants[0].bundleName,'test.app');
    events.continuousTaskCancel({id:90});
    events.continuousTaskSuspend({continuousTaskId:42,suspendState:false});
    assert(await task.valid());
    state.suspended=true;assert(!await task.valid());
    if(event==='suspend')events.continuousTaskSuspend({continuousTaskId:42,suspendState:true});
    else events.continuousTaskCancel({id:42});
    task.close();assert.deepEqual(released,[42]);assert.equal(Object.keys(events).length,0);
    assert(!await task.valid());
  }
});
test('late system grants are released after cancellation, unsupported tasks never start',async()=>{
  const {state,events,start,task,released}=taskFixture();
  let resolve;
  state.late=new Promise(r=>resolve=r);
  const wait=start();await new Promise(setImmediate);
  task.close();
  resolve();assert(!await wait);assert.deepEqual(released,[42]);assert(!await task.valid());
  state.supported=false;
  assert(!await start());task.close();assert.equal(Object.keys(events).length,0);
  assert.deepEqual(released,[42]);
});

test('capture callbacks and watchdog never synchronously wait for a window on the UI thread',()=>{
  const src=read('main/cpp/pchost/capture.cpp');
  const watch=src.slice(src.indexOf('void Watch('),src.indexOf('int32_t ConfigureCapture('));
  const callbacks=src.slice(src.indexOf('void TryGrantLocked('),src.indexOf('void ReleaseResources('));
  assert.match(watch,/lastPresence/);
  assert.match(callbacks,/source.standby && !checkedStandby/);
  assert.doesNotMatch(watch+callbacks,/MinimizedWithGrants\(|OH_WindowManager_|TrustedStandby\(/);
  const presence=src.slice(src.indexOf('napi_value DesktopPresence('),src.indexOf('napi_value DesktopEnable('));
  assert.match(presence,/MinimizedWithGrants\(standbyWindow\)[\s\S]+slh_trust_result\(active\) == 5[\s\S]+TryGrantLocked\(true\)/);
});
async function standbyFixture(init={}) {
  const f=desktop(2);
  const {state,kits,native,c,events}=f;
  Object.assign(state,{stage:0,access:0,auth:2,frames:0,valid:true,record:1234567891,...init});
  const config={server:'host.example',pin:'pinned',id:'123456789',local:'192.168.1.2',
    controller:init.internet?'23.1.1.1':'192.168.1.3',internet:init.internet,relay:init.internet?'relay.example':''};
  const consent = {
    async acquire(ctx,end){state.cancel=end;return !state.rejectTask;},
    async valid(){return state.valid;},
    close(){events.push('close');}
  };
  kits['./PcHostBackground']={PcHostBackground:class{constructor(){return consent;}}};
  kits['../model/PcHostPolicy']=policy;
  kits['../model/ConnectionModel']={ConnectionStatus:{DISCONNECTED:0,FAILED:7}};
  kits['./RustDeskNapi']={RustDeskNapi:{
    getConnectionStatus:()=>state.outgoing??0,
    getOption:key=>key==='key'?(state.pin??config.pin):key==='relay-server'?(state.relay??config.relay):config.server
  }};
  Object.assign(native,{
    fixed(action,...args){
      if (action===0) return state.record;
      if (action!==5 || args[5]!==185 || args[6]!==!!config.internet || args[7]!==config.relay ||
         state.focused || state.shown || state.mode!==3) throw Error('unsafe arm');
      events.push('arm');state.stage=1;return 1;
    },
    allowShare(){events.push('share');return state.captureError??0;},
    stop(){events.push('stopNative');state.stage=6;}
  });
  const {PcHostStandby}=ark('service/PcHostStandby',{require:k=>kits[k],Date:{now:()=>state.now}});
  const host=new PcHostStandby();
  const enter=async()=>host.start({},config,c,n=>{state.note=n;});
  const step=async (patch={})=>{state.now+=180;Object.assign(state,patch);host.tick();await new Promise(setImmediate);};
  await enter();await step();
  assert(!events.includes('arm'),'never accept a handshake during the minimize animation');
  await step();await step();
  return {...f,host,enter,step};
}
test('the actual main window must be hidden, not simply inactive, including on foreground PC abilities',async()=>{
  const f=await standbyFixture({keepForeground:true});
  assert(f.events.includes('arm'));
  await f.step({stage:2,access:3});await f.step({stage:5,frames:1});
  assert(f.c.enabled);
  await f.step({shown:true});
  assert(!f.c.enabled && !f.host.active());
  const g=await standbyFixture({keepForeground:true,noHideEvent:true});
  for(let i=0;i<16;i++)await g.step();
  assert(!g.host.active() && !g.events.includes('arm'));
});
test('standby never arms in foreground or on missing lease, trust, permissions or active controller',async()=>{
  for(const init of [{rejectTask:true},{permissions:1},{record:1234567890},{locked:true},{outgoing:2},
    {active:false},{reject:true},{record:2234567891},{pin:'changed'}]){
    const {events,host}=await standbyFixture(init);
    assert(!host.active() && !events.includes('arm'));
  }
});
test('standby rejects credential fallback and enables control only after the trusted first frame',async()=>{
  for(const access of [0,1,2]){
    const {host,events,step}=await standbyFixture();
    assert(events.includes('arm'));
    await step({stage:2,access});
    assert(!host.active() && !events.includes('share') && !events.includes('request'));
  }
  const {events,step,c,host,state}=await standbyFixture();
  await step({stage:2,access:3});
  assert(events.includes('share') && !c.enabled);
  await step({stage:5});assert(!c.enabled);
  await step({frames:1});assert(c.enabled);
  await step({stage:6});assert(!c.enabled && host.active() && !state.restores);
  for(let i=0;i<15;i++)await step();
  assert.equal(events.filter(e=>e==='arm').length,2);
  assert.equal(events.filter(e=>e==='request').length,1);
  host.stop();
});
test('standby stops screen, input and task on local takeover, ACL loss, lock, expiry or cancellation',async()=>{
  for(const issue of ['restore','cancel','permissions','valid','locked','active','outgoing','pin','timeout','lease']){
    const {host,state,events,handlers,step,c}=await standbyFixture();
    await step({stage:2,access:3});await step({stage:5,frames:3});
    assert(c.enabled && host.active());
    if(issue==='restore') handlers.windowEvent(1);
    if(issue==='cancel') state.cancel();
    if(issue==='lease') state.enabled=false;
    if(issue==='timeout') state.now+=1200;
    if(issue==='permissions') state.permissions=1;
    if(issue==='outgoing') state.outgoing=2;
    if(issue==='pin') state.pin='changed';
    if(issue==='valid'||issue==='active')state[issue]=false;
    if(issue==='locked')state.locked=true;
    for(let i=0;i<13;i++)await step();
    assert(!host.active() && !state.enabled && !c.enabled,issue);
    assert.deepEqual(events.slice(-3),['stop','stopNative','close'],issue);
  }
});

test('a changed WAN relay cancels a lease, even after a verified first frame',async()=>{
  const {events,step,c,host}=await standbyFixture({internet:true});
  assert(events.includes('arm'));
  await step({stage:2,access:3}); await step({stage:5,frames:1});
  assert(c.enabled);
  await step({relay:'other.example'});
  assert(!c.enabled && !host.active());
  assert(events.includes('stopNative'));
});
test('a healthy standby grant outlasts both old deadlines, but not a lost heartbeat',async()=>{
  const {c,host,state,step,ticks}=await standbyFixture();
  await step({stage:2,access:3});await step({stage:5,frames:2});
  const begin=state.now;
  for(let i=0;i<3400;i++)await step();
  assert(state.now-begin>600000 && c.enabled && host.active());
  state.now+=1000;
  await step();ticks[0]();
  assert(!c.enabled && !host.active() && !state.enabled);
  const cpp=read('main/cpp/pchost/system_input.cpp');
  assert.doesNotMatch(cpp.slice(cpp.indexOf('bool ConfigureDesktop(')),/seconds\(120\)/);
  assert.match(cpp,/now >= target\.pumpUntil/);
  assert.match(cpp,/!target\.enabled\) return now >= target\.expires/);
});

test('dock, notification and window restore stop a hidden host before it can re-arm',async()=>{
  for(const signal of ['onWillNewWant','onNewWant','onAbilityWillForeground','onAbilityForeground',
    'onWindowStageActive','onWindowStageWillRestore','windowStatusChange','windowVisibilityChange','pageShow']){
    const {kits,host,state,step,c,events,ticks}=await standbyFixture({keepForeground:true});
    await step({stage:2,access:3});await step({stage:5,frames:1});
    const {PcHostTakeover}=ark('service/PcHostTakeover',{require:k=>kits[k]});
    const {Host}=ark('pages/PcHostPage',{hilog:{info(){}}},src=>'export class Host { '+
      src.slice(src.indexOf('  onPageShow()'),src.indexOf('  onPageHide()'))+' }');
    const page=Object.assign(new Host(),{standby:host,attached:true,desktop:c});
    let callbacks,closed;
    const app={on(type,cb){callbacks=cb;return 0;},async off(type,id){closed=id;}};
    const ctx={abilityInfo:{name:'EntryAbility'},getApplicationContext:()=>app};
    const h={}, win={on(k,fn){h[k]=fn;},off(k,fn){assert.equal(h[k],fn);delete h[k];}};
    const guard=new PcHostTakeover();
    let calls=0;
    assert(guard.watch(ctx,win,reason=>{calls++;page.takeBack(reason);}));
    callbacks.onWillNewWant({context:{abilityInfo:{name:'unrelated'}}});
    h.windowStatusChange(3);h.windowVisibilityChange(false);
    assert(!calls && c.enabled && host.active() && !state.shown);
    if(signal==='pageShow')page.onPageShow();
    else if(h[signal])h[signal](signal==='windowStatusChange'?4:true);
    else callbacks[signal]({context:ctx});
    assert(!host.active() && !state.enabled && !c.enabled,signal);
    assert.deepEqual(events.slice(-3),['stop','stopNative','close']);
    guard.close();
    const stopped=calls;
    callbacks.onNewWant({context:ctx});ticks[0]();await step();
    assert.equal(closed,0);assert.deepEqual(h,{});
    assert.equal(calls,stopped);assert(!host.active() && !c.enabled);
  }
});

test('desktop requires first frame, system grant and a separate local confirmation',()=>{
  const {c,state,events,ticks}=desktop();
  state.frames=0;c.request();
  assert.deepEqual(events,[]);
  state.frames=1;c.request();c.confirm();
  assert.deepEqual(events,['request']);
  state.auth=2;c.refresh(true);
  c.confirm();assert(!c.enabled);state.now+=600;c.refresh(true);
  assert(c.ready && !c.enabled);
  state.focused=false;c.confirm();
  assert.deepEqual(events,['request','stop']);
  state.focused=true;c.request();state.now+=600;c.refresh(true);c.confirm();
  assert.deepEqual(events.at(-1),[12,72,668,588,1,1800,1200,0]);
  ticks[0]();assert.equal(events.at(-1),'pump:true');
  state.focused=false;ticks[0]();assert.equal(events.at(-1),'pump:false');
  state.focused=true;ticks[0]();assert.equal(events.at(-1),'stop');
});

async function minimizing(cfg={}) {
  const d=desktop(), {state,c}=d;
  Object.assign(state,cfg,{auth:2});
  c.request();await new Promise(setImmediate);state.now+=650;c.refresh(true);
  await c.confirmMinimized();await new Promise(setImmediate);
  assert(!c.enabled && !d.ticks.length);
  return d;
}

test('only explicit minimization enables full display after hiding, takeover kills stale input',async()=>{
  const {state,c,events,handlers,ticks}=await minimizing();
  assert(c.keepDuringHide() && !state.visible && !state.shown);
  c.refresh(true);assert(!c.enabled);
  state.now+=400;c.refresh(true);
  assert(c.enabled && !c.pending);
  assert.deepEqual(events.at(-1),[0,0,0,0,1,1800,1200,185]);
  ticks[0]();assert.equal(events.at(-1),'pump:false');
  state.shown=true;
  handlers.windowEvent(1);
  assert(!c.enabled);
  state.visible=true;
  ticks[0]();assert.equal(events.at(-1),'stop');
  assert(!c.keepDuringHide());
});

test('unsupported, stalled or unverified minimization never transfers input to another mode',async()=>{
  for (const cfg of [{reject:true},{hang:true},{deny:true},{wrongStatus:true}]) {
    const {state,c,events,ticks}=await minimizing(cfg);
    if(cfg.wrongStatus)state.mode=4;
    state.now+=400;c.refresh(true);await new Promise(setImmediate);
    state.now+=2300;c.refresh(true);
    assert(!c.pending && !c.enabled && !ticks.length && c.preferDock);
    assert.equal(events.at(-1),'stop');
    assert.equal(events.filter(v=>v==='request').length,1);
    if(cfg.wrongStatus||cfg.deny)assert.equal(state.restores,1);
  }
});

test('lock, screen off, native revocation and display changes stop a minimized grant',async()=>{
  for(const reason of ['lock','off','restored','display','native','disconnect']){
    const {state,c,ticks,events}=await minimizing();
    state.now+=400;c.refresh(true);
    assert(c.enabled);
    await new Promise(setImmediate);
    if(reason==='lock')state.locked=true;
    if(reason==='off')state.active=false;
    if(reason==='restored')state.shown=true;
    if(reason==='display')state.width++;
    if(reason==='native')state.enabled=false;
    c.refresh(reason!=='disconnect');
    await new Promise(setImmediate);
    ticks[0]();
    assert(!c.enabled && !c.pending,reason);
    assert.equal(events.at(-1),'stop',reason);
    if(reason==='lock'||reason==='off')assert.equal(state.presence,false);
  }
});

test('right fallback uses the actual window, never the middle; restore respects user moves',async()=>{
  const screen={id:1,width:3120,height:2080,densityPixels:1.9,
    getAvailableArea:async()=>({left:0,top:54,width:3120,height:1920})};
  const {PcDesktopDock}=ark('service/PcDesktopDock',{
    require:()=>({display:{getDefaultDisplaySync:()=>screen},window:{WindowStatusType:{FLOATING:4}}}),
    setTimeout:fn=>fn()
  });
  const initial={left:446,top:151,width:2090,height:1394};
  let r={...initial}, min=360, mode=4, refused=false;
  const w={isFocused:()=>true,isWindowShowing:()=>true,getWindowStatus:()=>mode,
    getWindowProperties:()=>({id:185,displayId:1,windowRect:{...r}}),
    getWindowLimits:()=>({minWidth:min,minHeight:240}),
    async resize(width,height){r={...r,width,height};},
    async moveWindowTo(left,top){if(refused)throw Error('move rejected');r={...r,left,top};}};
  const dock=new PcDesktopDock();
  assert(await dock.park(w,()=>true));assert(dock.matches() && r.left>1568);
  await dock.restore();assert.deepEqual(r,initial);
  mode=2;assert(!await dock.park(w,()=>true));mode=4;
  min=2200;assert(!await dock.park(w,()=>true));min=360;
  refused=true;assert(!await dock.park(w,()=>true));refused=false;
  await dock.restore();assert.deepEqual(r,initial);
  assert(await dock.park(w,()=>true));r.left-=16;
  const manual={...r};await dock.restore();assert.deepEqual(r,manual);
});

test('desktop never falls back from a denied manual grant or overrides editor-only mode',()=>{
  for(const mode of [0,2]){
    const {c,state,events}=desktop(mode);
    state.auth=2;
    for(const permissions of [0,1,2]) {state.permissions=permissions;c.request();c.confirm();}
    assert.deepEqual(events,[]);
  }
  const {c,state,events}=desktop(2);
  state.auth=2;c.request();state.auth=-1;c.refresh(true);c.confirm();
  assert.deepEqual(events,['request','stop']);
});

test('desktop ignores double clicks with ACL; denied temporary grants do not linger',()=>{
  const {c,state,events}=desktop(2);
  state.auth=2;c.request();c.confirm();state.now+=590;c.refresh(true);c.confirm();
  assert.deepEqual(events,['request']);
  state.now+=20;c.refresh(true);c.confirm();assert(c.enabled);
  const other=desktop();
  other.c.request();other.state.auth=0;other.c.refresh(true);
  assert(!other.c.pending && !other.c.ready);
  assert.deepEqual(other.events,['request','stop']);
});

test('desktop control lasts beyond 120 seconds and a window callback restores the reapply action',()=>{
  const {c,state,handlers,grant,ticks,events}=desktop();
  const source=read('main/ets/pages/PcHostPage.ets');
  const start=source.indexOf('  private refresh(): void');
  const end=source.indexOf('  private start(): void',start);
  assert(start>=0 && end>start);
  const {Host}=ark('pages/PcHostPage',{
    Date:{now:()=>state.now}, PcHostDemo:{mayOpen:()=>true},
    native:{status:()=>({state:5,frames:state.frames})}
  },src=>'export class Host { '+src.slice(start,end)+' }');
  const page=Object.assign(new Host(),{attached:true,desktop:c,desktopUi:c.view(),standby:{active:()=>false},
    trial:{state:5},active:()=>true});
  grant();page.refresh();
  const old=page.desktopUi, oldWindow=handlers.windowEvent, oldRect=handlers.windowRectChange;
  assert(page.controlling && old.enabled && !('seconds' in old));
  state.now+=121000;page.refresh();
  assert(page.controlling && page.desktopUi.enabled);
  oldWindow(3);oldWindow(2);page.refresh();
  assert.equal(events.at(-1),'stop');
  assert(!page.controlling && !page.desktopUi.enabled && !page.desktopUi.pending);
  assert.match(page.desktopUi.note,/本机已接管/);
  assert(old.enabled);
  grant();page.refresh();
  oldRect({});oldWindow(4);ticks[0]();page.refresh();
  assert(page.controlling && page.desktopUi.enabled);
  state.enabled=false;page.refresh();
  assert(!page.controlling && !page.desktopUi.enabled);
  assert.doesNotMatch(source,/同意控制 2 分钟|最长 2 分钟|desktopUi\.seconds/);
  assert.doesNotMatch(source,/if \(this\.desktop\.enabled\)/);
  assert.match(source,/if \(this\.desktop\.mode !== 0 && this\.controlling\)/);
});

test('desktop releases on local takeover, hide, moved bounds, revoke or disconnect; stale pumps stay inert',()=>{
  for (const reason of ['active','hide','resize','bounds','resolution','local','lost','stop','background']) {
    const {c,state,handlers,grant,ticks,events}=desktop();
    grant();
    const stale=ticks[0];
    switch(reason) {
      case 'active':handlers.windowEvent(3);handlers.windowEvent(2);break;
      case 'hide':handlers.windowEvent(4);break;
      case 'resize':handlers.windowRectChange({});break;
      case 'bounds':state.x++;stale();break;
      case 'resolution':state.width=1920;stale();break;
      case 'local':c.cancel(51);break;
      case 'lost':state.enabled=false;c.refresh(true);break;
      case 'stop':c.refresh(false);break;
      case 'background':state.visible=false;stale();state.visible=true;break;
    }
    assert(!c.enabled && !c.ready && !c.pending,reason);
    assert.equal(events.at(-1),'stop',reason);
    assert.deepEqual(handlers,{});
    c.refresh(true);c.confirm();assert(!c.enabled);
    grant();stale();assert(Array.isArray(events.at(-1)));
    ticks[1]();assert.equal(events.at(-1),'pump:true');
  }
});

const kind=process.argv.find(a=>a.startsWith('--package='))?.split('=')[1];
if (kind) test('inspect built HAP: ' + kind, () => {
  assert(['demo','normal','session','acl','pc','mobile'].includes(kind));
  const demo = !['normal','mobile'].includes(kind);
  const acl = kind==='acl'||kind==='pc';
  const desktop = kind==='session'||acl;
  const hap=process.argv[3] || 'entry/build/default/outputs/default/entry-default-unsigned.hap';
  const tar = (...args)=>require('node:child_process').execFileSync('tar',args,{encoding:'utf8'});
  const files=tar('-tf',hap).split(/\r?\n/);
  const {app,module:m} = JSON.parse(tar('-xOf',hap,'module.json'));
  assert.equal(app.bundleName,'com.yinhe.starrustdesk');
  if (kind==='mobile'||kind==='pc') assert(!app.debug);
  if (kind==='mobile'||kind==='pc') {
    const pkg = JSON.parse(tar('-xOf',hap,'pack.info')).packages.filter(p=>p.deviceType.includes(m.deviceTypes[0]));
    assert.equal(pkg.length,1);
    assert.equal(pkg[0].name,'entry-'+kind);
    const index=require('node:child_process').execFileSync('tar',['-xOf',hap,'resources.index'],{maxBuffer:32*1024*1024});
    assert.equal(index.includes('pc_host_beta'),kind==='pc');
  }
  if (kind==='mobile') assert.deepEqual([...m.deviceTypes].sort(),['phone','tablet']);
  assert.equal(m.pages,desktop?'$profile:pc_desktop_pages':demo?'$profile:pc_host_pages':'$profile:main_pages');
  const routeFile='resources/base/profile/'+m.pages.slice('$profile:'.length)+'.json';
  const routes=JSON.parse(tar('-xOf',hap,routeFile)).src;
  assert.equal(routes.includes('pages/PcHostPage'),demo);
  assert.equal(routes.includes('pages/PcHostEditor'),kind==='demo');
  assert.equal(files.includes('resources/base/profile/pc_host_pages.json'),demo);
  assert.equal(files.includes('resources/base/profile/pc_desktop_pages.json'),demo);
  assert.deepEqual(files.filter(f=>f.endsWith('libsesame_lan_host.so')),
    demo?['libs/arm64-v8a/libsesame_lan_host.so']:[]);
  assert(!files.some(f=>f.endsWith('libsunshine_stream_exp.so')));
  assert.deepEqual(m.requestPermissions.map(p=>p.name).filter(n=>/CONTROL_DEVICE|CUSTOM_SCREEN_RECORDING|READ_PASTEBOARD/.test(n)).sort(),
    acl?['ohos.permission.CONTROL_DEVICE','ohos.permission.CUSTOM_SCREEN_RECORDING']:[]);
  if (desktop) {
    const lib=require('node:child_process').execFileSync('tar',['-xOf',hap,'libs/arm64-v8a/libsesame_lan_host.so'],
      {maxBuffer:256*1024*1024});
    assert(lib.includes('desktopEnable'));
    assert(lib.includes('desktopPump'));
    assert(lib.includes('OH_AVScreenCapture_SetSelectionCallback'));
    assert.equal(lib.includes('ohos.permission.CONTROL_DEVICE'),acl);
    assert.equal(lib.includes('ohos.permission.CUSTOM_SCREEN_RECORDING'),acl);
  }
  if(demo) {
    if(kind!=='pc')assert(app.debug);
    assert.deepEqual(m.deviceTypes,['2in1']);
  } else {
    assert(m.deviceTypes.includes('phone') && m.deviceTypes.includes('tablet'));
  }
});
