import { pasteboard } from '@kit.BasicServicesKit';
import native from 'libsesame_lan_host.so';

// Subscribe only while a locally authorized keyboard session is live. Do not
// read the old clipboard on entry or retain text for deduplication.
export class PcHostClipboard {
  private epoch: number = 0;
  private generation: number = 0;
  private timer: number = -1;
  private seen: number = -1;
  private reading: boolean = false;
  private writing: boolean = false;
  private ready: boolean = false;
  private board?: pasteboard.SystemPasteboard;
  private failed: number = 0;
  private readonly changed = (): void => { this.readChanged(); };

  sync(epoch: number): boolean {
    if (epoch === this.epoch) return true;
    this.stop();
    if (epoch <= 0) return true;
    if (epoch === this.failed || !native.pasteAccess()) return false;
    try {
      this.epoch = epoch;
      const board = pasteboard.getSystemPasteboard();
      this.board = board;
      this.seen = board.getChangeCount();
      board.on('update', this.changed);
      this.timer = setInterval(() => { this.pump(); }, 45);
      return true;
    } catch (_) { this.deny(); return false; }
  }

  stop(): void {
    ++this.generation;
    if (this.timer >= 0) clearInterval(this.timer);
    this.timer = -1;
    if (this.board) {
      try { this.board.off('update', this.changed); } catch (_) {}
    }
    this.board = undefined;
    this.seen = -1;
    this.epoch = 0;
    this.ready = false;
    this.reading = false;
    this.writing = false;
  }

  private deny(): void {
    this.failed = this.epoch;
    if (this.epoch) native.restrictMedia(this.epoch, 2);
    this.stop();
  }

  private live(generation: number): boolean {
    if (!this.epoch || generation !== this.generation) return false;
    const s = native.status();
    return s.state === 5 && s.epoch === this.epoch && !s.viewOnly && ((s.media ?? 0) & 1) !== 0 &&
      native.pasteAccess() && native.inputStatus().enabled === 1;
  }

  private async readChanged(): Promise<void> {
    const board = this.board;
    const generation = this.generation;
    if (this.reading || this.writing || !board) return;
    this.reading = true;
    try {
      const count = board.getChangeCount();
      if (count === this.seen || !this.live(generation)) return;
      this.seen = count;
      this.ready = false;
      if (!board.hasDataType(pasteboard.MIMETYPE_TEXT_PLAIN) ||
        board.hasDataType(pasteboard.MIMETYPE_TEXT_URI)) return;
      const data = await board.getData();
      if (!this.live(generation) || board.getChangeCount() !== count || data.getRecordCount() !== 1) return;
      const text = data.getRecord(0).plainText ?? '';
      if (text && text.length <= 65536) this.ready = native.clipboardText(this.epoch, text) === 'ok';
    } catch (_) {
      if (generation === this.generation) this.deny();
    } finally {
      if (generation === this.generation) this.reading = false;
    }
  }

  // Checked at local dispatch time as well as when a remote shortcut arrived.
  current(): boolean {
    if (!this.ready || this.reading || this.writing || !this.board) return false;
    try { return this.board.getChangeCount() === this.seen; }
    catch (_) { this.deny(); return false; }
  }

  private pump(): void {
    try {
      const board = this.board;
      if (!board || !this.live(this.generation)) { this.stop(); return; }
      if (board.getChangeCount() !== this.seen) { this.readChanged(); return; }
      if (this.reading) return;
      const text = native.clipboardText(this.epoch);
      if (!text || !this.live(this.generation)) return;
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      const property = data.getProperty();
      property.shareOption = pasteboard.ShareOption.LOCALDEVICE;
      data.setProperty(property);
      // Some SDKs report update synchronously; never echo our own write.
      this.writing = true;
      try {
        board.setDataSync(data);
        this.seen = board.getChangeCount();
        this.ready = true;
      } finally { this.writing = false; }
    } catch (_) { this.deny(); }
  }
}
