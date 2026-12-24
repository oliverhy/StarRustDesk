import { common } from '@kit.AbilityKit';
import { display, window } from '@kit.ArkUI';
import { power, screenLock } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import native from 'libsesame_lan_host.so';
import { PcHostBackground } from './PcHostBackground';
import { PcHostDemo } from './PcHostDemo';
import { PcDesktopControl } from './PcDesktopControl';
import { pcHostRetryDelay, pcHostTrustHint, privatePcAddress, validHostPair } from '../model/PcHostPolicy';
import { ConnectionStatus } from '../model/ConnectionModel';
import { RustDeskNapi } from './RustDeskNapi';

export interface StandbyConfig {
  server: string;
  pin: string;
  id: string;
  local: string;
  controller: string;
  internet?: boolean;
  relay?: string;
  automatic?: boolean;
  // Present only for an already authenticated foreground session. Never re-arm it here.
  visitEpoch?: number;
}

// One revocable lease: either an explicitly started background listener or
// a single verified visit. No unattended pairing or re-grant on restore.
export class PcHostStandby {
  private readonly task: PcHostBackground = new PcHostBackground();
  private generation: number = 0;
  private win?: window.Window;
  private winId: number = 0;
  private screen: number = -1;
  private config?: StandbyConfig;
  private listener?: (e: window.WindowEventType) => void;
  private owner?: PcDesktopControl;
  private done?: (note: string, resumeForeground: boolean) => void;
  private deadline: number = 0;
  private hidden: boolean = false;
  private hideObserved: boolean = false;
  private windowReason: number = 0;
  private settlingUntil: number = 0;
  private lastCheck: number = 0;
  private checking: boolean = false;
  private renewal: number = 0;
  private started: boolean = false;
  private sharing: boolean = false;
  private granted: boolean = false;
  private retries: number = 0;
  private next: number = 0;
  private lastTrustFailure: number = 0;

  private fail(reason: number, note: string): void {
    hilog.info(0x3331, 'SesameLanHost', 'stage=standby_blocked reason=%{public}d', reason);
    this.stop(note);
  }

  active(): boolean { return this.config !== undefined; }

  private eligible(c: StandbyConfig): boolean {
    const st = RustDeskNapi.getConnectionStatus();
    return native.desktopMode() === 2 && native.desktopPermissions() === 3 &&
      (st === ConnectionStatus.DISCONNECTED || st === ConnectionStatus.FAILED) &&
      c.server.length > 0 && c.pin.length > 0 &&
      c.server === RustDeskNapi.getOption('custom-rendezvous-server').trim() &&
      c.pin === RustDeskNapi.getOption('key').trim() &&
      (!c.internet || c.relay === RustDeskNapi.getOption('relay-server').trim()) &&
      (c.automatic ? (c.internet === true && !c.controller && privatePcAddress(c.local)) :
        validHostPair(c.local, c.controller, c.internet === true));
  }

  private concealed(): boolean {
    const w = this.win;
    if (!w) return false;
    // A PC ability can remain in foreground while its own window is minimized.
    // Require an actual hide event or background transition AND verify the
    // live window here and in the native monitor; loss of focus alone is not consent.
    const p = w.getWindowProperties();
    const reason = w.isWindowShowing() ? 31 : w.isFocused() ? 32 :
      w.getWindowStatus() !== window.WindowStatusType.MINIMIZE ? 33 :
      p.id !== this.winId || PcHostDemo.stage?.getMainWindowSync().getWindowProperties().id !== this.winId ? 34 :
      p.displayId !== this.screen || this.screen !== display.getDefaultDisplaySync().id ? 35 :
      !this.hideObserved && PcHostDemo.mayOpen() ? 36 : 0;
    if (reason !== this.windowReason) {
      this.windowReason = reason;
      hilog.info(0x3331, 'SesameLanHost', 'stage=standby_window reason=%{public}d', reason);
    }
    return reason === 0;
  }

