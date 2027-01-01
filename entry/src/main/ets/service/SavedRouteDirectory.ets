import { SavedConnectionEditing } from '../model/SavedConnectionEditing'
import { RelayProfile } from '../model/RelayProfileModel'
import { ServerConfigModel } from '../model/ServerConfigModel'
import { PeerLatency, SessionTiming } from './PeerLatency'

interface RouteInfo {
  name: string
  relay: string
}

// A relay-only preset has no ID-server authority. Even among full presets,
// never choose arbitrarily between several relays or APIs for the same scope.
export function fullRouteProfiles(profiles: RelayProfile[]): Map<string, RelayProfile[]> {
  const byNetwork = new Map<string, RelayProfile[]>()
  for (const profile of profiles) {
    if (!profile.full) continue
    const scope = SavedConnectionEditing.network(profile.idServer, profile.serverKey)
    const matches = byNetwork.get(scope)
    if (matches) matches.push(profile)
    else byNetwork.set(scope, [profile])
  }
  return byNetwork
}

// Presentation metadata only. Never persist old hosts, profile keys or API
// addresses with a saved row. A known manual route lives only on this page.
export class SavedRouteDirectory {
  private routes: Map<string, RouteInfo> = new Map<string, RouteInfo>()
  private visited: Map<string, RouteInfo> = new Map<string, RouteInfo>()

  refresh(profiles: RelayProfile[], live: ServerConfigModel, current: string): void {
    this.routes.clear()
    if (!SavedConnectionEditing.boundNetwork(current)) return
    const byNetwork = fullRouteProfiles(profiles)
    byNetwork.forEach((items: RelayProfile[], scope: string) => {
      if (items.length === 1) this.routes.set(scope, { name: items[0].name, relay: items[0].relayServer })
    })
    const match = byNetwork.get(current)?.find((p: RelayProfile) =>
      p.relayServer === live.relayServer && p.apiServer === live.apiServer)
    this.routes.set(current, { name: match?.name ?? '', relay: live.relayServer })
    // Keep the exact relay used for recent measurements across manual switches.
    this.visited.delete(current)
    this.visited.set(current, { name: '', relay: live.relayServer })
    if (this.visited.size > 32) this.visited.delete(Array.from(this.visited.keys())[0])
  }

  name(scope: string): string { return this.routes.get(scope)?.name ?? '' }

  timing(peer: string, scope: string): SessionTiming | undefined {
    const route = this.routes.get(scope) ?? this.visited.get(scope)
    if (!route) return undefined
    try { return PeerLatency.forList(peer, scope, route.relay) } catch (_e) { return undefined }
  }
}
