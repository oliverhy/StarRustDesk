import { SavedConnectionEditing } from '../model/SavedConnectionEditing'

export interface SessionTiming {
  ms: number
  route: number
  at: number
}

interface RecentTiming {
  key: string
  timing: SessionTiming
  hint: number
}

// A temporary measurement is not an online state or an identity check.
// Never persist, export or log peer IDs, server details, or measurements.
export class PeerLatency {
  private static recent: RecentTiming[] = []
  private static revision: number = 0

  // Avoid a native digest for every row in a large address book. A hint can
  // only reject; the full peer + network + relay key always decides a hit.
  private static hint(peer: string): number {
    const id = SavedConnectionEditing.endpoint(peer)
    let hash = 0
    for (let i = 0; i < id.length; i++) hash = (Math.imul(hash, 31) + id.charCodeAt(i)) | 0
    return hash
  }

  static forList(peer: string, scope: string, relay: string): SessionTiming | undefined {
    if (!PeerLatency.recent.length) return undefined
    const hint = PeerLatency.hint(peer)
    if (!PeerLatency.recent.some((entry: RecentTiming) => entry.hint === hint)) return undefined
    return PeerLatency.latest(PeerLatency.key(peer, scope, relay))
  }

  static listRevision(): number {
    const now = Date.now()
    if (PeerLatency.recent.some((entry: RecentTiming) => now < entry.timing.at || now - entry.timing.at >= 1800000)) {
      PeerLatency.recent = PeerLatency.recent.filter((entry: RecentTiming) =>
        now >= entry.timing.at && now - entry.timing.at < 1800000)
      PeerLatency.revision++
    }
    return PeerLatency.revision
  }

  static key(peer: string, scope: string, relay: string): string {
    if (!peer || !scope.startsWith('network-v2-') || SavedConnectionEditing.validScope(scope) !== scope) return ''
    return SavedConnectionEditing.scopeDigest(JSON.stringify([scope, relay.trim(), SavedConnectionEditing.endpoint(peer)]))
  }

  static record(key: string, route: number, ms: number, peer: string = ''): void {
    if (!key || (route !== 1 && route !== 2) || !Number.isInteger(ms) || ms <= 0 || ms > 60000) return
    const timing: SessionTiming = { ms: ms, route: route, at: Date.now() }
    PeerLatency.recent = PeerLatency.recent.filter((entry: RecentTiming) =>
      entry.key !== key && timing.at >= entry.timing.at && timing.at - entry.timing.at < 1800000)
    PeerLatency.recent.unshift({ key: key, timing: timing, hint: PeerLatency.hint(peer) })
    PeerLatency.revision++
    if (PeerLatency.recent.length > 64) PeerLatency.recent.pop()
  }

  static latest(key: string): SessionTiming | undefined {
    const match = PeerLatency.recent.find((entry: RecentTiming) => entry.key === key)
    if (!match) return undefined
    const age = Date.now() - match.timing.at
    return age >= 0 && age < 1800000 ? match.timing : undefined
  }
}
