import { common } from '@kit.AbilityKit'
import { fileIo, picker } from '@kit.CoreFileKit'
import { RustDeskNapi } from './RustDeskNapi'
import { FeedbackAttachment } from './FeedbackClient'
import { attachmentLimit } from './FeedbackPolicy'
import { FeedbackTarget } from './FeedbackStatus'

interface CaptureDraft {
  category: string
  message: string
  files: FeedbackAttachment[]
  target?: FeedbackTarget
}

// One volatile draft for the return trip to the remote session. Never carry over
// submission consent, AI consent, credentials or a previous diagnostic attachment.
export class FeedbackCapture {
  private static draft?: CaptureDraft
  private static cleanupTimer: number = -1

  private static forgetDraft(): void {
    if (FeedbackCapture.cleanupTimer !== -1) clearTimeout(FeedbackCapture.cleanupTimer)
    FeedbackCapture.cleanupTimer = -1
    FeedbackCapture.draft = undefined
  }

  static remaining(): number {
    const ms = RustDeskNapi.feedbackLogRemaining()
    if (ms === 0) FeedbackCapture.forgetDraft()
    return ms
  }

  static regularEnabled(): boolean {
    return RustDeskNapi.getOption('diagnostic-log-enabled') === '1'
  }

  static begin(): number {
    if (FeedbackCapture.regularEnabled()) throw new Error('enabled')
    if (FeedbackCapture.remaining() !== 0) throw new Error('busy')
    const ms = RustDeskNapi.beginFeedbackLog()
    if (ms <= 0) throw new Error('unavailable')
    return ms
  }

  static keep(category: string, message: string, files: FeedbackAttachment[], target?: FeedbackTarget): void {
    if (FeedbackCapture.remaining() === 0) return
    FeedbackCapture.forgetDraft()
    FeedbackCapture.draft = { category: category, message: message,
      files: files.filter((f: FeedbackAttachment) => f.kind !== 'log') }
    if (target) FeedbackCapture.draft.target = target
    FeedbackCapture.cleanupTimer = setTimeout(() => { FeedbackCapture.forgetDraft() }, 30 * 60 * 1000)
  }

  static resume(): CaptureDraft | undefined {
    const draft = FeedbackCapture.remaining() !== 0 ? FeedbackCapture.draft : undefined
    FeedbackCapture.forgetDraft()
    return draft
  }

  static discard(): void {
    FeedbackCapture.forgetDraft()
    RustDeskNapi.discardFeedbackLog()
  }

  // Save exactly the filtered attachment the user can preview, not a fresh
  // export of the full diagnostic archive. The picker is only opened on tap.
  static async saveLog(context: common.UIAbilityContext, log: FeedbackAttachment): Promise<boolean> {
    if (log.kind !== 'log' || !log.preview || log.preview.length !== log.size) throw new Error('empty')
    const save = new picker.DocumentViewPicker(context)
    const paths = await save.save({ newFileNames: ['芝麻远控-feedback-' + Date.now() + '.txt'] })
    if (!paths.length) return false
    const file = await fileIo.open(paths[0], fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC)
    try {
      if (await fileIo.write(file.fd, log.preview) !== log.size) throw new Error('file')
      return true
    } finally {
      await fileIo.close(file)
    }
  }

  static async attach(files: FeedbackAttachment[], temporary: boolean): Promise<FeedbackAttachment[]> {
    if (temporary && FeedbackCapture.remaining() === 0) throw new Error('empty')
    let log: FeedbackAttachment
    try {
      log = await FeedbackAttachment.diagnostic(temporary)
    } catch (e) {
      if (temporary && (e as Error).message === 'empty') FeedbackCapture.discard()
      throw new Error((e as Error).message || 'unavailable')
    }
    const next = files.concat([log])
    // A full attachment list must not consume the snapshot. The user can remove
    // a large video and retry without reproducing the issue a second time.
    if (!attachmentLimit(next)) throw new Error('limit')
    if (temporary) FeedbackCapture.discard()
    return next
  }
}
