import { SavedConnectionEditing } from '../model/SavedConnectionEditing'

export interface SessionTiming {
  ms: number
  route: number
  at: number
}

interface RecentTiming {
  key: string
  timing: SessionTiming
}

// A temporary measurement is not an online state or an identity check.
// Never persist, export or log peer IDs, server details, or measurements.
export class PeerLatency {
  private static recent: RecentTiming[] = []

  static key(peer: string, scope: string, relay: string): string {
    if (!peer || !scope.startsWith('network-v2-') || SavedConnectionEditing.validScope(scope) !== scope) return ''
    return SavedConnectionEditing.scopeDigest(JSON.stringify([scope, relay.trim(), SavedConnectionEditing.endpoint(peer)]))
  }

  static record(key: string, route: number, ms: number): void {
    if (!key || (route !== 1 && route !== 2) || !Number.isInteger(ms) || ms <= 0 || ms > 60000) return
    const timing: SessionTiming = { ms: ms, route: route, at: Date.now() }
    PeerLatency.recent = PeerLatency.recent.filter((entry: RecentTiming) =>
      entry.key !== key && timing.at >= entry.timing.at && timing.at - entry.timing.at < 1800000)
    PeerLatency.recent.unshift({ key: key, timing: timing })
    if (PeerLatency.recent.length > 64) PeerLatency.recent.pop()
  }

  static latest(key: string): SessionTiming | undefined {
    const match = PeerLatency.recent.find((entry: RecentTiming) => entry.key === key)
    if (!match) return undefined
    const age = Date.now() - match.timing.at
    return age >= 0 && age < 1800000 ? match.timing : undefined
  }
}
