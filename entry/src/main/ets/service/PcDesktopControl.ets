import { display, window } from '@kit.ArkUI';
import { power, screenLock } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import native from 'libsesame_lan_host.so';
import { PcHostDemo } from './PcHostDemo';

interface LocalPanel {
  left: number;
  top: number;
  right: number;
  bottom: number;
  displayId: number;
  screenWidth: number;
  screenHeight: number;
  focused: boolean;
}

// Window and timer callbacks can run on the raw controller, outside ArkUI's
// observable proxy. Publish a fresh, immutable-by-convention UI snapshot.
export interface PcDesktopView {
  enabled: boolean;
  pending: boolean;
  ready: boolean;
  permissions: number;
  note: string;
}

export class PcDesktopControl {
  readonly mode: number = native.desktopMode();
  permissions: number = 0;
  pending: boolean = false;
  ready: boolean = false;
  enabled: boolean = false;
  note: string = '';
  private target?: window.Window;
  private panel?: LocalPanel;
  private movedAway: boolean = false;
  private authorizing: boolean = false;
  private confirmAfter: number = 0;
  clipboardCurrent?: () => boolean;
  private pump: number = -1;
  private generation: number = 0;
  private hiddenId: number = 0;
  private hidingSince: number = 0;
  private restoredBy: number = 0;
  private minimizeDone: boolean = false;
  private managed: boolean = false;
  private monitoring: boolean = false;
  private checkId: number = 0;
  preferDock: boolean = false;

  // Only a minimize initiated by this specific local confirmation can keep
  // the stream. A normal background transition still terminates it.
  keepDuringHide(): boolean {
    return this.hiddenId > 0 || (!PcHostDemo.mayOpen() && Date.now() < this.restoredBy);
  }

  stopMonitoring(): void {
    ++this.checkId;
    this.monitoring = false;
  }

  private async checkScreen(): Promise<void> {
    if (this.monitoring) return;
    this.monitoring = true;
    const id = ++this.checkId;
    const start = Date.now();
    let active = false;
    try {
      active = power.isActive() && (await screenLock.isScreenLocked()) === false && power.isActive();
    } catch (_) { /* Unknown is not proof of an unlocked screen. */ }
    if (this.checkId !== id) return;
    this.monitoring = false;
    if (Date.now() - start > 500 || Date.now() < start) active = false;
    if (!active) this.cancel(52, '未能确认屏幕处于已解锁状态。', false);
    native.desktopPresence(active);
  }

  // The user has already minimized this exact window and explicitly opted
  // into the current standby lease. A normal fixed-ID login cannot use it.
  beginTrusted(w: window.Window, id: number): boolean {
    const s = native.status();
    if (this.mode !== 2 || this.enabled || this.pending || id <= 0 || native.desktopPermissions() !== 3 ||
      s.access !== 3 || s.trustCheck !== 5 || s.admission !== 5 || s.viewOnly || s.files ||
      s.state !== 5 || s.frames < 1 || w.isWindowShowing() || w.isFocused() ||
      PcHostDemo.stage?.getMainWindowSync().getWindowProperties().id !== id) return false;
    this.target = w;
    this.managed = true;
    this.pending = true;
    this.hiddenId = id;
    this.minimizeDone = true;
    const p = this.hiddenPanel();
    if (p && native.inputRequest() === 0 && native.inputAuthorization() === 2 && this.enable(p)) return true;
    this.cancel(54, '', false);
    return false;
  }

  private windowEvent?: (event: window.WindowEventType) => void;
  private rectChanged?: (event: window.RectChangeOptions) => void;

  view(): PcDesktopView {
    return { enabled: this.enabled, pending: this.pending, ready: this.ready,
      permissions: this.permissions, note: this.note };
  }

  private onWindowEvent(e: window.WindowEventType): void {
    if (this.hiddenId && e !== window.WindowEventType.WINDOW_DESTROYED) {
      if (e === window.WindowEventType.WINDOW_SHOWN || e === window.WindowEventType.WINDOW_ACTIVE) {
        this.cancel(52, '本机已接管，远端仅可观看。', false);
      }
      return;
    }
    if (e === window.WindowEventType.WINDOW_HIDDEN || e === window.WindowEventType.WINDOW_DESTROYED) {
      this.cancel(52, '控制窗口已隐藏。');
    } else if (this.enabled && e === window.WindowEventType.WINDOW_INACTIVE) {
      this.movedAway = true;
    } else if (this.movedAway && e === window.WindowEventType.WINDOW_ACTIVE) {
      this.cancel(52, '本机已接管，远端仅可观看。');
    }
  }

