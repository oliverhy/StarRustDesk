import { FEEDBACK_ORIGIN } from 'BuildProfile'
import { rcp } from '@kit.RemoteCommunicationKit'
import { fileIo } from '@kit.CoreFileKit'
import { deviceInfo } from '@kit.BasicServicesKit'
import { util } from '@kit.ArkTS'
import { FEEDBACK_MIB, FeedbackFile, attachmentLimit, feedbackPayload, safeFeedbackLog } from './FeedbackPolicy'
import { FeedbackProgress, FeedbackRecord, FeedbackTarget, feedbackProgress, feedbackReference, feedbackSummary,
  validFeedbackId, validFeedbackToken } from './FeedbackStatus'
import { FeedbackStore } from './FeedbackStore'
import { RustDeskNapi } from './RustDeskNapi'
import { SystemFaultDiagnostic } from './SystemFaultDiagnostic'

export const FEEDBACK_ENABLED: boolean = FEEDBACK_ORIGIN.length > 0
const ENDPOINT: string = FEEDBACK_ORIGIN + '/feedback/v1/tickets'
interface Receipt {
  id: string
  token: string
}

interface SupplementBody {
  consent: boolean
  revision: number
  text: string
  files: FeedbackFile[]
  ai: boolean
  draft: boolean
}

interface SupplementAck {
  state: string
}

export class FeedbackAttachment implements FeedbackFile {
  kind: string
  size: number
  uri: string
  preview: string

  constructor(kind: string, size: number, uri: string, preview: string = '') {
    this.kind = kind
    this.size = size
    this.uri = uri
    this.preview = preview
  }
  static async pick(uri: string, kind: string): Promise<FeedbackAttachment> {
    const f: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY)
    try {
      const stat: fileIo.Stat = await fileIo.stat(f.fd)
      if (stat.size <= 0 || stat.size > (kind === 'video' ? 40 : 8) * FEEDBACK_MIB) throw new Error('limit')
      const head: ArrayBuffer = new ArrayBuffer(12)
      if (await fileIo.read(f.fd, head) !== 12) throw new Error('format')
      const b = new Uint8Array(head)
      if (kind === 'image') {
        if (!(b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) &&
          !(b[0] === 137 && b[1] === 80 && b[2] === 78 && b[3] === 71)) throw new Error('format')
      } else if (kind !== 'video' || b[4] !== 102 || b[5] !== 116 || b[6] !== 121 || b[7] !== 112) {
        throw new Error('format')
      }
      return new FeedbackAttachment(kind, stat.size, uri)
    } finally {
      await fileIo.close(f)
    }
  }
  static async diagnostic(temporary: boolean = false): Promise<FeedbackAttachment> {
    let raw: string
    if (temporary) {
      // Never fall back to a previous session or system fault archive when a
      // temporary capture expires or produces no usable fields.
      raw = RustDeskNapi.finishFeedbackLog()
    } else {
      if (RustDeskNapi.getOption('diagnostic-log-enabled') !== '1') throw new Error('disabled')
      const recent = RustDeskNapi.getDiagnosticLog()
      let faults = ''
      try { faults = await SystemFaultDiagnostic.exportText() } catch (_) {}
      if (RustDeskNapi.getOption('diagnostic-log-enabled') !== '1') throw new Error('disabled')
      // Keep the current session at the end: the filter keeps the most recent lines.
      raw = faults + '\n' + recent
    }
    const filtered: string = safeFeedbackLog(raw)
    if (!filtered) throw new Error('empty')
    // The allowlist produces ASCII, so the byte count is exactly the string length.
    return new FeedbackAttachment('log', filtered.length, '', filtered)
  }

  async data(): Promise<ArrayBuffer> {
    if (this.kind === 'log') return new util.TextEncoder().encodeInto(this.preview).buffer as ArrayBuffer
    const f: fileIo.File = await fileIo.open(this.uri, fileIo.OpenMode.READ_ONLY)
    try {
      if ((await fileIo.stat(f.fd)).size !== this.size) throw new Error('file')
      const data = new ArrayBuffer(this.size)
      let offset: number = await fileIo.read(f.fd, data)
      if (offset <= 0) throw new Error('file')
      while (offset < this.size) {
        const part = new ArrayBuffer(Math.min(FEEDBACK_MIB, this.size - offset))
        const read: number = await fileIo.read(f.fd, part)
        if (read <= 0) throw new Error('file')
        new Uint8Array(data).set(new Uint8Array(part, 0, read), offset)
        offset += read
      }
      return data
    } finally {
      await fileIo.close(f)
    }
  }
}

