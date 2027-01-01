// Execute the production cloud state machine with simulated SDK/files/timers.
// No cloud account, network request, user data or real filesystem writes.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const crypto = require('node:crypto')
const ts = require('C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript')
const root = path.resolve(__dirname, '..')
const source = name => fs.readFileSync(path.join(root, 'entry/src/main/ets', name), 'utf8')
const flush = async () => { for (let i = 0; i < 40; i++) await Promise.resolve() }
function environment(config = {}) {
  const clock = { now: 2000000000000, next: 0, tasks: new Map() }
  const schedule = (fn, delay, interval = 0) => {
    const id = ++clock.next
    clock.tasks.set(id, { fn, at: clock.now + delay, interval })
    return id
  }
  const logs = [], drivers = [], files = new Map(), directories = new Set(['/cloud', '/local']), handles = new Map()
  // Existing-device scenarios have reconciled before. Fresh/reinstalled cases
  // below explicitly remove the baseline; do not model reinstall as deletion.
  const options = new Map(Object.entries({ 'cloud-sync-enabled': '1', 'diagnostic-log-enabled': '1',
    'cloud-sync-baseline-established': '1', ...config.options }))
  const credentials = new Map(Object.entries(config.credentials ?? {}))
  let fd = 0, uuid = 0, lastSync = clock.now - 10000, cloudWrites = 0, starts = 0, stagedAdds = 0
  const operations = []
  const states = { UPLOADING: 0, UPLOAD_FAILED: 1, DOWNLOADING: 2, DOWNLOAD_FAILED: 3, COMPLETED: 4, STOPPED: 5 }
  class FileSync {
    constructor() { this.offCount = 0; drivers.push(this) }
    async getLastSyncTime() {
      if (config.timeError) throw { code: 13600001 }
      if (config.timeHang) return new Promise(() => {})
      return lastSync
    }
    on(_, callback) {
      this.callback = callback
      if (config.listenError) throw { code: 201 }
      if (config.asyncSnapshot) schedule(() => this.emit(config.snapshot ?? 4), 1)
      else this.emit(config.snapshot ?? 4)
    }
    off(_, callback) { assert.equal(callback, this.callback); this.offCount++; this.callback = undefined }
    emit(state, error = 0) { this.callback?.({ state, error }) }
    async start() {
      starts++
      if (config.startError) throw { code: config.startError, message: 'SECRET_RAW_MESSAGE' }
      if (config.startHang) return new Promise(() => {})
      if (!config.manual) {
        schedule(() => this.emit(0), 10)
        schedule(() => { lastSync = clock.now; this.emit(4) }, 20)
      }
    }
  }
  const fail = (operation, p = '') => {
    operations.push({ operation, path: p })
    if (config.cloudError === operation && p.startsWith('/cloud/')) {
      if (config.failOnce) config.cloudError = undefined
      throw { code: config.cloudErrorCode ?? 13900020, message: 'SECRET_PATH' }
    }
    if (config.fileError === operation) throw { code: 13900012, message: 'SECRET_PATH' }
  }
  const fileIo = {
    OpenMode: { READ_ONLY: 0, CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 },
    accessSync(p) { return files.has(p) || directories.has(p) },
    listFileSync(p) { fail('list', p); return [...files.keys()].filter(k => k.startsWith(p + '/')).map(k => k.slice(p.length + 1)) },
    mkdirSync(p) { fail('mkdir'); directories.add(p) },
    openSync(p, mode) {
      fail('open', p)
      if (mode && (!files.has(p) || (mode & 4))) files.set(p, Buffer.alloc(0))
      if (!files.has(p)) throw { code: 13900002 }
      const f = { fd: ++fd }; handles.set(fd, p); return f
    },
    statSync(fd) { fail('stat', handles.get(fd)); return { size: files.get(handles.get(fd)).length } },
    readSync(fd, buffer) {
      fail('read', handles.get(fd))
      const bytes = files.get(handles.get(fd)); new Uint8Array(buffer).set(bytes)
      if (config.corruptRead && handles.get(fd).endsWith('.pending')) new Uint8Array(buffer)[5] ^= 1
      return config.shortRead ? bytes.length - 1 : bytes.length
    },
    writeSync(fd, data) { fail('write', handles.get(fd)); const bytes = Buffer.from(data); files.set(handles.get(fd), bytes); return config.shortWrite ? bytes.length - 1 : bytes.length },
    fsyncSync(fd) { fail('fsync', handles.get(fd)) },
    closeSync(file) { const id = typeof file === 'number' ? file : file.fd; fail('close', handles.get(id)); handles.delete(id) },
    renameSync(from, to) {
      fail('rename', to)
      // CloudDisk differs from local files: rename over an existing name is EINVAL.
      if (to.startsWith('/cloud/') && files.has(to)) throw { code: 13900020 }
      files.set(to, files.get(from)); files.delete(from); if (to.startsWith('/cloud/')) cloudWrites++
    },
    unlinkSync(p) { fail('unlink', p); config.beforeUnlink?.(p); files.delete(p) }
  }
  const sandbox = vm.createContext({ exports: {}, console, Promise, Error, Number, String, JSON, ArrayBuffer, Uint8Array,
    Date: class extends Date { constructor(v) { super(v === undefined ? clock.now : v) } static now() { return clock.now } },
    setTimeout: (fn, delay) => schedule(fn, delay), clearTimeout: id => clock.tasks.delete(id),
    setInterval: (fn, delay) => schedule(fn, delay, delay), clearInterval: id => clock.tasks.delete(id),
    cloudSync: { FileSync, SyncState: states }, fileIo,
    cryptoFramework: { createMd: () => {
      const hash = crypto.createHash('sha256')
      return { update: async ({ data }) => { hash.update(data) }, digest: async () => ({ data: new Uint8Array(hash.digest()) }),
        updateSync: ({ data }) => hash.update(data), digestSync: () => ({ data: new Uint8Array(hash.digest()) }) }
    } },
    util: { generateRandomUUID: () => config.uuids?.length ? config.uuids.shift() : `00000000-0000-4000-8000-${String(++uuid).padStart(12, '0')}`,
      TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text) } },
      TextDecoder: { create: () => ({ decodeToString: data => new TextDecoder().decode(data) }) } },
    OperationDiagnostic: { errorCode: e => Number.isFinite(Number(e?.code)) ? Number(e.code) : 0 },
    RustDeskNapi: { getOption: key => config.overrideRead?.(key, options) ?? options.get(key) ?? '', setOption: (key, value) => {
      if (config.ignoreWriteKey !== key) options.set(key, value)
    },
      commitCloudRestore: (keys, expected, values) => {
        config.beforeCommit?.(options, credentials)
        if (keys.some((key, i) => (options.get(key) ?? '') !== expected[i])) return -3
        if (config.commitFailure || keys.includes(config.ignoreWriteKey)) return -2
        keys.forEach((key, i) => options.set(key, values[i])); config.afterCommit?.(options, credentials)
        return config.undefinedCommitResult ? undefined : 0
      },
      diagnosticsActive: () => options.get('diagnostic-log-enabled') === '1',
      appendDiagnosticLog: (_, value) => { if (config.logError) throw new Error('logger'); logs.push(value) } },
    asset: {
      Tag: { ALIAS: 'alias', SECRET: 'secret', ACCESSIBILITY: 'accessibility', SYNC_TYPE: 'sync', RETURN_TYPE: 'return' },
      Accessibility: { DEVICE_FIRST_UNLOCKED: 1 }, SyncType: { NEVER: 1 }, ReturnType: { ALL: 1, ATTRIBUTES: 2 },
      ConflictResolution: { OVERWRITE: 0 },
      query: async query => {
        if (config.credentialError) throw { code: 201 }
        const alias = new TextDecoder().decode(query.get('alias')).replace(/^starrustdesk\.connection\./, '')
        if (config.credentialReadErrorAt === alias) throw { code: 24000001 }
        if (!credentials.has(alias)) {
          if (alias === '__cloud_sync_master_password__' && config.password !== undefined && config.password !== '') {
            return [new Map([['secret', new TextEncoder().encode(config.password)]])]
          }
          if (alias === '__cloud_sync_master_password__' && config.password === undefined) {
            return [new Map([['secret', new TextEncoder().encode('TEST_PASSWORD')]])]
          }
          throw { code: 24000002 }
        }
        return [new Map([['secret', new TextEncoder().encode(credentials.get(alias))]])]
      },
      add: async attrs => {
        const alias = new TextDecoder().decode(attrs.get('alias')).replace(/^starrustdesk\.connection\./, '')
        config.onCredentialAdd?.(alias, options)
        if (alias.startsWith('srd-cloud-')) stagedAdds++
        if (config.credentialSaveFailure || (config.failStagedAdd && alias.startsWith('srd-cloud-')) ||
          (config.failStagedAddAt && stagedAdds === config.failStagedAddAt)) throw { code: 24000001 }
        if (credentials.has(alias)) throw { code: 24000003 }
        credentials.set(alias, new TextDecoder().decode(attrs.get('secret')))
      },
      remove: async query => {
        const alias = new TextDecoder().decode(query.get('alias')).replace(/^starrustdesk\.connection\./, '')
        if (config.failStagedRemove && alias.startsWith('srd-cloud-')) throw { code: 24000001 }
        credentials.delete(alias)
      }
    },
    ConnectionBackupService: {
      createPayload: (groups, connections, includesPasswords, serverConfig) => ({ groups, connections, includesPasswords, serverConfig, exportedAt: new Date(clock.now).toISOString() }),
      createPlainText: JSON.stringify, parsePlainText: JSON.parse, isEncrypted: () => config.encrypted === true,
      encrypt: async payload => JSON.stringify(payload), decrypt: async raw => JSON.parse(raw)
    },
    AppStorage: { get: () => 0, set: () => {} }
  })
  function load(code, label) {
    code = code.replace(/^import[\s\S]*?from\s+['"][^'"]+['"]\s*;?\r?\n/gm, '')
    const exported = {}
    const compiled = ts.transpileModule(code, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 } }).outputText
    const run = vm.runInContext(`(function(exports) {\n${compiled}\n})`, sandbox, { filename: label })
    run(exported)
    Object.assign(sandbox, exported)
    return exported
  }
  load(source('service/CloudSyncTask.ets'), 'CloudSyncTask.ets')
  load(source('service/CloudSyncSnapshotStore.ets'), 'CloudSyncSnapshotStore.ets')
  load(source('service/CredentialStore.ets'), 'CredentialStore.ets')
  load(source('model/SavedConnectionEditing.ets'), 'SavedConnectionEditing.ets')
  load(source('service/CloudSyncService.ets'), 'CloudSyncService.ets')
  const context = { cloudFileDir: config.noCloudDir ? '' : '/cloud', filesDir: '/local' }
  const cloudPath = '/cloud/StarRustDesk/cloud-sync-v1.srdsync'
  async function tick(ms) {
    await flush()
    const end = clock.now + ms
    while (true) {
      const next = [...clock.tasks].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at)[0]
      if (!next) break
      const [id, t] = next
      clock.now = t.at
      if (t.interval) t.at += t.interval
      else clock.tasks.delete(id)
      t.fn(); await flush()
    }
    clock.now = end; await flush()
  }
  function wait() { return sandbox.CloudSyncTask.wait(new sandbox.CloudSyncTrace('sync'), () => config.cancelled === true) }
  const cloudSnapshots = () => [...files.keys()].filter(p => /\/cloud-sync-v2-.*\.srdsync$/.test(p)).sort()
  const latestContent = () => JSON.parse(JSON.parse(files.get(cloudSnapshots().at(-1))).content)
  return { config, clock, logs, drivers, files, options, credentials, context, cloudPath, tick, wait, load, sandbox, handles, operations, cloudSnapshots, latestContent,
    service: sandbox.CloudSyncService, setLastSync: v => { lastSync = v }, stats: () => ({ cloudWrites, starts }) }
}

// Exercise the real page, aliases, cloud service and local import together,
// including a reload through the same asset store after the commit.
function importPage(e) {
  e.load(source('service/RemoteSecurityStore.ets'), 'RemoteSecurityStore.ets')
  e.load(source('service/LocalConnectionImport.ets'), 'LocalConnectionImport.ets')
  const code = source('pages/ConnectionPage.ets').replace(/\r/g, '')
  const methods = ['loadSavedConnections', 'persistSavedConnections', 'savedConnectionsCurrent', 'encodeSavedConnections',
    'commitImportedConnections', 'replaceConnectionsFromBackup', 'mergeConnectionsFromBackup', 'normalizeImportedData',
    'loadConnectionGroups','cloneConnectionGroups','cloneSavedConnections','normalizePerformancePreset','normalizeRemoteId',
    'savedConnectionForPassword','connectionPasswordForUse','currentConnectionScope','clearConnectionForm','makeConnectionId',
    'prepareImportPreview','importPreparedBackup','closeBackupDialogs','validGroupId','ensureSavedNetwork','connectSavedConnection','requestForSavedConnection',
    'offerCurrentServerConnection','freshSourceCurrent','connectionServerLabel','findDuplicateConnection']
  const body = methods.map(name => {
    const start = code.search(new RegExp('\\n  (?:private )?(?:async )?'+name+'\\('))
    assert(start >= 0, name)
    return code.slice(start, code.indexOf('\n  }',start)+4)
  }).join('\n')
  const notices = []
  Object.assign(e.sandbox, { PerformanceSettings:{normalize:x=>x}, translate:x=>x,
    promptAction:{showToast:({message})=>notices.push(message)} })
  const {Page} = e.load('export class Page { '+body+' }','BackupImportPage')
  return Object.assign(new Page(),{notices,savedConnections:[],savedConnectionsVersion:0,savedConnectionsLoadGeneration:0,
    savedConnectionsCloudRevision:0,connectionGroups:[],password:'',passwordEditMode:'keep',savePageActive:true,
    getUIContext(){return {showAlertDialog:d=>{this.dialog=d}}},onConnect(_file,r){this.request=r},
    refreshSavedConnectionOnlineStates(){}})
}

