'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const ts = require(process.env.TYPESCRIPT_PATH ||
  'C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript')
const read = name => fs.readFileSync('entry/src/main/ets/' + name + '.ets', 'utf8')
function ark(name, imports = {}) {
  return moduleFromSource(read('service/' + name),{
    BuildProfile: { FEEDBACK_ORIGIN: 'https://feedback.example.invalid' }, ...imports
  })
}
function moduleFromSource(source,imports) {
  const obj = {}
  const result = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
  })
  new Function('exports', 'require', result.outputText)(obj, key => imports[key] || {})
  return obj
}
const policy = ark('FeedbackPolicy')
const m = 1024 * 1024
const sample = { kind: 'image', size: 1, uri:'file://private/secret.png', preview:'secret', data:async()=>new ArrayBuffer(1) }
test('only explicit metadata enters the ticket, bounds and consent enforced', () => {
  const payload = policy.feedbackPayload('bug','2.1.7','phone','  测试错误问题  ',true,true,[sample])
  assert.deepEqual(payload.files,[{kind:'image',size:1}])
  assert.equal(payload.text,'测试错误问题')
  assert.equal(payload.ai,true)
  assert.equal(payload.draft,false)
  assert.equal(payload.archive,'private-github-v1')
  assert.ok(!JSON.stringify(payload).includes('secret'))
  assert.throws(()=>policy.feedbackPayload('bug','2.1.7','phone','hello',false,false,[]))
  assert.ok(policy.attachmentLimit([{kind:'video',size:40*m},{kind:'image',size:8*m}]))
  for (const files of [[sample,sample,sample,sample,sample],[{kind:'video',size:40*m+1}],
    [{kind:'log',size:0}],[{kind:'video',size:40*m},{kind:'image',size:8*m},sample]]) {
    assert.equal(policy.attachmentLimit(files),false)
  }
})
test('log allowlist excludes non-diagnostic values and raw text', () => {
  const result=policy.safeFeedbackLog('id=123456789 clipboard=private fps=30 ip=12.34.56.78\n'+
    'fps=60 ip=12.34.56.78\n'+
    'duration_ms=88 token=private\ncodec=h264 outcome=failed user=alice path=/tmp/f\n'+
    'rtt=25 size=123456789 api_version=22 encrypted=true')
  assert.equal(result,'fps=60\nrtt=25 api_version=22 encrypted=true')
})

test('saved network decisions contain only fixed events, never the server, credentials or peer',()=>{
  const states=['blocked','legacy_confirmation','legacy_bound','legacy_aborted','fresh_prompt','fresh_aborted','fresh_connect','fresh_saved']
  const raw=states.map(state=>'[saved-connection] scope_check='+state+' peer=123456789 server=private.example password=secret')
  raw.push('scope_check=fresh_saved_suffix','scope_check=untrusted','old_scope_check=blocked')
  assert.equal(policy.safeFeedbackLog(raw.join('\n')),states.map(s=>'phase=saved_connection step='+s).join('\n'))
})

test('peer registration feedback keeps fixed outcomes only, including a failed fresh verification',()=>{
  const events=['notified','waiting','retrying','verified','notify_failed','not_verified','unavailable','cancelled']
  const raw=events.map(s=>'I rv_diag phase=peer_registration outcome='+s+' peer=123456789 key=private.example')
  raw.push('rv_diag phase=peer_registration outcome=notified_untrusted',
    'rv_diag phase=peer_registration outcome=arbitrary','rust_connect_finished generation=3 result=-38 message=private')
  assert.equal(policy.safeFeedbackLog(raw.join('\n')),
    [...events.map(s=>'phase=peer_registration outcome='+s),'phase=connect_finished result=-38'].join('\n'))
})

test('connection feedback preserves ordered reason codes but never values or mutable messages',()=>{
  const result=policy.safeFeedbackLog([
    'I rv_diag phase=peer_security step=wait_signed_id outcome=received elapsed_ms=18',
    'E secure peer: rejected reason=peer_id_mismatch peer=1234567',
    'E rv_diag phase=peer_security_retry outcome=stopped class=identity_or_protocol attempt=1',
    'E rust_connect_finished generation=72 result=-16 message=private',
    'I peer-login: password_wrong password=DoNotCopy',
    'I peer-login: password_required',
    'I peer-login: request_written session_id=56789123 elapsed_ms=213',
    'I peer-login: password_wrong_extra',
    'I secure peer: rejected reason=not_an_enum',
    'I rv_diag phase=peer_security io_kind=unknownValue address=hostname'
  ].join('\n'))
  assert.equal(result,[
    'phase=peer_security step=wait_signed_id outcome=received elapsed_ms=18',
    'phase=peer_security outcome=rejected reason=peer_id_mismatch',
    'phase=peer_security_retry outcome=stopped class=identity_or_protocol attempt=1',
    'phase=connect_finished result=-16','phase=peer_login step=password_wrong',
    'phase=peer_login step=password_required','phase=peer_login step=request_written elapsed_ms=213'
  ].join('\n'))
})

const status = ark('FeedbackStatus')
const encoder = new TextEncoder()
const decoder = new TextDecoder()
const util = {
  generateRandomUUID: () => require('node:crypto').randomUUID(),
  TextEncoder: class { encodeInto(value) { return encoder.encode(value) } },
  TextDecoder: { create: () => ({ decodeToString: value => decoder.decode(value) }) }
}
const collection = 'starrustdesk.feedback.v1'
function assets() {
  const entries = new Map()
  const tag = {ALIAS:1,SECRET:2,DATA_LABEL_CRITICAL_1:3,SYNC_TYPE:4,ACCESSIBILITY:5,
    RETURN_TYPE:6,RETURN_LIMIT:7,RETURN_OFFSET:8}
  const alias = key => decoder.decode(key.get(tag.ALIAS))
  const missing = () => { throw Object.assign(new Error('absent'), { code:24000002 }) }
  const usedBuffers = []
  const store = {
    entries, usedBuffers, locked:false, failUpdate:false,
    Tag:tag, SyncType:{NEVER:0}, Accessibility:{DEVICE_UNLOCKED:2}, ReturnType:{ALL:1,ATTRIBUTES:2},
    async add(key) {
      if (store.locked) throw new Error('locked')
      assert.equal(key.get(tag.SYNC_TYPE),0)
      assert.equal(key.get(tag.ACCESSIBILITY),2)
      assert.equal(decoder.decode(key.get(tag.DATA_LABEL_CRITICAL_1)),collection)
      assert.ok(!entries.has(alias(key)))
      const secret = key.get(tag.SECRET)
      usedBuffers.push(secret)
      assert.ok(secret.byteLength <= 1024)
      entries.set(alias(key),secret.slice())
    },
    async update(key,change) {
      if (store.locked || store.failUpdate) throw new Error('locked')
      if (!entries.has(alias(key))) missing()
      const secret = change.get(tag.SECRET)
      usedBuffers.push(secret)
      entries.set(alias(key),secret.slice())
    },
    async query(key) {
      if (store.locked) throw new Error('locked')
      if (key.has(tag.ALIAS)) {
        assert.equal(key.get(tag.RETURN_TYPE),1)
        if (!entries.has(alias(key))) missing()
        const secret = entries.get(alias(key)).slice()
        usedBuffers.push(secret)
        return [new Map([[tag.SECRET,secret]])]
      }
      assert.equal(decoder.decode(key.get(tag.DATA_LABEL_CRITICAL_1)),collection)
      assert.equal(key.get(tag.RETURN_TYPE),2)
      const offset = key.get(tag.RETURN_OFFSET) || 0
      const ids = [...entries.keys()].slice(offset,offset + key.get(tag.RETURN_LIMIT))
      if (!ids.length) missing()
      return ids.map(id=>new Map([[tag.ALIAS,encoder.encode(id)]]))
    },
    async remove(key) {
      assert.equal(key.size,1)
      if (!entries.delete(alias(key))) missing()
    }
  }
  return store
}

