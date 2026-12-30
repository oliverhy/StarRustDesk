// Keep the VPS read model separate from the worker's private archive/PR results.
export interface FeedbackRow {
  id: string
  category: string
  summary: string
  version: string
  created: number
  files: number
  state: string
  checked: number
  seen?: number
  revision?: number
}

export interface FeedbackRecord {
  row: FeedbackRow
  token: string
}

export interface FeedbackReply {
  text: string
  at: number
  source?: string
}

export interface FeedbackEvent {
  state: string
  at: number
}

export interface FeedbackProgress {
  state: string
  updated: number
  replies: FeedbackReply[]
  timeline: FeedbackEvent[]
  revision?: number
  followup?: FeedbackTarget
}

export interface FeedbackTarget {
  id: string
  revision: number
  log: boolean
  prompt: string
  ai: boolean
}

interface StatusBody {
  id?: string
  state: string
  updated?: number
  reply?: string
  replies?: FeedbackReply[]
  timeline?: FeedbackEvent[]
  revision?: number
  rounds?: number
  request?: string[]
  ai?: boolean
}

export function feedbackReference(id: string): string {
  return id.substring(0, 10).toUpperCase()
}

export function feedbackSummary(message: string): string {
  const plain = message.replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069\s]+/g, ' ').trim()
  if (plain.length <= 72) return plain
  const end = /[\uD800-\uDBFF]/.test(plain.charAt(71)) ? 71 : 72
  return plain.substring(0, end) + '…'
}

export function validFeedbackId(id: string): boolean {
  return typeof id === 'string' && /^[0-9a-f]{32}$/.test(id)
}

export function validFeedbackToken(token: string): boolean {
  return typeof token === 'string' && /^[0-9a-f]{64}$/.test(token)
}

// Seconds in the VPS database; also accept milliseconds for newer responses.
function feedbackTime(value?: number): number {
  if (typeof value !== 'number' || !Number.isSafeInteger(value)) return 0
  const ms = value < 10000000000 ? value * 1000 : value
  return ms >= 1577836800000 && ms <= Date.now() + 86400000 ? ms : 0
}

function replyText(value?: string): string {
  if (typeof value !== 'string') return ''
  const end = /[\uD800-\uDBFF]/.test(value.charAt(2399)) ? 2399 : 2400
  return value.slice(0, end).replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g, '').trim()
}

export function validFeedbackState(state: string): boolean {
  return typeof state === 'string' && /^[a-z][a-z_]{0,31}$/.test(state)
}

// v1 returns only {state}. Never display 'result', comments or other internal fields.
export function feedbackProgress(raw: string, id: string): FeedbackProgress {
  const body = JSON.parse(raw) as StatusBody
  if (!body || !validFeedbackState(body.state) || (body.id !== undefined && body.id !== id)) {
    throw new Error('invalid-status')
  }
  const replies: FeedbackReply[] = []
  const timeline: FeedbackEvent[] = []
  const updated = feedbackTime(body.updated)
  if (Array.isArray(body.replies)) {
    for (const item of body.replies.slice(-20)) {
      if (!item) continue
      const text = replyText(item.text)
      if (text) {
        const entry: FeedbackReply = { text: text, at: feedbackTime(item.at) }
        if (item.source === 'assistant' || item.source === 'developer') entry.source = item.source
        replies.push(entry)
      }
    }
  }
  const reply = replyText(body.reply)
  if (!replies.length && reply) replies.push({ text: reply, at: 0 })
  if (Array.isArray(body.timeline)) {
    for (const item of body.timeline.slice(-30)) {
      if (!item || !validFeedbackState(item.state)) continue
      const at = feedbackTime(item.at)
      if (at) timeline.push({ state: item.state, at: at })
    }
    timeline.sort((a: FeedbackEvent, b: FeedbackEvent) => a.at - b.at)
  }
  const result: FeedbackProgress = { state: body.state, updated: updated, replies: replies, timeline: timeline }
  const revision = body.revision ?? 0
  if (body.id === id && Number.isSafeInteger(revision) && revision > 0) {
    result.revision = revision
    if (body.state === 'need_info' && (body.rounds === 0 || body.rounds === 1) &&
      Array.isArray(body.request) && body.request.length > 0 && body.request.length <= 4 &&
      body.request.every((key: string) => ['steps', 'image', 'video', 'log'].includes(key))) {
      result.followup = { id: id, revision: revision, log: body.request.includes('log'),
        prompt: replies.length > 0 ? replies[replies.length - 1].text : '', ai: body.ai === true }
    }
  }
  return result
}
