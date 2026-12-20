const fs = require('node:fs'), vm = require('node:vm'), path = require('node:path'), assert = require('node:assert/strict');
const ts = require('C:/Program Files/Huawei/DevEco Studio/tools/ohpm/node_modules/typescript');
const options = new Map(); let writes = 0, imports = 0;
const fixture = require('./address-book-fixture.cjs'), faults = {};
const editing = fixture.editing((_, key) => key || 'scope-test');
const native = { getOption: k => options.get(k) || '', setOption: (k,v) => options.set(k,v), appendDiagnosticLog() {} };
native.commitCloudRestore = fixture.commit(options, faults);
const context = { exports: {}, AppStorage: { get:()=>0,setOrCreate(){} }, require: name => {
  if (name === '../model/SavedConnectionEditing') return editing;
  if (name === './RustDeskApiService') {
    const module = { exports: {}, require: context.require };
    const service = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/service/RustDeskApiService.ets'), 'utf8');
    vm.runInNewContext(ts.transpileModule(service, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } }).outputText, module);
    return module.exports;
  }
  if (name === '@kit.RemoteCommunicationKit') return { rcp: {} };
  if (name === '@kit.ArkTS') return { url: { URL }, util: { generateRandomUUID: () => 'test-' + (++imports) } };
  if (name === './ApiAccountStore') return { ApiAccountStore: {} };
  if (name === './ApiConnectionPolicy') return { ApiConnectionPolicy: require('./api-connection-policy-fixture.cjs')(native, context.AppStorage) };
  if (name === './RustDeskNapi') return { RustDeskNapi: native };
  if (name === './OperationDiagnostic') {
    const module = { exports: {}, require: context.require };
    const helper = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/service/OperationDiagnostic.ets'), 'utf8');
    vm.runInNewContext(ts.transpileModule(helper, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } }).outputText, module);
    return module.exports;
  }
  if (name === './CloudSyncService') return { CloudSyncService:{markLocalChanged(){}} };
  if (name === './ApiAddressBookImport') {
    const module = { exports: {}, require: context.require, AppStorage: context.AppStorage };
    const entry = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/service/ApiAddressBookImport.ets'), 'utf8');
    vm.runInNewContext(ts.transpileModule(entry, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } }).outputText, module);
    return module.exports;
  }
  throw Error(name);
} };
const source = fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/service/ApiBookSync.ets'),'utf8');
vm.runInNewContext(ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2020,module:ts.ModuleKind.CommonJS}}).outputText,context);
const S=context.exports.ApiBookSync, p=(id,name=id,tags=[])=>({id,name,tags,platform:''});
const kinds=(b,l,r)=>Array.from(S.diff(b,l,r),v=>v.kind);
assert.deepEqual(kinds([], [p('1')], []),['upload']);
assert.deepEqual(kinds([], [], [p('1')]),['download']);
assert.deepEqual(kinds([p('1')], [], [p('1')]),['deleteRemote']);
assert.deepEqual(kinds([p('1')], [p('1')], []),['deleteLocal']);
assert.deepEqual(kinds([p('1')], [p('1','local')], [p('1','remote')]),['conflict']);
assert.deepEqual(kinds([], [p('1','same',['a','b'])], [p('1','same',['b','a'])]),[]);
let remote=[], revision=0;
const api={server:'https://example.test',username:'test',sessionRevision:()=>revision,
  peers:async()=>remote.map(v=>({...v,tags:[...v.tags]})),writePeer:async(book,peer)=>{writes++;remote=remote.filter(p=>p.id!==peer.id).concat(peer);},
  deletePeer:async(book,id)=>{writes++;remote=remote.filter(p=>p.id!==id);} };
