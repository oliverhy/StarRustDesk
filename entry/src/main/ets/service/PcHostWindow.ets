import { display, window } from '@kit.ArkUI';
import { PcHostDemo } from './PcHostDemo';

export const HOST_EDITOR: string = 'sesame_attended_editor';

export class PcHostWindow {
  private static pending: boolean = false;
  private static generation: number = 0;

  static close(): void {
    PcHostWindow.generation++;
    try { window.findWindow(HOST_EDITOR).destroyWindow().catch(() => {}); } catch (_) {}
  }

  static async open(): Promise<boolean> {
    const stage = PcHostDemo.stage;
    if (!stage || !PcHostDemo.mayOpen() || PcHostWindow.pending) return false;
    const generation = PcHostWindow.generation;
    const current = (): boolean => PcHostWindow.generation === generation && PcHostDemo.mayOpen();
    PcHostWindow.pending = true;
    let child: window.Window | undefined;
    try {
      try { child = window.findWindow(HOST_EDITOR); } catch (_) {}
      if (child) {
        await child.showWindow();
        return current();
      }
      const ui = stage.getMainWindowSync().getUIContext();
      const screen = display.getDefaultDisplaySync();
      const w = Math.min(screen.width - 80, Math.round(ui.vp2px(648)));
      const h = Math.min(screen.height - 80, Math.round(ui.vp2px(452)));
      child = await stage.createSubWindowWithOptions(HOST_EDITOR, {
        title: '芝麻远控 · 键鼠演示', decorEnabled: true
      });
      await child.resize(w, h);
      await child.moveWindowTo(Math.floor((screen.width - w) / 2), Math.floor((screen.height - h) / 2));
      if (current()) await child.loadContent('pages/PcHostEditor');
      if (current()) await child.showWindow();
      if (current()) return true;
    } catch (_) {}
    finally { PcHostWindow.pending = false; }
    try { if (child) await child.destroyWindow(); } catch (_) {}
    return false;
  }
}