let passed = 0
let currentTest = ''
const watchdog = setTimeout(() => {
  console.error(`FAIL cloud runtime stalled: ${currentTest}`)
  process.exitCode = 1
}, 60000)
async function test(name, fn) { currentTest = name; await fn(); console.log(`PASS ${name}`); passed++ }
async function confirmLatest(e) {
  const previewTask = e.service.restore(e.context)
  await e.tick(100)
  const result = await previewTask
  if (!result.preview) return result
  const restoreTask = e.service.restore(e.context, result.preview.ticket)
  await e.tick(100)
  return await restoreTask
}
;(async () => {
  await test('start acknowledgement and registration snapshot never report success', async () => {
    for (const asyncSnapshot of [false, true]) {
      const e = environment({ manual: true, asyncSnapshot })
      let settled = false
      const p = e.wait().then(() => { settled = true })
      await e.tick(100)
      e.drivers[0].emit(4)
      await e.tick(1000)
      assert.equal(settled, false)
      e.drivers[0].emit(0); e.drivers[0].emit(4)
      await p
      assert.equal(e.drivers[0].offCount, 1)
      assert.equal(e.clock.tasks.size, 0)
    }
  })
  await test('initial previous-task failure is ignored; fresh failure is actionable', async () => {
    const e = environment({ manual: true, snapshot: 1 })
    const p = e.wait().catch(x => x)
    await e.tick(100)
    e.drivers[0].emit(1, 5)
    assert.equal((await p).code, 22410005)
  })
  await test('fresh last-sync timestamp confirms no-op sync, old timestamp does not', async () => {
    const e = environment({ manual: true })
    let done = false
    const p = e.wait().then(() => { done = true })
    await e.tick(1000); assert.equal(done, false)
    e.setLastSync(e.clock.now)
    await e.tick(1000); await p
  })
  await test('all SDK start errors remain distinct and never expose raw message', async () => {
    const messages = new Set()
    for (const code of [22400001, 22400002, 22400003, 13600001, 13900012, 801, 999999]) {
      const e = environment({ startError: code })
      const result = await e.service.syncNow(e.context)
      assert.equal(result.success, false); assert.equal(result.code, code)
      assert.equal(result.stage, 'preflight')
      assert.ok(!result.message.includes('SECRET'))
      assert.ok(e.logs.some(l => l.includes(`code=${code}`) && l.includes('operation_stage=preflight')))
      assert.ok(e.logs.every(l => !l.includes('SECRET')))
      messages.add(result.message)
    }
    assert.equal(messages.size, 7)
  })
  await test('progress failures distinguish network/Wi-Fi/battery/cloud/local/heat/service', async () => {
    for (let code = 0; code <= 8; code++) {
      const e = environment({ manual: true })
      const p = e.wait().catch(x => x)
      await flush(); e.drivers[0].emit(1, code)
      assert.equal((await p).code, 22410000 + code)
    }
  })
  await test('timeout is pending, preserves success timestamp, removes listeners, ignores late events', async () => {
    const e = environment({ manual: true, options: { 'cloud-sync-last-success-at': '1234' } })
    const p = e.service.syncNow(e.context)
    await e.tick(35000)
    const result = await p
    assert.equal(result.pending, true); assert.equal(result.code, -1001)
    assert.equal(e.options.get('cloud-sync-last-success-at'), '1234')
    assert.equal(e.clock.tasks.size, 0)
    assert.equal(e.drivers[0].offCount, 1)
    e.drivers[0].emit(4); await flush()
    assert.equal(e.service.getLastResult(), result)
  })
  await test('hung baseline/start are bounded; listener registration and logger errors are safe', async () => {
    for (const config of [{ timeHang: true }, { startHang: true }]) {
      const e = environment(config), p = e.wait().catch(x => x)
      await e.tick(35000)
      assert.equal((await p).code, -1001)
      assert.equal(e.clock.tasks.size, 0)
    }
    const e = environment({ listenError: true, logError: true })
    const p = e.wait().catch(x => x)
    assert.equal((await p).code, 201)
    assert.equal(e.drivers[0].offCount, 1)
  })
  await test('sync/background upload coalesce; explicit restore reports busy, not false success', async () => {
    const e = environment(), a = e.service.syncNow(e.context), b = e.service.upload(e.context)
    assert.equal(a, b)
    const busy = await e.service.restore(e.context)
    assert.equal(busy.success, false); assert.equal(busy.pending, true)
    await e.tick(100)
    assert.equal((await a).uploaded, true)
    assert.equal(e.stats().cloudWrites, 1)
    assert.equal(e.stats().starts, 2)
  })
  await test('upload only succeeds after second system completion, not after writing mirror', async () => {
    const e = environment({ manual: true })
    let result
    const p = e.service.upload(e.context).then(r => { result = r })
    await flush(); e.drivers[0].emit(0); e.drivers[0].emit(4); await flush()
    assert.equal(e.stats().cloudWrites, 1)
    assert.equal(e.options.has('cloud-sync-last-success-at'), false)
    assert.equal(result, undefined)
    e.drivers[1].emit(0); e.drivers[1].emit(4)
    await p; assert.equal(result.success, true)
  })
  await test('disable invalidates old completion and never stamps success or restores data', async () => {
    const e = environment({ manual: true }), p = e.service.syncNow(e.context)
    await flush(); e.service.setEnabled(false)
    e.drivers[0].emit(0); e.drivers[0].emit(4)
    const result = await p
    assert.equal(result.code, -1002)
    assert.equal(e.stats().cloudWrites, 0)
    assert.equal(e.options.has('cloud-sync-last-success-at'), false)
    assert.equal(e.service.getLastResult(), undefined)
  })
  await test('failed upload acknowledgement after successful preflight keeps prior success time', async () => {
    const e = environment({ manual: true, options: { 'cloud-sync-last-success-at': '1234' } })
    const p = e.service.upload(e.context)
    await flush()
    e.drivers[0].emit(0); e.drivers[0].emit(4)
    e.config.startError = 22400002
    const result = await p
    assert.equal(result.success, false); assert.equal(result.stage, 'upload_wait')
    assert.equal(result.code, 22400002)
    assert.equal(e.options.get('cloud-sync-last-success-at'), '1234')
    assert.equal(e.options.has('cloud-sync-last-applied-at'), false)
  })
  await test('password prompt resumes the right operation instead of restoring an absent backup', async () => {
    const e = environment({ password: '', options: { 'cloud-sync-include-secrets': '1' } })
    const upload = e.service.upload(e.context)
    await e.tick(100)
    const a = await upload
    assert.equal(a.needsPassword, true); assert.equal(a.passwordAction, 'sync')
    const f = environment({ password: '', encrypted: true })
    f.files.set(f.cloudPath, Buffer.from(JSON.stringify({ exportedAt: new Date(f.clock.now).toISOString() })))
    const restore = f.service.restore(f.context)
    await f.tick(100)
    const b = await restore
    assert.equal(b.needsPassword, true); assert.equal(b.passwordAction, 'restore')
  })
  await test('edits during preflight prevent stale writes; edits during upload remain dirty', async () => {
    const e = environment({ manual: true }), p = e.service.syncNow(e.context)
    await flush(); e.service.markLocalChanged(); e.drivers[0].emit(0); e.drivers[0].emit(4)
    assert.equal((await p).code, -1004); assert.equal(e.stats().cloudWrites, 0)
    const f = environment({ manual: true }), q = f.service.upload(f.context)
    await flush(); f.drivers[0].emit(0); f.drivers[0].emit(4); await flush()
    await f.tick(100); f.service.markLocalChanged()
    const dirty = f.options.get('cloud-sync-local-changed-at')
    f.drivers[1].emit(0); f.drivers[1].emit(4)
    assert.equal((await q).pending, true)
    assert.equal(f.options.get('cloud-sync-local-changed-at'), dirty)
  })
  await test('specific directory/credential/file errors identify exact operation stage', async () => {
    const cases = [ [{ noCloudDir: true }, 'cloud_directory', 22400001], [{ fileError: 'mkdir' }, 'cloud_directory', 13900012],
      [{ credentialError: true, options: { 'cloud-sync-include-secrets': '1' } }, 'credential', 201],
      [{ fileError: 'write' }, 'mirror_write', 13900012] ]
    for (const [config, stage, code] of cases) {
      const e = environment(config), p = e.service.syncNow(e.context)
      await e.tick(100)
      const result = await p
      assert.equal(result.stage, stage); assert.equal(result.code, code)
      assert.ok(!result.message.includes('SECRET'))
      assert.equal(e.stats().cloudWrites, 0)
    }
  })
  await test('cloud restore never misrepresents a local mirror as a cloud backup', async () => {
    const e = environment()
    e.files.set('/local/cloud_backup/cloud-sync-v1.srdsync', Buffer.from('{}'))
    const p = e.service.restore(e.context); await e.tick(100)
    const r = await p
    assert.equal(r.restored, false); assert.equal(r.success, false)
    assert.equal(e.options.has('saved-connections'), false)
  })
  await test('failed atomic write preserves previous data and cleans temporary file', async () => {
    for (const config of [{ shortWrite: true }, { fileError: 'rename' }]) {
      const e = environment(config)
      const original = Buffer.from('ORIGINAL_BACKUP')
      e.files.set(e.cloudPath, original)
      assert.throws(() => e.service.writeText(e.cloudPath, 'NEW_BACKUP'))
      assert.deepEqual(e.files.get(e.cloudPath), original)
      assert.equal(e.files.has(e.cloudPath + '.pending'), false)
    }
  })
  await test('enabling sync does not dirty the backup; removing all connections does not resurrect old cloud rows', async () => {
    const e = environment({ options: { 'cloud-sync-local-changed-at': '2000000000000' } })
    e.service.setEnabled(true)
    assert.equal(e.options.get('cloud-sync-local-changed-at'), '2000000000000')
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify({ exportedAt: new Date(1999999999000).toISOString(), groups: [], connections: [{ id: 'old' }] })))
    const p = e.service.syncNow(e.context); await e.tick(100)
    assert.equal((await p).uploaded, true)
    assert.equal(e.latestContent().connections.length, 0)
  })
  await test('diagnostics default-off and logger failure never changes successful sync', async () => {
    for (const config of [{ options: { 'diagnostic-log-enabled': '0' } }, { logError: true }]) {
      const e = environment(config), p = e.service.syncNow(e.context)
      await e.tick(100)
      assert.equal((await p).success, true); assert.equal(e.logs.length, 0)
    }
  })
  await test('CloudDisk overwrite incompatibility reproduced; repeated new snapshots succeed and retain v1', async () => {
    const e = environment({ options: { 'cloud-sync-local-changed-at': '2000000000000' } })
    const original = Buffer.from(JSON.stringify({ exportedAt: new Date(e.clock.now - 1000).toISOString(), groups: [], connections: [] }))
    e.files.set(e.cloudPath, original)
    assert.throws(() => e.service.writeText(e.cloudPath, 'NEW_BACKUP'), error => error.code === 13900020)
    assert.deepEqual(e.files.get(e.cloudPath), original)
    for (let i = 0; i < 2; i++) {
      e.service.markLocalChanged()
      const p = e.service.syncNow(e.context); await e.tick(100)
      assert.equal((await p).success, true)
    }
    assert.equal(e.cloudSnapshots().length, 2)
    assert.deepEqual(e.files.get(e.cloudPath), original)
    assert.equal([...e.files.keys()].some(p => p.endsWith('.pending')), false)
    assert.equal(e.handles.size, 0)
  })
  await test('cloud writer avoids fsync while local mirror still requires it', async () => {
    const e = environment({ cloudError: 'fsync' })
    const p = e.service.syncNow(e.context); await e.tick(100)
    assert.equal((await p).success, true)
    assert.ok(e.operations.some(o => o.operation === 'fsync' && o.path.startsWith('/local/')))
    assert.ok(!e.operations.some(o => o.operation === 'fsync' && o.path.startsWith('/cloud/')))
    const f = environment({ fileError: 'fsync' }), q = f.service.syncNow(f.context)
    await f.tick(100)
    assert.equal((await q).stage, 'mirror_write')
    assert.equal(f.cloudSnapshots().length, 0)
  })
  await test('restores newest complete snapshot on another simulated device, retains legacy support', async () => {
    const writer = environment()
    for (let i = 0; i < 2; i++) {
      writer.options.set('saved-connections', JSON.stringify([{ id: `device${i}`, remoteId: `12345678${i}`, name: '测试', performancePreset: 'balanced', groupId: '' }]))
      writer.service.markLocalChanged()
      const p = writer.service.syncNow(writer.context); await writer.tick(100)
      assert.equal((await p).uploaded, true)
    }
    const reader = environment()
    for (const name of writer.cloudSnapshots()) reader.files.set(name, writer.files.get(name))
    reader.files.set(reader.cloudPath, Buffer.from(JSON.stringify({ exportedAt: new Date(writer.clock.now - 1000).toISOString(), groups: [], connections: [] })))
    reader.files.set('/cloud/StarRustDesk/cloud-sync-v2-9999999999999-00000000-0000-4000-8000-000000000000.srdsync.pending', Buffer.from('PARTIAL'))
    const p = confirmLatest(reader); await reader.tick(100)
    assert.equal((await p).restored, true)
    assert.equal(JSON.parse(reader.options.get('saved-connections'))[0].id, 'device1')
    // A newer valid legacy snapshot is still read, never overwritten in place.
    reader.files.set(reader.cloudPath, Buffer.from(JSON.stringify({ exportedAt: new Date(writer.clock.now + 1000).toISOString(), groups: [], connections: [] })))
    const q = confirmLatest(reader); await reader.tick(100)
    assert.equal((await q).restored, true)
    assert.equal(JSON.parse(reader.options.get('saved-connections')).length, 0)
  })
  await test('damaged newest snapshot blocks restoration instead of resurrecting older data', async () => {
    for (const damage of ['partial', 'checksum', 'time', 'null']) {
      const e = environment(), p = e.service.syncNow(e.context); await e.tick(100); await p
      const name = e.cloudSnapshots()[0], good = e.files.get(name)
      const envelope = JSON.parse(good)
      if (damage === 'checksum') envelope.sha256 = '0'.repeat(64)
      if (damage === 'time') envelope.contentTime++
      e.files.set(name, Buffer.from(damage === 'partial' ? '{' : damage === 'null' ? 'null' : JSON.stringify(envelope)))
      e.files.set(e.cloudPath, Buffer.from(JSON.stringify({ exportedAt: new Date(e.clock.now - 1000).toISOString(), groups: [], connections: [{ id: 'old' }] })))
      e.options.set('saved-connections', 'LOCAL_UNCHANGED')
      const q = e.service.restore(e.context); await e.tick(100)
      const result = await q
      assert.equal(result.success, false); assert.equal(result.code, -1005)
      assert.equal(result.stage, 'cloud_validate')
      assert.equal(e.options.get('saved-connections'), 'LOCAL_UNCHANGED')
      assert.equal(e.cloudSnapshots().length, 1)
    }
  })
  await test('file operation failures retain exact stage/code and do not delete previous snapshots', async () => {
    for (const [operation, stage] of [['open', 'cloud_open'], ['write', 'cloud_write_bytes'], ['close', 'cloud_close'],
      ['stat', 'cloud_verify_stat'], ['read', 'cloud_verify_bytes'], ['rename', 'cloud_publish']]) {
      const e = environment({ cloudError: operation, failOnce: true })
      const trace = new e.sandbox.CloudSyncTrace('upload')
      const original = Buffer.from('OLD_BACKUP')
      e.files.set(e.cloudPath, original)
      const failure = await e.sandbox.CloudSyncSnapshotStore.publish('/cloud/StarRustDesk', 'SEALED_CONTENT', e.clock.now, trace, () => {}).catch(x => x)
      assert.equal(failure.code, 13900020, operation)
      assert.equal(trace.stage, stage, operation)
      assert.deepEqual(e.files.get(e.cloudPath), original)
      assert.equal(e.cloudSnapshots().length, 0)
      assert.equal([...e.files.keys()].some(p => p.endsWith('.pending')), false)
      assert.equal(e.handles.size, 0)
      assert.ok(e.logs.every(l => !l.includes('SEALED_CONTENT') && !l.includes('/cloud/') && !l.includes('SECRET')))
    }
  })
  await test('short write, short read and mismatched readback never publish', async () => {
    for (const config of [{ shortWrite: true }, { shortRead: true }, { corruptRead: true }]) {
      const e = environment(config), trace = new e.sandbox.CloudSyncTrace('upload')
      const failure = await e.sandbox.CloudSyncSnapshotStore.publish('/cloud/StarRustDesk', 'DATA', e.clock.now, trace, () => {}).catch(x => x)
      assert.equal(failure.code, 13900005)
      assert.equal(e.cloudSnapshots().length, 0)
      assert.equal([...e.files.keys()].some(p => p.endsWith('.pending')), false)
    }
  })
  await test('unique naming handles retries, simultaneous writers and publish-time collision without overwrite', async () => {
    const e = environment(), store = e.sandbox.CloudSyncSnapshotStore
    const trace = () => new e.sandbox.CloudSyncTrace('upload')
    await Promise.all([store.publish('/cloud/StarRustDesk', 'A', e.clock.now, trace(), () => {}),
      store.publish('/cloud/StarRustDesk', 'B', e.clock.now, trace(), () => {})])
    assert.equal(e.cloudSnapshots().length, 2)
    const original = e.files.get(e.cloudSnapshots()[0])
    e.config.uuids = ['00000000-0000-4000-8000-000000000001']
    await store.publish('/cloud/StarRustDesk', 'C', e.clock.now, trace(), () => {})
    assert.equal(e.cloudSnapshots().length, 3)
    assert.deepEqual(e.files.get(e.cloudSnapshots()[0]), original)
    const collision = `/cloud/StarRustDesk/cloud-sync-v2-${e.clock.now}-00000000-0000-4000-8000-000000000009.srdsync`
    e.config.uuids = ['00000000-0000-4000-8000-000000000009']
    let checks = 0
    const error = await store.publish('/cloud/StarRustDesk', 'D', e.clock.now, trace(), () => {
      if (++checks === 2) e.files.set(collision, Buffer.from('OTHER_WRITER'))
    }).catch(x => x)
    assert.equal(error.code, 13900015)
    assert.equal(e.files.get(collision).toString(), 'OTHER_WRITER')
    assert.equal([...e.files.keys()].some(p => p.endsWith('.pending')), false)
  })
  await test('cleanup errors cannot replace the primary error or failure stage', async () => {
    const e = environment({ cloudError: 'rename', fileError: 'unlink' }), trace = new e.sandbox.CloudSyncTrace('upload')
    const failure = await e.sandbox.CloudSyncSnapshotStore.publish('/cloud/StarRustDesk', 'DATA', e.clock.now, trace, () => {}).catch(x => x)
    assert.equal(failure.code, 13900020)
    assert.equal(trace.stage, 'cloud_publish')
    assert.ok(e.logs.some(l => l.includes('stage=cleanup_pending') && l.includes('code=13900012')))
    assert.equal(e.cloudSnapshots().length, 0)
    const raw = await e.sandbox.CloudSyncSnapshotStore.readLatest('/cloud/StarRustDesk', e.cloudPath, trace, () => 0)
    assert.equal(raw, undefined)
  })
  await test('settings preserve failed status, reset busy in finally, and ignore disabled completion', async () => {
    const e = environment()
    const settings = source('pages/SettingsPage.ets')
    const method = settings.slice(settings.indexOf('  async syncCloudNow('), settings.indexOf('  confirmCloudRestore('))
    const update = settings.slice(settings.indexOf('  updateCloudSyncStatus():'), settings.indexOf('  @Builder\n  buildDiagnosticsCard()') > 0 ? settings.indexOf('  @Builder\n  buildDiagnosticsCard()') : settings.indexOf('  @Builder\r\n  buildDiagnosticsCard()'))
    const { UI } = e.load(`export class UI { ${method}\n${update}\n}`, 'CloudSettingsMethods')
    e.sandbox.getContext = () => e.context
    e.sandbox.promptAction = { showToast() {} }
    e.sandbox.translate = key => key
    const ui = new UI()
    ui.cloudSyncEnabled = true; ui.cloudSyncBusy = false
    let result = { success: false, message: 'network failure', code: 22400002 }
    e.service.syncNow = async () => result
    await ui.syncCloudNow(false, false)
    assert.equal(ui.cloudSyncStatus, 'network failure'); assert.equal(ui.cloudSyncBusy, false)
    e.service.syncNow = async () => { throw new Error('SECRET') }
    await ui.syncCloudNow(false, false)
    assert.equal(ui.cloudSyncBusy, false); assert.ok(!ui.cloudSyncStatus.includes('SECRET'))
    e.service.syncNow = async () => { ui.cloudSyncEnabled = false; return { success: true } }
    await ui.syncCloudNow(false, false)
    assert.equal(ui.cloudSyncStatus, '未开启'); assert.equal(ui.cloudSyncBusy, false)
  })
  const payload = (time, rows = []) => ({ exportedAt: new Date(time).toISOString(),
    groups: rows.length ? [{ id: 'group', name: 'Test group' }] : [],
    connections: rows.map(id => ({ id, name: 'PRIVATE_NAME', remoteId: '123456789', password: '',
      performancePreset: 'smooth', groupId: 'group' })), includesPasswords: false,
    serverConfig: { idServer: 'PRIVATE_SERVER', relayServer: '', apiServer: '', serverKey: '' } })
  const fresh = extra => environment({ ...extra, options: { 'cloud-sync-baseline-established': '0', ...extra?.options } })
  const complete = async (e, p) => {
    // Integrity checks may queue a separate deletion-sync phase after the initial
    // virtual time slice. Drive that phase too; do not silently exit on a pending promise.
    for (let i = 0; i < 6; i++) await e.tick(100)
    return await p
  }
  const localRow = (id = 'same', remoteId = '123456789') => ({ id, name: 'LOCAL_NAME', remoteId,
    credentialAlias: id, performancePreset: 'smooth', groupId: '' })
  const localEnvironment = extra => environment({ ...extra, credentials: { same: 'OLD_PASSWORD', ...extra?.credentials },
    options: { 'saved-connections': JSON.stringify([localRow()]), 'saved-connection-groups': '[]',
      'custom-rendezvous-server': 'old-server.invalid', 'relay-server': 'old-relay.invalid',
      'api-server': 'old-api.invalid', key: 'OLD_SERVER_KEY', ...extra?.options } })
  const restoreFixture = async (e, data) => {
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(data)))
    const preview = await complete(e, e.service.previewRestore(e.context, 'legacy'))
    assert.equal(preview.success, true)
    const result = await complete(e, e.service.restore(e.context, preview.preview.ticket))
    return { preview: preview.preview, result }
  }
  await test('only a verified match keeps local security and OS binding across a changed record ID',async()=>{
    for(const mode of ['merge','replace','cloud'])for(const encrypted of [true,false]){
      const e=localEnvironment({encrypted}),p=importPage(e),scope=p.currentConnectionScope()
      const ip='192.0.2.9',old={...localRow('same',ip),linkedDeviceId:'DeviceA',serverScope:scope}
      e.options.set('saved-connections',JSON.stringify([old]))
      e.options.set('remote-security-options',JSON.stringify({same:{lockAfterDisconnect:true,autoUnlock:true,privacyMode:true}}))
      e.options.set('remote-os-password-server-binding',JSON.stringify({same:scope}))
      const data=payload(e.clock.now-1000,['new-record-id'])
      delete data.serverConfig
      data.includesPasswords=encrypted
      Object.assign(data.connections[0],{remoteId:ip,serverScope:scope,linkedDeviceId:'DeviceA',password:encrypted?'NEW_PASSWORD':''})
      await p.loadSavedConnections()
      if(mode==='cloud')assert.equal((await restoreFixture(e,data)).result.success,true)
      else await p[mode+'ConnectionsFromBackup'](data)
      await p.loadSavedConnections()
      const record=p.savedConnections[0],security=e.sandbox.RemoteSecurityStore
      assert.equal(record.id,'same');assert.equal(record.linkedDeviceId,'DeviceA')
      assert.equal(record.password,encrypted&&mode!=='merge'?'NEW_PASSWORD':'OLD_PASSWORD')
      assert.equal(security.isCurrentServer(record.id),true)
      for(const field of ['lockAfterDisconnect','privacyMode','autoUnlock'])assert.equal(security.options(record.id)[field],true)
    }
  })
  await test('real backup parser, local and cloud restore all reject blank and invisible endpoints before commit',async()=>{
    for(const value of ['  ','\u200B\u200D\uFEFF']){
      const e=localEnvironment(),p=importPage(e),data=payload(e.clock.now-1000,['same','second'])
      delete data.serverConfig;data.connections[1].remoteId=value
      await p.loadSavedConnections()
      const before=new Map(e.options),assets=new Map(e.credentials)
      await assert.rejects(p.replaceConnectionsFromBackup(data))
      assert.equal((await restoreFixture(e,data)).result.success,false)
      assert.deepEqual(e.options,before);assert.deepEqual(e.credentials,assets)
      Object.assign(e.sandbox.util,{TextDecoder:class {},Base64Helper:class {}})
      const backup=e.load(source('service/ConnectionBackupService.ets'),'RealBackup').ConnectionBackupService
      const full=backup.createPayload(data.groups,data.connections,false)
      assert.throws(()=>backup.parsePlainText(JSON.stringify(full)),/无效/)
      full.connections[1].remoteId='987654321'
      assert.equal(backup.parsePlainText(backup.createPlainText(full)).connections.length,2)
    }
  })
  await test('distinct row IDs at one endpoint round-trip independently on a clean device',async()=>{
    for(const mode of ['merge','replace','cloud']){
      const e=localEnvironment({encrypted:true,options:{'saved-connections':'[]'}}),p=importPage(e)
      const data=payload(e.clock.now-1000,['first','second']);delete data.serverConfig;data.includesPasswords=true
      data.connections.forEach((r,i)=>Object.assign(r,{remoteId:'192.0.2.9',linkedDeviceId:'Device'+i,
        serverScope:p.currentConnectionScope(),password:'PASSWORD_'+i}))
      await p.loadSavedConnections()
      if(mode==='cloud')assert.equal((await restoreFixture(e,data)).result.success,true)
      else await p[mode+'ConnectionsFromBackup'](data)
      await p.loadSavedConnections();p.remoteId='192.0.2.9'
      assert.equal(p.savedConnections.length,2);assert.equal(p.connectionPasswordForUse(),'')
      p.savedConnections.forEach((r,i)=>{assert.equal(r.linkedDeviceId,'Device'+i);assert.equal(r.password,'PASSWORD_'+i)})
    }
  })
  await test('old metadata restores keep linked-ID enforcement and local credentials, even if row IDs differ',async()=>{
    const ip='192.0.2.9'
    for(const method of ['cloud','merge','replace']) for(const kind of ['v1','none']){
      const e=localEnvironment(),p=importPage(e),E=e.sandbox.SavedConnectionEditing,scope=p.currentConnectionScope()
      const original={...localRow('same',ip),linkedDeviceId:'RemoteA',serverScope:scope}
      e.options.set('saved-connections',JSON.stringify([original]))
      const data=payload(e.clock.now-1000,['different'])
      Object.assign(data.connections[0],{remoteId:ip,serverScope:kind==='v1'?E.legacyNetwork('old-server.invalid','other-relay.invalid'):undefined})
      delete data.serverConfig
      await p.loadSavedConnections()
      if(method==='cloud')assert.equal((await restoreFixture(e,data)).result.success,true)
      else await p[method+'ConnectionsFromBackup'](data)
      await p.loadSavedConnections();p.remoteId=ip
      assert.equal(p.savedConnectionsLoadState,'ready')
      assert.equal(p.savedConnections.length,1)
      const r=p.savedConnections[0]
      assert.equal(r.linkedDeviceId,'RemoteA');assert.equal(r.serverScope,scope)
      assert.equal(p.connectionPasswordForUse(),'OLD_PASSWORD')
      p.connectSavedConnection(r);assert.equal(p.request.draft.linkedDeviceId,'RemoteA')
    }
  })
  await test('rotated key in an encrypted v1 backup never borrows the old OS trust, including after restart',async()=>{
    for(const mode of ['cloud','replace','merge']){
      const host='old-server.invalid',relay='old-relay.invalid',keyA='OLD_SERVER_KEY',keyB='NEW_SERVER_KEY'
      const e=localEnvironment({encrypted:true}),p=importPage(e),E=e.sandbox.SavedConnectionEditing
      const binding='remote-os-password-server-binding',security='remote-security-options'
      e.options.set(binding,JSON.stringify({same:JSON.stringify([host,relay,keyA])}))
      e.options.set(security,JSON.stringify({same:{autoUnlock:true,lockAfterDisconnect:true}}))
      e.options.set('saved-connections',JSON.stringify([{...localRow(),serverScope:E.network(host,keyA)}]))
      if(mode==='merge')e.credentials.delete('same') // merge only fills a missing secret
      const data=payload(e.clock.now-1000,['same']);data.includesPasswords=true
      data.serverConfig={idServer:host,relayServer:relay,apiServer:'',serverKey:keyB}
      const v1=E.legacyNetwork(host,relay)
      Object.assign(data.connections[0],{serverScope:v1,password:'BACKUP_PASSWORD'})
      await p.loadSavedConnections()
      if(mode==='cloud')assert.equal((await restoreFixture(e,data)).result.success,true)
      else await p[mode+'ConnectionsFromBackup'](data)
      const restarted=environment({options:Object.fromEntries(e.options),credentials:Object.fromEntries(e.credentials)})
      const page=importPage(restarted);await page.loadSavedConnections();page.remoteId='123456789'
      assert.equal(page.savedConnections[0].serverScope,v1)
      assert.equal(await restarted.sandbox.CredentialStore.load('same'),'BACKUP_PASSWORD')
      assert.equal(restarted.sandbox.RemoteSecurityStore.options('same').autoUnlock,false)
      assert.equal(restarted.sandbox.RemoteSecurityStore.serverBinding('same'),'')
      for(const key of [keyB,keyA]){
        restarted.options.set('key',key)
        assert.equal(page.connectionPasswordForUse(),'')
        page.connectSavedConnection(page.savedConnections[0])
        assert.equal(page.request,undefined);assert.ok(page.dialog)
      }
      assert.ok(e.logs.every(l=>!/BACKUP_PASSWORD|SERVER_KEY|server\.invalid/.test(l)))
    }
  })
  await test('failed local import never reports success, clears old passwords or publishes partial rows',async()=>{
    for(const replace of [true,false]) for(const fault of ['password','rows','group','stale']){
      const e=localEnvironment(),p=importPage(e),data=payload(e.clock.now-1000,['first','second'])
      data.includesPasswords=true
      data.connections.forEach((r,i)=>{r.remoteId='123450'+i;r.password='NEW_PASSWORD'})
      await p.loadSavedConnections()
      const before=new Map(e.options),creds=new Map(e.credentials)
      if(fault==='password')e.config.failStagedAddAt=2
      if(fault==='rows')e.config.ignoreWriteKey='saved-connections'
      if(fault==='group')e.config.ignoreWriteKey='saved-connection-groups'
      if(fault==='stale')e.config.beforeCommit=opts=>opts.set('saved-connection-groups','[ ]')
      p.prepareImportPreview(data);p.importReplaceExisting=replace
      await p.importPreparedBackup()
      assert.equal(p.notices.length,1);assert.match(p.notices[0],/失败/)
      assert.equal(p.savedConnections.length,1);assert.equal(p.savedConnections[0].id,'same')
      assert.equal(p.backupBusy,false);assert.equal(p.savingConnection,false)
      if(fault==='stale')before.set('saved-connection-groups','[ ]')
      assert.deepEqual(e.options,before);assert.deepEqual(e.credentials,creds)
      assert.ok(e.logs.every(l=>!/OLD_PASSWORD|NEW_PASSWORD|PRIVATE_NAME/.test(l)))
    }
  })
  await test('local encrypted import exposes the staged credential only after a verified commit',async()=>{
    for(const replace of [true,false]){
      const e=localEnvironment(),p=importPage(e),data=payload(e.clock.now-1000,['incoming'])
      data.includesPasswords=true
      Object.assign(data.connections[0],{remoteId:'123450',password:'NEW_PASSWORD',serverScope:p.currentConnectionScope()})
      await p.loadSavedConnections()
      e.config.beforeCommit=opts=>assert.equal(JSON.parse(opts.get('saved-connections')).length,1)
      p.prepareImportPreview(data);p.importReplaceExisting=replace
      await p.importPreparedBackup()
      assert.match(p.notices.at(-1),/已导入/);assert.equal(p.savedConnections.length,replace?1:2)
      const restarted=environment({options:Object.fromEntries(e.options),credentials:Object.fromEntries(e.credentials)})
      const page=importPage(restarted);await page.loadSavedConnections()
      page.remoteId='123450';assert.equal(page.connectionPasswordForUse(),'NEW_PASSWORD')
      assert.equal(page.connectionGroups.length,1)
      assert.ok(!e.options.get('saved-connections').includes('NEW_PASSWORD'))
      if(!replace)assert.equal(await restarted.sandbox.CredentialStore.load('same'),'OLD_PASSWORD')
    }
  })
  await test('ambiguous legacy endpoints and conflicting links preserve the original devices and passwords',async()=>{
    const ip='192.0.2.9'
    for(const mode of ['cloud','merge','replace'])for(const fault of ['ambiguous','conflict']){
      const e=localEnvironment({credentials:{other:'OTHER_PASSWORD'}}),p=importPage(e),E=e.sandbox.SavedConnectionEditing
      const a={...localRow('same',ip),serverScope:p.currentConnectionScope(),linkedDeviceId:'DeviceA'}
      const b={...localRow('other',ip),serverScope:E.network('other.invalid','B'),linkedDeviceId:'DeviceB'}
      e.options.set('saved-connections',JSON.stringify([a,b]));await p.loadSavedConnections()
      const before=new Map(e.options),assets=new Map(e.credentials)
      const data=payload(e.clock.now-1000,['new'])
      delete data.serverConfig
      Object.assign(data.connections[0],{remoteId:ip,serverScope:fault==='ambiguous'?E.legacyNetwork('old.invalid',''):a.serverScope})
      if(fault==='conflict')data.connections[0].linkedDeviceId='DeviceB'
      if(mode==='cloud')assert.equal((await restoreFixture(e,data)).result.success,false)
      else await assert.rejects(p[mode+'ConnectionsFromBackup'](data))
      assert.deepEqual(e.options,before);assert.deepEqual(e.credentials,assets)
    }
  })
  await test('failed readback after a successful native import never discards the committed password',async()=>{
    const e=localEnvironment(),p=importPage(e),data=payload(e.clock.now-1000,['incoming'])
    data.includesPasswords=true
    Object.assign(data.connections[0],{remoteId:'123450',password:'NEW_PASSWORD',serverScope:p.currentConnectionScope()})
    await p.loadSavedConnections()
    e.config.afterCommit=()=>{e.config.overrideRead=k=>k==='credential-aliases-v1'?'':undefined}
    p.prepareImportPreview(data);await p.importPreparedBackup()
    assert.equal(p.savedConnectionsLoadState,'failed');assert.equal(p.pendingImportPayload,undefined)
    delete e.config.overrideRead;delete e.config.afterCommit
    await p.loadSavedConnections()
    assert.equal(p.savedConnectionsLoadState,'ready');assert.equal(p.savedConnections[1].groupId,'group')
    p.remoteId='123450';assert.equal(p.connectionPasswordForUse(),'NEW_PASSWORD')
  })
  await test('stale previews and partial invalid backups cannot replace newer local connections',async()=>{
    for(const fault of ['reload','group','before-preview','invalid']){
      const e=localEnvironment(),p=importPage(e),data=payload(e.clock.now-1000,['incoming','bad'])
      await p.loadSavedConnections()
      if(fault==='before-preview'){
        const changed = JSON.stringify([{id:'external',name:'another window'}])
        e.options.set('saved-connection-groups',changed)
        assert.throws(()=>p.prepareImportPreview(data))
        await assert.rejects(p.mergeConnectionsFromBackup(data))
        assert.equal(e.options.get('saved-connection-groups'),changed)
      }else if(fault==='invalid'){
        data.connections[1].remoteId=' '
        assert.throws(()=>p.prepareImportPreview(data))
        await assert.rejects(p.replaceConnectionsFromBackup(data))
      }else{
        p.prepareImportPreview(data);p.importReplaceExisting=true
        if(fault==='reload')await p.loadSavedConnections()
        else e.options.set('saved-connection-groups','[ ]')
        await p.importPreparedBackup()
        assert.equal(p.pendingImportPayload,undefined);assert.equal(p.savedConnectionsLoadState,'ready')
      }
      assert.equal(JSON.parse(e.options.get('saved-connections'))[0].id,'same')
      assert.equal(await e.sandbox.CredentialStore.loadStrict('same'),'OLD_PASSWORD')
    }
  })
  await test('unmigrated credentials block cloud upload and cannot overwrite a concurrently saved password',async()=>{
    const e=localEnvironment({options:{'saved-connections':JSON.stringify([{...localRow(),passwordEnc:'OLD_INLINE'}])}})
    const result=await complete(e,e.service.upload(e.context))
    assert.equal(result.success,false);assert.equal(e.cloudSnapshots().length,0)
    await assert.rejects(e.sandbox.CredentialStore.migrateInline('same','OLD_INLINE'))
    assert.equal(await e.sandbox.CredentialStore.loadStrict('same'),'OLD_PASSWORD')
    assert.ok(e.logs.every(l=>!/OLD_INLINE|OLD_PASSWORD/.test(l)))
  })
  await test('encrypted upload never publishes a password snapshot changed while it was read', async () => {
    const e = localEnvironment({ options: { 'cloud-sync-include-secrets': '1' } }), store = e.sandbox.CredentialStore
    const load = store.loadStrict.bind(store)
    store.loadStrict = async id => {
      const value = await load(id)
      if (id === 'same') await store.save('same', 'USER_EDITED_PASSWORD')
      return value
    }
    const result = await complete(e, e.service.upload(e.context))
    assert.equal(result.success, false); assert.equal(result.code, -1004)
    assert.equal(e.cloudSnapshots().length, 0)
    store.loadStrict = load
    assert.equal(await store.load('same'), 'USER_EDITED_PASSWORD')
  })
  await test('empty and absent server configs preserve all local fields and explain the decision', async () => {
    for (const absent of [false, true]) {
      const e = localEnvironment(), data = payload(e.clock.now - 1000, ['same'])
      if (absent) delete data.serverConfig
      else data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
      const { preview, result } = await restoreFixture(e, data)
      assert.equal(preview.serverRestoreMode, 'preserve_empty')
      assert.equal(result.success, true)
      assert.ok(result.notices.includes('备份无服务器配置，已保留本机设置'))
      for (const [key, value] of [['custom-rendezvous-server', 'old-server.invalid'], ['relay-server', 'old-relay.invalid'],
        ['api-server', 'old-api.invalid'], ['key', 'OLD_SERVER_KEY']]) assert.equal(e.options.get(key), value)
      assert.equal(await e.sandbox.CredentialStore.load('same'), 'OLD_PASSWORD')
      assert.ok(e.logs.some(l => l.includes('stage=restore_server_plan ') && l.includes('server_will_restore=0')))
    }
  })
  await test('unkeyed different server is skipped; same-server partial config and local key are restored safely', async () => {
    const e = localEnvironment(), data = payload(e.clock.now - 1000, ['same'])
    data.serverConfig = { idServer: 'new-server.invalid', relayServer: 'new-relay.invalid', apiServer: '', serverKey: '' }
    let { preview, result } = await restoreFixture(e, data)
    assert.equal(preview.serverRestoreMode, 'preserve_key_conflict'); assert.equal(result.success, false)
    assert.equal(e.options.get('custom-rendezvous-server'), 'old-server.invalid')
    assert.equal(e.options.get('relay-server'), 'old-relay.invalid'); assert.equal(e.options.get('key'), 'OLD_SERVER_KEY')
    assert.match(result.message, /服务器与本机不同/)
    const f = localEnvironment(), same = payload(f.clock.now - 1000, ['same'])
    same.serverConfig = { idServer: 'old-server.invalid', relayServer: '', apiServer: 'new-api.invalid', serverKey: '' }
    ;({ preview, result } = await restoreFixture(f, same))
    assert.equal(preview.serverRestoreMode, 'restore'); assert.equal(preview.serverKeyIncluded, false)
    assert.equal(f.options.get('relay-server'), 'old-relay.invalid'); assert.equal(f.options.get('api-server'), 'new-api.invalid')
    assert.equal(f.options.get('key'), 'OLD_SERVER_KEY')
    assert.equal(preview.serverEmptyFieldsKept, true)
    assert.ok(result.notices.includes('备份为空的服务器地址已保留本机值，需要清空请手动设置'))
    const g = localEnvironment({ options: { 'custom-rendezvous-server': '' } }), unknown = payload(g.clock.now - 1000, ['same'])
    unknown.serverConfig = { idServer: '', relayServer: 'different-relay.invalid', apiServer: '', serverKey: '' }
    ;({ preview, result } = await restoreFixture(g, unknown))
    assert.equal(preview.serverRestoreMode, 'preserve_key_conflict'); assert.equal(result.success, false)
    assert.equal(g.options.get('relay-server'), 'old-relay.invalid'); assert.equal(g.options.get('key'), 'OLD_SERVER_KEY')
  })
  await test('fresh devices can restore unkeyed server address without inventing a key', async () => {
    const e = environment(), data = payload(e.clock.now - 1000, ['new'])
    data.serverConfig = { idServer: 'new-server.invalid', relayServer: '', apiServer: '', serverKey: '' }
    const { preview, result } = await restoreFixture(e, data)
    assert.equal(preview.serverRestoreMode, 'restore'); assert.equal(result.success, true)
    assert.equal(e.options.get('custom-rendezvous-server'), 'new-server.invalid')
    assert.equal(e.options.get('key') ?? '', '')
    assert.ok(result.notices.includes('备份未包含服务器 Key，已保留本机 Key'))
  })
  await test('encrypted restore commits new password aliases and server values together without changing old assets', async () => {
    const e = localEnvironment({ encrypted: true }), data = payload(e.clock.now - 1000, ['same'])
    data.includesPasswords = true; data.connections[0].password = 'NEW_PASSWORD'
    data.serverConfig = { idServer: 'new-server.invalid', relayServer: 'new-relay.invalid', apiServer: 'new-api.invalid', serverKey: 'NEW_SERVER_KEY' }
    const { preview, result } = await restoreFixture(e, data)
    assert.equal(preview.serverKeyIncluded, true); assert.equal(result.success, true)
    assert.equal(e.options.get('custom-rendezvous-server'), 'new-server.invalid')
    assert.equal(e.options.get('relay-server'), 'new-relay.invalid'); assert.equal(e.options.get('key'), 'NEW_SERVER_KEY')
    assert.equal(e.credentials.get('same'), 'OLD_PASSWORD', 'old asset is not modified')
    assert.equal(await e.sandbox.CredentialStore.load('same'), 'NEW_PASSWORD')
    const alias = JSON.parse(e.options.get('credential-aliases-v1'))[0]
    assert.equal(alias.id, 'same'); assert.equal(e.credentials.get(alias.target), 'NEW_PASSWORD')
    assert.equal((await e.service.buildPayload(true)).connections[0].password, 'NEW_PASSWORD')
    assert.ok(e.logs.every(l => !/OLD_PASSWORD|NEW_PASSWORD|SERVER_KEY|server\.invalid/.test(l)))
    const restarted = environment({ options: Object.fromEntries(e.options), credentials: Object.fromEntries(e.credentials) })
    assert.equal(await restarted.sandbox.CredentialStore.load('same'), 'NEW_PASSWORD', 'alias survives process restart')
    await restarted.sandbox.CredentialStore.save('same', 'EDITED_PASSWORD')
    assert.equal(await restarted.sandbox.CredentialStore.load('same'), 'EDITED_PASSWORD')
    assert.equal(restarted.credentials.get('same'), 'OLD_PASSWORD', 'edits use the committed alias')
    await restarted.sandbox.CredentialStore.remove('same')
    assert.equal(await restarted.sandbox.CredentialStore.load('same'), '')
    assert.equal(restarted.credentials.get('same'), 'OLD_PASSWORD', 'clear does not revive the original asset')
  })
  await test('partial different-server backup never merges old fields with a new server or clears them', async () => {
    const e = localEnvironment({ encrypted: true }), data = payload(e.clock.now - 1000, ['same'])
    data.includesPasswords = true; data.connections[0].password = 'NEW_PASSWORD'
    data.serverConfig = { idServer: 'new-server.invalid', relayServer: '', apiServer: 'new-api.invalid', serverKey: 'NEW_SERVER_KEY' }
    const { preview, result } = await restoreFixture(e, data)
    assert.equal(preview.serverRestoreMode, 'preserve_partial_conflict'); assert.equal(result.success, false)
    assert.equal(e.options.get('custom-rendezvous-server'), 'old-server.invalid')
    assert.equal(e.options.get('relay-server'), 'old-relay.invalid'); assert.equal(e.options.get('key'), 'OLD_SERVER_KEY')
    assert.equal(await e.sandbox.CredentialStore.load('same'), 'OLD_PASSWORD')
    assert.match(result.message, /服务器与本机不同/)
  })
  await test('encrypted empty password clears the active alias but does not delete the old asset', async () => {
    const e = localEnvironment({ encrypted: true }), data = payload(e.clock.now - 1000, ['same'])
    data.includesPasswords = true; data.connections[0].password = ''
    data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
    const { result } = await restoreFixture(e, data)
    assert.equal(result.success, true); assert.equal(await e.sandbox.CredentialStore.load('same'), '')
    assert.equal(e.credentials.get('same'), 'OLD_PASSWORD')
  })
  await test('pre-upgrade and current cloud backups do not attach an old password to a new server', async () => {
    const legacy = 'network-v1-' + 'a'.repeat(16), current = 'network-v2-' + 'b'.repeat(64)
    for (const [before, incoming, encrypted] of [
      [current, legacy, false], [legacy, current, false], [current, undefined, false],
      [current, legacy, true], [current, undefined, true], [undefined, current, false]
    ]) {
      const e = localEnvironment({encrypted, options:{
        'saved-connections':JSON.stringify([{...localRow(), serverScope:before}])
      }})
      const data = payload(e.clock.now - 1000, ['same'])
      data.connections[0].serverScope = incoming
      data.includesPasswords = encrypted
      data.connections[0].password = encrypted ? 'BACKUP_PASSWORD' : ''
      data.serverConfig = {idServer:'',relayServer:'',apiServer:'',serverKey:''}
      const {result} = await restoreFixture(e, data)
      assert.equal(result.success,true)
      const row = JSON.parse(e.options.get('saved-connections'))[0]
      assert.equal(row.serverScope, encrypted ? incoming : before)
      assert.equal(await e.sandbox.CredentialStore.load('same'),encrypted ? 'BACKUP_PASSWORD' : 'OLD_PASSWORD')
    }
  })
  await test('different v2 networks with the same record ID fail before credential staging', async () => {
    const e = localEnvironment({options:{'saved-connections': JSON.stringify([{...localRow(),serverScope:'network-v2-'+'a'.repeat(64)}])}})
    const data = payload(e.clock.now - 1000,['same'])
    data.connections[0].serverScope='network-v2-'+'b'.repeat(64)
    data.serverConfig={idServer:'',relayServer:'',apiServer:'',serverKey:''}
    const {result}=await restoreFixture(e,data)
    assert.equal(result.success,false)
    assert.equal(await e.sandbox.CredentialStore.load('same'),'OLD_PASSWORD')
  })
  await test('saved route evidence is local to the exact asset and revoked on password removal or replacement',async()=>{
    const e=localEnvironment({encrypted:true}), store=e.sandbox.CredentialStore
    const proof='b'.repeat(64)
    assert.equal(await store.pinnedRouteAlias('same'),'')
    await store.pinRoute('same','wrong',proof)
    assert.equal(await store.pinnedRouteAlias('same'),'')
    await store.pinRoute('same','OLD_PASSWORD',proof)
    assert.equal(await store.pinnedRouteAlias('same'),'same')
    assert.equal(e.credentials.get('starrustdesk.route.v1.same'),proof)
    assert.equal(await store.load('same'),'OLD_PASSWORD')
    assert(!JSON.stringify([...e.options]).includes(proof))
    await store.save('same','another')
    assert.equal(await store.pinnedRouteAlias('same'),'')
    await store.pinRoute('same','another',proof)
    await store.remove('same')
    assert.equal(await store.pinnedRouteAlias('same'),'')
    assert.equal(await store.pinnedRouteAlias('__cloud_sync_master_password__'),'')
  })
  await test('plain restore copies a matched peer password to a new alias without sharing assets', async () => {
    const e = localEnvironment(), data = payload(e.clock.now - 1000, ['other-id'])
    data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
    const { result } = await restoreFixture(e, data)
    assert.equal(result.success, true)
    assert.equal(await e.sandbox.CredentialStore.load('other-id'), 'OLD_PASSWORD')
    assert.equal(e.credentials.get('same'), 'OLD_PASSWORD')
    await e.sandbox.CredentialStore.save('other-id', 'EDITED_PASSWORD')
    assert.equal(e.credentials.get('same'), 'OLD_PASSWORD')
  })
  await test('credential-stage failure and commit failure preserve original rows, server, passwords and mirror', async () => {
    for (const failure of ['stage', 'commit']) {
      const e = localEnvironment({ encrypted: true, ...(failure === 'stage' ? { failStagedAddAt: 2 } : { commitFailure: true }),
        credentials: { second: 'OLD_SECOND' }, options: { 'saved-connections': JSON.stringify([localRow(), localRow('second')]) } })
      const before = new Map(e.options), creds = new Map(e.credentials)
      const mirror = '/local/cloud_backup/cloud-sync-v1.srdsync'
      e.files.set(mirror, Buffer.from('OLD_MIRROR'))
      const data = payload(e.clock.now - 1000, ['same', 'second'])
      data.includesPasswords = true; data.connections[0].password = 'NEW_ONE'; data.connections[1].password = 'NEW_TWO'
      data.serverConfig = { idServer: 'new-server.invalid', relayServer: 'new-relay.invalid', apiServer: 'new-api.invalid', serverKey: 'NEW_SERVER_KEY' }
      const { result } = await restoreFixture(e, data)
      assert.equal(result.success, false, failure); assert.equal(result.restored, false)
      assert.deepEqual(e.options, before); assert.deepEqual(e.credentials, creds)
      assert.equal(e.files.get(mirror).toString(), 'OLD_MIRROR')
      assert.ok(e.logs.some(l => l.includes('stage=restore_aborted ')))
      assert.ok(e.logs.some(l => l.includes(failure === 'stage' ? 'stage=restore_stage_credentials ' : 'stage=restore_commit_failed ')))
      assert.ok(e.logs.every(l => !/OLD_PASSWORD|NEW_ONE|NEW_TWO|SERVER_KEY|server\.invalid/.test(l)))
    }
  })
  await test('an edit before commit wins and staged passwords are discarded', async () => {
    const e = localEnvironment({ encrypted: true, beforeCommit: options => options.set('key', 'USER_EDITED_KEY') })
    const beforeRows = e.options.get('saved-connections'), data = payload(e.clock.now - 1000, ['same'])
    data.includesPasswords = true; data.connections[0].password = 'NEW_PASSWORD'
    data.serverConfig = { idServer: 'new-server.invalid', relayServer: 'new-relay.invalid', apiServer: 'new-api.invalid', serverKey: 'NEW_KEY' }
    const { result } = await restoreFixture(e, data)
    assert.equal(result.success, false); assert.equal(result.code, -1004)
    assert.equal(e.options.get('key'), 'USER_EDITED_KEY'); assert.equal(e.options.get('saved-connections'), beforeRows)
    assert.equal(await e.sandbox.CredentialStore.load('same'), 'OLD_PASSWORD')
    assert.deepEqual([...e.credentials.keys()], ['same'])
  })
  await test('a concurrent password edit aborts the restore without undoing the user edit', async () => {
    const e = localEnvironment({ encrypted: true }), store = e.sandbox.CredentialStore
    const original = store.stageRestorePassword.bind(store)
    store.stageRestorePassword = async (...args) => {
      const staged = await original(...args); await store.save('same', 'USER_EDITED_PASSWORD'); return staged
    }
    const data = payload(e.clock.now - 1000, ['same']); data.includesPasswords = true; data.connections[0].password = 'CLOUD_PASSWORD'
    data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
    const { result } = await restoreFixture(e, data)
    assert.equal(result.success, false); assert.equal(result.code, -1004)
    assert.equal(await store.load('same'), 'USER_EDITED_PASSWORD')
    assert.equal(e.options.get('custom-rendezvous-server'), 'old-server.invalid')
    assert.deepEqual([...e.credentials.keys()], ['same'])
  })
  await test('credential query failures and conflicting peer IDs abort before any local update', async () => {
    for (const kind of ['query', 'identity', 'duplicate']) {
      const e = localEnvironment({ encrypted: true, ...(kind === 'query' ? { credentialReadErrorAt: 'same' } : {}) })
      const before = new Map(e.options), creds = new Map(e.credentials), data = payload(e.clock.now - 1000, ['same'])
      data.includesPasswords = true; data.connections[0].password = 'NEW_PASSWORD'
      data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
      if (kind === 'identity') data.connections[0].remoteId = '987654321'
      if (kind === 'duplicate') data.connections.push({ ...data.connections[0] })
      const { result } = await restoreFixture(e, data)
      assert.equal(result.success, false, kind); assert.deepEqual(e.options, before); assert.deepEqual(e.credentials, creds)
    }
  })
  await test('staged alias allocation never collides with a logical connection id', async () => {
    const collision = '00000000-0000-4000-8000-000000000001', freshUuid = '00000000-0000-4000-8000-000000000002'
    const e = environment({ uuids: [collision, freshUuid] })
    const id = await e.sandbox.CredentialStore.stageRestorePassword('SYNTHETIC_PASSWORD', [`srd-cloud-${collision}`])
    assert.equal(id, `srd-cloud-${freshUuid}`)
    assert.equal(e.credentials.has(`srd-cloud-${collision}`), false)
    await e.sandbox.CredentialStore.discardStaged(id)
    assert.equal(e.credentials.size, 0)
  })
  await test('turning off sync during credential staging cancels without replacing existing data', async () => {
    const e = localEnvironment({ encrypted: true }), store = e.sandbox.CredentialStore
    const original = store.stageRestorePassword.bind(store)
    store.stageRestorePassword = async (...args) => { const staged = await original(...args); e.service.setEnabled(false); return staged }
    const data = payload(e.clock.now - 1000, ['same']); data.includesPasswords = true; data.connections[0].password = 'CLOUD_PASSWORD'
    data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
    const before = e.options.get('saved-connections'), { result } = await restoreFixture(e, data)
    assert.equal(result.success, false); assert.equal(result.code, -1002)
    assert.equal(e.options.get('cloud-sync-enabled'), '0'); assert.equal(e.options.get('saved-connections'), before)
    assert.equal(await store.load('same'), 'OLD_PASSWORD'); assert.deepEqual([...e.credentials.keys()], ['same'])
  })
  await test('post-commit mirror failure reports committed restore and leaves the previous mirror intact', async () => {
    const e = localEnvironment({ fileError: 'rename' }), data = payload(e.clock.now - 1000, ['same'])
    data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
    const mirror = '/local/cloud_backup/cloud-sync-v1.srdsync'
    e.files.set(mirror, Buffer.from('OLD_MIRROR'))
    const { result } = await restoreFixture(e, data)
    assert.equal(result.success, true); assert.equal(result.restored, true)
    assert.ok(result.notices.includes('恢复已提交，但本机备份副本未更新'))
    assert.equal(e.files.get(mirror).toString(), 'OLD_MIRROR')
    assert.ok(e.logs.some(l => l.includes('stage=restore_mirror_deferred ')))
  })
  await test('post-commit readback problem never claims the data was rolled back or verified', async () => {
    const e = localEnvironment({ afterCommit: () => { e.config.overrideRead = key => key === 'saved-connections' ? 'unreadable' : undefined } })
    const data = payload(e.clock.now - 1000, ['same'])
    data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
    const { result } = await restoreFixture(e, data)
    assert.equal(result.success, true); assert.equal(result.restored, true)
    assert.ok(result.notices.includes('恢复已提交但读取校验未完成，请勿重复恢复并导出诊断日志'))
    assert.ok(e.logs.some(l => l.includes('stage=restore_readback_deferred ')))
    assert.ok(!e.logs.some(l => l.includes('stage=restore_verified ')))
  })
  await test('ambiguous bridge result recovers a visible commit or preserves staged assets when unreadable', async () => {
    for (const unreadable of [false, true]) {
      const e = localEnvironment({ encrypted: true }), data = payload(e.clock.now - 1000, ['same'])
      data.includesPasswords = true; data.connections[0].password = 'CLOUD_PASSWORD'
      data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
      e.config.afterCommit = () => {
        if (unreadable) e.config.overrideRead = key => { if (key === 'credential-aliases-v1') throw new Error('read unavailable') }
        throw new Error('bridge return unavailable')
      }
      const { result } = await restoreFixture(e, data)
      const alias = JSON.parse(e.options.get('credential-aliases-v1'))[0].target
      assert.equal(e.credentials.get(alias), 'CLOUD_PASSWORD', 'active staged credential must not be discarded')
      assert.equal(e.credentials.get('same'), 'OLD_PASSWORD')
      if (unreadable) {
        assert.equal(result.success, false); assert.equal(result.code, -1012); assert.equal(result.pending, true)
        assert.ok(e.logs.some(l => l.includes('stage=restore_discard_deferred ')))
      } else {
        assert.equal(result.success, true); assert.equal(result.restored, true)
        assert.equal(await e.sandbox.CredentialStore.load('same'), 'CLOUD_PASSWORD')
        assert.ok(e.logs.some(l => l.includes('stage=restore_commit_recovered ')))
      }
    }
  })
  await test('unknown pre-commit bridge failure keeps the old active data and defers uncertain cleanup', async () => {
    const e = localEnvironment({ encrypted: true, beforeCommit: () => { throw new Error('bridge unavailable') } })
    const before = new Map(e.options), data = payload(e.clock.now - 1000, ['same'])
    data.includesPasswords = true; data.connections[0].password = 'CLOUD_PASSWORD'
    data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
    const { result } = await restoreFixture(e, data)
    assert.equal(result.success, false); assert.deepEqual(e.options, before)
    assert.equal(await e.sandbox.CredentialStore.load('same'), 'OLD_PASSWORD')
    assert.ok([...e.credentials.keys()].some(id => id.startsWith('srd-cloud-')))
    assert.ok(e.logs.some(l => l.includes('stage=restore_discard_deferred ')))
  })
  await test('missing native return value is reconciled by readback without deleting committed credentials', async () => {
    const e = localEnvironment({ encrypted: true, undefinedCommitResult: true }), data = payload(e.clock.now - 1000, ['same'])
    data.includesPasswords = true; data.connections[0].password = 'CLOUD_PASSWORD'
    data.serverConfig = { idServer: '', relayServer: '', apiServer: '', serverKey: '' }
    const { result } = await restoreFixture(e, data)
    assert.equal(result.success, true); assert.equal(result.restored, true)
    assert.equal(await e.sandbox.CredentialStore.load('same'), 'CLOUD_PASSWORD')
    assert.ok(e.logs.some(l => l.includes('stage=restore_commit_recovered ')))
  })
  await test('history cleanup failure after automatic restore reports a committed restore', async () => {
    const e = fresh(), data = payload(e.clock.now - 1000, ['same'])
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(data)))
    e.sandbox.CloudSyncSnapshotStore.retainLatest = async () => { throw { code: 13900020 } }
    const result = await complete(e, e.service.syncNow(e.context))
    assert.equal(result.success, true); assert.equal(result.restored, true); assert.equal(result.pending, true)
    assert.ok(result.notices.includes('恢复已提交，但云端历史备份清理尚未完成'))
    assert.equal(JSON.parse(e.options.get('saved-connections'))[0].id, 'same')
  })
  await test('reinstall never publishes empty data, even after password/privacy preference edits', async () => {
    for (const changed of [false, true]) {
      const e = fresh()
      if (changed) e.service.markLocalChanged()
      e.service.setEnabled(true)
      for (const operation of [() => e.service.syncNow(e.context), () => e.service.upload(e.context)]) {
        const result = await complete(e, operation())
        assert.equal(result.success, false); assert.equal(result.pending, true)
        assert.equal(e.cloudSnapshots().length, 0)
        assert.equal(e.options.has('cloud-sync-last-applied-at'), false)
        assert.ok(e.logs.some(l => l.includes('empty_upload_blocked')))
      }
    }
  })
  await test('a late old cloud backup is restored after a protected empty first sync', async () => {
    const e = fresh()
    await complete(e, e.service.syncNow(e.context))
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(payload(e.clock.now - 10000, ['old-peer']))))
    e.service.markLocalChanged() // Password/privacy edits must not win over the populated backup.
    const result = await complete(e, e.service.syncNow(e.context))
    assert.equal(result.restored, true); assert.equal(result.connectionCount, 1); assert.equal(result.groupCount, 1)
    assert.equal(e.cloudSnapshots().length, 0)
    assert.equal(JSON.parse(e.options.get('saved-connections'))[0].id, 'old-peer')
    assert.ok(result.message.includes('1'))
  })
  await test('existing empty latest backup is not falsely restored on a reinstalled device', async () => {
    const e = fresh()
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(payload(e.clock.now - 1000))))
    const result = await complete(e, e.service.syncNow(e.context))
    assert.equal(result.success, false); assert.equal(result.restored, false)
    assert.equal(e.options.has('saved-connections'), false)
    assert.equal(e.options.has('cloud-sync-last-applied-at'), false)
  })
  await test('legacy backup cannot remove the secure device ID of an existing IP entry', async () => {
    const e = fresh(), data = payload(e.clock.now - 1000, ['a'])
    data.connections[0].remoteId = '192.0.2.1'
    e.options.set('saved-connections', JSON.stringify([{ ...data.connections[0], linkedDeviceId: 'VerifiedID' }]))
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(data)))
    const preview = await complete(e, e.service.previewRestore(e.context, 'legacy'))
    assert.equal((await complete(e, e.service.restore(e.context, preview.preview.ticket))).restored, true)
    assert.equal(JSON.parse(e.options.get('saved-connections'))[0].linkedDeviceId, 'VerifiedID')
  })
  await test('history preview is read-only, cancel preserves data, explicit older restore survives next sync', async () => {
    const e = fresh()
    const old = JSON.stringify(payload(e.clock.now - 10000, ['old-peer']))
    e.files.set(e.cloudPath, Buffer.from(old))
    const trace = new e.sandbox.CloudSyncTrace('upload')
    await e.sandbox.CloudSyncSnapshotStore.publish('/cloud/StarRustDesk', JSON.stringify(payload(e.clock.now - 1000)), e.clock.now - 1000, trace, () => {})
    const snapshotCount = e.cloudSnapshots().length
    const history = await complete(e, e.service.listBackups(e.context))
    assert.deepEqual(Array.from(history.backups, b => b.connectionCount), [0, 1])
    let preview = await complete(e, e.service.previewRestore(e.context, 'legacy'))
    assert.equal(preview.preview.connectionCount, 1); assert.equal(e.options.has('saved-connections'), false)
    const paused = await e.service.upload(e.context)
    assert.equal(paused.pending, true); assert.equal(e.cloudSnapshots().length, snapshotCount)
    e.service.cancelRestorePreview()
    const cancelled = await complete(e, e.service.restore(e.context, preview.preview.ticket))
    assert.equal(cancelled.success, false); assert.equal(e.options.has('saved-connections'), false)
    preview = await complete(e, e.service.previewRestore(e.context, 'legacy'))
    const restored = await complete(e, e.service.restore(e.context, preview.preview.ticket))
    assert.equal(restored.restored, true); assert.equal(restored.connectionCount, 1)
    assert.equal(e.files.get(e.cloudPath).toString(), old, 'historical snapshot retained byte-for-byte')
    assert.equal(e.cloudSnapshots().length, snapshotCount)
    assert.ok(e.logs.every(l => !l.includes('PRIVATE_') && !l.includes('old-peer') && !l.includes('/cloud/')))
    assert.ok(e.logs.some(l => l.includes('restore_verified') && l.includes('connections=1')))
    const next = await complete(e, e.service.syncNow(e.context))
    assert.equal(next.uploaded, true)
    assert.equal(e.latestContent().connections.length, 1, 'history restore must not be undone by the empty latest cloud version')
  })
  await test('confirmed empty backup explicitly reports zero; intentional deletion continues to sync', async () => {
    const e = fresh()
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(payload(e.clock.now - 1000))))
    const preview = await complete(e, e.service.previewRestore(e.context, 'legacy'))
    assert.equal(preview.preview.connectionCount, 0)
    const restored = await complete(e, e.service.restore(e.context, preview.preview.ticket))
    assert.equal(restored.restored, true); assert.equal(restored.connectionCount, 0)
    assert.ok(restored.message.includes('0'))
    assert.notEqual(restored.message, '已从华为云空间恢复')
    e.service.markLocalChanged()
    const result = await complete(e, e.service.syncNow(e.context))
    assert.equal(result.uploaded, true); assert.equal(e.latestContent().connections.length, 0)
  })
  await test('new local populated backup is allowed, first-sync conflicts require confirmation', async () => {
    const e = fresh()
    e.options.set('saved-connections', JSON.stringify(payload(e.clock.now, ['local']).connections))
    e.service.markLocalChanged()
    assert.equal((await complete(e, e.service.syncNow(e.context))).uploaded, true)
    assert.equal(e.options.get('cloud-sync-baseline-established'), '1')
    const f = fresh()
    const local = JSON.stringify(payload(f.clock.now, ['local']).connections)
    f.options.set('saved-connections', local); f.service.markLocalChanged()
    f.files.set(f.cloudPath, Buffer.from(JSON.stringify(payload(f.clock.now - 1000, ['remote']))))
    const result = await complete(f, f.service.syncNow(f.context))
    assert.equal(result.pending, true); assert.equal(f.options.get('saved-connections'), local)
    assert.equal(f.cloudSnapshots().length, 0)
  })
  await test('encrypted historical preview retains selection through password re-entry without dirtying data', async () => {
    const e = fresh({ encrypted: true, password: '' })
    const sealed = payload(e.clock.now - 1000, ['encrypted-peer']); sealed.includesPasswords = true
    sealed.connections[0].password = 'PRIVATE_PASSWORD'
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(sealed)))
    const history = await complete(e, e.service.listBackups(e.context))
    assert.equal(history.backups[0].encrypted, true); assert.equal(history.backups[0].connectionCount, -1)
    const required = await complete(e, e.service.previewRestore(e.context, 'legacy'))
    assert.equal(required.needsPassword, true); assert.equal(required.passwordAction, 'restore')
    await e.service.saveCloudPassword('TEST_PASSWORD')
    assert.equal(e.options.has('cloud-sync-local-changed-at'), false)
    const preview = await complete(e, e.service.previewRestore(e.context, 'legacy'))
    assert.equal(preview.preview.connectionCount, 1)
    const result = await complete(e, e.service.restore(e.context, preview.preview.ticket))
    assert.equal(result.restored, true)
    assert.ok(e.logs.every(l => !l.includes('PRIVATE_') && !l.includes('TEST_PASSWORD')))
  })
  await test('stale/cancelled previews, modified legacy data and refused writes never report restored', async () => {
    for (const mutation of ['local', 'cloud', 'disable', 'write']) {
      const e = fresh()
      e.files.set(e.cloudPath, Buffer.from(JSON.stringify(payload(e.clock.now - 1000, ['old']))))
      const preview = await complete(e, e.service.previewRestore(e.context, 'legacy'))
      if (mutation === 'local') e.service.markLocalChanged()
      if (mutation === 'cloud') e.files.set(e.cloudPath, Buffer.from(JSON.stringify(payload(e.clock.now, ['new']))))
      if (mutation === 'disable') e.service.setEnabled(false)
      if (mutation === 'write') e.config.ignoreWriteKey = 'saved-connections'
      const result = await complete(e, e.service.restore(e.context, preview.preview.ticket))
      assert.equal(result.restored, false, mutation); assert.equal(result.success, false, mutation)
      assert.equal(e.options.has('cloud-sync-last-success-at'), false, mutation)
      assert.equal(e.options.has('cloud-sync-last-applied-at'), false, mutation)
      e.service.cancelRestorePreview()
    }
    const e = fresh({ credentialSaveFailure: true, password: '' })
    await assert.rejects(() => e.service.saveCloudPassword('TEST_PASSWORD'))
  })
  await test('history is paginated; corrupt newest stays visible while explicit older selection is allowed', async () => {
    const e = fresh(), trace = new e.sandbox.CloudSyncTrace('history')
    for (let i = 0; i < 31; i++) {
      const time = e.clock.now - 1000 - i
      await e.sandbox.CloudSyncSnapshotStore.publish('/cloud/StarRustDesk', JSON.stringify(payload(time, ['old'])), time, trace, () => {})
    }
    const latest = e.cloudSnapshots().at(-1)
    e.files.set(latest, Buffer.from('{'))
    const a = await complete(e, e.service.listBackups(e.context))
    assert.equal(a.backups.length, 30); assert.equal(a.hasMore, true)
    assert.equal(a.backups[0].readable, false); assert.equal(a.backups[1].readable, true)
    const b = await complete(e, e.service.listBackups(e.context, a.nextOffset))
    assert.equal(b.backups.length, 1); assert.equal(b.hasMore, false)
    const automatic = await complete(e, e.service.syncNow(e.context))
    assert.equal(automatic.success, false, 'no silent rollback past damaged latest snapshot')
    const preview = await complete(e, e.service.previewRestore(e.context, a.backups[1].id))
    assert.equal(preview.preview.connectionCount, 1)
    e.service.cancelRestorePreview()
    const error = await e.sandbox.CloudSyncSnapshotStore.readSelected('/cloud/StarRustDesk', e.cloudPath, '../outside', trace, () => 1).catch(x => x)
    assert.equal(error.code, -1005)
    assert.equal(e.cloudSnapshots().length, 31)
  })
  await test('malformed local connection/group data never becomes an uploaded empty backup', async () => {
    for (const badRows of [[localRow('same', '\u200b\t')], [localRow(),localRow('same','other')]]) {
      const e = localEnvironment({options:{'saved-connections':JSON.stringify(badRows)}})
      const result = await complete(e,e.service.upload(e.context))
      assert.equal(result.success,false)
      assert.equal(e.options.get('saved-connections'),JSON.stringify(badRows))
    }
    for (const key of ['saved-connections', 'saved-connection-groups']) {
      const e = environment(); e.options.set(key, '{')
      const result = await complete(e, e.service.syncNow(e.context))
      assert.equal(result.success, false); assert.equal(result.code, -1008)
      assert.equal(e.cloudSnapshots().length, 0)
    }
  })
  await test('late homepage loads cannot erase restored rows or clear them after an old error', async () => {
    for (const rejectOld of [false, true]) {
      const e = fresh()
      const ui = importPage(e)
      let resolveOld, reject
      const oldPassword = new Promise((ok, fail) => { resolveOld = ok; reject = fail })
      e.sandbox.CredentialStore.loadStrict = id => id === 'old' ? oldPassword : Promise.resolve('')
      e.options.set('saved-connections', JSON.stringify(payload(e.clock.now, ['old']).connections))
      const first = ui.loadSavedConnections()
      e.options.set('saved-connection-groups', JSON.stringify([{id:'group',name:'Restored'}]))
      e.options.set('saved-connections', JSON.stringify(payload(e.clock.now, ['restored']).connections))
      await ui.loadSavedConnections()
      if (rejectOld) reject(new Error('old load failed')); else resolveOld('')
      await first
      assert.equal(ui.savedConnectionsLoadState, 'ready')
      assert.equal(ui.connectionGroups[0].name, 'Restored')
      assert.equal(ui.savedConnections[0].id, 'restored')
      assert.equal(JSON.parse(e.options.get('saved-connections'))[0].id, 'restored')
    }
  })
  await test('restore UI requires preview ticket and preserves the selected encrypted history ID', async () => {
    const settings = source('pages/SettingsPage.ets')
    assert.ok(settings.includes('this.loadCloudHistory(false)'))
    assert.ok(settings.includes('await this.previewCloudRestore(this.cloudRestoreSnapshotId)'))
    assert.ok(settings.includes('common.UIAbilityContext, this.cloudRestoreTicket)'))
    assert.ok(settings.includes('preview.connectionCount === 0'))
    assert.ok(settings.includes('CloudSyncService.cancelRestorePreview()'))
    assert.ok(settings.includes('!lastResult.success || lastResult.restored'))
  })
  await test('restore preview blocks conflicting servers and accurately describes empty fields', async () => {
    const e = environment(), settings = source('pages/SettingsPage.ets')
    const method = settings.slice(settings.indexOf('  showCloudRestorePreview('), settings.indexOf('  updateCloudSyncStatus()'))
    const { Page } = e.load(`export class Page { ${method} }`, 'CloudPreviewUI')
    let dialog, cancelled = 0, restores = 0
    e.sandbox.AlertDialog = { show: value => { dialog = value } }
    e.sandbox.DialogAlignment = { Center: 0 }
    e.sandbox.settingsPalette = () => ({ surface: '#fff', ink: '#16243a', pill: '#f0f5fc', blue: '#215bb1', blueSoft: '#e4efff' })
    e.sandbox.settingsPromptTransition = () => ({})
    e.sandbox.translate = value => value
    const ui = new Page()
    Object.assign(ui, { uiLanguage: 'zh-Hans', cancelCloudRestore() { cancelled++ }, syncCloudNow() { restores++ } })
    const preview = { ticket: 'ticket', time: e.clock.now, connectionCount: 0, groupCount: 0,
      serverConfigured: true, encrypted: true, serverKeyIncluded: true, serverEmptyFieldsKept: true,
      serverRestoreMode: 'preserve_partial_conflict' }
    ui.showCloudRestorePreview(preview)
    assert.equal(dialog.secondaryButton.value, '知道了')
    assert.ok(dialog.message.includes('本次不会恢复连接、分组或服务器配置'))
    assert.ok(!dialog.message.includes('云端连接和分组将覆盖'))
    assert.ok(!dialog.message.includes('恢复后本机连接列表将为空'))
    dialog.secondaryButton.action(); assert.equal(cancelled, 1); assert.equal(restores, 0)
    ui.showCloudRestorePreview({ ...preview, serverRestoreMode: 'restore', connectionCount: 1 })
    assert.equal(dialog.secondaryButton.value, '恢复')
    assert.ok(dialog.message.includes('备份为空的服务器地址将保留本机值'))
    dialog.secondaryButton.action(); assert.equal(restores, 1)
    ui.showCloudRestorePreview({ ...preview, serverRestoreMode: 'preserve_empty', connectionCount: 1 })
    assert.equal(dialog.secondaryButton.value, '恢复')
    assert.ok(dialog.message.includes('请核对恢复后的连接是否属于当前服务器'))
  })
  await test('manual restore without confirmation ticket can only preview and never replaces local rows', async () => {
    const e = fresh()
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(payload(e.clock.now - 1000, ['old']))))
    const result = await complete(e, e.service.restore(e.context))
    assert.equal(result.preview.connectionCount, 1); assert.equal(result.restored, false)
    assert.equal(e.options.has('saved-connections'), false)
    assert.equal(e.options.has('cloud-sync-last-success-at'), false)
    e.service.cancelRestorePreview()
  })
  await test('diagnostic fields are fixed numeric/boolean metadata; strings, unknown stages and non-finite values are dropped', async () => {
    const e = environment(), trace = new e.sandbox.CloudSyncTrace('sync')
    trace.event('cloud_open')
    trace.detail('result', { connections: 3, groups: 1, success: true, cloudTime: NaN, localRevision: Infinity,
      parentOpId: 'PRIVATE_TICKET', password: 'PRIVATE_PASSWORD', serverAddress: 'PRIVATE_SERVER',
      filename: '/PRIVATE_PATH', raw: 'PRIVATE_BACKUP', encrypted: 'PRIVATE_STRING' })
    trace.detail('PRIVATE_STAGE', { connections: 99 })
    assert.equal(trace.stage, 'cloud_open', 'details must not obscure the failure stage')
    const line = e.logs.find(l => l.includes('stage=result'))
    assert.ok(line.includes('connections=3') && line.includes('groups=1') && line.includes('success=1'))
    assert.ok(line.includes('operation_stage=cloud_open'))
    assert.ok(e.logs.every(l => !/PRIVATE_|NaN|Infinity/.test(l)))
  })
  await test('restore diagnostics identify decision, contents, readback counts, final result and homepage parent operation', async () => {
    const e = fresh()
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(payload(e.clock.now - 1000, ['old']))))
    const result = await complete(e, e.service.syncNow(e.context))
    assert.equal(result.restored, true)
    for (const stage of ['request_state', 'inventory', 'selection_latest_v1', 'decision_restore_fresh',
      'backup_summary', 'restore_verify_info', 'restore_verified', 'result']) {
      assert.ok(e.logs.some(l => l.includes(`stage=${stage} `)), stage)
    }
    assert.ok(e.logs.some(l => /expected_connections=1 actual_connections=1/.test(l) && l.includes('verified=1')))
    assert.ok(e.logs.some(l => l.includes('stage=result ') && l.includes('restored=1') && l.includes('needs_password=0')))
    const parent = e.service.getLastRestoreOperationId()
    assert.ok(parent > 0)
    e.service.recordUi('home_reload_complete', { connections: 1, cloudRevision: 1, parentOpId: parent })
    assert.ok(e.logs.some(l => l.includes('stage=home_reload_complete ') && l.includes(`parent_op_id=${parent}`)))
    assert.ok(e.logs.every(l => !l.includes('PRIVATE_') && !l.includes('old') && !l.includes('/cloud/')))
  })
  await test('history diagnostics keep individual file failure codes and system completion evidence', async () => {
    const e = fresh(), trace = new e.sandbox.CloudSyncTrace('upload')
    const time = e.clock.now - 1000
    await e.sandbox.CloudSyncSnapshotStore.publish('/cloud/StarRustDesk', JSON.stringify(payload(time, ['old'])), time, trace, () => {})
    e.files.set(e.cloudSnapshots()[0], Buffer.from('{'))
    const result = await complete(e, e.service.listBackups(e.context))
    assert.equal(result.success, true); assert.equal(result.backups[0].readable, false)
    assert.ok(e.logs.some(l => l.includes('stage=history_entry_error ') && l.includes('code=-1005')))
    assert.ok(e.logs.some(l => l.includes('stage=snapshot_format_invalid ') && l.includes('verified=0')))
    assert.ok(e.logs.some(l => l.includes('stage=history_page ') && l.includes('page_count=1')))
    assert.ok(e.logs.some(l => l.includes('stage=system_completed_progress ') && l.includes('active_seen=1')))
    assert.ok(e.logs.some(l => l.includes('stage=read_result ') && l.includes('expected_bytes=1') && l.includes('actual_bytes=1')))
  })
  await test('password/decryption failure logs code and password-required outcome, never raw exception or secrets', async () => {
    const e = fresh({ encrypted: true })
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(payload(e.clock.now - 1000, ['old']))))
    e.sandbox.ConnectionBackupService.decrypt = async () => { throw { code: 17630001, message: 'PRIVATE_PASSWORD PRIVATE_TOKEN' } }
    const result = await complete(e, e.service.previewRestore(e.context, 'legacy'))
    assert.equal(result.needsPassword, true)
    assert.ok(e.logs.some(l => l.includes('stage=password_or_backup_invalid ') && l.includes('code=17630001')))
    assert.ok(e.logs.some(l => l.includes('stage=result ') && l.includes('needs_password=1')))
    assert.ok(e.logs.every(l => !l.includes('PRIVATE_') && !l.includes('TEST_PASSWORD')))
  })
  await test('diagnostic-off and logger exceptions cannot alter metadata-heavy restore or UI callbacks', async () => {
    for (const config of [{ options: { 'diagnostic-log-enabled': '0' } }, { logError: true }]) {
      const e = fresh(config)
      e.files.set(e.cloudPath, Buffer.from(JSON.stringify(payload(e.clock.now - 1000, ['old']))))
      const result = await complete(e, e.service.syncNow(e.context))
      e.service.recordUi('restore_confirmed', { connections: 1 })
      e.service.recordUi('home_reload_complete', { connections: 1 })
      assert.equal(result.restored, true); assert.equal(e.logs.length, 0)
    }
  })
  await test('joined requests and refused atomic commits have actionable diagnostics', async () => {
    const e = environment()
    const a = e.service.syncNow(e.context), b = e.service.upload(e.context)
    assert.equal(a, b); await complete(e, a)
    assert.ok(e.logs.some(l => l.includes('stage=request_joined ') && /parent_op_id=[1-9]/.test(l)))
    const f = fresh({ ignoreWriteKey: 'saved-connections' })
    f.files.set(f.cloudPath, Buffer.from(JSON.stringify(payload(f.clock.now - 1000, ['old']))))
    const result = await complete(f, f.service.syncNow(f.context))
    assert.equal(result.success, false); assert.equal(result.code, -1008)
    assert.ok(f.logs.some(l => l.includes('stage=restore_commit_failed ') && l.includes('verified=0')))
  })
  await test('successful restore cleanup is not misreported as a user cancellation', async () => {
    const e = environment(), settings = source('pages/SettingsPage.ets')
    const method = settings.slice(settings.indexOf('  cancelCloudRestore('), settings.indexOf('  async loadCloudHistory('))
    const { Page } = e.load(`export class Page { ${method} }`, 'CloudRestoreCleanup')
    const ui = new Page()
    ui.cloudRestoreTicket = 'PRIVATE_TICKET'; ui.cloudRestoreSnapshotId = 'PRIVATE_SNAPSHOT'
    ui.cancelCloudRestore(false)
    assert.ok(!e.logs.some(l => l.includes('stage=restore_cancelled')))
    ui.cloudRestoreTicket = 'PRIVATE_TICKET'; ui.cancelCloudRestore()
    assert.ok(e.logs.some(l => l.includes('stage=restore_cancelled')))
    assert.ok(e.logs.every(l => !l.includes('PRIVATE_')))
  })
  async function seedRetention(e, count = 8) {
    const trace = new e.sandbox.CloudSyncTrace('sync')
    for (let i = 0; i < count; i++) {
      const time = e.clock.now - 10000 + i
      await e.sandbox.CloudSyncSnapshotStore.publish('/cloud/StarRustDesk', JSON.stringify(payload(time, ['kept'])),
        time, trace, () => {})
    }
    e.options.set('cloud-sync-local-changed-at', String(e.clock.now - 10000 + count - 1))
    e.options.set('saved-connections', JSON.stringify(payload(e.clock.now, ['LOCAL_CONNECTION']).connections))
    e.options.set('saved-connection-groups', JSON.stringify([{ id: 'local-group', name: 'LOCAL_GROUP' }]))
    return [...e.cloudSnapshots()]
  }
  const deletions = e => e.operations.filter(o => o.operation === 'unlink' && !o.path.endsWith('.pending'))
  await test('successful no-change sync retains newest five including legacy; unrelated and mirror files survive', async () => {
    const e = environment(), snapshots = await seedRetention(e)
    e.files.set(e.cloudPath, Buffer.from(JSON.stringify(payload(e.clock.now - 20000, ['legacy']))))
    e.files.set('/cloud/StarRustDesk/keep.txt', Buffer.from('PRIVATE_UNRELATED'))
    e.files.set('/cloud/StarRustDesk/unpublished.srdsync.pending', Buffer.from('PRIVATE_PENDING'))
    e.files.set('/local/cloud_backup/cloud-sync-v1.srdsync', Buffer.from('PRIVATE_MIRROR'))
    const before = [...e.options.entries()]
    const result = await complete(e, e.service.syncNow(e.context))
    assert.equal(result.success, true); assert.equal(result.uploaded, false); assert.equal(result.restored, false)
    assert.deepEqual(e.cloudSnapshots(), snapshots.slice(-5)); assert.equal(e.files.has(e.cloudPath), false)
    for (const [key, value] of before.filter(([key]) => !key.startsWith('cloud-sync-'))) assert.equal(e.options.get(key), value)
    for (const name of ['keep.txt', 'unpublished.srdsync.pending']) assert.ok(e.files.has('/cloud/StarRustDesk/' + name))
    assert.equal(e.files.get('/local/cloud_backup/cloud-sync-v1.srdsync').toString(), 'PRIVATE_MIRROR')
    assert.equal(e.stats().starts, 2, 'deletions need a separate system completion')
    assert.ok(e.logs.some(l => l.includes('stage=retention_verified') && l.includes('remaining_count=5')))
    assert.ok(e.logs.every(l => !l.includes('PRIVATE_') && !l.includes('/cloud/') && !l.includes('.srdsync')))
  })
  await test('retention waits for upload completion, then for deletion completion before success', async () => {
    const e = environment({ manual: true }); await seedRetention(e, 5)
    e.service.markLocalChanged()
    let settled = false
    const task = e.service.syncNow(e.context).then(r => { settled = true; return r })
    await e.tick(100)
    e.drivers[0].emit(0); e.drivers[0].emit(4); await e.tick(100)
    assert.equal(e.cloudSnapshots().length, 6); assert.equal(deletions(e).length, 0)
    assert.equal(settled, false)
    e.drivers[1].emit(0); e.drivers[1].emit(4); await e.tick(100)
    assert.equal(e.cloudSnapshots().length, 5); assert.equal(deletions(e).length, 1)
    assert.equal(settled, false, 'local deletion is not a confirmed cloud deletion')
    e.drivers[2].emit(0); e.drivers[2].emit(4); await e.tick(100)
    const result = await task
    assert.equal(result.success, true); assert.equal(result.uploaded, true)
  })
  await test('failed new upload never prunes the prior five backups', async () => {
    const e = environment({ manual: true }), old = await seedRetention(e, 5)
    e.service.markLocalChanged()
    const task = e.service.syncNow(e.context); await e.tick(100)
    e.drivers[0].emit(0); e.drivers[0].emit(4); await e.tick(100)
    e.drivers[1].emit(1, 8); await e.tick(100)
    const result = await task
    assert.equal(result.success, false); assert.equal(deletions(e).length, 0)
    for (const p of old) assert.ok(e.files.has(p))
  })
  await test('an invalid retained backup blocks all deletion; five or fewer need no cleanup sync', async () => {
    const e = environment(), old = await seedRetention(e)
    e.files.set(old.at(-3), Buffer.from('{'))
    const result = await complete(e, e.service.syncNow(e.context))
    assert.equal(result.success, false); assert.equal(result.pending, true)
    assert.equal(result.stage, 'retention'); assert.equal(result.code, -1005)
    assert.equal(deletions(e).length, 0); assert.equal(e.cloudSnapshots().length, 8)
    const f = environment(); await seedRetention(f, 5)
    assert.equal((await complete(f, f.service.syncNow(f.context))).success, true)
    assert.equal(deletions(f).length, 0); assert.equal(f.stats().starts, 1)
  })
  await test('partial deletion and failed deletion acknowledgement stay pending without touching newest five', async () => {
    const e = environment(), snapshots = await seedRetention(e)
    let removed = 0
    e.config.beforeUnlink = () => { if (++removed === 2) throw { code: 13900012, message: 'PRIVATE_ERROR' } }
    const result = await complete(e, e.service.syncNow(e.context))
    assert.equal(result.success, false); assert.equal(result.pending, true); assert.equal(result.code, 13900012)
    assert.equal(e.cloudSnapshots().length, 7); assert.equal(e.stats().starts, 2)
    for (const p of snapshots.slice(-5)) assert.ok(e.files.has(p))
    delete e.config.beforeUnlink
    assert.equal((await complete(e, e.service.syncNow(e.context))).success, true)
    assert.equal(e.cloudSnapshots().length, 5)
    const f = environment({ manual: true }); await seedRetention(f)
    const task = f.service.syncNow(f.context); await f.tick(100)
    f.drivers[0].emit(0); f.drivers[0].emit(4); await f.tick(100)
    f.drivers[1].emit(1, 1); await f.tick(100)
    const failed = await task
    assert.equal(failed.success, false); assert.equal(failed.pending, true); assert.equal(failed.stage, 'retention')
  })
  await test('concurrent inventory changes and cancellation stop pruning conservatively', async () => {
    const e = environment(), snapshots = await seedRetention(e)
    const f = environment(); await seedRetention(f, 9)
    const additional = f.cloudSnapshots().at(-1)
    let checks = 0
    const changed = await e.sandbox.CloudSyncSnapshotStore.retainLatest('/cloud/StarRustDesk', e.cloudPath,
      new e.sandbox.CloudSyncTrace('sync'), raw => Date.parse(JSON.parse(raw).exportedAt), () => {
        if (++checks === 2) e.files.set(additional, f.files.get(additional))
      })
    assert.equal(changed.code, -1011); assert.equal(deletions(e).length, 0)
    const g = environment(); await seedRetention(g)
    let n = 0
    await assert.rejects(() => g.sandbox.CloudSyncSnapshotStore.retainLatest('/cloud/StarRustDesk', g.cloudPath,
      new g.sandbox.CloudSyncTrace('sync'), raw => Date.parse(JSON.parse(raw).exportedAt), () => {
        if (++n === 3) throw { code: -1002 }
      }))
    assert.equal(deletions(g).length, 0)
    const h = environment(); await seedRetention(h)
    h.config.beforeUnlink = () => h.service.setEnabled(false)
    const result = await complete(h, h.service.syncNow(h.context))
    assert.equal(result.success, false); assert.equal(result.pending, true)
    assert.equal(deletions(h).length, 1)
    for (const p of snapshots.slice(-5)) assert.ok(h.files.has(p))
  })
  await test('clock skew cannot prune this operation newly uploaded snapshot', async () => {
    const e = environment(), snapshots = await seedRetention(e)
    const result = await e.sandbox.CloudSyncSnapshotStore.retainLatest('/cloud/StarRustDesk', e.cloudPath,
      new e.sandbox.CloudSyncTrace('sync'), raw => Date.parse(JSON.parse(raw).exportedAt), () => {},
      snapshots[0].split('/').at(-1)).catch(x => x)
    assert.equal(result.code, -1011); assert.equal(deletions(e).length, 0)
  })
  await test('history browsing, preview and explicit restore do not delete; encrypted sync retains five', async () => {
    const e = environment(), snapshots = await seedRetention(e)
    const history = await complete(e, e.service.listBackups(e.context))
    assert.equal(history.backups.length, 8)
    const preview = await complete(e, e.service.previewRestore(e.context, history.backups[0].id))
    const result = await complete(e, e.service.restore(e.context, preview.preview.ticket))
    assert.equal(result.restored, true); assert.deepEqual(e.cloudSnapshots(), snapshots)
    assert.equal(deletions(e).length, 0)
    const f = environment({ encrypted: true }); await seedRetention(f)
    const synced = await complete(f, f.service.syncNow(f.context))
    assert.equal(synced.success, true); assert.equal(f.cloudSnapshots().length, 5)
  })
  console.log(`cloud-sync runtime: ${passed} scenario groups passed`)
})().catch(error => { console.error(error); process.exitCode = 1 }).finally(() => clearTimeout(watchdog))