export class FeedbackClient {
  private active?: rcp.Session
  private receipt?: FeedbackRecord
  private followupId: string = ''
  private followupPath: string = ''
  private staged: boolean = false
  private unsaved?: FeedbackRecord
  private cancelled: boolean = false
  private busy: boolean = false

  cancel(): void {
    this.cancelled = true
    this.active?.cancel()
  }

  pending(): boolean {
    return this.receipt !== undefined || this.followupPath !== ''
  }

  needsSave(): boolean {
    return this.unsaved !== undefined
  }

  async retrySave(): Promise<void> {
    if (this.busy) throw new Error('busy')
    if (!this.unsaved) return
    this.busy = true
    try {
      await FeedbackStore.save(this.unsaved, false)
      this.unsaved = undefined
    } finally {
      this.busy = false
    }
  }

  // A read never retries /submit, creates a ticket or sends the user's files again.
  async status(id: string): Promise<FeedbackProgress> {
    if (this.busy || this.pending()) throw new Error('busy')
    if (this.cancelled) throw new Error('cancel')
    this.busy = true
    try {
      const record = await FeedbackStore.load(id)
      const raw = await this.post('/' + id + '/status', '{}', record.token)
      if (this.cancelled) throw new Error('cancel')
      const result = feedbackProgress(raw, id)
      // A cache failure must not suppress an authenticated response.
      try { await FeedbackStore.mark(id, result.revision ?? 0, result.state, false) } catch (_) {}
      return result
    } finally {
      this.busy = false
    }
  }

  private async post(path: string, body: string | ArrayBuffer, token: string = ''): Promise<string> {
    if (!FEEDBACK_ENABLED) throw new Error('disabled')
    if (this.cancelled) throw new Error('cancel')
    const s = rcp.createSession()
    this.active = s
    try {
      const headers: Record<string, string> = {
        'Accept': 'application/json',
        'Content-Type': typeof body === 'string' ? 'application/json' : 'application/octet-stream'
      }
      if (token) headers['Authorization'] = 'Bearer ' + token
      const lookup = path.endsWith('/status')
      const req = new rcp.Request(ENDPOINT + path, 'POST', headers, body, undefined, undefined, {
        transfer: { autoRedirect: false, timeout: { connectMs: lookup ? 5000 : 10000,
          transferMs: lookup ? 10000 : (typeof body === 'string' ? 20000 : 180000) } }, tracing: { verbose: false }
      })
      let response: rcp.Response
      try {
        response = await s.fetch(req)
      } catch (e) {
        if (lookup) throw new Error(this.cancelled ? 'cancel' : 'transport')
        throw new Error((e as Error).message || 'network')
      }
      if (response.statusCode === 413) throw new Error('limit')
      if (response.statusCode === 415) throw new Error('format')
      if (response.statusCode === 429) throw new Error('later')
      if (response.statusCode === 409 && path.includes('/supplements/')) throw new Error('stale')
      if (response.statusCode === 404 || response.statusCode === 410) throw new Error('expired')
      if (response.statusCode !== 200 || (response.body?.byteLength ?? 0) > (lookup ? 65536 : 4096)) {
        throw new Error('network')
      }
      return response.toString() ?? ''
    } finally {
      this.active = undefined
      s.close()
    }
  }

