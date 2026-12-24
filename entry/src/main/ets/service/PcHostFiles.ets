import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import native from 'libsesame_lan_host.so';

export class PcHostFiles {
  private opened: fileIo.File[] = [];
  private labels: string[] = [];
  private serial: number = 0;

  reset(): void {
    ++this.serial;
    for (const f of this.opened) {
      try { fileIo.closeSync(f); } catch (_) {}
    }
    this.opened = [];
    this.labels = [];
  }

  async select(context: common.UIAbilityContext, epoch: number): Promise<string[]> {
    const serial = ++this.serial;
    const uris = await new picker.DocumentViewPicker(context).select({ maxSelectNumber: 32 });
    if (serial !== this.serial || !uris.length) return this.labels.slice();
    const selected: fileIo.File[] = [];
    const names: string[] = [];
    try {
      for (const uri of uris) {
        const name = new fileUri.FileUri(uri).name;
        if (!name || name.startsWith('.') || name.trim() !== name || names.includes(name) ||
          /[\\/:*?"<>|]/.test(name)) throw new Error('unsupported');
        const file = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
        selected.push(file);
        if (serial !== this.serial || !(await fileIo.stat(file.fd)).isFile()) throw new Error('unavailable');
        names.push(name);
      }
      const s = native.status();
      if (serial !== this.serial || s.epoch !== epoch || s.state !== 2 || !s.files) throw new Error('expired');
      this.reset();
      this.opened = selected;
      this.labels = names;
      return names.slice();
    } finally {
      if (this.opened !== selected) {
        for (const item of selected) {
          try { fileIo.closeSync(item); } catch (_) {}
        }
      }
    }
  }

  accept(context: common.UIAbilityContext, epoch: number, receive: boolean): boolean {
    if (!receive && this.opened.length === 0) return false;
    const ok = native.allowFiles(epoch, context.filesDir, receive, this.labels,
      this.opened.map((f: fileIo.File): number => f.fd));
    if (ok) this.reset();
    return ok;
  }

  async inbox(context: common.UIAbilityContext): Promise<string[]> {
    const path = context.filesDir + '/pc-inbox';
    if (!await fileIo.access(path)) return [];
    if (!(await fileIo.lstat(path)).isDirectory()) throw new Error('not inbox');
    const result: string[] = [];
    const names = await fileIo.listFile(path);
    for (const name of names) {
      if (this.safe(name) && (await fileIo.lstat(path + '/' + name)).isFile()) result.push(name);
    }
    return result.sort();
  }

  private safe(name: string): boolean {
    return !!name && !name.startsWith('.') && !/[\\/]/.test(name);
  }

  async save(context: common.UIAbilityContext, name: string, remove: boolean): Promise<boolean> {
    if (!this.safe(name)) return false;
    const inbox = context.filesDir + '/pc-inbox';
    const path = inbox + '/' + name;
    if (!(await fileIo.lstat(inbox)).isDirectory() || !(await fileIo.lstat(path)).isFile()) return false;
    if (remove) {
      await fileIo.unlink(path);
      return true;
    }
    const uris = await new picker.DocumentViewPicker(context).save({ newFileNames: [name] });
    if (uris.length !== 1) return false;
    const dest = await fileIo.open(uris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try { await fileIo.copyFile(path, dest.fd); }
    finally { await fileIo.close(dest); }
    return true;
  }
}
