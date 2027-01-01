'use strict';
const fs=require('node:fs'), path=require('node:path'), vm=require('node:vm'), assert=require('node:assert/strict');
const ts=require('C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const root=path.resolve(__dirname,'..');
const read=p=>fs.readFileSync(path.join(root,p),'utf8').replace(/\r/g,'');
const source=read('entry/src/main/ets/pages/ConnectionPage.ets');
const editor=read('entry/src/main/ets/widget/SavedConnectionEditorDialog.ets');
const model=read('entry/src/main/ets/model/SavedConnectionEditing.ets').replace(/^import .*$/gm,'').replace(/export /g,'');
const cryptoFramework={createMd(name) {
  const md=require('node:crypto').createHash(name);
  return { updateSync:({data})=>md.update(data), digestSync:()=>({data:md.digest()}) };
}};
const publicScope='network-v2-'+require('node:crypto').createHash('sha256').update(JSON.stringify(['network-v2','',''])).digest('hex');
function method(s,name){const start=s.search(new RegExp(`\\n  (?:private )?(?:async )?${name}\\(`));assert(start>=0,name);return s.slice(start,s.indexOf('\n  }',start)+4);}
const names=['openRemotePage','saveCurrentConnection','currentConnectionScope','findDuplicateConnection','showDuplicateConnection',
  'offerSavedChoices','chooseSavedConnection','quickEndpointReady','connectQuickChoice','groupNameForId',
  'requestForCurrentForm','requestForSavedConnection','saveConnectionDraft','cloneSavedConnections','persistSavedConnections',
  'encodeSavedConnections','savedConnectionsCurrent','loadConnectionGroups','cloneConnectionGroups',
  'savedConnectionForPassword','hasSavedConnectionPassword','connectionPasswordForUse','connectSavedConnection','ensureSavedNetwork',
  'offerCurrentServerConnection','freshSourceCurrent','connectionServerLabel',
  'clearConnectionForm','normalizeRemoteId','rememberVerifiedConnectionPassword','saveEditedConnection','readEditorGameMode','onRemoteIdChanged','closeConnectionEditor','openNewSavedConnection','connectionFormSignature','loadSavedConnections'];
function compile(s,ctx){const out=ts.transpileModule(s,{compilerOptions:{target:ts.ScriptTarget.ES2021},reportDiagnostics:true});assert.equal(out.diagnostics.length,0);vm.runInContext(out.outputText,ctx);}
const row=(id,remoteId,name='Office',password='old-secret')=>({id,remoteId,name,password,performancePreset:'smooth',groupId:'work',serverScope:publicScope});
function fixture(rows=[]){
  const options=new Map(),secrets=new Map(),osSecrets=new Map(),security=new Map(),bindings=new Map(),logs=[],gamePrefs=new Map();
  let dirty=0, dialog, failRows=false, failSecret=false, failOs=false, pause;
  for(const r of rows)if(r.password)secrets.set(r.id,r.password);
  const context=vm.createContext({
    cryptoFramework,util:{TextEncoder:class { encodeInto(value){return new TextEncoder().encode(value);} }},
    RemotePeerPreferences:class { constructor(server,peer){this.key=`${server || ''}:${peer}`;} get(){return gamePrefs.get(this.key)||'';} set(_key,value){gamePrefs.set(this.key,value);return true;} flush(){return true;} dispose(){} },
    CREDENTIAL_ALIASES_OPTION:'credential-aliases-v1',
    RustDeskNapi:{getOption:k=>options.get(k)||'',setOption:(k,v)=>{if(k==='saved-connections'&&failRows)return -1;options.set(k,v);return 0;},appendDiagnosticLog:(...a)=>logs.push(a),
      commitCloudRestore:(keys,before,after)=>{
        if(failRows)return -2;
        if(keys.some((k,i)=>(options.get(k)||'')!==before[i]))return -3;
        keys.forEach((k,i)=>options.set(k,after[i]));return 0;
      }},
    CredentialStore:{load:async id=>secrets.get(id)||'',save:async(id,p)=>{if(pause)await pause;if(failSecret){failSecret=false;secrets.delete(id);return;}if(p)secrets.set(id,p);else secrets.delete(id);}},
    RemoteSecurityStore:{options:id=>security.get(id)||{lockAfterDisconnect:false,privacyMode:false,autoUnlock:false},
      saveOptions:(id,o)=>security.set(id,o),loadOsPassword:async id=>osSecrets.get(id)||'',
      saveOsPassword:async(id,p)=>{if(failOs){failOs=false;osSecrets.delete(id);bindings.delete(id);throw Error('OS asset add failed');}if(p)osSecrets.set(id,p);else osSecrets.delete(id);bindings.set(id,'new-binding');},
      removeOsPassword:async id=>{osSecrets.delete(id);bindings.delete(id);},
      serverBinding:id=>bindings.get(id)||'',restoreServerBinding:(id,b)=>b?bindings.set(id,b):bindings.delete(id)},
    CloudSyncService:{markLocalChanged:()=>dirty++,getLastRestoreOperationId:()=>'',recordUi:()=>{}},PerformanceSettings:{normalize:v=>v},translate:v=>v,
    promptAction:{showToast:()=>{}},Date,Math
  });
  compile(model+`\nclass ConnectionSaveConflict extends Error {}\nclass Page {${names.map(n=>method(source,n)).join('\n')}} globalThis.Page=Page; globalThis.Editing=SavedConnectionEditing;`,context);
  const p=Object.assign(new context.Page(),{savedConnections:rows.map(r=>({...r})),savedChoices:[],savedConnectionsVersion:0,selectedConnectionId:'',
    savedConnectionsLoadState:'ready',savedConnectionsBaseline:'',savedCredentialAliases:'',savedGroupsBaseline:'',
    remoteId:'',connectionName:'',password:'',passwordEditMode:'keep',selectedGroupId:'work',performancePreset:'smooth',
    homeTabActive:true,serverConfigVersion:1,routeLookup:0,
    lockAfterDisconnect:false,privacyMode:false,autoUnlock:false,osPasswordDraft:'',clearOsPassword:false,hasStoredOsPassword:false,
    editingConnectionGeneration:1,editingConnectionId:'',creatingSavedConnection:false,connectionGroups:[],lastSavedHomepageId:'',savePageActive:true,savingConnection:false,uiLanguage:'zh-Hans',savedConnectionsLoadGeneration:0,savedConnectionsCloudRevision:0});
  p.makeConnectionId=remoteId=>`${remoteId}-${Date.now()}-${p.savedConnectionsVersion}`;
  const os=read('entry/src/main/ets/service/RemoteSecurityStore.ets');
  const osCode=os.replace(/^import .*$/gm,'').replace('export class RemoteSecurityStore', 'class ActualStore');
  compile(osCode+'\nglobalThis.RealStore=ActualStore;',context);
  context.RemoteSecurityStore.previousNetwork=context.RealStore.previousNetwork;
  context.RemoteSecurityStore.currentServer=context.RealStore.currentServer;
  context.RemoteSecurityStore.isCurrentServer=context.RealStore.isCurrentServer;
  context.CredentialStore.loadStrict=context.CredentialStore.load;
  context.CredentialStore.validConnectionId=id=>!!id;
  context.CredentialStore.migrateInline=context.CredentialStore.save;
  p.validGroupId=id=>['work','home'].includes(id)?id:'';
  p.refreshSavedConnectionOnlineStates=()=>{};
  p.getUIContext=()=>({showAlertDialog:d=>{dialog=d;},getPromptAction:()=>context.promptAction});
  p.onConnect=(fileOnly,request)=>{p.connectionRequest=request;p.requestFileOnly=fileOnly;};
  p.editSavedConnection=r=>{p.openedEditor=r.id;}; p.showSavedTip=()=>{};
  p.connectionEditorController={close:()=>{},open:()=>{p.editorOpened=true;}};
  p.persistSavedConnections(p.savedConnections,false);
  return {p,context,options,secrets,osSecrets,security,bindings,logs,gamePrefs,get dirty(){return dirty;},get dialog(){return dialog;},
    failRows:()=>{failRows=true;},failSecret:()=>{failSecret=true;},failOs:()=>{failOs=true;},pause:()=>{let resolve;pause=new Promise(r=>{resolve=r;});return()=>{pause=undefined;resolve();};}};
}
const draft=(f,r)=>({...f.context.Editing.empty(),remoteId:r.remoteId,name:r.name,groupId:r.groupId,performancePreset:r.performancePreset});
let count=0;
async function test(name,fn){await fn();count++;console.log('PASS '+name);}
(async()=>{
 await test('old inline passwords survive deferred system-store writes and are removed only after verification',async()=>{
   const f=fixture(),r={...row('inline','456'),serverScope:undefined};
   const original=JSON.stringify([r]);f.options.set('saved-connections',original);f.failSecret();
   await f.p.loadSavedConnections();assert.equal(f.options.get('saved-connections'),original);
   await f.p.loadSavedConnections();assert.equal(f.secrets.get('inline'),'old-secret');
   assert(!f.options.get('saved-connections').includes('old-secret'));assert(!JSON.stringify(f.logs).includes('old-secret'));
 });
 await test('loading, unreadable and partially migrated lists cannot be saved over; retry keeps every record',async()=>{
   for(const mode of ['pending','read','migration','write']){
     const a=row('a','123456'),b=row('b','654321'),f=fixture([a,b]),p=f.p,c=f.context.CredentialStore;
     if(mode==='migration'||mode==='write'){
       const saved=JSON.parse(f.options.get('saved-connections'));saved[1].passwordEnc='dummy-inline';
       f.options.set('saved-connections',JSON.stringify(saved));f.secrets.delete('b');
       if(mode==='migration')f.failSecret();
     }
     const raw=f.options.get('saved-connections'),original=c.loadStrict,commit=f.context.RustDeskNapi.commitCloudRestore;
     p.savedConnections=[];p.remoteId='777777';
     let release;const block=new Promise(resolve=>release=resolve);
     c.loadStrict=async id=>{
       if(id==='b'&&mode==='pending')await block;
       if(id==='b'&&mode==='read')throw Error('locked');
       return original(id);
     };
     if(mode==='write')f.context.RustDeskNapi.commitCloudRestore=()=>-2;
     const loading=p.loadSavedConnections();
     if(mode!=='pending')await loading;
     assert.equal(p.savedConnectionsLoadState,mode==='pending'?'loading':'failed');
     await assert.rejects(p.saveCurrentConnection(),/尚未就绪/);
     await assert.rejects(p.saveConnectionDraft(draft(f,row('c','777777'))),/尚未就绪/);
     assert.equal(f.options.get('saved-connections'),raw);assert.equal(f.dirty,0);
     release();await loading;c.loadStrict=original;f.context.RustDeskNapi.commitCloudRestore=commit;
     await p.loadSavedConnections();assert.equal(p.savedConnectionsLoadState,'ready');
     assert.equal(await p.saveCurrentConnection(),true);
     assert.deepEqual(JSON.parse(f.options.get('saved-connections')).map(r=>r.remoteId).sort(),['123456','654321','777777']);
     assert(!f.options.get('saved-connections').includes('dummy-inline'));assert.equal(f.dirty,1);
     assert.equal(f.secrets.get('b'),mode==='migration'||mode==='write'?'dummy-inline':'old-secret');
   }
 });
 await test('a newer credential alias or list invalidates the page before a write or password lookup',async()=>{
   for(const key of ['saved-connections','credential-aliases-v1']){
     const f=fixture([row('a','123456')]);f.p.remoteId='123456';
     f.options.set(key,'[]');assert.equal(f.p.connectionPasswordForUse(),'');
     f.p.remoteId='654321';await assert.rejects(f.p.saveCurrentConnection(),/尚未就绪/);
     assert.equal(f.options.get(key),'[]');assert.equal(f.dirty,0);
   }
 });
 await test('a v1 peer after a relay switch is offered for confirmation instead of silently duplicating it',async()=>{
   const f=fixture(),p=f.p;
   f.options.set('custom-rendezvous-server','id.example');f.options.set('relay-server','new.example');
   const r={...row('legacy','123456'),serverScope:f.context.Editing.legacyNetwork('id.example','old.example')};
   f.secrets.set(r.id,r.password);p.persistSavedConnections([r],false);await p.loadSavedConnections();p.remoteId=r.remoteId;
   assert.equal(await p.saveCurrentConnection(),false);assert.equal(p.savedConnections.length,1);
   await assert.rejects(p.saveConnectionDraft(draft(f,r)),/已保存/);
   f.dialog.buttons[0].action();assert.equal(p.connectionRequest,undefined);
   f.dialog.buttons.find(b=>b.value==='确认绑定').action();assert.equal(p.savedConnections.length,1);
   assert.equal(p.connectionRequest.savedId,r.id);assert.equal(p.connectionRequest.draft.password,r.password);
 });
 await test('relay edit, removal and default ports preserve passwords; ID port and case-sensitive keys isolate them',async()=>{
   const f=fixture(),opts=f.options,p=f.p,E=f.context.Editing;
   opts.set('key','Key-A');opts.set('custom-rendezvous-server',' HBBS.example ');
   const scope=p.currentConnectionScope();
   assert.equal(scope,E.network('hbbs.example:21116','Key-A'));
   assert.equal(E.network('2001:db8::1','x'),E.network('[2001:db8::1]:21116','x'));
   assert.notEqual(scope,E.network('hbbs.example:21117','Key-A'));
   assert.notEqual(E.network('wss://host.example/Foo','k'),E.network('wss://host.example/foo','k'));
   assert.notEqual(scope,E.network('hbbs.example','key-A'));
   const device={...row('keep','123456'),serverScope:scope};p.savedConnections=[device];
   p.persistSavedConnections([device],false);f.secrets.set('keep',device.password);
   p.remoteId=device.remoteId;
   for(const relay of ['relay-a.example','relay-b.example:41117','']){
     opts.set('relay-server',relay);await p.loadSavedConnections();
     assert.equal(p.savedConnections[0].serverScope,scope);assert.equal(p.connectionPasswordForUse(),'old-secret');
     p.connectSavedConnection(device,true);assert.equal(p.connectionRequest.savedId,'keep');assert.equal(p.requestFileOnly,true);
   }
   p.connectionRequest=undefined;
   for(const [server,key] of [['other','Key-A'],['hbbs.example','Key-B'],['hbbs.example','']]){
     opts.set('custom-rendezvous-server',server);opts.set('key',key);
     assert.equal(p.connectionPasswordForUse(),'');p.connectSavedConnection(device);
     assert.equal(p.connectionRequest,undefined);assert.equal(f.dialog.secondaryButton.value,'仅用 ID 连接');
     f.dialog.primaryButton.action();assert.equal(p.connectionRequest,undefined);
   }
   assert.equal(f.secrets.get('keep'),'old-secret');
   assert.doesNotMatch(JSON.stringify(f.logs),/secret|example|Key-|123456/);
 });
 await test('only a single pinned and bound ID may use a local reference on a different route',async()=>{
   const old=row('old','Device_A-1')
   for(const typed of [false,true])for(const files of [false,true]){
     const f=fixture([old]),p=f.p,calls=[]
     f.options.set('custom-rendezvous-server','new.test');f.options.set('key','Key-A')
     f.context.CredentialStore.pinnedRouteAlias=async id=>id==='old'?'physical-asset':''
     Object.assign(p,{remoteId:old.remoteId,pcPane:false})
     Object.assign(f.context,{AppStorage:{setOrCreate(){}},RemotePageRoute:{open(){}},
       ConnectionStatus:{CONNECTED:2,WAITING_2FA:4,CONNECTING:1,WAITING_PASSWORD:5,WAITING_PEER_APPROVAL:6},
       RustDeskTheme:{ERROR:0,WARNING:1},ConnectionService:{connect:async(...args)=>{
         assert.ok(args[13]());calls.push(args);return 1
       }}})
     compile('class RealPage {'+method(source,'onConnect')+'} globalThis.dial=RealPage.prototype.onConnect;',f.context)
     p.syncConnectionState=()=>0;p.onConnect=f.context.dial
     if(typed)await p.onConnect(files)
     else p.connectSavedConnection(old,files)
     await new Promise(r=>setImmediate(r))
     assert.equal(calls.length,1)
     const a=calls[0];assert.equal(a[0],old.remoteId);assert.equal(a[1],'');assert.equal(a[3],files)
     assert.equal(a[5],'');assert.equal(a[8],typed?'route':'fresh');assert.equal(a[14],'physical-asset')
     assert.equal(p.savedConnections.length,1);assert.equal(f.dirty,0)
     const bindings=[]
     f.context.CredentialStore.pinRoute=async(...args)=>{bindings.push(args)}
     await a[9]('new-example','a'.repeat(64))
     assert.equal(p.savedConnections.length,2)
     assert.notEqual(p.savedConnections[0].id,old.id)
     assert.equal(f.secrets.get(old.id),old.password)
     assert.deepEqual(bindings,[[p.savedConnections[0].id,'new-example','a'.repeat(64)]])
     assert.doesNotMatch(JSON.stringify(f.logs),/physical-asset|old-secret|new\.test|Device_A/)
   }
   const f=fixture([old]),p=f.p,E=f.context.Editing
   f.options.set('custom-rendezvous-server','new.test');f.options.set('key','K')
   const pick=(rows,id=old.remoteId)=>E.routeCandidate(rows,id,p.currentConnectionScope(),'new.test','K')
   assert.equal(pick([old]),old)
   assert.equal(pick([old,{...old,id:'second'}]),undefined)
   assert.equal(pick([{...old,serverScope:undefined}]),undefined)
   assert.equal(pick([{...old,linkedDeviceId:'other'}]),undefined)
   assert.equal(pick([{...old,remoteId:'192.0.2.1'}],'192.0.2.1'),undefined)
   f.context.CredentialStore.pinnedRouteAlias=async()=>'asset'
   p.connectSavedConnection(old);p.serverConfigVersion++
   await new Promise(r=>setImmediate(r));assert.equal(p.connectionRequest,undefined)
 })
 await test('foreign ID opens a fresh verified control or file session and saves separately only on acceptance',async()=>{
   for(const files of [false,true])for(const pc of [false,true]){
     const old=row('old','Device_A-1'),f=fixture([old]),p=f.p,calls=[];
     f.options.set('custom-rendezvous-server','wss://new.example/path?token=hidden');
     f.security.set(old.id,{lockAfterDisconnect:true,privacyMode:true,autoUnlock:true});
     f.osSecrets.set(old.id,'old-os-secret');
     f.context.RustDeskNapi.validPcTarget=id=>id===old.remoteId;
     Object.assign(p,{remoteId:old.remoteId,password:'typed-secret',osPasswordDraft:'typed-os-secret',autoUnlock:true,
       pcPane:pc,pcRelay:pc,pcWatch:false,pcDialTicket:()=>7,beforeRemote:(peer,t)=>peer===old.remoteId&&t===7});
     Object.assign(f.context,{AppStorage:{setOrCreate(){}},RemotePageRoute:{open(){}},
       ConnectionStatus:{CONNECTED:2,WAITING_2FA:4,CONNECTING:1,WAITING_PASSWORD:5,WAITING_PEER_APPROVAL:6},
       RustDeskTheme:{ERROR:0,WARNING:1},ConnectionService:{connect:async(...args)=>{
         assert.ok(args[13]());calls.push(args);return 1;
       }}});
     compile('class RealPage {'+method(source,'onConnect')+'} globalThis.dial=RealPage.prototype.onConnect;',f.context);
     p.syncConnectionState=()=>0;p.onConnect=f.context.dial;
     const baseline=f.options.get('saved-connections');
     p.connectSavedConnection(old,files);assert.equal(calls.length,0);
     assert.match(f.dialog.message,/new\.example/);assert.doesNotMatch(f.dialog.message,/token|hidden|secret/);
     const confirm=f.dialog.secondaryButton.action;confirm();confirm();
     assert.equal(calls.length,1);
     const a=calls[0];assert.equal(a[0],old.remoteId);assert.equal(a[1],'');assert.equal(a[3],files);
     assert.equal(a[4].autoUnlock,false);assert.equal(a[4].privacyMode,false);assert.equal(a[4].lockAfterDisconnect,false);
     assert.equal(a[5],'');assert.equal(a[7],undefined);assert.equal(a[8],'fresh');assert.equal(a[10],false);
     assert.equal(a[11],pc);
     assert.equal(f.options.get('saved-connections'),baseline);assert.equal(f.dirty,0);
     await a[9]('verified-secret');
     assert.equal(p.savedConnections.length,2);
     const fresh=p.savedConnections[0];assert.notEqual(fresh.id,old.id);
     assert.equal(fresh.serverScope,p.currentConnectionScope());assert.equal(fresh.groupId,old.groupId);
     assert.equal(fresh.name,old.name);assert.equal(f.secrets.get(fresh.id),'verified-secret');
     assert.equal(f.osSecrets.has(fresh.id),false);assert.equal(f.security.get(fresh.id).autoUnlock,false);
     assert.equal(f.secrets.get(old.id),old.password);assert.equal(f.osSecrets.get(old.id),'old-os-secret');
     assert.equal(p.savedConnections[1].serverScope,publicScope);assert.equal(p.password,'typed-secret');
     p.password='';await p.loadSavedConnections();assert.equal(p.connectionPasswordForUse(),'verified-secret');
     f.options.delete('custom-rendezvous-server');assert.equal(p.connectionPasswordForUse(),old.password);
     assert.doesNotMatch(JSON.stringify(f.logs)+f.options.get('saved-connections'),/secret|example|hidden/);
   }
 });
 await test('fresh login rejects stale dialogs and stale or failed saves without touching either network',async()=>{
   for(const fault of ['cancel','key','server','version','rows','aliases','hidden','busy','save-change','save-failure','duplicate']){
     const old=row('old','123456'),f=fixture([old]),p=f.p;
     f.options.set('key','Changed');p.connectSavedConnection(old);
     const confirm=f.dialog.secondaryButton.action;
     if(fault==='cancel')f.dialog.primaryButton.action();
     if(fault==='key')f.options.set('key','Next');
     if(fault==='server')p.serverConfigVersion++;
     if(fault==='version')p.savedConnectionsVersion++;
     if(fault==='rows')f.options.set('saved-connections','[]');
     if(fault==='aliases')f.options.set('credential-aliases-v1','{}');
     if(fault==='hidden')p.homeTabActive=false;
     if(fault==='busy')p.preparingAccount=true;
     const before=f.options.get('saved-connections');confirm();
     if(['save-change','save-failure','duplicate'].includes(fault)){
       assert.equal(p.connectionRequest.savedId,'');
       if(fault==='save-change')p.savedConnectionsVersion++;
       if(fault==='save-failure')f.failRows();
       if(fault==='duplicate')p.savedConnections.push({...row('other',old.remoteId),serverScope:p.currentConnectionScope()});
       await assert.rejects(p.rememberVerifiedConnectionPassword(p.connectionRequest,undefined,'new-secret'),/could not be saved/);
     }else assert.equal(p.connectionRequest,undefined,fault);
     assert.equal(f.options.get('saved-connections'),before);assert.equal(f.secrets.size,1);
     assert.equal(f.secrets.get('old'),old.password);assert.equal(f.dirty,0);
   }
 });
 await test('only explicit bare ID dials can cross a known server boundary',()=>{
   for(const remoteId of ['192.0.2.9','[2001:db8::1]','host:21118','123@host','123/r','123?key=other','a.b']){
     const old=row('old',remoteId),f=fixture([old]);
     f.options.set('key','changed');f.p.connectSavedConnection(old);
     assert.equal(f.dialog,undefined);assert.equal(f.p.connectionRequest,undefined);
   }
   const linked={...row('ip','192.0.2.58'),linkedDeviceId:'Linked'},old=row('old','Ab-C');
   const f=fixture([old,linked]),p=f.p;
   f.options.set('key','changed');p.connectSavedConnection(linked,true);p.connectSavedConnection(old,false,true);
   p.ensureSavedNetwork(old,()=>assert.fail('non-dial access'));
   assert.equal(f.dialog,undefined);assert.equal(p.connectionRequest,undefined);
   const other={...row('new',old.remoteId,'Other','same-id-secret'),serverScope:p.currentConnectionScope()};
   p.savedConnections.push(other);p.persistSavedConnections(p.savedConnections,false);
   p.connectSavedConnection(old);f.dialog.secondaryButton.action();
   assert.equal(p.connectionRequest.draft.password,'');assert.equal(p.connectionRequest.freshSource.canSave,false);
   p.connectSavedConnection(other);assert.equal(p.connectionRequest.draft.password,'same-id-secret');
 });
 await test('unscoped and v1 IDs may reauthenticate without ever binding or revealing the legacy credential',async()=>{
   for(const kind of ['v1','unscoped','conflict']){
     const f=fixture(),p=f.p,E=f.context.Editing;
     const old={...row('old','123456'),serverScope:kind==='v1'?E.legacyNetwork('a.example','relay.example'):undefined};
     f.options.set('custom-rendezvous-server','b.example');f.secrets.set(old.id,old.password);
     if(kind==='conflict')f.bindings.set(old.id,E.network('a.example','old-key'));
     p.persistSavedConnections([old],false);await p.loadSavedConnections();p.remoteId=old.remoteId;
     const baseline=f.options.get('saved-connections');
     assert.equal(p.quickEndpointReady(true),false);
     if(kind==='conflict'){
       assert.equal(f.dialog.buttons,undefined);f.dialog.secondaryButton.action();
     }else{
       f.dialog.buttons.find(b=>b.value==='仅用 ID 连接').action();
       f.dialog.buttons.find(b=>b.value==='确认绑定').action(); // stale second action cannot rebind
     }
     assert.equal(p.requestFileOnly,true);assert.equal(p.connectionRequest.draft.password,'');
     assert.equal(p.connectionRequest.savedId,'');assert.equal(f.options.get('saved-connections'),baseline);
     await p.rememberVerifiedConnectionPassword(p.connectionRequest,undefined,'new-secret');
     await p.loadSavedConnections();
     assert.equal(p.savedConnections.length,2);assert.equal(p.savedConnections[0].password,'new-secret');
     assert.equal(p.savedConnections[0].serverScope,p.currentConnectionScope());
     assert.equal(p.savedConnections[1].serverScope,old.serverScope);assert.equal(f.secrets.get(old.id),old.password);
     assert.equal(p.connectionPasswordForUse(),''); // multiple candidates must not be guessed
     assert.doesNotMatch(f.options.get('saved-connections')+JSON.stringify(f.logs),/secret|example|old-key/);
   }
 });
 await test('legacy rows only bind with one explicit consent and keep the physical credential, link and group',async()=>{
   for(const version of ['v1','unscoped']){
     const f=fixture(),p=f.p,opts=f.options;
     opts.set('custom-rendezvous-server','id.example');opts.set('relay-server','new.example');opts.set('key','Key-A');
     const legacy=version==='v1'?f.context.Editing.legacyNetwork('id.example','old.example'):undefined;
     const r={...row('legacy','192.0.2.9'),serverScope:legacy,linkedDeviceId:'My-ID'};
     p.persistSavedConnections([r],false);f.secrets.set(r.id,r.password);await p.loadSavedConnections();p.remoteId=r.remoteId;
     const baseline=opts.get('saved-connections');assert.equal(p.connectionPasswordForUse(),'');
     p.connectSavedConnection(r);assert.equal(p.connectionRequest,undefined);
     f.dialog.primaryButton.action();assert.equal(opts.get('saved-connections'),baseline);
     p.connectSavedConnection(r,true);f.dialog.secondaryButton.action();
     assert.equal(p.connectionRequest.draft.password,'old-secret');assert.equal(p.requestFileOnly,true);
     assert.equal(p.connectionRequest.draft.linkedDeviceId,'My-ID');
     assert.deepEqual(JSON.parse(opts.get('saved-connections')),[{...JSON.parse(baseline)[0],serverScope:p.currentConnectionScope()}]);
     assert.equal(f.secrets.get('legacy'),'old-secret');assert.equal(f.dirty,1);
     opts.set('relay-server','next.example');await p.loadSavedConnections();
     assert.equal(p.connectionPasswordForUse(),'old-secret');
     assert.doesNotMatch(JSON.stringify(f.logs),/secret|example|Key-|192\.0/);
   }
 });
 await test('cancel, write failure, racing changes and invalid scopes never send or lose a legacy password',()=>{
   for(const mode of ['changed','write','rows','invalid','duplicate','binding','hidden']){
     const r={...row('old','123456'),serverScope:mode==='invalid'?'network-v9-corrupt':undefined};
     const f=fixture(mode==='duplicate'?[r,row('other','123456')]:[r]),p=f.p;
     p.connectSavedConnection(r);
     if(mode==='changed')f.options.set('key','different');
     if(mode==='binding')f.bindings.set(r.id,f.context.Editing.network('new.example','changed'));
     if(mode==='hidden')p.homeTabActive=false;
     if(mode==='write')f.failRows();
     if(mode==='rows')f.options.set('saved-connections','[]');
     const before=f.options.get('saved-connections');
     if(mode==='invalid')assert.equal(f.dialog,undefined);else f.dialog.buttons.find(b=>b.value==='确认绑定').action();
     assert.equal(f.options.get('saved-connections'),before);assert.equal(p.connectionRequest,undefined);
     assert.equal(f.secrets.get('old'),'old-secret');
   }
 });
 await test('a matching old OS binding proves the original ID and public key even after switching relay',async()=>{
   const f=fixture(),E=f.context.Editing,p=f.p,opts=f.options;
   const r={...row('legacy','123456'),serverScope:E.legacyNetwork('id.example','old.example')};
   p.persistSavedConnections([r],false);f.secrets.set(r.id,r.password);
   f.bindings.set(r.id,JSON.stringify(['id.example','old.example','Key-A']));
   opts.set('custom-rendezvous-server','id.example');opts.set('relay-server','new.example');opts.set('key','Key-A');
   await p.loadSavedConnections();p.remoteId=r.remoteId;
   assert.equal(p.connectionPasswordForUse(),'old-secret');assert.equal(f.context.RemoteSecurityStore.isCurrentServer(r.id),true);
   opts.set('key','Key-B');assert.equal(p.connectionPasswordForUse(),'');
   assert.equal(f.context.RemoteSecurityStore.isCurrentServer(r.id),false);
 });
 await test('control and file-only dispatch only the linked ID with mandatory verification; malformed links do not dial',async()=>{
   const f=fixture([{...row('a','192.0.2.1'),linkedDeviceId:'VerifiedID'}]), calls=[];
   Object.assign(f.context,{AppStorage:{setOrCreate(){}},RemotePageRoute:{open(){}},ConnectionStatus:{CONNECTED:2,WAITING_2FA:4,CONNECTING:1,WAITING_PASSWORD:5,WAITING_PEER_APPROVAL:6},
     RustDeskTheme:{ERROR:0,WARNING:1},ConnectionService:{connect:async(...args)=>{calls.push(args);return 1;}}});
   compile('class RealPage {'+method(source,'onConnect')+'} globalThis.dial=RealPage.prototype.onConnect;',f.context);
   f.p.syncConnectionState=()=>0;
   for(const files of [false,true]){
     f.p.isConnecting=false;await f.context.dial.call(f.p,files,f.p.requestForSavedConnection(f.p.savedConnections[0]));
     assert.equal(calls.at(-1)[0],'VerifiedID');assert.equal(calls.at(-1)[3],files);assert.equal(calls.at(-1)[8],'linked');
   }
   f.p.isConnecting=false;const r=f.p.requestForSavedConnection(f.p.savedConnections[0]);r.draft.linkedDeviceId='192.0.2.2';
   await f.context.dial.call(f.p,false,r);assert.equal(calls.length,2);
 });
 await test('old relay duplicates require an explicit selection and stay independently editable',async()=>{
   for(const reverse of [true,false]){
     const f=fixture(),p=f.p,E=f.context.Editing,ip='192.0.2.9';
     f.options.set('custom-rendezvous-server','id.example');f.options.set('key','Key-A');
     const rows=['relay-A','relay-B'].map((relay,i)=>{
       const r={...row('old'+i,ip,'same name','secret'+i),linkedDeviceId:'Device'+i,
         serverScope:E.legacyNetwork('id.example',relay)};
       f.secrets.set(r.id,r.password);f.bindings.set(r.id,JSON.stringify(['id.example',relay,'Key-A']));
       return r;
     });
     p.persistSavedConnections(reverse?rows.reverse():rows,false);await p.loadSavedConnections();p.remoteId=ip;
     assert.equal(p.savedConnections.length,2);assert.equal(p.connectionPasswordForUse(),'');
     assert.equal(p.quickEndpointReady(true),false);assert.equal(p.connectionRequest,undefined);
     assert.equal(p.savedChoices.length,2);assert(!JSON.stringify(p.savedChoices).includes('secret'));
     p.chooseSavedConnection('old1');assert.equal(p.requestFileOnly,true);
     assert.equal(p.connectionRequest.draft.password,'secret1');assert.equal(p.connectionRequest.draft.linkedDeviceId,'Device1');
     p.connectionRequest=undefined;p.quickEndpointReady(false);p.savedConnectionsVersion++;
     p.chooseSavedConnection('old0');assert.equal(p.connectionRequest,undefined);
     const old=p.savedConnections.find(r=>r.id==='old0');
     await p.saveConnectionDraft({...draft(f,old),name:'changed',linkedDeviceId:old.linkedDeviceId},old.id,'update',old);
     assert.equal(f.secrets.get('old0'),'secret0');assert.equal(f.secrets.get('old1'),'secret1');
     assert.equal(await p.saveCurrentConnection(),false);p.chooseSavedConnection('old1');
     f.dialog.buttons[1].action();assert.equal(p.openedEditor,'old1');
   }
 });
 await test('typed legacy linked IP waits for confirmation; file transfers and control stay verified',async()=>{
   for(const files of [false,true]){
     const ip='192.0.2.5',r={...row('ip',ip),linkedDeviceId:'Linked',serverScope:undefined};
     const f=fixture([r]),p=f.p,calls=[];
     Object.assign(f.context,{AppStorage:{setOrCreate(){}},RemotePageRoute:{open(){}},
       ConnectionStatus:{CONNECTED:2,WAITING_2FA:4,CONNECTING:1,WAITING_PASSWORD:5,WAITING_PEER_APPROVAL:6},
       RustDeskTheme:{ERROR:0,WARNING:1},ConnectionService:{connect:async(...args)=>{calls.push(args);return 1;}}});
     compile('class RealPage {'+method(source,'onConnect')+'} globalThis.dial=RealPage.prototype.onConnect;',f.context);
     p.syncConnectionState=()=>0;p.onConnect=f.context.dial;p.onRemoteIdChanged(ip);
     await p.onConnect(files);assert.equal(calls.length,0);f.dialog.primaryButton.action();assert.equal(calls.length,0);
     await p.onConnect(files);f.dialog.secondaryButton.action();
     assert.equal(calls.length,1);assert.equal(calls[0][0],'Linked');assert.equal(calls[0][3],files);assert.equal(calls[0][8],'linked');
     f.options.set('key','changed');p.isConnecting=false;await p.onConnect(files);assert.equal(calls.length,1);
   }
 });
 await test('linked IP retains original endpoint and strict identity after save, reload and quick connect',async()=>{
   const a=row('a','192.0.2.1'), f=fixture([a]), d=draft(f,a);
   d.linkedDeviceId='Verified-ID';d.passwordMode='replace';d.password='confirmed';
   await f.p.saveConnectionDraft(d,a.id,'update',a);
   f.p.savedConnections=[];await f.p.loadSavedConnections();const item=f.p.savedConnections[0];
   assert.equal(item.remoteId,a.remoteId);assert.equal(item.linkedDeviceId,'Verified-ID');
   f.p.connectSavedConnection(item);assert.equal(f.p.connectionRequest.draft.linkedDeviceId,'Verified-ID');
   f.p.remoteId=a.remoteId;assert.equal(f.p.requestForCurrentForm().draft.linkedDeviceId,'Verified-ID');
   for(const id of ['192.0.2.2','[::1]','id/r','id@server','']){
     await assert.rejects(f.p.saveConnectionDraft({...d,linkedDeviceId:id},a.id,'update',item));
   }
   await assert.rejects(f.p.saveConnectionDraft({...d,linkedDeviceId:undefined,passwordMode:'keep'},a.id,'update',item));
 });
 await test('saved connection editor keeps game mode isolated by server and peer',async()=>{
   const f=fixture();f.p.openNewSavedConnection();const d=draft(f,row('a','game-peer','Game',''));
   assert.equal((await f.p.saveEditedConnection(d,'new',true,true)).success,true);
   assert.equal(f.p.readEditorGameMode('', 'game-peer'),true);
   assert.equal(f.p.readEditorGameMode('', 'other-peer'),false);
   assert.equal(f.p.readEditorGameMode('other-server', 'game-peer'),false);
 });
 await test('new editor and homepage preserve uppercase and mixed-case IDs while removing spacing',()=>{
   const f=fixture();compile(`class Editor {${['identityChanged','changeRemoteId'].map(n=>method(editor,n)).join('\n')}} globalThis.Editor=Editor;`,f.context);
   const e=Object.assign(new f.context.Editor(),{initial:f.context.Editing.empty(),remoteId:'',createNew:true,busy:false});
   for(const [input,expected] of [['C','C'],[' AbCd\u200B123 ','AbCd123'],['MY-PC','MY-PC'],['001234','001234'],['[2001:DB8::ABCD]:21118','[2001:DB8::ABCD]:21118']]){
     e.changeRemoteId(input);assert.equal(e.remoteId,expected);f.p.onRemoteIdChanged(input);assert.equal(f.p.remoteId,expected);
   }
   Object.assign(e,{remoteId:'AbCd123',initial:{...f.context.Editing.empty(),remoteId:'AbCd123'},password:'typed-secret',osPassword:'typed-os',autoUnlock:true});
   e.changeRemoteId('abcd123');assert.equal(e.identityChanged(),true);assert.equal(e.password,'');assert.equal(e.osPassword,'');assert.equal(e.autoUnlock,false);
 });
 await test('mixed-case IDs survive both save flows, persisted reload and direct connection requests',async()=>{
   const f=fixture();f.p.openNewSavedConnection();const d=draft(f,row('a','AbCd123','Work Mac',''));
   d.passwordMode='replace';d.password='Mixed-Secret';assert.equal((await f.p.saveEditedConnection(d,'new')).success,true);f.p.closeConnectionEditor();
   f.p.onRemoteIdChanged('MY-PC');f.p.connectionName='Uppercase';assert.equal(await f.p.saveCurrentConnection(),true);
   const stored=JSON.parse(f.options.get('saved-connections'));assert.deepEqual(stored.map(r=>r.remoteId).sort(),['AbCd123','MY-PC']);
   assert.equal(f.p.cloneSavedConnections(stored).find(r=>r.remoteId==='AbCd123').name,'Work Mac');
   f.p.savedConnections=[];await f.p.loadSavedConnections();const saved=f.p.savedConnections.find(r=>r.remoteId==='AbCd123');f.p.connectSavedConnection(saved);
   assert.equal(f.p.connectionRequest.draft.remoteId,'AbCd123');assert.equal(f.p.connectionRequest.draft.password,'Mixed-Secret');assert.equal(f.secrets.get(saved.id),'Mixed-Secret');
 });
 await test('case-only ID changes cannot reuse passwords, overwrite old rows or inherit security options',async()=>{
   const a=row('a','AbCd123');const f=fixture([a]);Object.assign(f.p,{remoteId:'AbCd123',password:'typed-secret',osPasswordDraft:'typed-os',privacyMode:true});
   f.p.onRemoteIdChanged('abcd123');assert.equal(f.p.password,'');assert.equal(f.p.osPasswordDraft,'');assert.equal(f.p.privacyMode,false);
   assert.equal(f.p.connectionPasswordForUse(),'');assert.equal(f.p.savedConnectionForPassword(),undefined);
   assert.equal(await f.p.saveCurrentConnection(),true);assert.equal(f.p.savedConnections.length,2);assert.equal(f.secrets.get('a'),'old-secret');
   assert.equal(f.p.savedConnections.find(r=>r.remoteId==='abcd123').password,'');
   f.p.onRemoteIdChanged('AbCd123');assert.equal(f.p.connectionPasswordForUse(),'old-secret');assert.equal(await f.p.saveCurrentConnection(),false);
   const g=fixture([row('legacy','abcd123')]);g.p.onRemoteIdChanged('AbCd123');assert.equal(g.p.connectionPasswordForUse(),'');
   assert.equal(await g.p.saveCurrentConnection(),true);assert.equal(g.p.savedConnections.find(r=>r.id==='legacy').remoteId,'abcd123');
 });
 await test('IPv6 comparison ignores hex letter case without rewriting the saved address',async()=>{
   const address='[2001:DB8::ABCD]:21118';const f=fixture();f.p.onRemoteIdChanged(address);assert.equal(await f.p.saveCurrentConnection(),true);
   assert.equal(f.p.savedConnections[0].remoteId,address);assert.equal(JSON.parse(f.options.get('saved-connections'))[0].remoteId,address);
   f.p.onRemoteIdChanged(address.toLowerCase());assert.equal(await f.p.saveCurrentConnection(),false);assert.equal(f.p.savedConnections.length,1);
 });
 await test('save A then type B adds B without clicking New; legacy selected ID cannot overwrite A',async()=>{
   const f=fixture(),p=f.p;p.remoteId='111111';p.connectionName='A';p.password='secret-A';p.passwordEditMode='replace';
   assert.equal(await p.saveCurrentConnection(),true);const original=JSON.stringify(p.savedConnections[0]);const id=p.savedConnections[0].id;
   assert.equal(p.selectedConnectionId,'');assert.equal(p.password,'');
   p.lockAfterDisconnect=true;p.privacyMode=true;p.autoUnlock=true;p.osPasswordDraft='new-os-secret';
   p.onRemoteIdChanged('222222');assert.equal(p.connectionName,'');assert.equal(p.privacyMode,false);assert.equal(p.osPasswordDraft,'');
   p.selectedConnectionId=id;p.connectionName='B';
   assert.equal(await p.saveCurrentConnection(),true);assert.equal(p.savedConnections.length,2);
   assert.equal(JSON.stringify(p.savedConnections.find(r=>r.id===id)),original);assert.equal(f.secrets.get(id),'secret-A');
   assert.equal(p.savedConnections[0].password,'');assert.equal(f.dirty,2);
 });
 await test('duplicate save is blocked without replacing name, password, group or settings',async()=>{
   const r=row('a','123456');const f=fixture([r]);Object.assign(f.p,{remoteId:'123 456',connectionName:'Changed',password:'attack',passwordEditMode:'replace',selectedGroupId:'home'});
   const before=JSON.stringify(f.p.savedConnections);assert.equal(await f.p.saveCurrentConnection(),false);
   assert.equal(JSON.stringify(f.p.savedConnections),before);assert.equal(f.secrets.get('a'),'old-secret');assert.equal(f.dirty,0);
   assert.equal(f.dialog.title,'此连接已保存');assert.equal(f.dialog.buttons.length,3);
   f.dialog.buttons[0].action();assert.equal(f.p.connectionRequest.draft.password,'old-secret');
   f.dialog.buttons[1].action();assert.equal(f.p.openedEditor,'a');
 });
 await test('direct connection uses a private request and does not alter the homepage draft',()=>{
   const r=row('a','123456');const f=fixture([r]);Object.assign(f.p,{remoteId:'other-id',connectionName:'Unsaved',password:'typed',selectedGroupId:'home'});
   f.p.connectSavedConnection(r);assert.equal(f.p.remoteId,'other-id');assert.equal(f.p.connectionName,'Unsaved');assert.equal(f.p.password,'typed');
   assert.equal(f.p.connectionRequest.savedId,'a');assert.equal(f.p.connectionRequest.draft.password,'old-secret');assert.equal(f.dirty,0);
 });
 await test('explicit metadata edit preserves both passwords and immutable identity',async()=>{
   const r=row('a','123456');const f=fixture([r]);f.osSecrets.set('a','os-secret');f.bindings.set('a','original-binding');
   const d=draft(f,r);d.name='Renamed';d.groupId='home';await f.p.saveConnectionDraft(d,'a','update',{...r});
   assert.equal(f.p.savedConnections[0].id,'a');assert.equal(f.p.savedConnections[0].name,'Renamed');
   assert.equal(f.secrets.get('a'),'old-secret');assert.equal(f.osSecrets.get('a'),'os-secret');assert.equal(f.bindings.get('a'),'original-binding');
 });
 await test('changed ID defaults to copy; original credentials and connection remain untouched',async()=>{
   const r=row('a','123456');const f=fixture([r]);f.osSecrets.set('a','os-secret');const d=draft(f,r);d.remoteId='654321';
   await assert.rejects(f.p.saveConnectionDraft(d,'a','update',{...r}),/远端 ID 已改变/);
   await f.p.saveConnectionDraft(d,'a','copy',{...r});assert.equal(f.p.savedConnections.length,2);
   assert.equal(f.p.savedConnections[0].password,'');assert.equal(f.secrets.get('a'),'old-secret');assert.equal(f.osSecrets.get('a'),'os-secret');
   assert.equal(f.osSecrets.has(f.p.savedConnections[0].id),false);
 });
 await test('replace requires an explicit action and clears old-device credentials',async()=>{
   const r=row('a','123456');const f=fixture([r]);f.osSecrets.set('a','os-secret');const d=draft(f,r);d.remoteId='654321';
   await f.p.saveConnectionDraft(d,'a','replace',{...r});assert.equal(f.p.savedConnections.length,1);
   assert.equal(f.p.savedConnections[0].remoteId,'654321');assert.equal(f.secrets.has('a'),false);assert.equal(f.osSecrets.has('a'),false);
 });
 await test('duplicate destination during edit cannot overwrite either row',async()=>{
   const a=row('a','123456'),b=row('b','654321','Home','other-secret');const f=fixture([a,b]);const d=draft(f,a);d.remoteId=b.remoteId;
   for(const action of ['copy','replace'])await assert.rejects(f.p.saveConnectionDraft(d,'a',action,{...a}),/已保存/);
   assert.equal(f.p.savedConnections.length,2);assert.equal(f.secrets.get('a'),'old-secret');assert.equal(f.secrets.get('b'),'other-secret');assert.equal(f.dirty,0);
 });
 await test('changing a destination cannot hide a legacy match and exact bound duplicates take priority',async()=>{
   const a=row('a','123456'),old={...row('legacy','654321'),serverScope:undefined}
   const f=fixture([a,old]),d=draft(f,a);d.remoteId=old.remoteId
   await assert.rejects(f.p.saveConnectionDraft(d,'a','replace',{...a}),/已保存/)
   assert.equal(f.dirty,0);assert.equal(f.secrets.get('legacy'),'old-secret')
   const exact=row('verified','654321'),g=fixture([old,exact])
   assert.equal(g.p.findDuplicateConnection(old.remoteId,publicScope).id,exact.id)
 });
 await test('same ID on a different known network is not globally deduplicated; old rows remain conservative',async()=>{
   const f=fixture();const a=row('a','123456');a.serverScope=f.context.Editing.network('other.example:21116','');f.p.savedConnections=[a];f.p.persistSavedConnections([a],false);
   f.p.remoteId='123456';assert.equal(await f.p.saveCurrentConnection(),true);assert.equal(f.p.savedConnections.length,2);
   assert.notEqual(f.p.savedConnections[0].serverScope,a.serverScope);
   const legacy=fixture([{...row('legacy','123456'),serverScope:undefined}]);legacy.p.remoteId='123456';assert.equal(await legacy.p.saveCurrentConnection(),false);
 });
 await test('saved password replace, clear and empty replacement preserve staged behavior',async()=>{
   const r=row('a','123456');const f=fixture([r]);let d=draft(f,r);d.passwordMode='replace';
   await assert.rejects(f.p.saveConnectionDraft(d,'a','update',{...r}),/请输入新密码/);assert.equal(f.secrets.get('a'),'old-secret');
   d.password='new-secret';await f.p.saveConnectionDraft(d,'a','update',{...r});assert.equal(f.secrets.get('a'),'new-secret');
   const updated={...f.p.savedConnections[0]};d=draft(f,updated);d.passwordMode='clear';await f.p.saveConnectionDraft(d,'a','update',updated);
   assert.equal(f.secrets.has('a'),false);assert.equal(f.p.savedConnections[0].password,'');
 });
 await test('readback failure preserves rows and restores credentials without cloud success',async()=>{
   const r=row('a','123456');const f=fixture([r]);f.failRows();const d=draft(f,r);d.name='Changed';d.passwordMode='replace';d.password='new-secret';
   await assert.rejects(f.p.saveConnectionDraft(d,'a','update',{...r}),/readback/);assert.equal(f.p.savedConnections[0].name,'Office');
   assert.equal(f.secrets.get('a'),'old-secret');assert.equal(f.dirty,0);
 });
 await test('silent credential failure is detected and cannot report save success',async()=>{
   const r=row('a','123456');const f=fixture([r]);f.failSecret();const d=draft(f,r);d.passwordMode='replace';d.password='new-secret';
   await assert.rejects(f.p.saveConnectionDraft(d,'a','update',{...r}),/Credential/);assert.equal(f.p.savedConnections[0].password,'old-secret');assert.equal(f.dirty,0);
 });
 await test('stale editor, deletion, background cancellation and network switch cannot overwrite',async()=>{
   const r=row('a','123456');const f=fixture([r]);const d=draft(f,r);f.p.savedConnections[0].name='Changed elsewhere';
   await assert.rejects(f.p.saveConnectionDraft(d,'a','update',{...r}),/已改变/);
   const g=fixture([r]);const release=g.pause();d.passwordMode='replace';d.password='new-secret';const saving=g.p.saveConnectionDraft(d,'a','update',{...r});
   await new Promise(resolve=>setImmediate(resolve));g.p.editingConnectionGeneration++;release();await assert.rejects(saving,/已改变/);
   assert.equal(g.secrets.get('a'),'old-secret');assert.equal(g.p.savedConnections[0].name,'Office');assert.equal(g.dirty,0);
   const h=fixture([r]);const scope=h.p.currentConnectionScope();h.options.set('custom-rendezvous-server','changed.example');
   await assert.rejects(h.p.saveConnectionDraft(d,'a','update',{...r},scope),/已改变/);
 });
 await test('cancel leaves both the saved record and homepage draft untouched',()=>{
   const r=row('a','123456');const f=fixture([r]);const before=JSON.stringify(f.p.savedConnections);
   Object.assign(f.p,{remoteId:'home-draft',connectionName:'Unsaved',password:'typed',selectedGroupId:'home',editingConnectionId:'a'});
   f.p.closeConnectionEditor();assert.equal(JSON.stringify(f.p.savedConnections),before);assert.equal(f.p.editingConnectionId,'');
   assert.equal(f.p.remoteId,'home-draft');assert.equal(f.p.connectionName,'Unsaved');assert.equal(f.p.password,'typed');assert.equal(f.dirty,0);
 });
 await test('failed OS asset replacement restores the old secret and exact server binding',async()=>{
   const r=row('a','123456');const f=fixture([r]);f.osSecrets.set('a','old-os-secret');f.bindings.set('a','original-server-binding');f.failOs();
   const d=draft(f,r);d.osPassword='new-os-secret';await assert.rejects(f.p.saveConnectionDraft(d,'a','update',{...r}),/OS asset/);
   assert.equal(f.osSecrets.get('a'),'old-os-secret');assert.equal(f.bindings.get('a'),'original-server-binding');assert.equal(f.dirty,0);
 });
 await test('credentials changed outside the editor are not overwritten by its stale cache',async()=>{
   const r=row('a','123456');const f=fixture([r]);f.secrets.set('a','new-cloud-secret');const d=draft(f,r);
   await assert.rejects(f.p.saveConnectionDraft(d,'a','update',{...r}),/已改变/);assert.equal(f.secrets.get('a'),'new-cloud-secret');assert.equal(f.dirty,0);
 });
 await test('remember password updates only the pending peer, leaving form and other rows untouched',async()=>{
   const a=row('a','123456','Office',''),b=row('b','654321','Home','other-secret');const f=fixture([a,b]);
   Object.assign(f.p,{remoteId:b.remoteId,connectionName:'User draft',password:'form-secret'});
   await f.p.rememberVerifiedConnectionPassword(f.p.requestForSavedConnection(a),{...a},'entered-secret');
   assert.equal(f.secrets.get('a'),'entered-secret');assert.equal(f.secrets.get('b'),'other-secret');
   assert.equal(f.p.connectionName,'User draft');assert.equal(f.p.password,'form-secret');assert.equal(f.p.remoteId,b.remoteId);
   assert.equal(f.p.connectionRequest,undefined,'remembering must not redial the connection');
 });
 await test('save completion cannot erase a newer homepage draft typed while credential writes wait',async()=>{
   const f=fixture();Object.assign(f.p,{remoteId:'123456',connectionName:'Original draft',password:'typed-secret',passwordEditMode:'replace'});
   const release=f.pause();const saving=f.p.saveCurrentConnection();await new Promise(resolve=>setImmediate(resolve));
   f.p.connectionName='New unsaved name';f.p.osPasswordDraft='new-unsaved-os-secret';release();await saving;
   assert.equal(f.p.savedConnections[0].name,'Original draft');assert.equal(f.p.connectionName,'New unsaved name');
   assert.equal(f.p.osPasswordDraft,'new-unsaved-os-secret');assert.equal(f.p.password,'typed-secret');
 });
 await test('remember password rejects a record whose ID was replaced during login',async()=>{
   const a=row('a','123456','Office','');const f=fixture([a]);const request=f.p.requestForSavedConnection(a);
   f.p.savedConnections[0].remoteId='654321';
   await assert.rejects(f.p.rememberVerifiedConnectionPassword(request,{...a},'entered-secret'),/could not be saved/);
   assert.equal(f.secrets.has('a'),false);assert.equal(f.dirty,0);
 });
 await test('official-style editor keeps existing device IDs fixed; new device changes reset sensitive choices',()=>{
   const f=fixture();compile(`class Editor {${['identityChanged','changeRemoteId','cancelPasswordReplacement'].map(n=>method(editor,n)).join('\n')}} globalThis.Editor=Editor;`,f.context);
   const e=new f.context.Editor();Object.assign(e,{initial:{...f.context.Editing.empty(),remoteId:'123456',lockAfterDisconnect:true,privacyMode:true,autoUnlock:true},remoteId:'123456',
     password:'typed-secret',osPassword:'typed-os-secret',lockAfterDisconnect:true,privacyMode:true,autoUnlock:true});
   e.createNew=false;e.changeRemoteId('654321');assert.equal(e.remoteId,'123456');assert.equal(e.password,'typed-secret');
   e.createNew=true;e.changeRemoteId('654321');assert.equal(e.password,'');assert.equal(e.osPassword,'');assert.equal(e.autoUnlock,false);assert.equal(e.privacyMode,false);
   e.password='new-secret';e.osPassword='new-os';e.changeRemoteId('222222');assert.equal(e.password,'');assert.equal(e.osPassword,'');
   e.password='new-draft';e.passwordMode='replace';e.cancelPasswordReplacement();assert.equal(e.password,'');assert.equal(e.passwordMode,'keep');
   assert(!method(source,'editSavedConnection').includes('this.applySavedConnection'));
   assert(method(source,'editSavedConnection').includes("password: '', passwordMode: 'keep'"));
   assert(editor.includes("this.createNew ? 'new' : 'update'"));assert(!editor.includes('确认替换原连接'));assert(!editor.includes('替换原连接（需要确认）'));
   assert(editor.includes('.selected(this.presetIndex()).value(this.presetLabel())'),'collapsed connection-mode selector shows its current label');
 });
 await test('independent add dialog starts empty and never inherits homepage secrets/settings',()=>{
   const f=fixture();Object.assign(f.p,{remoteId:'123456',connectionName:'Quick draft',password:'quick-secret',osPasswordDraft:'quick-os',privacyMode:true});
   f.p.openNewSavedConnection();assert.equal(f.p.connectionEditorDraft.remoteId,'');assert.equal(f.p.connectionEditorDraft.password,'');assert.equal(f.p.connectionEditorDraft.privacyMode,false);
   assert.equal(f.p.creatingSavedConnection,true);assert.equal(f.p.editorOpened,true);assert.equal(f.p.remoteId,'123456');assert.equal(f.p.password,'quick-secret');
   f.p.openNewSavedConnection(true);assert.equal(f.p.connectionEditorDraft.remoteId,'123456');assert.equal(f.p.connectionEditorDraft.name,'');assert.equal(f.p.connectionEditorDraft.osPassword,'');
 });
 await test('new dialog adds A then B without editing A; duplicates do not overwrite A',async()=>{
   const f=fixture();f.p.remoteId='quick-draft';f.p.openNewSavedConnection();let d=draft(f,row('a','123456','A',''));
   assert.equal((await f.p.saveEditedConnection(d,'replace')).success,true);f.p.closeConnectionEditor();const a=JSON.stringify(f.p.savedConnections[0]);
   f.p.openNewSavedConnection();d=draft(f,row('b','654321','B',''));assert.equal((await f.p.saveEditedConnection(d,'update')).success,true);f.p.closeConnectionEditor();
   assert.equal(f.p.savedConnections.length,2);assert.equal(JSON.stringify(f.p.savedConnections.find(r=>r.remoteId==='123456')),a);assert.equal(f.p.remoteId,'quick-draft');
   f.p.openNewSavedConnection();d=draft(f,row('a','123456','Overwrite',''));const result=await f.p.saveEditedConnection(d,'new');assert.equal(result.success,false);assert.match(result.message,/已保存/);
   assert.equal(JSON.stringify(f.p.savedConnections.find(r=>r.remoteId==='123456')),a);
 });
 await test('edit callback rejects changing an existing ID regardless of requested copy/replace action',async()=>{
   const r=row('a','123456');const f=fixture([r]);Object.assign(f.p,{editingConnectionId:'a',editingConnectionOriginal:{...r},editingConnectionScope:f.p.currentConnectionScope()});
   const d=draft(f,r);d.remoteId='654321';for(const action of ['update','copy','replace','new']){
     const result=await f.p.saveEditedConnection(d,action);assert.equal(result.success,false);assert.match(result.message,/ID 不能修改/);
   }assert.equal(f.p.savedConnections[0].remoteId,'123456');assert.equal(f.secrets.get('a'),'old-secret');assert.equal(f.dirty,0);
 });
 await test('cancel new dialog during asynchronous save rolls back instead of saving a discarded dialog',async()=>{
   const f=fixture();f.p.openNewSavedConnection();const d=draft(f,row('a','123456','A',''));d.passwordMode='replace';d.password='new-secret';
   const release=f.pause();const saving=f.p.saveEditedConnection(d,'new');await new Promise(resolve=>setImmediate(resolve));f.p.closeConnectionEditor();release();
   assert.equal((await saving).success,false);assert.equal(f.p.savedConnections.length,0);assert.equal(f.secrets.size,0);assert.equal(f.dirty,0);
 });
 await test('scope survives clone, persistence, backup, import and cloud restore; data/logs contain no credentials',()=>{
   const a=row('a','123456');const f=fixture([a]);a.serverScope=f.p.currentConnectionScope();const clones=f.p.cloneSavedConnections([a]);f.p.persistSavedConnections(clones,false);
   const stored=JSON.parse(f.options.get('saved-connections'));assert.equal(stored[0].serverScope,a.serverScope);assert(!('password' in stored[0]));
   for(const name of ['buildBackupPayload','normalizeImportedData','loadSavedConnections'])assert(method(source,name).includes('serverScope'));
   const cloud=read('entry/src/main/ets/service/CloudSyncService.ets');assert(cloud.includes('serverScope: row.serverScope'));assert(cloud.includes('serverScope: restoredScope'));
   assert(!JSON.stringify(f.logs).includes('secret'));assert(!a.serverScope.includes('example'));
 });
 console.log(`Saved connection editing: ${count} scenario groups passed`);
})().catch(e=>{console.error(e);process.exitCode=1;});