  private geometry(): LocalPanel | undefined {
    try {
      const target = this.target;
      if (!target || !PcHostDemo.mayOpen() || !target.isWindowShowing()) return undefined;
      const props = target.getWindowProperties();
      const screen = display.getDefaultDisplaySync();
      if (props.displayId !== screen.id) return undefined;
      const r = props.windowRect;
      const l = Math.max(r.left - 8, 0);
      const t = Math.max(r.top - 8, 0);
      const right = Math.min(r.left + r.width + 8, screen.width);
      const bottom = Math.min(r.top + r.height + 8, screen.height);
      if (right - l < 160 || bottom - t < 100 ||
        Math.max(l, t, screen.width - right, screen.height - bottom) < 100) return undefined;
      return { left: l, top: t, right: right, bottom: bottom, displayId: screen.id,
        screenWidth: screen.width, screenHeight: screen.height, focused: target.isFocused() };
    } catch (_) { return undefined; }
  }

  refresh(streaming: boolean): void {
    if (this.mode === 0) return;
    if (this.mode === 2) this.permissions = native.desktopPermissions();
    if (!streaming) {
      this.stopMonitoring();
      this.cancel(54);
      return;
    }
    if (PcHostDemo.mayOpen()) this.restoredBy = 0;
    this.checkScreen();
    if (this.pending) {
      const status = native.inputAuthorization();
      if (status < 0 || (this.authorizing && status === 0) || (this.confirmAfter > 0 && status !== 2)) {
        this.cancel(54, '系统未授权或本次确认已超时。');
        return;
      }
      if (status === 1) this.authorizing = true;
      // The two local actions can occupy the same pixel. A double click on
      // Request must not also confirm control, especially with a manual ACL.
      if (status === 2 && !this.confirmAfter) this.confirmAfter = Date.now() + 600;
      this.ready = !this.hiddenId && status === 2 && Date.now() >= this.confirmAfter;
      if (this.hiddenId) this.finishMinimize();
    }
    if (this.enabled && !native.inputStatus().enabled) {
      if (this.hiddenId) {
        this.failMinimize(5);
      } else {
        this.cancel(54, '本次控制已结束，继续操作需本机重新确认。');
      }
    }
  }

  request(): void {
    if (!this.mode || this.pending || this.enabled || !PcHostDemo.mayOpen()) return;
    const status = native.status();
    if (status.state !== 5 || status.frames < 1) return;
    if (this.mode === 2 && native.desktopPermissions() !== 3) {
      this.note = '请先在鸿蒙系统设置中为芝麻远控开启屏幕录制和设备控制权限。';
      return;
    }
    this.pending = true;
    this.note = '';
    try {
      this.target = PcHostDemo.stage?.getMainWindowSync();
      if (!this.target || !this.target.isWindowShowing() || !this.target.isFocused() ||
        this.target.getWindowProperties().displayId !== display.getDefaultDisplaySync().id) {
        this.cancel(53, '请将芝麻远控缩为主屏上的普通窗口，并与要操作的应用并排。');
        return;
      }
      const generation = ++this.generation;
      this.windowEvent = (e: window.WindowEventType): void => {
        if (generation === this.generation) this.onWindowEvent(e);
      };
      this.rectChanged = (_event: window.RectChangeOptions): void => {
        if (generation === this.generation && !this.hiddenId) this.cancel(53, '控制窗口位置已变化，请重新授权。');
      };
      this.target.on('windowEvent', this.windowEvent);
      this.target.on('windowRectChange', this.rectChanged);
      if (native.inputRequest() !== 0) {
        this.cancel(54, '未能获得系统键鼠授权，请检查本机权限。');
        return;
      }
      this.refresh(true);
    } catch (_) { this.cancel(54, '无法确认控制窗口状态。'); }
  }

  async confirmMinimized(): Promise<void> {
    if (!this.pending || !this.ready || this.hiddenId || this.preferDock) return;
    const target = this.target;
    const generation = this.generation;
    try {
      if (!target || !PcHostDemo.mayOpen() || !target.isFocused() || !target.isWindowShowing() ||
        native.status().state !== 5 || native.inputAuthorization() !== 2) {
        this.cancel(53, '主屏、焦点或权限已变化，请重新授权。');
        return;
      }
      const props = target.getWindowProperties();
      if (!(props.id > 0) || props.displayId !== display.getDefaultDisplaySync().id) {
        this.cancel(53, '请将芝麻远控移到主屏后重试。');
        return;
      }
      this.hiddenId = props.id;
      this.hidingSince = Date.now();
      this.ready = false;
      // The desktop sink is still closed. Never buffer input during the animation.
      await target.minimize();
      if (generation === this.generation) this.minimizeDone = true;
    } catch (_) {
      if (generation === this.generation) this.failMinimize(1);
    }
  }

