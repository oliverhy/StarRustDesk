import { asset } from '@kit.AssetStoreKit'
import { util } from '@kit.ArkTS'
import { RustDeskNapi } from './RustDeskNapi'

const ALIAS_PREFIX: string = 'starrustdesk.connection.'
export const CREDENTIAL_ALIASES_OPTION: string = 'credential-aliases-v1'
export const LOCAL_SECURITY_OPTIONS: string[] = ['remote-security-options', 'remote-os-password-server-binding']

export interface CredentialAliasEntry {
  id: string
  target: string
}

interface CredentialRecord { present: boolean; value: string }
interface CredentialAssetError { code?: number }

export class CredentialStore {
  // Never import OS-login settings. An old OS binding can promote a legacy
  // local row to a verified server namespace, so an incoming password must
  // not inherit one just because the backup reused a local row ID.
  static retainLocalSecurity(keys: string[], values: string[], retained: Set<string>): void {
    for (const key of LOCAL_SECURITY_OPTIONS) {
      const index = keys.indexOf(key)
      if (index < 0) throw new Error('Missing local security baseline')
      if (!values[index]) continue
      const original = JSON.parse(values[index]) as Record<string, Object>
      if (!original || typeof original !== 'object' || Array.isArray(original)) throw new Error('Invalid local security options')
      const kept: Record<string, Object> = {}
      let changed = false
      for (const id of Object.keys(original)) {
        if (retained.has(id)) kept[id] = original[id]
        else changed = true
      }
      if (changed) values[index] = JSON.stringify(kept)
    }
  }

  static validConnectionId(id: string): boolean {
    return typeof id === 'string' && id.length > 0 && id.length <= 200 && /[^\s\u200B-\u200D\uFEFF]/.test(id) &&
      id !== '__cloud_sync_master_password__' && id !== '__proto__' &&
      !/^srd-cloud-[0-9a-f-]{36}$/i.test(id)
  }

  private static mutations: number = 0
  private static mutationVersion: number = 0
  private static cachedAliasesRaw: string = '\u0000'
  private static cachedAliases: Map<string, string> = new Map<string, string>()

  private static encode(value: string): Uint8Array {
    return new util.TextEncoder().encodeInto(value)
  }

  private static decode(value: Uint8Array): string {
    return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(value, { stream: false })
  }

  private static alias(id: string): Uint8Array {
    return CredentialStore.encode(`${ALIAS_PREFIX}${id}`)
  }

  // Cloud restore stages credentials under fresh physical aliases, then makes
  // them visible with the same atomic commit as the restored connection list.
  static parseAliases(raw: string): CredentialAliasEntry[] {
    if (raw.length === 0) return []
    const entries: CredentialAliasEntry[] = JSON.parse(raw) as CredentialAliasEntry[]
    if (!Array.isArray(entries) || entries.length > 10000) throw new Error('Invalid credential alias map')
    const seen: Set<string> = new Set<string>()
    const targets: Set<string> = new Set<string>()
    for (const entry of entries) {
      if (!entry || typeof entry.id !== 'string' || entry.id.length === 0 || entry.id.length > 200 ||
        entry.id === '__cloud_sync_master_password__' ||
        typeof entry.target !== 'string' || !/^srd-cloud-[0-9a-f-]{36}$/i.test(entry.target) ||
        seen.has(entry.id) || targets.has(entry.target)) {
        throw new Error('Invalid credential alias map')
      }
      seen.add(entry.id)
      targets.add(entry.target)
    }
    return entries
  }

  static physicalId(id: string, entries: CredentialAliasEntry[]): string {
    const match = entries.find((item: CredentialAliasEntry) => item.id === id)
    return match === undefined ? id : match.target
  }

  private static currentPhysicalId(id: string): string {
    const raw = RustDeskNapi.getOption(CREDENTIAL_ALIASES_OPTION)
    if (raw !== CredentialStore.cachedAliasesRaw) {
      const entries = CredentialStore.parseAliases(raw)
      const lookup: Map<string, string> = new Map<string, string>()
      entries.forEach((entry: CredentialAliasEntry) => { lookup.set(entry.id, entry.target) })
      CredentialStore.cachedAliases = lookup
      CredentialStore.cachedAliasesRaw = raw
    }
    return CredentialStore.cachedAliases.get(id) ?? id
  }

  // The epoch prevents an asynchronous user credential edit from racing the
  // short, synchronous native compare-and-commit used by cloud restore.
  static stableMutationVersion(): number {
    return CredentialStore.mutations === 0 ? CredentialStore.mutationVersion : -1
  }

  static mutationVersionMatches(version: number): boolean {
    return version >= 0 && CredentialStore.mutations === 0 && version === CredentialStore.mutationVersion
  }

  private static beginMutation(): void { CredentialStore.mutations++; CredentialStore.mutationVersion++ }
  private static endMutation(): void { CredentialStore.mutations--; CredentialStore.mutationVersion++ }