  async start(context: common.UIAbilityContext, config: StandbyConfig, owner: PcDesktopControl,
    done: (note: string, resumeForeground: boolean) => void): Promise<void> {
    if (this.active()) return;
    const token = ++this.generation;
    this.config = config;
    this.done = done;
    this.owner = owner;
    this.deadline = Date.now() + 10000;
    try {
      const w = PcHostDemo.stage?.getMainWindowSync();
      if (!w || !w.isFocused() || !w.isWindowShowing() || !PcHostDemo.mayOpen() || !this.eligible(config) ||
        !this.enrolled(config)) {
        this.fail(1, '请先核对服务器、主控地址、可信设备和系统权限。');
        return;
      }
      this.win = w;
      const props = w.getWindowProperties();
      this.winId = props.id;
      this.screen = props.displayId ?? -1;
      if (this.screen < 0) {
        this.fail(2, '未识别本机主屏，未启动后台接入。');
        return;
      }
      const acquired = await this.task.acquire(context, () => {
        if (this.generation === token) this.fail(3, '系统已停止或暂停后台任务，已下线。');
      });
      if (token !== this.generation) return;
      const unlocked = acquired && await screenLock.isScreenLocked() === false;
      if (token !== this.generation) return;
      if (!unlocked || !power.isActive() || !this.eligible(config) || this.winId <= 0 ||
        !w.isFocused() || !w.isWindowShowing() || !PcHostDemo.mayOpen() ||
        this.screen !== display.getDefaultDisplaySync().id || !this.enrolled(config)) {
        this.fail(4, '无法启动后台任务或窗口、屏幕状态已变化。');
        return;
      }
      this.listener = (e: window.WindowEventType): void => {
        if (token !== this.generation) return;
        if (e === window.WindowEventType.WINDOW_HIDDEN) this.hideObserved = true;
        if (e === window.WindowEventType.WINDOW_DESTROYED || e === window.WindowEventType.WINDOW_SHOWN ||
            e === window.WindowEventType.WINDOW_ACTIVE) this.fail(5, '本机已接管，后台控制已关闭。');
      };
      w.on('windowEvent', this.listener);
      hilog.info(0x3331, 'SesameLanHost', 'stage=standby_task_ready');
      this.settlingUntil = Date.now() + 400;
      await w.minimize();
      if (token !== this.generation) return;
      this.deadline = Date.now() + 2500;
      this.hidden = true;
      hilog.info(0x3331, 'SesameLanHost', 'stage=standby_minimized');
    } catch (_) {
      if (token === this.generation) this.fail(6, '未能安全启动后台接入。');
    }
  }

  private enrolled(c: StandbyConfig): boolean {
    if (c.visitEpoch !== undefined) {
      const s = native.status();
      return c.automatic === true && c.visitEpoch > 0 && s.epoch === c.visitEpoch &&
        s.state === 2 && !s.files && s.admission === 5 && s.trustCheck === 5 && s.access === 3;
    }
    const value = native.fixed(0, c.server, c.pin, '', '', '');
    const policy = native.fixed(8, c.server, c.pin, '', '', '');
    return value > 0 && value % 10 === 1 && Math.floor(value / 10).toString() === c.id &&
      policy >= 64 && policy < 128 && (policy & 3) !== 2;
  }

  tick(): void {
    if (!this.config) return;
    const now = Date.now();
    try {
      if (this.lastCheck === 0) {
        if (now > this.deadline) {
          this.fail(!this.hidden ? 7 : this.checking ? 37 : 38, '后台启动超时，未保持在线。');
          return;
        }
        if (!this.hidden || now < this.settlingUntil || !this.concealed() || !this.active()) return;
      } else if (now < this.lastCheck || now - this.lastCheck > 900 || !this.concealed()) {
        this.fail(8, '监测超时或本机已接管，已下线。');
        return;
      }
      if (!power.isActive() || native.desktopPermissions() !== 3) {
        this.fail(9, '屏幕或系统权限已变化，已下线。');
        return;
      }
      if (!this.checking) this.inspect(this.generation);
    } catch (_) { this.fail(10, '无法确认窗口状态，已下线。'); }
  }