  async supplement(target: FeedbackTarget, message: string, consent: boolean, ai: boolean,
    files: FeedbackAttachment[], progress: (n: number) => void): Promise<string> {
    if (this.busy || this.receipt || this.unsaved || (this.followupPath && this.followupId !== target.id)) {
      throw new Error('busy')
    }
    const text = message.trim()
    if (!validFeedbackId(target.id) || !Number.isSafeInteger(target.revision) || target.revision < 1 ||
      !consent || (!text && !files.length) || text.length > 2400 || !attachmentLimit(files) ||
      (ai && !target.ai)) throw new Error('invalid')
    this.busy = true
    this.cancelled = false
    try {
      const rec = await FeedbackStore.load(target.id)
      if (!this.followupPath) {
        const nonce = util.generateRandomUUID(true).replace(/-/g, '').toLowerCase()
        if (!validFeedbackId(nonce)) throw new Error('invalid')
        const base = '/' + target.id + '/supplements/' + nonce
        const media: FeedbackFile[] = []
        for (const file of files) media.push({ kind: file.kind, size: file.size })
        const body: SupplementBody = { consent: true, revision: target.revision, text: text,
          files: media, ai: ai, draft: false }
        const begin = JSON.parse(await this.post(base + '/prepare', JSON.stringify(body), rec.token)) as SupplementAck
        if (begin.state !== 'upload') throw new Error('stale')
        try {
          for (let i = 0; i < files.length; i++) {
            if (this.cancelled) throw new Error('cancel')
            progress(i + 1)
            await this.post(base + '/files/' + i, await files[i].data(), rec.token)
          }
        } catch (e) {
          if (!this.cancelled) {
            try { await this.post(base + '/cancel', '{}', rec.token) } catch (_) {}
          }
          throw new Error((e as Error).message || 'network')
        }
        this.followupId = target.id
        this.followupPath = base
      }
      progress(files.length + 1)
      const ack = JSON.parse(await this.post(this.followupPath + '/submit', '{}', rec.token)) as SupplementAck
      if (ack.state !== 'accepted') throw new Error('network')
      this.followupPath = ''
      return feedbackReference(target.id)
    } catch (e) {
      const reason = (e as Error).message
      if (reason === 'expired' || reason === 'stale') this.followupPath = ''
      throw new Error(reason || 'network')
    } finally {
      this.busy = false
    }
  }

  async send(category: string, version: string, message: string, consent: boolean,
    ai: boolean, files: FeedbackAttachment[], progress: (n: number) => void): Promise<string> {
    if (this.busy) throw new Error('busy')
    if (this.unsaved || this.followupPath) throw new Error('unsaved')
    this.busy = true
    this.cancelled = false
    try {
      if (!this.receipt) {
        const payload = feedbackPayload(category, version, deviceInfo.deviceType, message, consent, ai, files)
        const info: Receipt = JSON.parse(await this.post('', JSON.stringify(payload))) as Receipt
        if (!info || !validFeedbackId(info.id) || !validFeedbackToken(info.token)) throw new Error('network')
        try {
          for (let i: number = 0; i < files.length; i++) {
            if (this.cancelled) throw new Error('cancel')
            progress(i + 1)
            await this.post('/' + info.id + '/files/' + i, await files[i].data(), info.token)
          }
        } catch (e) {
          if (!this.cancelled) {
            try { await this.post('/' + info.id + '/cancel', '{}', info.token) } catch (_) {}
          }
          throw new Error((e as Error).message || 'network')
        }
        if (this.cancelled) throw new Error('cancel')
        const record: FeedbackRecord = { token: info.token, row: {
          id: info.id, category: payload.category, summary: feedbackSummary(payload.text), version: payload.version,
          created: Date.now(), files: payload.files.length, state: 'unconfirmed', checked: 0
        } }
        // Persist before the final POST so a lost ACK survives closing the dialog.
        this.receipt = record
        this.staged = false
        try {
          await FeedbackStore.save(record, false)
          this.staged = true
        } catch (_) {
          // Do not block existing submission on a locked/unavailable local store.
        }
      }
      // If a final acknowledgement is lost, retry only this operation for the same ticket.
      const ticket: FeedbackRecord = this.receipt
      progress(files.length + 1)
      try {
        const id = ticket.row.id
        const result = feedbackProgress(await this.post('/' + id + '/submit', '{}', ticket.token), id)
        if (result.state === 'upload' || result.state === 'cancelled') throw new Error('network')
        this.receipt = undefined
        ticket.row.state = result.state
        ticket.row.checked = Date.now()
        // Once acknowledged, a local write failure must never trigger a second report.
        try {
          await FeedbackStore.save(ticket, this.staged)
        } catch (_) {
          if (!this.staged) this.unsaved = ticket
        }
        return feedbackReference(id)
      } catch (e) {
        if ((e as Error).message === 'expired') this.receipt = undefined
        throw new Error((e as Error).message || 'network')
      }
    } finally {
      this.busy = false
    }
  }
}