  private static attributes(id: string, password: string): asset.AssetMap {
    let attributes: asset.AssetMap = new Map()
    attributes.set(asset.Tag.ALIAS, CredentialStore.alias(id))
    attributes.set(asset.Tag.SECRET, CredentialStore.encode(password))
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
    attributes.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER)
    return attributes
  }

  private static async readPhysicalRecord(id: string): Promise<CredentialRecord> {
    let query: asset.AssetMap = new Map()
    query.set(asset.Tag.ALIAS, CredentialStore.alias(id))
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
    try {
      let result: Array<asset.AssetMap> = await asset.query(query)
      if (result.length === 0) return { present: false, value: '' }
      return { present: true, value: CredentialStore.decode(result[0].get(asset.Tag.SECRET) as Uint8Array) }
    } catch (error) {
      // Missing is distinct from a system/permission failure. Never interpret
      // an unreadable existing password as an empty password during restore.
      if ((error as CredentialAssetError).code === 24000002) return { present: false, value: '' }
      throw error as Error
    }
  }

  static async readPhysicalStrict(id: string): Promise<string> {
    return (await CredentialStore.readPhysicalRecord(id)).value
  }

  private static routeBinding(target: string): Uint8Array {
    return CredentialStore.encode('starrustdesk.route.v1.' + target)
  }

  // Keep the verification record local to this exact Asset (including staged
  // restore aliases). It never enters the saved-device list, backup or logs.
  static async pinRoute(id: string, password: string, proof: string): Promise<void> {
    if (!CredentialStore.validConnectionId(id) || !password || !/^[a-f0-9]{64}$/.test(proof)) return
    try {
      const epoch = CredentialStore.stableMutationVersion()
      const target = CredentialStore.currentPhysicalId(id)
      if (epoch < 0 || target.includes('\u0000') || CredentialStore.encode(target).length > 230 ||
        await CredentialStore.readPhysicalStrict(target) !== password ||
        !CredentialStore.mutationVersionMatches(epoch) || target !== CredentialStore.currentPhysicalId(id)) return
      const attrs = CredentialStore.attributes(target, proof)
      attrs.set(asset.Tag.ALIAS, CredentialStore.routeBinding(target))
      attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
      await asset.add(attrs)
    } catch (_e) {
      // Optional acceleration: a locked store must not fail a normal login.
    }
  }

  // A local hit only permits trying the authenticated route. The native
  // layer must still match the server, peer, ID and credential on each dial.
  static async pinnedRouteAlias(id: string): Promise<string> {
    if (!CredentialStore.validConnectionId(id)) return ''
    try {
      const epoch = CredentialStore.stableMutationVersion()
      const target = CredentialStore.currentPhysicalId(id)
      if (epoch < 0 || target.includes('\u0000') || CredentialStore.encode(target).length > 230) return ''
      const query: asset.AssetMap = new Map()
      query.set(asset.Tag.ALIAS, CredentialStore.routeBinding(target))
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ATTRIBUTES)
      const records = await asset.query(query)
      if (records.length === 1 && CredentialStore.mutationVersionMatches(epoch) &&
        target === CredentialStore.currentPhysicalId(id)) return target
    } catch (_e) {}
    return ''
  }

  private static async removePhysical(id: string): Promise<void> {
    let query: asset.AssetMap = new Map()
    query.set(asset.Tag.ALIAS, CredentialStore.alias(id))
    await asset.remove(query)
    const binding: asset.AssetMap = new Map()
    binding.set(asset.Tag.ALIAS, CredentialStore.routeBinding(id))
    try { await asset.remove(binding) } catch (_e) {}
  }

  static async stageRestorePassword(password: string, forbidden: string[] = []): Promise<string> {
    let id = ''
    for (let attempt = 0; attempt < 4; attempt++) {
      const candidate = `srd-cloud-${util.generateRandomUUID(true)}`
      if (/^srd-cloud-[0-9a-f-]{36}$/i.test(candidate) && !forbidden.includes(candidate)) { id = candidate; break }
    }
    if (id.length === 0) throw new Error('Unable to allocate staged credential alias')
    if (password.length === 0) {
      if ((await CredentialStore.readPhysicalRecord(id)).present) throw new Error('Credential alias collision')
      return id
    }
    let created = false
    try {
      // add, never remove/replace: a collision cannot touch existing data.
      await asset.add(CredentialStore.attributes(id, password))
      created = true
      if (await CredentialStore.readPhysicalStrict(id) !== password) throw new Error('Credential verification failed')
      return id
    } catch (error) {
      if (created) { try { await CredentialStore.removePhysical(id) } catch (_e) {} }
      throw error as Error
    }
  }

  static async discardStaged(id: string): Promise<void> {
    if (!/^srd-cloud-[0-9a-f-]{36}$/i.test(id)) return
    try { await CredentialStore.removePhysical(id) } catch (_e) {}
  }

  // A late migration must never delete a password saved by a concurrent load.
  static async migrateInline(id: string, password: string): Promise<void> {
    CredentialStore.beginMutation()
    try {
      const target = CredentialStore.currentPhysicalId(id)
      try {
        await asset.add(CredentialStore.attributes(target, password))
      } catch (error) {
        if (await CredentialStore.readPhysicalStrict(target) !== password) throw error as Error
      }
    } finally { CredentialStore.endMutation() }
  }

  static async save(id: string, password: string): Promise<void> {
    CredentialStore.beginMutation()
    try {
      const target = CredentialStore.currentPhysicalId(id)
      try { await CredentialStore.removePhysical(target) } catch (_e) {}
      if (password.length > 0) {
        try { await asset.add(CredentialStore.attributes(target, password)) } catch (_e) {}
      }
    } catch (_e) {
    } finally { CredentialStore.endMutation() }
  }

  static async load(id: string): Promise<string> {
    try { return await CredentialStore.loadStrict(id) }
    catch (_e) { return '' }
  }

  static async loadStrict(id: string): Promise<string> {
    return CredentialStore.readPhysicalStrict(CredentialStore.currentPhysicalId(id))
  }

  static async remove(id: string): Promise<void> {
    CredentialStore.beginMutation()
    try { await CredentialStore.removePhysical(CredentialStore.currentPhysicalId(id)) } catch (_e) {}
    finally { CredentialStore.endMutation() }
  }
}
