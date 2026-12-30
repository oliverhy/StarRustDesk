import { FeedbackClient } from './FeedbackClient'
import { FeedbackStore } from './FeedbackStore'
import { FeedbackProgress, FeedbackRow } from './FeedbackStatus'

export interface FeedbackItem {
  row: FeedbackRow
  progress?: FeedbackProgress
  error: string
}

export interface FeedbackPage {
  items: FeedbackItem[]
  page: number
  pages: number
  failed: boolean
}

const PAGE_SIZE: number = 6

// One page at a time: render cached summaries first, then query this page serially.
// A superseded request cannot overwrite another page or a deleted record.
export class FeedbackInbox {
  private active?: FeedbackClient

  stop(): void {
    this.active?.cancel()
    this.active = undefined
  }

  async refresh(page: number, render: (value: FeedbackPage) => void): Promise<void> {
    this.stop()
    const api = new FeedbackClient()
    this.active = api
    const ids = await FeedbackStore.ids()
    const pages = Math.max(1, Math.ceil(ids.length / PAGE_SIZE))
    const current = Math.max(0, Math.min(page, pages - 1))
    const items: FeedbackItem[] = []
    let failed = false
    for (const id of ids.slice(current * PAGE_SIZE, (current + 1) * PAGE_SIZE)) {
      if (api !== this.active) return
      try {
        const row = await FeedbackStore.summary(id)
        items.push({ row: row, error: '' })
      } catch (_) {
        failed = true
      }
    }
    if (api !== this.active) return
    render({ items: items.slice(), page: current, pages: pages, failed: failed })
    let blocked = ''
    for (let i = 0; i < items.length; i++) {
      if (api !== this.active) return
      const row = items[i].row
      if (blocked) {
        items[i] = { row: row, error: blocked }
      } else {
        try {
          const result = await api.status(row.id)
          if (api !== this.active) return
          const fresh: FeedbackRow = { id: row.id, category: row.category, summary: row.summary,
            version: row.version, created: row.created, files: row.files, state: result.state, checked: Date.now() }
          fresh.seen = row.seen ?? 0
          fresh.revision = result.revision ?? 0
          items[i] = { row: fresh, progress: result, error: '' }
        } catch (e) {
          if (api !== this.active) return
          const error = (e as Error).message
          if (error === 'later') blocked = 'later'
          if (error === 'transport') blocked = 'offline'
          items[i] = { row: row, error: error === 'expired' ? 'expired' : blocked || 'offline' }
        }
      }
      render({ items: items.slice(), page: current, pages: pages, failed: failed })
    }
  }
}
