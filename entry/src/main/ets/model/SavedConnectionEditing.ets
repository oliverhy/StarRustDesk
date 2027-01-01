import { util } from '@kit.ArkTS'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'

export interface SavedConnectionDraft {
  linkedDeviceId?: string
  remoteId: string
  name: string
  groupId: string
  performancePreset: string
  password: string
  passwordMode: string
  lockAfterDisconnect: boolean
  privacyMode: boolean
  autoUnlock: boolean
  osPassword: string
  clearOsPassword: boolean
  hasPassword: boolean
  hasOsPassword: boolean
}

export interface ConnectionEditorGroup { id: string; name: string }
export interface ConnectionEditResult { success: boolean; message: string }

export interface SavedPeerIdentity {
  id: string
  remoteId: string
  serverScope?: string
  linkedDeviceId?: string
}

export class SavedConnectionEditing {
  static addressEntry(value: string): boolean {
    return value.includes(':') || /^(\d{1,3}\.){3}\d{1,3}$/.test(value)
  }

  // Deliberately exclude every endpoint, route suffix and server override.
  static validDeviceId(value: string): boolean {
    return typeof value === 'string' && /^[A-Za-z0-9_-]{1,64}$/.test(value)
  }
  static endpoint(value: string): string {
    // Keep custom IDs and displayed/saved addresses exactly as entered, apart from spacing.
    return value.replace(/[\s\u200B-\u200D\uFEFF]+/g, '')
  }

  static sameEndpoint(left: string, right: string): boolean {
    const a = SavedConnectionEditing.endpoint(left)
    const b = SavedConnectionEditing.endpoint(right)
    if (a === b) return true
    // Native direct connections accept IP literals. Only IPv6 hex letters are case
    // insensitive; other strings are opaque peer IDs, including names with dots.
    const ipv6 = /^(\[[0-9a-fA-F:.]+\](?::\d+)?|[0-9a-fA-F:.]+)$/
    return a.includes(':') && b.includes(':') && ipv6.test(a) && ipv6.test(b) && a.toLowerCase() === b.toLowerCase()
  }

  // Never use the old, relay-dependent hash to authorise a password.
  static legacyNetwork(idServer: string, relayServer: string): string {
    const input = JSON.stringify([idServer.trim().toLowerCase(), relayServer.trim().toLowerCase()])
    // Non-secret namespace, not an authentication/security hash. Never includes keys or API tokens.
    let a = 2166136261
    let b = 5381
    for (let i = 0; i < input.length; i++) {
      a = Math.imul(a ^ input.charCodeAt(i), 16777619) >>> 0
      b = (Math.imul(b, 33) ^ input.charCodeAt(i)) >>> 0
    }
    return `network-v1-${a.toString(16).padStart(8, '0')}${b.toString(16).padStart(8, '0')}`
  }

  static idEndpoint(idServer: string): string {
    // WebSocket paths and query strings may be case-sensitive or tenant-specific.
    if (idServer.includes('://')) return idServer.trim()
    const address = idServer.trim().toLowerCase()
    if (!address) return ''
    if (address.startsWith('[')) return address.endsWith(']') ? address + ':21116' : address
    if (address.indexOf(':') !== address.lastIndexOf(':')) return '[' + address + ']:21116'
    return address.includes(':') ? address : address + ':21116'
  }

  // Local namespace only: peer identity still requires the native handshake.
  // Blank ID is the built-in service, distinct from an explicit custom host.
  static network(idServer: string, serverKey: string): string {
    const input = JSON.stringify(['network-v2', SavedConnectionEditing.idEndpoint(idServer), serverKey.trim()])
    return 'network-v2-' + SavedConnectionEditing.scopeDigest(input)
  }

  static scopeDigest(input: string): string {
    const md = cryptoFramework.createMd('SHA256')
    md.updateSync({ data: new util.TextEncoder().encodeInto(input) })
    let digest = ''
    for (const b of md.digestSync().data) digest += b.toString(16).padStart(2, '0')
    return digest
  }

  static legacyScope(value: string | undefined): boolean {
    return value === undefined || (typeof value === 'string' && /^network-v1-[0-9a-f]{16}$/.test(value))
  }

  static validScope(value: string | undefined): string | undefined {
    if (value === undefined) return undefined
    // An unknown format must not turn into an unbound, claimable connection.
    return typeof value === 'string' && /^network-(v1-[0-9a-f]{16}|v2-[0-9a-f]{64})$/.test(value) ?
      value : 'network-invalid'
  }

  static boundNetwork(scope: string | undefined): boolean {
    return typeof scope === 'string' && /^network-v2-[0-9a-f]{64}$/.test(scope)
  }

  static sameNetwork(scope: string | undefined, current: string): boolean {
    return scope === current && SavedConnectionEditing.boundNetwork(current)
  }

  // An unambiguous, bound ID is only a lookup hint. Never try multiple
  // passwords, address aliases or records that predate network isolation.
  static routeCandidate<T extends SavedPeerIdentity>(rows: T[], peer: string, current: string,
    server: string, key: string): T | undefined {
    if (!server.trim() || !key.trim() || !SavedConnectionEditing.validDeviceId(peer) ||
      !SavedConnectionEditing.boundNetwork(current)) return undefined
    const matches = rows.filter((row: T) => SavedConnectionEditing.sameEndpoint(row.remoteId, peer))
    if (matches.length !== 1) return undefined
    const source = matches[0]
    return source.remoteId === peer && source.linkedDeviceId === undefined &&
      SavedConnectionEditing.boundNetwork(source.serverScope) && source.serverScope !== current ? source : undefined
  }

  // Legacy rows participate in disambiguation, never in automatic authentication.
  static candidates<T extends SavedPeerIdentity>(rows: T[], remoteId: string, scope: string): T[] {
    return rows.filter((row: T) => SavedConnectionEditing.sameEndpoint(row.remoteId, remoteId) &&
      (SavedConnectionEditing.sameNetwork(row.serverScope, scope) || SavedConnectionEditing.legacyScope(row.serverScope)))
  }

  // A legacy endpoint can identify a record to protect, never a server to trust.
  // If the row ID changed, require a unique candidate. Do not guess between
  // separate networks that happen to use the same numeric ID or IP address.
  static restoreMatch<T extends SavedPeerIdentity>(rows: T[], id: string, remoteId: string,
    scope: string | undefined): T | undefined {
    const candidates = rows.filter((row: T) => SavedConnectionEditing.sameEndpoint(row.remoteId, remoteId) &&
      (row.serverScope === scope || SavedConnectionEditing.legacyScope(scope) ||
        SavedConnectionEditing.legacyScope(row.serverScope)))
    const sameId = candidates.find((row: T) => row.id === id)
    if (sameId) return sameId
    const exact = candidates.filter((row: T) => row.serverScope === scope)
    if (exact.length === 1 && !SavedConnectionEditing.legacyScope(scope)) return exact[0]
    if (candidates.length > 1) throw new Error('Ambiguous saved peer')
    return candidates[0]
  }

  static empty(): SavedConnectionDraft {
    return { remoteId: '', name: '', groupId: '', performancePreset: 'smooth', password: '', passwordMode: 'keep',
      lockAfterDisconnect: false, privacyMode: false, autoUnlock: false, osPassword: '', clearOsPassword: false,
      hasPassword: false, hasOsPassword: false }
  }
}