const book={guid:'book',name:'book',legacy:false,writable:true};
(async()=>{
  const foreign={remoteId:'1',name:'foreign',serverScope:'network-v2-'+'f'.repeat(64),credentialAlias:'foreign-secret'};
  const pending={remoteId:'7',name:'unbound'};
  native.setOption('saved-connections',JSON.stringify([{remoteId:'1',name:'first',credentialAlias:'local-secret',groupId:'keep',serverScope:'scope-test'},foreign,pending]));
  let plan=await S.preview(api,book); assert.equal(writes,0,'preview never writes remote');
  await S.apply(api,book,plan,false); assert.equal(writes,1); assert.equal(remote[0].credentialAlias,undefined);
  remote=[p('1','renamed'),p('2')]; plan=await S.preview(api,book); await S.apply(api,book,plan,false);
  let rows=JSON.parse(native.getOption('saved-connections'));assert.equal(rows[0].name,'renamed');assert.equal(rows[0].credentialAlias,'local-secret');assert.equal(rows[0].groupId,'keep');
  remote=[p('2')]; plan=await S.preview(api,book);assert(plan.changes.some(c=>c.kind==='deleteLocal'));await S.apply(api,book,plan,false);
  assert.equal(JSON.parse(native.getOption('saved-connections')).length,3);
  assert.deepEqual(JSON.parse(native.getOption('saved-connections')).slice(0,2),[foreign,pending]);
  const previousKey=S.key(api,book);native.setOption('relay-server','changed-relay');
  assert.equal(S.key(api,book),previousKey);native.setOption('key','other');
  assert.notEqual(S.key(api,book),previousKey);native.setOption('key','');
  plan=await S.preview(api,book);revision++;await assert.rejects(S.apply(api,book,plan,false),/变化/);
  plan=await S.preview(api,book);remote.push(p('3'));await assert.rejects(S.apply(api,book,plan,false),/服务器数据/);
  native.setOption('saved-connections',JSON.stringify([{remoteId:'4',name:'new',serverScope:'scope-test'}])); plan=await S.preview(api,book);
  const before=writes;await assert.rejects(S.apply(api,{...book,writable:false},plan,true),/只读/);assert.equal(writes,before);
  const baseline = native.getOption(S.key(api, book));
  const broken = { ...api, writePeer: async () => {} };
  await assert.rejects(S.apply(broken, book, plan, true), /未完整保存|又有修改/);
  assert.equal(native.getOption(S.key(api, book)), baseline, 'a false success must never advance the sync baseline');
  const key = S.key(api, book);
  assert.match(key, /^api-book-v3:[a-f0-9]{64}$/);
  options.clear();
  const legacy = { remoteId:'7', name:'pending', serverScope:'network-v1-1111111111111111' };
  const current = { remoteId:'99', name:'99', serverScope:'scope-test' };
  remote = [p('7','remote')];
  native.setOption('saved-connections',JSON.stringify([legacy,current]));
  plan = await S.preview(api, book);
  assert.deepEqual(Array.from(plan.changes,c=>c.id), ['99']);
  await S.apply(api, book, plan, false);
  assert.deepEqual(JSON.parse(native.getOption(key)).map(x=>x.id), ['99']);
  legacy.serverScope = 'network-v2-' + 'b'.repeat(64);
  native.setOption('saved-connections',JSON.stringify([legacy,current]));
  plan = await S.preview(api, book);
  assert.equal(plan.changes.find(c=>c.id==='7')?.kind, 'download', 'rebind elsewhere is not deletion');
  native.setOption('saved-connections', JSON.stringify([current,{...current,name:'same device, other group'}]));
  plan = await S.preview(api,book);
  assert(plan.skipped.includes('99') && !plan.changes.some(c=>c.id==='99'));
  await S.apply(api,book,plan,false);
  assert(!JSON.parse(native.getOption(key)).some(x=>x.id==='99'));
  assert.equal(JSON.parse(native.getOption('saved-connections')).filter(x=>x.remoteId==='99').length,2);

  options.clear();
  remote = [p('777')];
  const Import = context.require('./ApiAddressBookImport').ApiAddressBookImport;
  native.setOption('saved-connections', JSON.stringify([{ remoteId:'777', serverScope:'unrecognized' }]));
  assert.equal(Import.importSelected(book,remote),0);
  assert((await S.preview(api,book)).skipped.includes('777'), 'unparsed scopes cannot imply a local deletion');
  options.clear();
  for (const failKey of ['saved-connections','saved-connection-groups',key]) {
    faults.failKey = failKey;
    plan = await S.preview(api, book);
    assert.equal(plan.changes[0].kind, 'download');
    await assert.rejects(S.apply(api,book,plan,false), /保存未确认/);
    if (failKey !== key) assert.throws(() => Import.importSelected(book,remote), /保存未确认/);
    assert.equal(options.size, 0, 'records, group and checkpoint all stay unchanged');
  }
  delete faults.failKey;
  faults.beforeCommit = () => options.set('saved-connection-groups', '[]');
  await assert.rejects(S.apply(api,book,plan,false), /已变化/);
  delete faults.beforeCommit;
  assert.equal(options.size,1);
  await S.apply(api, book, await S.preview(api,book),false);
  assert.equal((await S.preview(api,book)).changes.length,0);
  assert.equal(JSON.parse(native.getOption('saved-connection-groups')).length,1);
  console.log('PASS skipped peers cannot become deletions; failed commits never advance the checkpoint');
  console.log('PASS book sync: three-way diff, explicit preview, conflict, deletion, credential preservation, account/data race and read-only preflight');
})().catch(e=>{console.error(e);process.exitCode=1;});
