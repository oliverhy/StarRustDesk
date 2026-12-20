import { SavedConnectionEditing, SavedPeerIdentity } from '../model/SavedConnectionEditing'
import { CredentialStore, CredentialAliasEntry, CREDENTIAL_ALIASES_OPTION, LOCAL_SECURITY_OPTIONS } from './CredentialStore'
import { RustDeskNapi } from './RustDeskNapi'

export interface ImportPeer extends SavedPeerIdentity {
  password: string
}

// Local imports use the same atomic configuration commit and verified asset
// staging as cloud restore. No existing asset is deleted or overwritten here.
export class LocalConnectionImport {
  static async commit(previous: ImportPeer[], incoming: ImportPeer[], rows: string, groups: string,
    current: () => boolean): Promise<string> {
    const keys = ['saved-connections', 'saved-connection-groups', CREDENTIAL_ALIASES_OPTION].concat(LOCAL_SECURITY_OPTIONS)
    const baseline = keys.map((key: string): string => RustDeskNapi.getOption(key))
    const version = CredentialStore.stableMutationVersion()
    if (!current() || version < 0 || incoming.length === 0) throw new Error('Stale or empty import')
    const aliases = CredentialStore.parseAliases(baseline[2])
    const forbidden = aliases.map((entry: CredentialAliasEntry): string => entry.target)
      .concat(previous.map((item: ImportPeer): string => item.id))
      .concat(incoming.map((item: ImportPeer): string => item.id))
    const active = new Map<string, string>()
    aliases.forEach((entry: CredentialAliasEntry) => { active.set(entry.id, entry.target) })
    const original = new Map<string, ImportPeer>()
    previous.forEach((item: ImportPeer) => { original.set(item.id, item) })
    const keepSecurity = new Set<string>()
    const ids = new Set<string>()
    const staged: string[] = []
    let discardable = true
    try {
      for (const item of incoming) {
        if (!CredentialStore.validConnectionId(item.id) || ids.has(item.id)) throw new Error('Invalid import ID')
        ids.add(item.id)
        const old = original.get(item.id)
        const stored = await CredentialStore.readPhysicalStrict(active.get(item.id) ?? item.id)
        if (old && stored !== old.password) throw new Error('Stale credential')
        if (old && SavedConnectionEditing.sameEndpoint(old.remoteId, item.remoteId) &&
          old.linkedDeviceId === item.linkedDeviceId && old.serverScope === item.serverScope &&
          (old.password === item.password || SavedConnectionEditing.sameNetwork(old.serverScope, item.serverScope ?? ''))) {
          keepSecurity.add(item.id)
        }
        if (stored === item.password) continue
        const target = await CredentialStore.stageRestorePassword(item.password, forbidden)
        staged.push(target)
        forbidden.push(target)
        active.set(item.id, target)
      }
      const next: CredentialAliasEntry[] = []
      active.forEach((target: string, id: string) => { next.push({ id: id, target: target }) })
      const desired = baseline.slice()
      desired[0] = rows
      desired[1] = groups
      if (staged.length > 0) {
        desired[2] = JSON.stringify(next)
        CredentialStore.parseAliases(desired[2])
      }
      CredentialStore.retainLocalSecurity(keys, desired, keepSecurity)
      if (!current() || !CredentialStore.mutationVersionMatches(version)) throw new Error('Stale import')
      let result = -9
      // Never discard a staged asset if the native commit might have
      // succeeded. Even the readback itself can temporarily fail.
      discardable = false
      try {
        result = RustDeskNapi.commitCloudRestore(keys, baseline, desired)
      } catch (_bridgeError) {
        // A bridge failure may have occurred after the native rename.
      }
      discardable = result === -1 || result === -2 || result === -3
      if (discardable) throw new Error('Import commit failed')
      if (!keys.every((key: string, index: number): boolean => RustDeskNapi.getOption(key) === desired[index])) {
        throw new Error('Import commit not verified')
      }
      return desired[2]
    } finally {
      if (discardable && staged.length > 0) {
        // If we cannot inspect the live alias map, retain staged assets rather
        // than risk destroying credentials belonging to a completed commit.
        try {
          const live = CredentialStore.parseAliases(RustDeskNapi.getOption(CREDENTIAL_ALIASES_OPTION))
          for (const target of staged) {
            if (!live.some((entry: CredentialAliasEntry): boolean => entry.target === target)) {
              await CredentialStore.discardStaged(target)
            }
          }
        } catch (_error) {}
      }
    }
  }
}