  private hiddenPanel(): LocalPanel | undefined {
    try {
      const w = this.target;
      if (!w || !this.minimizeDone || w.isWindowShowing() || w.isFocused() ||
        w.getWindowStatus() !== window.WindowStatusType.MINIMIZE) return undefined;
      const props = w.getWindowProperties();
      const d = display.getDefaultDisplaySync();
      if (props.id !== this.hiddenId || props.displayId !== d.id || !power.isActive()) return undefined;
      return { left: 0, top: 0, right: 0, bottom: 0, displayId: d.id,
        screenWidth: d.width, screenHeight: d.height, focused: false };
    } catch (_) { return undefined; }
  }

  private failMinimize(reason: number): void {
    this.preferDock = true;
    hilog.info(0x3331, 'SesameLanHost', 'stage=desktop_minimize_failed reason=%{public}d', reason);
    this.cancel(53, '未能保持最小化控制。请重新申请，改用右侧小窗。');
  }

  private finishMinimize(): void {
    const elapsed = Date.now() - this.hidingSince;
    if (elapsed < 0 || elapsed > 2200) {
      this.failMinimize(this.minimizeDone ? 3 : 2);
      return;
    }
    if (elapsed < 350 || !this.minimizeDone) return;
    const panel = this.hiddenPanel();
    if (!panel) return;
    if (native.status().state !== 5 || native.inputAuthorization() !== 2) {
      this.cancel(54, '系统控制权限已失效。');
    } else if (!this.enable(panel)) {
      this.failMinimize(4);
    }
  }

  confirm(): void {
    if (!this.pending || !this.ready) return;
    const p = this.geometry();
    if (!p || !p.focused || native.status().state !== 5 || native.inputAuthorization() !== 2 ||
      !this.enable(p)) {
      this.cancel(53, '主屏、焦点或权限已变化，请重新授权。');
    }
  }

  private enable(p: LocalPanel): boolean {
    if (!native.desktopEnable(p.left, p.top, p.right, p.bottom, p.displayId, p.screenWidth, p.screenHeight,
      this.hiddenId)) return false;
    this.panel = p;
    this.pending = false;
    this.ready = false;
    this.enabled = true;
    const generation = this.generation;
    this.pump = setInterval(() => {
      if (generation === this.generation && this.enabled) this.forward();
    }, 16);
    return true;
  }

  private forward(): void {
    const p = this.hiddenId ? this.hiddenPanel() : this.geometry();
    const old = this.panel;
    if (!old || !p || old.displayId !== p.displayId || old.screenWidth !== p.screenWidth ||
      old.screenHeight !== p.screenHeight || old.left !== p.left ||
      old.top !== p.top || old.right !== p.right || old.bottom !== p.bottom) {
      this.cancel(53, '控制窗口已变化。');
      return;
    }
    if (!p.focused) this.movedAway = true;
    if (this.movedAway && p.focused) {
      this.cancel(52, '本机已接管，远端仅可观看。');
      return;
    }
    native.desktopPump(p.focused, this.clipboardCurrent?.() ?? false);
  }

  cancel(reason: number, note: string = '', restore: boolean = true): void {
    if (!this.pending && !this.enabled) return;
    ++this.generation;
    clearInterval(this.pump);
    this.pump = -1;
    this.enabled = false;
    this.pending = false;
    this.ready = false;
    this.movedAway = false;
    this.authorizing = false;
    this.confirmAfter = 0;
    this.panel = undefined;
    native.inputDisable(reason);
    try { if (this.windowEvent) this.target?.off('windowEvent', this.windowEvent); } catch (_) {}
    try { if (this.rectChanged) this.target?.off('windowRectChange', this.rectChanged); } catch (_) {}
    this.windowEvent = undefined;
    this.rectChanged = undefined;
    if (this.hiddenId) {
      this.restoredBy = this.managed ? 0 : Date.now() + 1300;
      const w = this.target;
      this.hiddenId = 0;
      this.minimizeDone = false;
      try {
        if (!this.managed && w && restore && !w.isWindowShowing() && power.isActive()) {
          w.restore().catch(() => {});
        }
      } catch (_) { /* Without a visible host the page will end sharing. */ }
    }
    this.managed = false;
    this.target = undefined;
    this.note = note;
  }
}
