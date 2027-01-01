import { SavedConnectionEditing, SavedPeerIdentity } from './SavedConnectionEditing'

export interface RouteRow extends SavedPeerIdentity {
  name: string
  groupId: string
}

// An index over a single snapshot. It carries no credentials and never changes
// the saved list. A shared display card is NOT a claim of peer identity.
export class SavedConnectionRoutes {
  private hidden: Set<string> = new Set<string>()
  private members: Map<string, number[]> = new Map<string, number[]>()

  constructor(rows: RouteRow[], active: string) {
    const buckets = new Map<string, number[]>()
    rows.forEach((row: RouteRow, index: number) => {
      if (row.linkedDeviceId !== undefined || !SavedConnectionEditing.validDeviceId(row.remoteId) ||
        !SavedConnectionEditing.boundNetwork(row.serverScope)) return
      // An explicit rename or group change keeps independently named devices separate.
      const key = JSON.stringify([row.groupId, row.remoteId, row.name || row.remoteId])
      const bucket = buckets.get(key)
      if (bucket) bucket.push(index)
      else buckets.set(key, [index])
    })
    buckets.forEach((indexes: number[]) => {
      if (indexes.length < 2) return
      const scopes = new Set<string>()
      let primary = indexes[0]
      for (const index of indexes) {
        const scope = rows[index].serverScope ?? ''
        if (scopes.has(scope)) return // Never hide ambiguous same-network duplicates.
        scopes.add(scope)
        if (scope === active) primary = index
      }
      this.members.set(rows[primary].id, indexes)
      for (const index of indexes) {
        if (index !== primary) this.hidden.add(rows[index].id)
      }
    })
  }

  visible(id: string): boolean { return !this.hidden.has(id) }
  multiple(id: string): boolean { return this.members.has(id) }
  indexes(id: string): number[] { return this.members.get(id) ?? [] }
}
