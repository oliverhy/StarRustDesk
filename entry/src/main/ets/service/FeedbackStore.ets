import { asset } from '@kit.AssetStoreKit'
import { util } from '@kit.ArkTS'
import { FeedbackRecord, FeedbackRow, validFeedbackId, validFeedbackState, validFeedbackToken } from './FeedbackStatus'

const COLLECTION: string = 'starrustdesk.feedback.v1'
const PREFIX: string = COLLECTION + '.'
const BATCH: number = 32

interface AssetError { code?: number }

// One independently removable, local-only asset per receipt. No connection-password
// aliases, preferences, cloud backup or second plaintext index.
export class FeedbackStore {
  private static writes: Promise<void> = Promise.resolve()

  // Serialise refresh/read acknowledgements; never overwrite a newer revision or restore a removed receipt.
  static mark(id: string, revision: number, state: string, read: boolean): Promise<void> {
    const next = FeedbackStore.writes.then(async (): Promise<void> => {
      const rec = await FeedbackStore.load(id)
      if ((rec.row.revision ?? 0) > revision) return
      if (read) {
        if (revision <= (rec.row.seen ?? 0)) return
        rec.row.seen = revision
      } else {
        rec.row.checked = Date.now()
        rec.row.state = state
        rec.row.revision = revision
      }
      await FeedbackStore.save(rec, true)
    })
    FeedbackStore.writes = next.catch(() => {})
    return next
  }

  private static bytes(value: string): Uint8Array {
    return new util.TextEncoder().encodeInto(value)
  }

  private static text(value: Uint8Array): string {
    return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(value, { stream: false })
  }

  private static key(id: string): asset.AssetMap {
    if (!validFeedbackId(id)) throw new Error('invalid-id')
    const key: asset.AssetMap = new Map()
    key.set(asset.Tag.ALIAS, FeedbackStore.bytes(PREFIX + id))
    return key
  }

  private static check(record: FeedbackRecord, id: string): void {
    if (!record || !record.row || record.row.id !== id || !validFeedbackToken(record.token)) {
      throw new Error('invalid-receipt')
    }
    const row = record.row
    if (!validFeedbackState(row.state) || typeof row.summary !== 'string' || row.summary.length > 73 ||
      typeof row.version !== 'string' || !/^[0-9.]{1,32}$/.test(row.version) ||
      ['bug', 'issue', 'idea'].indexOf(row.category) < 0 || !Number.isSafeInteger(row.created) ||
      !Number.isSafeInteger(row.checked) || !Number.isInteger(row.files) || row.files < 0 || row.files > 6) {
      throw new Error('invalid-record')
    }
  }

  static async save(record: FeedbackRecord, existing: boolean): Promise<void> {
    const key = FeedbackStore.key(record.row.id)
    FeedbackStore.check(record, record.row.id)
    const bytes = FeedbackStore.bytes(JSON.stringify(record))
    if (bytes.length > 1024) throw new Error('record-size')
    try {
      if (existing) {
        // Never re-create a ticket removed in another window during a refresh.
        const change: asset.AssetMap = new Map()
        change.set(asset.Tag.SECRET, bytes)
        await asset.update(key, change)
      } else {
        key.set(asset.Tag.SECRET, bytes)
        key.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER)
        key.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED)
        key.set(asset.Tag.DATA_LABEL_CRITICAL_1, FeedbackStore.bytes(COLLECTION))
        await asset.add(key)
      }
    } finally {
      bytes.fill(0)
    }
  }

  static async load(id: string): Promise<FeedbackRecord> {
    const key = FeedbackStore.key(id)
    key.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
    const found = await asset.query(key)
    if (found.length !== 1) throw new Error('missing-record')
    const secret = found[0].get(asset.Tag.SECRET) as Uint8Array
    try {
      const record = JSON.parse(FeedbackStore.text(secret)) as FeedbackRecord
      FeedbackStore.check(record, id)
      return record
    } finally {
      secret.fill(0)
    }
  }

  static async summary(id: string): Promise<FeedbackRow> {
    return (await FeedbackStore.load(id)).row
  }

  static async ids(): Promise<string[]> {
    const ids: string[] = []
    const query: asset.AssetMap = new Map()
    query.set(asset.Tag.DATA_LABEL_CRITICAL_1, FeedbackStore.bytes(COLLECTION))
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ATTRIBUTES)
    query.set(asset.Tag.RETURN_LIMIT, BATCH)
    let offset = 0
    while (true) {
      query.set(asset.Tag.RETURN_OFFSET, offset)
      let batch: asset.AssetMap[]
      try {
        batch = await asset.query(query)
      } catch (e) {
        if ((e as AssetError).code === 24000002) break
        throw new Error('storage')
      }
      const previous = ids.length
      for (const attributes of batch) {
        const alias = FeedbackStore.text(attributes.get(asset.Tag.ALIAS) as Uint8Array)
        const id = alias.slice(PREFIX.length)
        if (alias.startsWith(PREFIX) && validFeedbackId(id) && ids.indexOf(id) < 0) ids.push(id)
      }
      if (batch.length < BATCH) break
      if (ids.length === previous) throw new Error('storage')
      offset += batch.length
    }
    return ids.reverse()
  }

  static async remove(id: string): Promise<void> {
    await asset.remove(FeedbackStore.key(id))
  }
}
