import { RustDeskNapi } from './RustDeskNapi'

// The controller has one native inbox and one wake callback. A UI transition
// can leave the previous page alive until after the replacement has started.
// Only an explicit page mount can claim the monitor, never a poll or refocus.
export class RemoteClipboardMonitor {
  private static owner: RemoteClipboardMonitor | undefined = undefined
  private retire: (() => void) | undefined = undefined
  private listener: (() => void) | undefined = undefined
  private wakeRegistered: boolean = false
  private subscribed: boolean = false

  get current(): boolean {
    return RemoteClipboardMonitor.owner === this
  }

  get started(): boolean {
    return this.current && this.subscribed
  }

  attach(retire: () => void): void {
    if (this.current) return
    const previous = RemoteClipboardMonitor.owner
    if (previous) {
      previous.retire?.()
      previous.detach()
      RustDeskNapi.appendDiagnosticLog('clipboard-sync', 'monitor=handoff')
    }
    RemoteClipboardMonitor.owner = this
    this.retire = retire
  }

  start(change: () => void, wake?: () => void): void {
    if (!this.current || this.subscribed) return
    this.subscribed = true
    if (wake) {
      this.wakeRegistered = RustDeskNapi.setClipboardWake(wake)
      RustDeskNapi.appendDiagnosticLog('clipboard-sync', this.wakeRegistered ? 'remote=listening' : 'remote=poll_fallback')
    }
    if (RustDeskNapi.observeClipboardChanges(change)) {
      this.listener = change
    } else {
      RustDeskNapi.appendDiagnosticLog('clipboard-sync', 'read=change_listener_unavailable')
    }
  }

  stop(): void {
    if (!this.started) return
    this.subscribed = false
    if (this.wakeRegistered) RustDeskNapi.setClipboardWake()
    this.wakeRegistered = false
    if (this.listener) RustDeskNapi.stopObservingClipboardChanges(this.listener)
    this.listener = undefined
  }

  detach(): void {
    if (!this.current) return
    this.stop()
    this.retire = undefined
    RemoteClipboardMonitor.owner = undefined
  }
}
