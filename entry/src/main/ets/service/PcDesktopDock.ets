import { display, window } from '@kit.ArkUI';

function sameRect(a: window.Rect, b: window.Rect): boolean {
  return a.left === b.left && a.top === b.top && a.width === b.width && a.height === b.height;
}

// Fallback: move our actual main window. Never pretend a large window has a
// smaller hit region. Use physical pixels throughout, including window limits.
export class PcDesktopDock {
  private main?: window.Window;
  private before?: window.WindowProperties;
  private parked?: window.Rect;

  matches(): boolean {
    try {
      const main = this.main;
      if (!main || !this.before || !this.parked ||
        main.getWindowStatus() !== window.WindowStatusType.FLOATING) return false;
      const current = main.getWindowProperties();
      return current.displayId === this.before.displayId && current.id === this.before.id &&
        sameRect(current.windowRect, this.parked);
    } catch (_) { return false; }
  }

  async park(main: window.Window, allowed: () => boolean): Promise<boolean> {
    if (this.main) return false;
    try {
      const screen = display.getDefaultDisplaySync();
      const before = main.getWindowProperties();
      if (before.displayId !== screen.id || main.getWindowStatus() !== window.WindowStatusType.FLOATING) return false;
      const area = await screen.getAvailableArea();
      const limits = main.getWindowLimits();
      const gap = Math.ceil(10 * screen.densityPixels);
      const width = Math.max(limits.minWidth ?? 0, Math.ceil(382 * screen.densityPixels));
      const height = Math.max(limits.minHeight ?? 0, Math.ceil(268 * screen.densityPixels));
      if (!allowed() || !main.isFocused() || !sameRect(before.windowRect, main.getWindowProperties().windowRect) ||
        width + 2 * gap > area.width / 2 || height + 2 * gap > area.height) return false;
      this.main = main;
      this.before = before;
      await main.resize(width, height);
      const resized = main.getWindowProperties();
      this.parked = resized.windowRect;
      if (!allowed() || !this.matches() || this.parked.height + 2 * gap > area.height) return false;
      const left = area.left + area.width - gap - this.parked.width;
      if (left - 8 <= screen.width / 2) return false;
      await main.moveWindowTo(left, area.top + gap);
      await new Promise<void>(resolve => { setTimeout(resolve, 240); });
      const r = main.getWindowProperties().windowRect;
      this.parked = r;
      return allowed() && this.matches() && main.isFocused() && main.isWindowShowing() &&
        r.left - 8 > screen.width / 2 && r.top >= area.top && r.left + r.width <= area.left + area.width &&
        r.top + r.height <= area.top + area.height;
    } catch (_) { return false; }
  }

  async restore(): Promise<void> {
    const main = this.main;
    const before = this.before;
    const shouldRestore = this.matches();
    this.main = undefined;
    this.before = undefined;
    this.parked = undefined;
    if (!main || !before || !shouldRestore) return; // preserve a manual move or display change
    try {
      const r = before.windowRect;
      await main.resize(r.width, r.height);
      if (main.getWindowProperties().displayId === before.displayId &&
        main.getWindowStatus() === window.WindowStatusType.FLOATING) await main.moveWindowTo(r.left, r.top);
    } catch (_) { /* The user may have closed the window. */ }
  }
}