function fixture(cb,db=assets(),origin='https://feedback.example.invalid') {
  const requests=[]
  const rcp = {
    createSession:()=>({fetch:async req=>{
      assert.equal(req.configuration.transfer.autoRedirect,false)
      assert.equal(req.configuration.tracing.verbose,false)
      assert.match(req.url,/^https:\/\/feedback\.example\.invalid\/feedback\/v1\/tickets(?:\/[a-f0-9]{32}\/(?:supplements\/[a-f0-9]{32}\/)?(?:files\/[0-5]|prepare|submit|status|cancel))?$/)
      assert.equal(req.method,'POST')
      requests.push(req)
      const result=await cb(req)
      const raw=JSON.stringify(result)
      return {statusCode:result.code || 200,body:Buffer.from(raw),toString:()=>raw}
    },close:()=>{},cancel:()=>{}}),
    Request:class {
      constructor(url,method,headers,body,c,d,configuration) {
        Object.assign(this,{url,method,headers,body,configuration})
      }
    }
  }
  const imports={'@kit.RemoteCommunicationKit':{rcp},'@kit.BasicServicesKit':{deviceInfo:{deviceType:'phone'}},
    './FeedbackPolicy':policy,'./FeedbackStatus':status,'@kit.ArkTS':{util},'@kit.AssetStoreKit':{asset:db}}
  const { FeedbackStore }=ark('FeedbackStore',imports)
  imports['./FeedbackStore']={FeedbackStore}
  const { FeedbackClient }=ark('FeedbackClient',{...imports,BuildProfile:{FEEDBACK_ORIGIN:origin}})
  const { FeedbackInbox }=ark('FeedbackInbox',{...imports,'./FeedbackClient':{FeedbackClient}})
  const client = new FeedbackClient()
  return { db,FeedbackStore,FeedbackInbox,client,requests,
    run:()=>client.send('bug','2.1.7','芝麻远控测试反馈',true,true,[sample],()=>{}) }
}
const ticket={id:'b'.repeat(32),token:'f'.repeat(64)}
test('feedback build uses a private HTTPS origin, not a fallback host or the remote desktop server',async()=>{
  const {configureFeedback}=require('./feedback-build.cjs')
  const cfg={buildOption:{arkOptions:{buildProfileFields:{OTHER:1}}}}
  const ctx={getBuildProfileOpt:()=>cfg,setBuildProfileOpt:value=>assert.equal(value,cfg)}
  const valid='https://feedback.example.invalid'
  configureFeedback(ctx,{SESAME_FEEDBACK_ORIGIN:valid})
  assert.deepEqual(cfg.buildOption.arkOptions.buildProfileFields,{OTHER:1,FEEDBACK_ORIGIN:valid})
  for (const bad of ['http://feedback.example.invalid',valid+'/',valid+'/api',valid+'?x',
    valid+'#x','https://user:pass@feedback.example.invalid','relative','   ']) {
    assert.throws(()=>configureFeedback(ctx,{SESAME_FEEDBACK_ORIGIN:bad}),/canonical HTTPS origin/)
  }
  configureFeedback(ctx,{})
  assert.equal(cfg.buildOption.arkOptions.buildProfileFields.FEEDBACK_ORIGIN,'')
  const f=fixture(()=>assert.fail('unexpected network request'),assets(),'')
  await assert.rejects(f.run(),/disabled/)
  assert.equal(f.requests.length,0)
  assert.match(read('pages/SettingsPage'),/if \(FEEDBACK_ENABLED\) \{[\s\S]*?意见反馈/)
})
test('followup requires current request, uses original bearer, no attachment resend on lost ACK',async()=>{
  let lost=true
  const progress={id:ticket.id,revision:4,state:'need_info',request:['steps','log'],rounds:0,ai:true,draft:true,
    replies:[{text:'请补充复现步骤。',source:'assistant'}]}
  const f=fixture(req=>{
    if(req.url.endsWith('/tickets')) return ticket
    if(!req.url.includes('/supplements/')) return req.url.endsWith('/status') ? progress : {state:'queued'}
    assert.equal(req.headers.Authorization,'Bearer '+ticket.token)
    if(req.url.endsWith('/prepare')){
      assert.deepEqual(JSON.parse(req.body),{text:'说明',revision:4,files:[{kind:'image',size:1}],consent:true,ai:true,draft:false})
      return {state:'upload'}
    }
    if(req.url.endsWith('/submit') && lost){lost=false;throw new Error('timeout')}
    return {state:'accepted'}
  })
  await f.run()
  const {followup}=await f.client.status(ticket.id)
  assert.equal(followup.log,true)
  // Old tickets can report a grant. It must not flow into another upload.
  assert.equal('draft' in followup,false)
  const run=(consent=true,target=followup)=>f.client.supplement(target,'说明',consent,true,[sample],()=>{})
  await assert.rejects(run(false),/invalid/)
  await assert.rejects(run(true,{...followup,ai:false}),/invalid/)
  await assert.rejects(run(),/timeout/)
  assert.equal(f.client.pending(),true)
  assert.equal(await run(),'BBBBBBBBBB')
  const extra=f.requests.filter(q=>q.url.includes('/supplements/'))
  assert.equal(extra.length,4)
  assert.equal(extra[2].url,extra[3].url)
  assert.equal(f.client.pending(),false)
  await f.FeedbackStore.mark(ticket.id,4,'need_info',true)
  await f.FeedbackStore.mark(ticket.id,3,'running',false)
  const row=await f.FeedbackStore.summary(ticket.id)
  assert.equal(row.seen,4)
  assert.equal(row.state,'need_info')
  for(const changes of [{id:undefined},{state:'running'},{rounds:2},{revision:-1},{request:['token']}]){
    assert.equal(status.feedbackProgress(JSON.stringify({...progress,...changes}),ticket.id).followup,undefined)
  }
})

test('lost ACK only retries original finalization; concurrent sends excluded', async()=>{
  let lost=true
  const f=fixture(req=>{
    if (req.url.endsWith('/tickets')) return ticket
    if (req.url.endsWith('/submit') && lost) { lost=false; throw new Error('lost ack') }
    return {state:'queued'}
  })
  const req=f.run()
  await assert.rejects(f.run(),/busy/)
  await assert.rejects(req,/lost ack/)
  assert.equal(f.client.pending(),true)
  assert.equal(await f.run(),'BBBBBBBBBB')
  assert.equal(f.requests.length,4)
  assert.equal(f.requests[2].url,f.requests[3].url)
  assert.equal(f.requests[0].headers.Authorization,undefined)
  assert.equal(f.requests[1].headers.Authorization,'Bearer '+ticket.token)
  assert.equal(f.requests[1].body.byteLength,1)
})

test('rejected media cancels staging and does not queue an empty report',async()=>{
  const f=fixture(r=>r.url.endsWith('/tickets') ? ticket : {code:415})
  await assert.rejects(f.run(),/format/)
  assert.ok(!f.requests.some(r=>r.url.endsWith('/submit')))
  assert.ok(f.requests.at(-1).url.endsWith('/cancel'))
})
test('feedback keeps the log opt-out and manual-only follow-up notice with a full-width submit button',()=>{
  const pg=read('pages/SettingsPage')
  const sec=pg.slice(pg.indexOf('  buildAboutCard() {'))
  assert.match(sec,/加入 QQ 群[\s\S]*?意见反馈[\s\S]*?应用备案号/)
  const form=read('widget/FeedbackDialog')
  assert.doesNotMatch(form,/提交说明|submissionDetails|showDetails|GitHub 私有仓库|暂存最多 14 天|本机会在安全存储中保存反馈摘要/)
  assert.doesNotMatch(form,/公开的 GitHub 修复草稿|canOfferDraft|this\.draft\b|name: 'draft'/)
  assert.match(form,/请勿提交密码、密钥、设备 ID 或私人画面/)
  assert.doesNotMatch(form,/consentLine|changeConsent|this\.consent|this\.ai\b|同意将反馈|可选：允许 OpenAI/)
  assert.doesNotMatch(form,/提交后将上传至香港服务器|Codex 分析反馈和附件/)
  assert.match(form,/if \(!this\.analyze\(\)\) \{\s*Text\(translate\('补充内容将上传至香港服务器，仅由维护者处理/)
  assert.match(form,/SettingsAction\(\{ label: this\.sendLabel\(\), tone: 'primary', stretch: true,/)
  assert.match(form,/includeLog: boolean = true/)
  assert.match(form,/Checkbox\(\{ name: 'feedbackLog' \}\)\.select\(this\.includeLog\)/)
  assert.match(form,/if \(this.askCapture\) \{\s*Scroll\(\) \{\s*this.capturePrompt\(\)/)
  assert.match(form,/onAction: \(\) => \{ this\.exportLog\(\) \}/)
  assert.match(form,/我的反馈[\s\S]*?FeedbackHistoryView\(\{ initialReference: this\.reference,\s+onSupplement:/)
  assert.match(form,/查看处理进度/)
  assert.match(form,/重试保存/)
  const history = read('widget/FeedbackHistoryView')
  assert.match(history,/开发者回复/)
  assert.match(history,/确认移除/)
  assert.match(history,/aboutToDisappear\(\)[\s\S]*?this\.inbox\.stop\(\)/)
  assert.doesNotMatch(history,/\.token|https?:|Web\(|RichText\(|[Cc]onsole\./)
})

const queued = req => req.url.endsWith('/tickets') ? ticket : {state:'queued'}
function receipt(n) {
  const id = n.toString(16).padStart(32,'0')
  return {token:id.repeat(2),row:{id,category:'idea',summary:'测试建议',version:'2.1.7',
    created:1700000000000+n,files:0,state:'queued',checked:0}}
}
test('submit and restart: only one VPS status POST, no photos, secret, internal results or links in view',async()=>{
  const a=fixture(queued)
  assert.equal(await a.run(),'BBBBBBBBBB')
  assert.equal(a.client.needsSave(),false)
  assert.deepEqual([...a.db.entries.keys()],[collection+'.'+ticket.id])
  const stored=decoder.decode(a.db.entries.values().next().value)
  assert.doesNotMatch(stored,/secret\.png|file:|preview|archive|consent|draft|private-github/)
  const b=fixture(()=>({state:'review',result:'internal notes',issue:'https://github.com/secret',
    token:ticket.token,reply:'正在处理，感谢反馈。',updated:1700000000}),a.db)
  const frames=[]
  await new b.FeedbackInbox().refresh(0,v=>frames.push(v))
  assert.equal(frames.length,2)
  assert.equal(frames[0].items[0].row.state,'queued')
  const current=frames.at(-1).items[0]
  assert.equal(current.row.state,'review')
  assert.equal(current.progress.updated,1700000000000)
  assert.deepEqual(current.progress.replies,[{text:'正在处理，感谢反馈。',at:0}])
  assert.doesNotMatch(JSON.stringify(frames),/internal notes|github|f{64}|token|Authorization|secret\.png/)
  assert.equal(b.requests.length,1)
  const req=b.requests[0]
  assert.equal(req.url,'https://feedback.example.invalid/feedback/v1/tickets/'+ticket.id+'/status')
  assert.equal(req.headers.Authorization,'Bearer '+ticket.token)
  assert.equal(req.body,'{}')
  assert.equal(req.configuration.transfer.timeout.transferMs,10000)
  const after=await b.FeedbackStore.summary(ticket.id)
  assert.equal(after.state,'review')
  assert.ok(after.checked>0)
  assert.ok(!decoder.decode(b.db.entries.values().next().value).includes('感谢反馈'))
  assert.ok(b.db.usedBuffers.length>=4 && b.db.usedBuffers.every(buf=>buf.every(v=>v===0)))
})

test('lost final acknowledgement can be reconciled after restart; failed upload has no history',async()=>{
  const f=fixture(req=>{
    if (req.url.endsWith('/submit')) throw new Error('drop')
    return queued(req)
  })
  await assert.rejects(f.run(),/drop/)
  assert.equal((await f.FeedbackStore.summary(ticket.id)).state,'unconfirmed')
  const b=fixture(()=>({state:'running'}),f.db)
  assert.equal((await b.client.status(ticket.id)).state,'running')
  assert.equal(b.requests.length,1)
  assert.ok(b.requests[0].url.endsWith('/status'))
  const rejected=fixture(req=>req.url.endsWith('/tickets')?ticket:{code:415})
  await assert.rejects(rejected.run(),/format/)
  assert.deepEqual(await rejected.FeedbackStore.ids(),[])
})

test('local write failure does not resubmit or fall back to plaintext, retry saves only locally',async()=>{
  const f=fixture(queued)
  f.db.locked=true
  assert.equal(await f.run(),'BBBBBBBBBB')
  assert.equal(f.db.entries.size,0)
  assert.equal(f.client.needsSave(),true)
  await assert.rejects(f.client.retrySave(),/locked/)
  await assert.rejects(f.run(),/unsaved/)
  await assert.rejects(f.FeedbackStore.ids(),/storage/)
  f.db.locked=false
  await f.client.retrySave()
  assert.equal(f.client.needsSave(),false)
  assert.equal(f.requests.length,3)
  assert.equal((await f.FeedbackStore.summary(ticket.id)).state,'queued')
  f.db.failUpdate=true
  const b=fixture(()=>({state:'done'}),f.db)
  assert.equal((await b.client.status(ticket.id)).state,'done')
  assert.equal((await b.FeedbackStore.summary(ticket.id)).state,'queued')
})

test('VPS v1, future public replies and timeline are bounded and validated',()=>{
  const parse=o=>status.feedbackProgress(JSON.stringify(o),ticket.id)
  assert.deepEqual(parse({state:'done'}),{state:'done',updated:0,replies:[],timeline:[]})
  const v=parse({state:'testing',reply:'duplicate',replies:[null,{}, {text:333},
    {text:' 测试\u202e通过\n第二行 ',at:1700000000},{text:'已修复',at:1700000060000}],
    timeline:[null,{state:'running',at:1700000001},{state:'queued',at:1700000000},
      {state:'<bad>',at:1700000000},{state:'draft',at:1}]})
  assert.deepEqual(v.replies,[{text:'测试通过\n第二行',at:1700000000000},{text:'已修复',at:1700000060000}])
  assert.deepEqual(v.timeline.map(it=>it.state),['queued','running'])
  assert.throws(()=>parse({state:'queued',id:'a'.repeat(32)}),/invalid-status/)
  for (const invalid of [null,[],{}, {state:true},{state:[]},{state:'bad url'},{state:'X'.repeat(50)}]) {
    assert.throws(()=>parse(invalid),/invalid-status/)
  }
  assert.equal(parse({state:'future_state',replies:Array(24).fill({text:'a'.repeat(2500)})}).replies.length,20)
  assert.equal(parse({state:'done',reply:'a'.repeat(2500)}).replies[0].text.length,2400)
  assert.equal(status.feedbackSummary('a'.repeat(71)+'😀中文'),'a'.repeat(71)+'…')
  assert.equal(status.feedbackSummary(' A \u0000\t\nB '),'A B')
})

test('history is paged, newest first, serial, scoped per ticket and removable locally only',async()=>{
  let active=0
  const f=fixture(async req=>{
    const id=req.url.split('/').at(-2)
    assert.equal(req.headers.Authorization,'Bearer '+id.repeat(2))
    assert.equal(++active,1)
    await new Promise(resolve=>setImmediate(resolve))
    active--
    return {state:'manual'}
  })
  const store=f.FeedbackStore
  for (let n=1;n<=35;n++) await store.save(receipt(n),false)
  f.db.entries.set('connection.do-not-touch',encoder.encode('unrelated'))
  assert.equal((await store.ids()).length,35)
  const inbox=new f.FeedbackInbox()
  let view
  await inbox.refresh(0,value=>{view=value})
  assert.equal(view.pages,6)
  assert.equal(view.items.length,6)
  assert.equal(view.items[0].row.id,receipt(35).row.id)
  assert.equal(view.items[5].row.id,receipt(30).row.id)
  assert.equal(view.items[5].row.state,'manual')
  assert.equal(f.requests.length,6)
  await store.remove(receipt(1).row.id)
  assert.equal(f.requests.length,6)
  assert.ok(f.db.entries.has('connection.do-not-touch'))
  await inbox.refresh(99,value=>{view=value})
  assert.equal(view.page,5)
  assert.equal(view.items.length,4)
  assert.equal(view.items.at(-1).row.id,receipt(2).row.id)
  assert.equal(f.requests.length,10)
  assert.ok(f.requests.every(r=>r.url.endsWith('/status')))
})

test('one expired ticket or a corrupt asset does not hide other results; rate limits and outages stop the page',async()=>{
  const f=fixture(r=>r.url.includes(receipt(2).row.id)?{code:404}:{state:'done'})
  for (let i=1;i<=3;i++) await f.FeedbackStore.save(receipt(i),false)
  f.db.entries.set(collection+'.'+receipt(3).row.id,encoder.encode('not JSON'))
  let view
  await new f.FeedbackInbox().refresh(0,v=>{view=v})
  assert.equal(view.failed,true)
  assert.equal(view.items.length,2)
  assert.equal(view.items[0].error,'expired')
  assert.equal(view.items[1].row.state,'done')
  assert.equal(f.requests.length,2)
  for (const error of ['later','offline']) {
    const b=fixture(()=>{
      if (error==='later') return {code:429}
      throw new Error('TCP down')
    },f.db)
    await new b.FeedbackInbox().refresh(0,v=>{view=v})
    assert.equal(b.requests.length,1)
    assert.ok(view.items.every(row=>row.error===error))
    assert.equal(view.items[1].row.state,'done')
    assert.ok(view.items[1].row.checked>0)
  }
})

test('invalid, mismatched and unavailable credentials cannot initiate reads or leaks',async()=>{
  const f=fixture(()=>({state:'done'}))
  for (const id of ['../../path',ticket.id.slice(0,10),'A'.repeat(32),ticket.id+'?x']) {
    await assert.rejects(f.client.status(id),/invalid-id/)
    await assert.rejects(f.FeedbackStore.remove(id),/invalid-id/)
  }
  for (const bad of [{...receipt(2),token:'short'},receipt(3),{...receipt(2),token:'x'.repeat(64)}]) {
    f.db.entries.set(collection+'.'+receipt(2).row.id,encoder.encode(JSON.stringify(bad)))
    await assert.rejects(f.client.status(receipt(2).row.id),/invalid-receipt/)
  }
  assert.equal(f.requests.length,0)
  await f.FeedbackStore.save(receipt(1),false)
  for (const response of [{code:302},{code:503},{state:'done',id:ticket.id},{state:'done',reply:'x'.repeat(65536)}]) {
    const b=fixture(()=>response,f.db)
    await assert.rejects(b.client.status(receipt(1).row.id))
    assert.equal((await f.FeedbackStore.summary(receipt(1).row.id)).state,'queued')
  }
})

test('changing pages, closing or removing a ticket while a request is in flight invalidates stale results',async()=>{
  let resolve,started
  const begin=new Promise(r=>{started=r})
  const f=fixture(req=>{
    if (req.url.includes(receipt(7).row.id)) {
      started()
      return new Promise(r=>{resolve=r})
    }
    return {state:'done'}
  })
  for (let n=1;n<=7;n++) await f.FeedbackStore.save(receipt(n),false)
  const inbox=new f.FeedbackInbox()
  const frames=[]
  const old=inbox.refresh(0,page=>frames.push(page))
  await begin
  await inbox.refresh(1,page=>frames.push(page))
  inbox.stop()
  const count=frames.length
  resolve({state:'testing'})
  await old
  assert.equal(count,frames.length)
  assert.equal(frames.at(-1).page,1)
  assert.equal(frames.at(-1).items[0].row.state,'done')
  assert.equal((await f.FeedbackStore.summary(receipt(7).row.id)).state,'queued')
  const b=fixture(async()=>{
    await f.FeedbackStore.remove(receipt(1).row.id)
    return {state:'done'}
  },f.db)
  await b.client.status(receipt(1).row.id)
  assert.ok(!(await f.FeedbackStore.ids()).includes(receipt(1).row.id))
})

function captureFixture(kit={}) {
  const ctx = { regular:false, life:0, temporary:'', archive:'', reads:0, faults:0, stops:0, starts:0 }
  const bridge = {
    getOption: key => {
      assert.equal(key,'diagnostic-log-enabled')
      return ctx.regular ? '1' : '0'
    },
    getDiagnosticLog:()=>{ctx.reads++;return ctx.archive},
    beginFeedbackLog:()=>{
      ctx.starts++
      assert.ok(!ctx.regular)
      ctx.temporary=''
      return ctx.life=900000
    },
    feedbackLogRemaining:()=>ctx.life,
    finishFeedbackLog:()=>{
      ctx.stops++
      if (!ctx.life) return ''
      ctx.life=-1
      return ctx.temporary
    },
    discardFeedbackLog:()=>{ctx.life=0;ctx.temporary=''}
  }
  const imports = {
    './RustDeskNapi':{RustDeskNapi:bridge},'./FeedbackPolicy':policy,'@kit.ArkTS':{util},'@kit.CoreFileKit':kit,
    './SystemFaultDiagnostic':{SystemFaultDiagnostic:{exportText:async()=>{ctx.faults++;return '\n'}}}
  }
  imports['./FeedbackClient']=ark('FeedbackClient',imports)
  return {ctx,bridge,capture:ark('FeedbackCapture',imports).FeedbackCapture}
}

test('feedback diagnostics require explicit start, do not attach stale, header-only or secret-only data',async()=>{
  const {ctx,capture}=captureFixture()
  ctx.archive='stale status=404\n'
  await assert.rejects(capture.attach([],false),/disabled/)
  assert.equal(ctx.starts,0)
  assert.equal(ctx.reads,0)
  assert.equal(capture.begin(),900000)
  await assert.rejects(capture.attach([],true),/empty/)
  assert.equal(capture.remaining(),0)
  capture.begin()
  ctx.temporary='device_type=phone api_version=26\npassword=mock error_code=401'
  await assert.rejects(capture.attach([],true),/empty/)
  assert.equal(ctx.reads+ctx.faults,0)
  ctx.regular=true
  assert.throws(()=>capture.begin(),/enabled/)
  ctx.archive='app_version=2.1.7 sdk=26 device_type=phone\n'
  await assert.rejects(capture.attach([],false),/empty/)
  ctx.archive+='rtt_ms=30'
  assert.equal((await capture.attach([],false))[0].preview,'rtt_ms=30')
  assert.equal(ctx.regular,true)
})
test('one temporary session, recover draft without permissions or log, preview before manual submission',async()=>{
  const {ctx,capture}=captureFixture()
  capture.begin()
  assert.throws(()=>capture.begin(),/busy/)
  assert.equal(ctx.starts,1)
  ctx.temporary='fps=30 secret=do_not_share\noutcome=timeout elapsed_ms=81 id=123456789\n'
  capture.keep('bug','unsubmitted',[sample,{kind:'log',preview:'private'}])
  assert.deepEqual(capture.resume(),{category:'bug',message:'unsubmitted',files:[sample]})
  assert.equal(capture.resume(),undefined)
  const next=await capture.attach([sample],true)
  assert.equal(ctx.life,0)
  assert.equal(ctx.stops,1)
  assert.equal(next.length,2)
  assert.equal(next[1].kind,'log')
  assert.equal(next[1].preview,'outcome=timeout elapsed_ms=81')
  assert.equal(decoder.decode(await next[1].data()),next[1].preview)
  assert.equal(ctx.reads+ctx.faults,0)
  assert.equal(ctx.regular,false)
})
test('expired snapshot has no fallback, full attachment allowance can be retried, discard drops draft',async()=>{
  const {ctx,capture}=captureFixture()
  capture.begin()
  ctx.temporary='fps=45'
  ctx.life=-1
  const files=[{kind:'image',size:8*m},{kind:'video',size:40*m}]
  await assert.rejects(capture.attach(files,true),/limit/)
  assert.equal(ctx.life,-1)
  assert.equal(files.length,2)
  assert.equal((await capture.attach(files.slice(0,1),true))[1].preview,'fps=45')
  assert.equal(ctx.life,0)
  capture.begin()
  capture.keep('issue','test message',[])
  capture.discard()
  assert.equal(capture.resume(),undefined)
  capture.begin()
  capture.keep('issue','expired message',[])
  ctx.life=0
  assert.equal(capture.resume(),undefined)
  ctx.regular=true
  ctx.archive='rtt_ms=34'
  await assert.rejects(capture.attach([],true),/empty/)
  assert.equal(ctx.reads,0)
})

test('in-app diagnostic gate follows temporary and persistent modes without enabling public system logs',()=>{
  const {ctx,capture,bridge}=captureFixture()
  const {RustDeskNapi}=ark('RustDeskNapi',{
    'libentry.so':{default:bridge},
    '@kit.BasicServicesKit':{pasteboard:{MAX_RECORD_NUM:128,getSystemPasteboard:()=>({})}}
  })
  assert.equal(RustDeskNapi.diagnosticsActive(),false)
  capture.begin()
  assert.equal(RustDeskNapi.diagnosticsActive(),true)
  assert.equal(RustDeskNapi.getOption('diagnostic-log-enabled'),'0')
  ctx.life=-1
  assert.equal(RustDeskNapi.diagnosticsActive(),false)
  ctx.regular=true
  assert.equal(RustDeskNapi.diagnosticsActive(),true)
  const remote=read('pages/RemotePage')
  assert.match(remote,/getOption\('diagnostic-log-enabled'\) === '1'\) \{\s*hilog.info/)
  assert.equal(policy.safeFeedbackLog('device_type=2in1 api_version=26\nark_move=0 native_move=0'),'')
  assert.equal(policy.safeFeedbackLog('wifi=true net=832\nnative_move=3 touch_move=8 x=345 y=564'), 'wifi=true\nnative_move=3 touch_move=8')
  for(const f of ['CloudSyncTask','CloudSyncService','ConnectionService','RustDeskApiService','OperationDiagnostic']) {
    assert.ok(read('service/'+f).includes('RustDeskNapi.diagnosticsActive()'))
  }
})

function dialogFixture(capture, client) {
  // Execute the component logic without a platform UI. assembleHap compiles its builders.
  const source=read('widget/FeedbackDialog').split('  @Builder')[0]
    .replace('@CustomDialog','').replace('export struct','export class')
    .replace(/@(State|StorageLink)(\('[^']+'\))? /g,'')+'\n}'
  const calls=[]
  const fake={
    pending:()=>false, cancel(){}, needsSave:()=>false,
    async send(...args){calls.push(args);return '1234567890'},
    async supplement(...args){calls.push(args);return '1234567890'}
  }
  const {FeedbackDialog}=moduleFromSource(source,{
    '../service/FeedbackCapture':{FeedbackCapture:capture},
    '../service/FeedbackClient':{FeedbackClient:class{constructor(){return client||fake}}},
    '../service/FeedbackPolicy':policy,
    '../service/FeedbackStatus':status,
    './ReleaseNotesDialog':{RELEASE_NOTES_VERSION:'2.1.8'},
    '../utils/I18n':{translate:value=>value}
  })
  return {dialog:new FeedbackDialog(),calls}
}
const settled=()=>new Promise(resolve=>setImmediate(resolve))

test('usage questions can skip diagnostics, keep issue routing and follow the existing reply channel',async()=>{
  const {ctx,capture}=captureFixture()
  const {dialog:d,calls}=dialogFixture(capture)
  d.aboutToAppear()
  assert.ok(d.askCapture)
  d.askUsage()
  assert.equal(d.category,'issue')
  assert.match(d.messageHint(),/触控板/)
  assert.equal(d.sendLabel(),'提交问题')
  assert.equal(d.askCapture||d.includeLog,false)
  assert.equal(ctx.starts+ctx.reads+ctx.faults,0)
  d.message='平板怎么打开触控板？'
  await d.send()
  assert.deepEqual(calls[0].slice(0,6),['issue','2.1.8','平板怎么打开触控板？',true,true,[]])
  const value=status.feedbackProgress(JSON.stringify({id:ticket.id,state:'need_info',revision:4,
    rounds:0,ai:true,request:['steps'],replies:[{source:'assistant',text:'点键盘上方的「触控板」。'}]}),ticket.id)
  d.beginFollowup(value.followup)
  assert.equal(d.target.prompt,value.replies[0].text)
  assert.equal(d.includeLog,false)
  assert.equal(d.sendLabel(),'提交补充')
  d.askUsage()
  assert.ok(d.target)
  d.message='怎么换到左边？'
  await d.send()
  assert.deepEqual(calls[1].slice(0,5),[value.followup,'怎么换到左边？',true,true,[]])
  d.aboutToDisappear()
})

test('persistent logging: exactly one removable filtered snapshot; no networking before submit',async()=>{
  const {ctx,capture}=captureFixture()
  ctx.regular=true
  ctx.archive='fps=35\ntoken=private status=401'
  const {dialog:d,calls}=dialogFixture(capture)
  d.aboutToAppear()
  await settled()
  assert.equal(d.askCapture,false)
  assert.equal(d.includeLog,true)
  assert.equal(d.files.length,1)
  assert.equal(d.files[0].preview,'fps=35')
  assert.equal(d.showLog,false)
  d.toggleLog(true)
  assert.equal(ctx.reads,1)
  d.toggleLog(false)
  assert.deepEqual(d.files,[])
  assert.equal(d.includeLog,false)
  assert.equal(ctx.regular,true)
  ctx.archive='rtt_ms=57'
  d.toggleLog(true)
  await settled()
  assert.equal(d.files[0].preview,'rtt_ms=57')
  assert.equal(calls.length,0)
  d.message='这里无法登录'
  await Promise.all([d.send(),d.send()])
  assert.equal(calls.length,1)
  assert.deepEqual(calls[0].slice(3,5),[true,true])
  assert.deepEqual(calls[0][5].map(x=>x.preview),['rtt_ms=57'])
  assert.equal(ctx.starts,0)
  d.aboutToDisappear()
})

test('no logging: offer first, skip, reopen by checking, preserve draft and auto-attach only the current recording',async()=>{
  const {ctx,capture}=captureFixture()
  const {dialog:first,calls}=dialogFixture(capture)
  const {dialog:second}=dialogFixture(capture)
  try {
    let close=0
    first.controller={close:()=>{close++}}
    first.aboutToAppear()
    assert.ok(first.askCapture)
    assert.equal(ctx.starts+ctx.reads+ctx.faults,0)
    first.message='复现测试'
    await first.send()
    assert.equal(calls.length,0)
    first.discardCapture()
    assert.equal(first.includeLog,false)
    assert.equal(first.askCapture,false)
    assert.equal(ctx.starts,0)
    first.category='issue'
    first.files=[sample]
    first.toggleLog(true)
    assert.equal(first.askCapture,true)
    first.beginCapture()
    first.beginCapture()
    assert.equal(first.countdown(),'15:00')
    assert.equal(close,1)
    first.aboutToDisappear()
    assert.equal(first.ticker,-1)
    ctx.temporary='fps=35\nid=123456789 token=private'
    ctx.life=89000
    second.aboutToAppear()
    await settled()
    assert.equal(second.message,first.message)
    assert.equal(second.category,'issue')
    assert.equal('draft' in second,false)
    assert.equal(second.files.length,2)
    assert.equal(second.files[1].preview,'fps=35')
    assert.ok(second.includeLog)
    assert.equal(second.captureMs,0)
    assert.equal(second.ticker,-1)
    assert.equal(ctx.reads+ctx.faults,0)
    assert.equal(ctx.starts,1)
    assert.equal(ctx.stops,1)
    assert.equal(ctx.regular,false)
    second.discardCapture()
    assert.deepEqual(second.files,[sample])
    assert.equal(ctx.starts,1)
  } finally {
    first.aboutToDisappear()
    second.aboutToDisappear()
    capture.discard()
  }
})

test('manual opt-out sends the typed report with AI enabled, no diagnostic or public draft',async()=>{
  const {ctx,capture}=captureFixture()
  const {dialog:d,calls}=dialogFixture(capture)
  d.aboutToAppear()
  d.discardCapture()
  d.message='不附日志的反馈'
  await d.send()
  assert.deepEqual(calls[0].slice(3,6),[true,true,[]])
  assert.equal(ctx.starts+ctx.reads+ctx.faults,0)
  d.aboutToDisappear()
})

test('automatic attachment does not block followups, carry unrelated logs or broaden processing rights',async()=>{
  for(const allowed of [true,false])for(const log of [true,false]){
    const {ctx,capture}=captureFixture()
    ctx.regular=true
    ctx.archive='fps=30'
    const {dialog:d,calls}=dialogFixture(capture)
    d.aboutToAppear()
    await settled()
    assert.equal(d.files.length,1)
    ctx.archive='fps=40'
    const target={id:'3'.repeat(32),revision:4,log,prompt:'请补充',ai:allowed}
    d.history=true
    d.beginFollowup(target)
    await settled()
    assert.equal(d.target,target)
    assert.deepEqual(d.files.map(f=>f.preview),log?['fps=40']:[])
    assert.equal(d.includeLog,log)
    assert.equal(calls.length,0)
    d.message='我补充一下'
    await d.send()
    assert.deepEqual(calls[0].slice(2,4),[true,allowed])
    d.aboutToDisappear()
  }
})

test('empty diagnostics and changing settings never produce a hidden or stale upload',async()=>{
  const {ctx,capture}=captureFixture()
  ctx.regular=true
  ctx.archive='token=secret status=100'
  const {dialog:d,calls}=dialogFixture(capture)
  d.aboutToAppear()
  await settled()
  assert.equal(d.files.length,0)
  assert.equal(d.includeLog,false)
  assert.equal(d.askCapture,false)
  assert.ok(d.logHint)
  ctx.archive='fps=55'
  d.toggleLog(true)
  ctx.regular=false
  await settled()
  assert.equal(d.askCapture,true)
  assert.equal(ctx.starts,0)
  assert.equal(d.files.length,0)
  d.discardCapture()
  assert.equal(calls.length,0)
  d.aboutToDisappear()
})

test('returning after regular logs are enabled uses only the current temporary snapshot',async()=>{
  const {ctx,capture}=captureFixture()
  const first=dialogFixture(capture).dialog
  const second=dialogFixture(capture).dialog
  try{
    first.aboutToAppear()
    first.beginCapture()
    first.aboutToDisappear()
    ctx.temporary='rtt_ms=65\npassword=hidden'
    ctx.archive='fps=60'
    ctx.life=-1
    ctx.regular=true
    second.aboutToAppear()
    await settled()
    assert.equal(ctx.reads+ctx.faults,0)
    assert.equal(ctx.stops,1)
    assert.deepEqual(second.files.map(x=>x.preview),['rtt_ms=65'])
    assert.equal(second.ticker,-1)
    assert.equal(ctx.regular,true)
  }finally{
    second.aboutToDisappear()
    capture.discard()
  }
})

test('full draft retains the temporary recording and retries without starting or posting twice',async()=>{
  const {ctx,capture}=captureFixture()
  capture.begin()
  ctx.temporary='rtt_ms=65'
  capture.keep('bug','附件超限测试',[{kind:'video',size:40*m},{kind:'image',size:8*m}])
  const {dialog:d,calls}=dialogFixture(capture)
  try{
    d.aboutToAppear()
    await settled()
    assert.equal(d.captureMs,-1)
    assert.equal(d.includeLog,true)
    assert.equal(d.files.length,2)
    assert.match(d.logHint,/超出限制/)
    await d.send()
    assert.equal(calls.length,0)
    d.files=d.files.slice(1)
    await d.pick('log')
    assert.equal(d.captureMs,0)
    assert.equal(d.logHint,'')
    assert.equal(d.files[1].preview,'rtt_ms=65')
    assert.equal(ctx.starts,1)
    assert.equal(ctx.reads,0)
    assert.equal(calls.length,0)
  }finally{
    d.aboutToDisappear()
    capture.discard()
  }
})

test('leaving while the regular log is loading cannot attach it afterwards',async()=>{
  const {ctx,capture}=captureFixture()
  ctx.regular=true
  ctx.archive='rtt_ms=40'
  const {dialog:d,calls}=dialogFixture(capture)
  d.aboutToAppear()
  assert.ok(d.picking)
  d.aboutToDisappear()
  await settled()
  d.message='测试离开页面'
  await d.send()
  assert.deepEqual(d.files,[])
  assert.equal(calls.length,0)
  assert.equal(d.ticker,-1)
})

test('manual export writes only the preview bytes, supports cancel and closes the file after failure',async()=>{
  let dest=[], saved='',closed=0, writes=0,fail=false
  const {ctx,capture}=captureFixture({
    picker:{DocumentViewPicker:class { async save(){return dest} }},
    fileIo:{OpenMode:{CREATE:1,WRITE_ONLY:2,TRUNC:4},
      async open(uri){assert.equal(uri,'chosen');return {fd:3}},
      async write(fd,data){writes++;saved=data;if(fail)throw new Error('file');return data.length},
      async close(){closed++}
    }
  })
  ctx.regular=true
  ctx.archive='token=private status=401\nfps=57'
  const [log]=await capture.attach([],false)
  ctx.archive='fps=88'
  assert.equal(await capture.saveLog({},log),false)
  assert.equal(writes,0)
  dest=['chosen']
  await assert.rejects(capture.saveLog({},sample),/empty/)
  assert.equal(await capture.saveLog({},log),true)
  assert.equal(saved,'fps=57')
  assert.equal(ctx.reads,1)
  fail=true
  await assert.rejects(capture.saveLog({},log),/file/)
  assert.equal(closed,2)
})
// Optional contract check with the real service, ephemeral SQLite, loopback only.
// Set FEEDBACK_SERVICE_DIR to the sibling maintenance project's server directory.
if (process.env.FEEDBACK_SERVICE_DIR) test('local service: submit, restart, status and requester isolation', {timeout:20000}, async()=>{
  const {spawn}=require('node:child_process')
  const {once}=require('node:events')
  const script=[
    'import sys, tempfile, secrets, threading',
    'sys.path.insert(0,sys.argv[1])',
    'from service import Store, Server, Handler',
    'with tempfile.TemporaryDirectory() as tmp, Server(("127.0.0.1",0),Handler) as server:',
    '    server.store=Store(tmp,secrets.token_hex(32),dict(sesame="local/test"),floor=0)',
    '    threading.Thread(target=server.serve_forever,daemon=True).start()',
    '    print(server.server_address[1])',
    '    try:',
    '        for line in sys.stdin:',
    '            if line.strip()=="claim":',
    '                cmd=dict(projects=["sesame"],claim=secrets.token_hex(32))',
    '                current=server.store.worker("claim",cmd)',
    '                print(current["state"])',
    '            if line.strip()=="review":',
    '                print(server.store.worker("finish",dict(cmd,id=current["id"],state="review"))["state"])',
    '            if line.strip()=="answer":',
    '                assert current["body"]["category"]=="issue"',
    '                assert not current["body"]["files"] and current["body"]["ai"]',
    '                follow=bool(current["body"].get("supplements"))',
    '                reply="远端分辨率" if follow else "上画面下键盘"',
    '                result=dict(cmd,id=current["id"],state="need_info",reply=reply,request=["steps"],analysis="PRIVATE")',
    '                print(server.store.worker("finish",result)["state"])',
    '    finally: server.shutdown()'
  ].join('\n')
  const proc=spawn('python',['-B','-u','-c',script,process.env.FEEDBACK_SERVICE_DIR],
    {windowsHide:true,stdio:['pipe','pipe','inherit']})
  const exited=once(proc,'exit')
  const output=require('node:readline').createInterface({input:proc.stdout})[Symbol.asyncIterator]()
  try {
    const port=Number((await output.next()).value)
    assert.ok(port>0 && port<65536)
    const local=async req=>{
      const url=new URL(req.url)
      const response=await fetch('http://127.0.0.1:'+port+url.pathname,{
        method:req.method,headers:req.headers,body:req.body,redirect:'error',
        signal:AbortSignal.timeout(4000)
      })
      const value=await response.json()
      return response.ok?value:{code:response.status}
    }
    const operations=[]
    const sender=fixture(async req=>{
      const pathname=new URL(req.url).pathname
      operations.push(pathname)
      if(pathname.endsWith('/tickets')){
        const model=JSON.parse(req.body)
        assert.deepEqual([model.consent,model.ai,model.draft],[true,true,false])
        assert.deepEqual(model.files,[{kind:'log',size:6}])
      }
      if(pathname.includes('/files/'))assert.equal(decoder.decode(req.body),'fps=33')
      return local(req)
    })
    const {ctx,capture}=captureFixture()
    ctx.regular=true
    ctx.archive='fps=33\nsecret=value'
    const {dialog:d}=dialogFixture(capture,sender.client)
    d.aboutToAppear()
    await settled()
    assert.deepEqual(operations,[])
    d.message='本地反馈隔离测试'
    await d.send()
    const ref=d.reference
    assert.equal(operations.length,3)
    assert.equal(operations.filter(v=>v.includes('/files/')).length,1)
    d.aboutToDisappear()
    const next=fixture(local,sender.db)
    const ids=await next.FeedbackStore.ids()
    assert.equal(ids.length,1)
    assert.equal(status.feedbackReference(ids[0]),ref)
    assert.equal((await next.client.status(ids[0])).state,'queued')
    proc.stdin.write('claim\n')
    assert.equal((await output.next()).value,'running')
    assert.equal((await next.client.status(ids[0])).state,'running')
    const other=fixture(local)
    const bad=receipt(1)
    bad.row.id=ids[0]
    await other.FeedbackStore.save(bad,false)
    await assert.rejects(other.client.status(ids[0]),/expired/)
    assert.equal((await next.FeedbackStore.summary(ids[0])).state,'running')
    const step=async(command,state)=>{
      proc.stdin.write(command+'\n')
      assert.equal((await output.next()).value,state)
    }
    await step('review','review')
    const help=fixture(local)
    const question=dialogFixture(captureFixture().capture,help.client).dialog
    question.aboutToAppear()
    question.askUsage()
    question.message='平板怎么打开触控板？'
    await question.send()
    const [key]=await help.FeedbackStore.ids()
    assert.equal(question.reference,status.feedbackReference(key))
    await step('claim','running')
    await step('answer','need_info')
    const history=fixture(local,help.db)
    const first=await history.client.status(key)
    assert.equal(first.followup.prompt,'上画面下键盘')
    assert.equal(first.followup.log,false)
    assert.ok(!JSON.stringify(first).includes('PRIVATE'))
    question.beginFollowup(first.followup)
    question.message='找到了，远端分辨率怎么切换？'
    await question.send()
    assert.equal(question.reference,status.feedbackReference(key))
    await step('claim','running')
    await step('answer','need_info')
    const later=await history.client.status(key)
    assert.deepEqual(later.replies.map(r=>r.text),['上画面下键盘','远端分辨率'])
    assert.ok(later.replies.every(r=>r.source==='assistant'))
    assert.deepEqual(await help.FeedbackStore.ids(),[key])
    question.aboutToDisappear()
  } finally {
    proc.stdin.end()
    const [code]=await exited
    assert.equal(code,0)
  }
})