  private async inspect(token: number): Promise<void> {
    const c = this.config;
    if (!c || !this.owner) return;
    this.checking = true;
    const now = Date.now();
    try {
      const before = native.status();
      const verify = now >= this.renewal || (!this.started && now >= this.next) ||
        before.state === 2 || (before.state === 5 && !before.viewOnly && !this.granted);
      const running = !verify || await this.task.valid();
      if (token !== this.generation) return;
      const unlocked = running && await screenLock.isScreenLocked() === false;
      if (token !== this.generation) return;
      const checked = Date.now();
      if (!unlocked || !power.isActive() || !this.concealed() || checked < now || checked - now > 500 ||
          !this.eligible(c)) {
        const code = !running ? 21 : !unlocked ? 22 : !power.isActive() ? 23 :
          !this.concealed() ? 24 : checked < now || checked - now > 500 ? 25 : 26;
        this.fail(code, '系统任务、权限、服务器或屏幕状态已变化，已下线。');
        return;
      }
      if (verify) this.renewal = now + 2000;
      if (!this.lastCheck) {
        hilog.info(0x3331, 'SesameLanHost', 'stage=standby_verified reason=%{public}d', PcHostDemo.mayOpen() ? 1 : 0);
      }
      this.lastCheck = checked;
      if (!this.started) {
        if (checked < this.next) return;
        if (c.visitEpoch !== undefined) {
          if (!this.enrolled(c) || !native.adoptTrusted(c.visitEpoch, this.winId)) {
            this.fail(19, '本次可信连接已变化，未开启控制。');
            return;
          }
          this.started = true;
          return;
        }
        const result = this.enrolled(c) ? native.fixed(c.automatic ? 31 : 5, c.server, c.pin, '', c.local, c.controller,
          this.winId, c.internet === true, c.relay ?? '') : -6;
        if (result !== 1) {
          hilog.info(0x3331, 'SesameLanHost', 'stage=standby_registration_refused reason=%{public}d',
            result <= 0 && result >= -6 ? result : -7);
          this.fail(12, '可信记录已失效或启动失败，请返回固定 ID 页检查。');
          return;
        }
        this.started = true;
        hilog.info(0x3331, 'SesameLanHost', 'stage=standby_armed');
        return;
      }
      native.desktopPresence(true);
      const s = native.status();
      if (c.visitEpoch !== undefined && s.epoch !== c.visitEpoch) {
        this.fail(20, '可信会话已更换，本次控制已停止。');
        return;
      }
      if (s.state === 1 && c.visitEpoch === undefined) return;
      if (s.state >= 6) {
        if (s.reason === 65) {
          this.lastTrustFailure = s.trustCheck ?? 0;
          RustDeskNapi.appendDiagnosticLog('pc-host',
            'stage=standby_denied reason=65 check=' + this.lastTrustFailure);
        }
        const connected = this.sharing && (this.granted || s.viewOnly === 1) && s.access === 3 && s.frames > 0;
        if (c.visitEpoch !== undefined) {
          const ended = connected && (s.state === 6 || (s.state === 7 && s.reason === 13));
          this.stop('本次可信设备连接已结束。', true, ended);
          return;
        }
        const delay = !this.sharing && !this.granted && s.state === 7 && !s.frames ?
          pcHostRetryDelay(s.reason, this.retries) : 0;
        this.owner.cancel(54, '', false);
        this.started = false;
        this.sharing = false;
        this.granted = false;
        if (connected && (s.state === 6 || (s.state === 7 && s.reason === 13))) {
          this.retries = 0;
          this.next = checked + 2500;
          hilog.info(0x3331, 'SesameLanHost', 'stage=standby_return_wait');
        } else if (delay > 0) {
          this.next = checked + delay;
          this.retries = Math.min(4, this.retries + 1);
          hilog.info(0x3331, 'SesameLanHost', 'stage=standby_wait_retry reason=%{public}d delay_ms=%{public}d',
            s.reason, delay);
        } else {
          this.fail(13, s.reason === 65 ? '主控未通过可信验证，请使用固定 ID 重新配对。' :
            '本次后台接入已结束。继续使用需在本机重新开启。');
        }
        return;
      }
      if (s.access !== 3 || s.trustCheck !== 5 || s.admission !== 5 || s.files || s.state < 2) {
        this.fail(14, '主控未通过可信验证，已下线。');
        return;
      }
      this.lastTrustFailure = 0;
      if (s.state === 2 && !this.sharing && before.state === 2) {
        this.sharing = true;
        if (native.allowShare() !== 0) this.fail(15, '无法共享主屏，已下线。');
      } else if (s.state === 5 && s.frames > 0 && this.sharing && !s.viewOnly && !this.granted && before.state === 5) {
        if (!this.win || !this.owner.beginTrusted(this.win, this.winId)) {
          this.fail(16, '无法启用已授权的键鼠控制，已停止共享。');
          return;
        }
        this.granted = true;
      } else if (this.granted && (!this.owner.enabled || !native.inputStatus().enabled)) {
        this.fail(17, '键鼠授权已失效，已停止共享。');
      }
    } catch (_) {
      if (token === this.generation) this.fail(18, '无法确认安全状态，已下线。');
    } finally {
      if (token === this.generation) this.checking = false;
    }
  }

  stop(note: string = '', restore: boolean = true, resumeForeground: boolean = false): void {
    if (!this.active()) return;
    ++this.generation;
    const w = this.win;
    const done = this.done;
    const visit = this.config?.visitEpoch;
    this.config = undefined;
    this.done = undefined;
    this.owner?.cancel(51, '', false);
    if (visit === undefined ? this.started : native.status().epoch === visit) native.stop();
    this.task.close();
    if (w && this.listener) {
      try { w.off('windowEvent', this.listener); } catch (_) {}
    }
    this.listener = undefined;
    this.owner = undefined;
    this.win = undefined;
    this.winId = 0;
    this.screen = -1;
    this.hidden = false;
    this.hideObserved = false;
    this.windowReason = 0;
    this.settlingUntil = 0;
    this.lastCheck = 0;
    this.renewal = 0;
    this.checking = false;
    this.deadline = 0;
    this.started = false;
    this.sharing = false;
    this.granted = false;
    this.retries = 0;
    this.next = 0;
    const hint = pcHostTrustHint(this.lastTrustFailure);
    this.lastTrustFailure = 0;
    if (hint && note) note += ' 上次后台连接被拒绝：' + hint;
    try {
      if (restore && w && !w.isWindowShowing() && power.isActive()) w.restore().catch(() => {});
    } catch (_) {}
    hilog.info(0x3331, 'SesameLanHost', 'stage=standby_offline');
    done?.(note, resumeForeground && visit !== undefined);
  }
}
