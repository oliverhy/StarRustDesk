'use strict';
// Exercise the actual ArkTS adapters without accessing a system clipboard or a user file.
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require('C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');

function loader(file, kits, scope = {}) {
  const root = path.join(__dirname, '..', 'entry', 'src', 'main', 'ets', 'service');
  const code = fs.readFileSync(path.join(root, file+'.ets'),'utf8');
  const loaded = {exports:{}, require:key=>kits[key], ...scope};
  const js = ts.transpileModule(code,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText;
  vm.runInNewContext(js,loaded);
  return loaded.exports[file];
}
const flush = () => new Promise(resolve=>setImmediate(resolve));
function clipboard() {
  let tick, update, count=1, getCount=0, item='previous', incoming, read, uri=false, enabled=1, allowed=true;
  const sent=[], writes=[], restricted=[];
  const status={state:5,epoch:7,media:1,viewOnly:0};
  const native={
    status:()=>status, inputStatus:()=>({enabled}), pasteAccess:()=>allowed,
    restrictMedia:(epoch,mask)=>restricted.push([epoch,mask]),
    clipboardText:(epoch,t)=>{
      assert.equal(epoch,status.epoch);
      if (t!==undefined) { sent.push(t); return 'ok'; }
      const result=incoming; incoming=undefined; return result;
    }
  };
  const data=text=>({getProperty:()=>({}),setProperty(p){this.property=p;},
    getRecordCount:()=>1,getRecord:()=>({plainText:text})});
  const board={
    on:(event,f)=>{update=f;}, off:()=>{update=undefined;},
    getChangeCount:()=>count, hasDataType:t=>t==='plain'||uri,
    getData:()=>{getCount++;return read?read():Promise.resolve(data(item));},
    setDataSync(d){
      assert.equal(d.property.shareOption,1);
      item=d.getRecord().plainText; writes.push(item); count++; update?.();
    }
  };
  const pasteboard={getSystemPasteboard:()=>board,createData:(_,text)=>data(text),
    MIMETYPE_TEXT_PLAIN:'plain',MIMETYPE_TEXT_URI:'uri',ShareOption:{LOCALDEVICE:1}};
  const C=loader('PcHostClipboard',{'@kit.BasicServicesKit':{pasteboard},'libsesame_lan_host.so':{default:native}},{
    setInterval:f=>{tick=f;return 1;},clearInterval:()=>{tick=null;}
  });
  return {clip:new C(),sent,writes,restricted,status,reads:()=>getCount,pump:()=>tick?.(),
    local:(text,asUri=false)=>{item=text;uri=asUri;count++;update?.();},
    remote:text=>{incoming=text;tick?.();},lock:()=>{enabled=0;},revoke:()=>{allowed=false;},
    hold(){let finish;read=()=>new Promise(ok=>{finish=()=>{read=null;ok(data(item));};}); return ()=>finish();}
  };
}

test('no initial or URI read; text changes only, local-only write and no synchronous echo',async()=>{
  const c=clipboard();
  assert.ok(c.clip.sync(7));
  c.pump();assert.equal(c.reads(),0);assert.equal(c.clip.current(),false);
  c.local('uri',true); await flush();assert.equal(c.reads(),0);
  c.local('中英文🙂');await flush();assert.equal(c.clip.current(),true);
  assert.deepEqual(c.sent,['中英文🙂']);
  c.remote('received');await flush();c.pump();
  assert.deepEqual(c.writes,['received']);assert.equal(c.clip.current(),true);
  c.local('later',true);assert.equal(c.clip.current(),false);
  assert.equal(c.reads(),1);
  assert.deepEqual(c.sent,['中英文🙂']);
  c.clip.stop();c.local('off');await flush();assert.equal(c.reads(),1);
});

test('pending reads cannot escape a changed epoch, loss of input, permission, or a newer copy',async()=>{
  for(const mode of ['epoch','stop','readonly','revoke','input','replace','media']) {
    const c=clipboard();c.clip.sync(7);
    const done=c.hold();c.local('stale');
    if(mode==='epoch') c.status.epoch=8;
    if(mode==='stop') c.clip.stop();
    if(mode==='readonly') c.status.viewOnly=1;
    if(mode==='revoke') c.revoke();
    if(mode==='input') c.lock();
    if(mode==='replace') c.local('new');
    if(mode==='media') c.status.media=0;
    done();await flush();c.pump();await flush();
    assert.deepEqual(c.sent,mode==='replace'?['new']:[]);
    if(mode!=='replace') { c.remote('off'); assert.deepEqual(c.writes,[]); }
  }
});

test('a picker only lends explicit regular file handles for the original visit and always closes them',async()=>{
  for (const mode of ['ok','stale','cancel','wrongKind','missing','repeat','newer','denied']) {
    let epoch=8, finish;
    const closed=[],grants=[];
    const native={status:()=>({epoch,state:2,files:1}),allowFiles:(...args)=>{grants.push(args); return mode!=='denied';}};
    const kit={
      picker:{DocumentViewPicker:class{select(){return new Promise(resolve=>{finish=resolve;});}}},
      fileUri:{FileUri:class{constructor(uri){this.name=uri;}}},
      fileIo:{OpenMode:{READ_ONLY:0},open:async()=>({fd:45}),closeSync:f=>closed.push(f.fd),
        stat:async()=>({isFile:()=>mode!=='wrongKind'})}
    };
    const C=loader('PcHostFiles',{'@kit.CoreFileKit':kit,'libsesame_lan_host.so':{default:native}});
    const files=new C();
    const result=files.select({},8);
    if(mode==='newer')files.reset();
    if(mode==='stale')epoch++;
    finish(mode==='cancel'?[]:mode==='repeat'?['a','a']:mode==='missing'?['../wrong']:['a']);
    if(['wrongKind','missing','stale','repeat'].includes(mode))await assert.rejects(result);
    else await result;
    const ok=files.accept({filesDir:'/app'},8,false);
    files.reset();
    assert.equal(ok,mode==='ok',mode);
    assert.equal(grants.length,['ok','denied'].includes(mode)?1:0);
    assert.equal(closed.length,['cancel','missing','newer'].includes(mode)?0:1);
  }
});
