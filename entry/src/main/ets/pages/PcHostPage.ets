import { connection } from '@kit.NetworkKit';
import { curves } from '@kit.ArkUI';
import { ConnectionPage } from './ConnectionPage';
import { SettingsPage } from './SettingsPage';
import { desk, DeskButton, DeskIcon } from '../widget/PcDeskControls';
import { RELEASE_NOTES_SHOWN_OPTION, RELEASE_NOTES_SHOWN_ID, ReleaseNotesDialog } from '../widget/ReleaseNotesDialog';
import { common } from '@kit.AbilityKit';
import { PcHostFiles } from '../service/PcHostFiles';
import { PcHostClipboard } from '../service/PcHostClipboard';
import { PcHostStandby } from '../service/PcHostStandby';
import { PcHostTakeover } from '../service/PcHostTakeover';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { power, screenLock } from '@kit.BasicServicesKit';
import native, { TrialStatus } from 'libsesame_lan_host.so';
import { SettingsAction, SettingsIcon } from '../widget/SettingsControls';
import { settingsPalette } from '../theme/SettingsSkin';
import { PcHostDemo } from '../service/PcHostDemo';
import { PcDesktopControl, PcDesktopView } from '../service/PcDesktopControl';
import { PcDesktopDock } from '../service/PcDesktopDock';
import { PcHostWindow } from '../service/PcHostWindow';
import { pcHostReason, pcHostState, pcHostRetryDelay, pcHostTrustHint, privatePcAddress, validHostPair, routeLabel } from '../model/PcHostPolicy';
import { ConnectionStatus } from '../model/ConnectionModel';
import { RustDeskNapi } from '../service/RustDeskNapi';

const HOST_PORT: number = 42116;

@Entry
@Component
struct PcHostPage {
  @StorageLink('isDarkMode') dark: boolean = false;
  @State local: string = '';
  @State peer: string = '';
  @State trial: TrialStatus = {
    state: 0, progress: 0, reason: 0, nativeError: 0, frames: 0, width: 0, height: 0, id: '', code: '', publicKey: '', access: 0
  };
  @State private hostEnabled: boolean = false;
  @State private fixedMode: boolean = false;
  @State private internet: boolean = false;
  @State private history: string[] = [];
  private relay: string = '';
  @State private fixedId: string = '';
  @State private enrolled: boolean = false;
  @State private serverStamp: string = '';
  @State private editing: boolean = false;
  @State private password: string = '';
  @State private repeated: string = '';
  private server: string = '';
  private pin: string = '';
  @State controlling: boolean = false;
  private readonly desktop: PcDesktopControl = new PcDesktopControl();
  private readonly standby: PcHostStandby = new PcHostStandby();
  private readonly pcHome: boolean = PcHostDemo.desktopHome && this.desktop.mode === 2;
  @State private panel: string = 'home';
  @StorageLink('appForegroundEpoch') @Watch('homeResumed') private foregroundEpoch: number = 0;
  private homeResumed(): void {
    if (this.pcHome && this.pageVisible) this.syncHome();
  }
  @State private settingsCategory: string = 'home';
  @State private pageVisible: boolean = true;
  @State private deskWidth: number = 1000;
  @State private outboundWatch: boolean = false;
  @State private outboundRelay: boolean = false;
  @State private popup: string = '';
  @State private permanent: boolean = false;
  @State private lanOnly: boolean = false;
  @State private otpLength: number = 8;
  @State private admissionMode: number = 0;
  @State private limitIndex: number = 0;
  @State private resumeWaiting: boolean = false;
  @State private trustedControl: boolean = false;
  @State private trustedVisit: boolean = false;
  @State private retryAt: number = 0;
  private readonly modes: string[] = ['密码并确认', '仅密码', '仅手动确认', '密码或确认'];
  private readonly limits: string[] = ['不限时', '10 分钟', '30 分钟', '1 小时', '2 小时', '4 小时'];
  private restoreChecked: boolean = false;
  private waitOnReturn: boolean = false;
  @State private restarting: boolean = false;
  private restoreDeferrals: number = 0;
  private retryProfile: number = -1;
  private retryCount: number = 0;
  private localStop: boolean = false;
  @State private slots: number[] = [];
  @State private issued: number[] = [];
  private profileVersion: number = 0;
  private dialogVersion: number = -1;
  private promptGeneration: number = 0;
  @State private grants: number = 0;
  @State private elapsed: string = '';
  @State private configured: boolean = false;
  @State private removeIndex: number = -1;
  private started: number = 0;
  private attemptControl: boolean = false;
  private readonly hostFiles = new PcHostFiles();
  @State private selectedFiles: string[] = [];
  @State private inboxNames: string[] = [];
  @State private inboxRemove: string = '';
  @State private allowIncoming: boolean = false;
  @State private picking: boolean = false;
  @State private fileBusy: boolean = false;
  @State private fileNote: string = '';
  private inboxGeneration: number = 0;
  private readonly clipboard = new PcHostClipboard();
  @State private channels: number = 0;
  private readonly titles: string[] = ['身份验证', '系统权限', '可信设备', '连接记录', '文件收件箱'];
  private readonly sections: string[] = ['auth', 'permission', 'trust', 'log', 'files'];
  private readonly descriptions: string[] = ['设置临时协助和本人设备的验证方式', '分别管理主屏共享和键鼠授权',
    '仅限你本人使用的设备，信任有效期为 30 天', '查看最近的来访与接管状态', '仅本机可管理收到的文件'];
  private releaseDialog: CustomDialogController = new CustomDialogController({
    builder: ReleaseNotesDialog({ onClose: () => {
      RustDeskNapi.setOption(RELEASE_NOTES_SHOWN_OPTION, RELEASE_NOTES_SHOWN_ID);
    } }), autoCancel: false, customStyle: true
  });
  private readonly takeover: PcHostTakeover = new PcHostTakeover();
  @State private takeoverReady: boolean = false;
  @State private standbyPrompt: boolean = false;
  @State private online: boolean = false;
  private readyAt: number = 0;
  @State private desktopUi: PcDesktopView = this.desktop.view();
  private readonly dock: PcDesktopDock = new PcDesktopDock();
  @State private compact: boolean = false;
  @State private positioning: boolean = false;
  private ticket: number = 0;
  @State reveal: boolean = false;
  @State message: string = '';
  @State remaining: number = 0;
  private attached: boolean = false;
  private timer: number = -1;
  private deadline: number = 0;
  private hideAt: number = 0;
  private stopped: boolean = true;
  private suspended: boolean = false;
  private readonly dispose = (): void => {
    this.clipboard.stop();
    this.resetFiles();
    this.channels = 0;
    this.dismiss();
    this.attached = false;
    this.hostEnabled = false;
    this.retryAt = 0;
    this.waitOnReturn = false;
    this.standbyPrompt = false;
    this.online = false;
    this.internet = false;
    this.history = [];
    this.peer = '';
    this.pin = '';
    this.relay = '';
    this.takeover.close();
    this.takeoverReady = false;
    this.standby.stop('', false);
    clearInterval(this.timer);
    this.desktop.stopMonitoring();
    this.desktop.cancel(54, '', false);
    ++this.ticket;
    if (this.compact) this.restoreDock();
    this.reveal = false;
    native.pageRemoved();
    PcHostWindow.close();
  };
  private readonly suspend = (): void => {
    if (this.pcHome) this.dismiss();
    if (!this.hostEnabled) return;
    this.clearPassword();
    this.standbyPrompt = false;
    if (this.standby.active() || this.desktop.keepDuringHide()) return;
    ++this.ticket;
    this.desktop.cancel(52);
    this.retryAt = 0;
    this.waitOnReturn = false;
    this.suspended = true;
    this.reveal = false;
    native.background();
    this.refresh();
  };

  aboutToAppear(): void {
    if (this.pcHome) {
      this.syncHome();
      this.restoreListener();
      if (RustDeskNapi.getOption(RELEASE_NOTES_SHOWN_OPTION) !== RELEASE_NOTES_SHOWN_ID) {
        setTimeout(() => {
          if (this.pageVisible && !this.hostEnabled && !this.popup && PcHostDemo.mayOpen()) this.releaseDialog.open();
        }, 280);
      }
      return;
    }
    this.attached = PcHostDemo.attach(this.dispose, this.suspend);
    if (!this.attached) {
      this.message = '仅支持鸿蒙 PC，且只能打开一个被控窗口。';
      return;
    }
  }

  private enableHost(enable: boolean): void {
    if (!this.attached || this.hostEnabled === enable) return;
    if (!enable) {
      this.retryAt = 0;
      this.waitOnReturn = false;
      this.hostEnabled = false;
      this.standbyPrompt = false;
      this.standby.stop('', false);
      this.stop();
      this.clearPassword();
      this.takeover.close();
      this.takeoverReady = false;
      this.desktop.stopMonitoring();
      clearInterval(this.timer);
      this.timer = -1;
      this.internet = false;
      this.peer = '';
      this.server = this.pin = this.relay = '';
      this.fixedId = this.serverStamp = '';
      this.enrolled = false;
      this.trustedControl = false;
      return;
    }
    if (!PcHostDemo.mayOpen()) return;
    this.hostEnabled = true;
    if (this.pcHome) this.desktop.clipboardCurrent = (): boolean => this.clipboard.current();
    this.fixedMode = this.desktop.mode !== 0;
    if (this.desktop.mode !== 0) {
      try {
        const main = PcHostDemo.stage?.getMainWindowSync();
        if (main) this.takeoverReady = this.takeover.watch(this.getUIContext().getHostContext() as common.UIAbilityContext,
          main, (reason: number) => { this.takeBack(reason); });
      } catch (_) { this.takeoverReady = false; }
      if (!this.takeoverReady) this.message = '接管监听不可用，已禁用桌面控制。请重新打开本页。';
    }
    this.refresh();
    this.timer = setInterval(() => { this.refresh(); }, 180);
    if (!this.pcHome || this.panel === 'manual') this.detectLocal();
    if (this.desktop.mode !== 0) this.loadProfile();
  }

  aboutToDisappear(): void { PcHostDemo.detach(this.dispose); }
  onPageShow(): void {
    this.pageVisible = true;
    this.takeBack(9);
    if (this.pcHome) {
      this.syncHome();
      this.restoreListener();
    }
  }

  private takeBack(reason: number): void {
    if (!this.attached || (!this.standby.active() && !this.desktop.keepDuringHide())) return;
    hilog.info(0x3331, 'SesameLanHost', 'stage=local_takeover reason=%{public}d', reason);
    if (this.standby.active()) {
      this.standby.stop('本机已接管，后台控制已关闭。');
    } else {
      this.desktop.cancel(52, '本机已接管，远端仅可观看。');
    }
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.dismiss();
    if (this.standby.active()) return;
    ++this.ticket;
    if (!this.desktop.keepDuringHide()) this.desktop.cancel(52);
  }
  onBackPress(): boolean {
    if (this.pcHome && this.popup) { this.dismiss(); return true; }
    if (this.pcHome && this.panel !== 'home') {
      if (this.panel === 'settings' && this.settingsCategory !== 'home') this.settingsCategory = 'home';
      else this.go('home');
      return true;
    }
    if (this.pcHome && this.hostEnabled) { this.closeListener(); return true; }
    if (!this.pcHome) PcHostDemo.detach(this.dispose);
    return false;
  }

  private async localAddress(): Promise<string> {
    try {
      const net = await connection.getDefaultNet();
      const props = await connection.getConnectionProperties(net);
      for (const link of props.linkAddresses) {
        if (privatePcAddress(link.address.address)) return link.address.address;
      }
    } catch (_) { /* Manual IPv4 entry is available on multi-NIC PCs. */ }
    return '';
  }

  private async detectLocal(): Promise<void> {
    const ticket = this.ticket;
    const local = await this.localAddress();
    if (ticket === this.ticket && this.hostEnabled && this.attached && !this.local) this.local = local;
  }

  private active(): boolean { return this.trial.state > 0 && this.trial.state < 6; }

  private clearPassword(): void {
    this.editing = false;
    this.password = '';
    this.repeated = '';
  }

  private sameServer(): boolean {
    return this.server.length > 0 && this.pin.length > 0 &&
      this.server === RustDeskNapi.getOption('custom-rendezvous-server').trim() &&
      this.pin === RustDeskNapi.getOption('key').trim() &&
      (!(this.internet || this.pcHome) || this.relay === RustDeskNapi.getOption('relay-server').trim());
  }

  // This stays local to the panel. Never log the server pin or a credential.
  private recordState(): string {
    return this.fixedId + ':' + this.otpLength + ':' + this.permanent + ':' + this.lanOnly +
      ':' + this.admissionMode + ':' + this.limitIndex + ':' + this.resumeWaiting + ':' + this.trustedControl +
      ':' + this.slots.join(',') + ':' + this.issued.join(',');
  }

  private loadProfile(): void {
    const same = this.sameServer();
    const before = this.recordState();
    this.server = RustDeskNapi.getOption('custom-rendezvous-server').trim();
    this.pin = RustDeskNapi.getOption('key').trim();
    this.relay = RustDeskNapi.getOption('relay-server').trim();
    const stamp = native.fixed(4, this.server, this.pin, '', '', '');
    this.serverStamp = stamp < 0 ? '' : stamp.toString(16).padStart(8, '0');
    const value = this.serverStamp ? native.fixed(0, this.server, this.pin, '', '', '') : 0;
    this.fixedId = value > 0 ? Math.floor(value / 10).toString() : '';
    this.enrolled = value > 0 && value % 10 === 1;
    if (this.pcHome) {
      this.configured = stamp >= 0 && value >= 0;
      const options = value > 0 ? native.fixed(7, this.server, this.pin, '', '', '') : 8;
      this.otpLength = options >= 0 ? options % 100 : 0;
      this.permanent = options >= 0 && Math.floor(options / 100) % 10 === 1;
      this.lanOnly = options >= 1000;
      const policy = value > 0 ? native.fixed(8, this.server, this.pin, '', '', '') : 0;
      const valid = policy >= 0 && policy < 128 && ((policy >> 2) & 7) < 6 &&
        (!(policy & 64) || (this.permanent && this.enrolled && (policy & 3) !== 2));
      this.configured = this.configured && valid && options >= 0;
      this.admissionMode = valid ? policy & 3 : 0;
      this.limitIndex = valid ? (policy >> 2) & 7 : 0;
      this.resumeWaiting = valid && (policy & 32) !== 0;
      this.trustedControl = valid && (policy & 64) !== 0;
      const slots: number[] = [];
      const issued: number[] = [];
      if (this.enrolled) {
        for (let i = 0; i < 5; ++i) {
          const slot = native.fixed(10 + i, this.server, this.pin, '', '', '');
          slots.push(Math.max(0, slot));
          issued.push(slot > 0 ? Math.max(0, native.fixed(15 + i, this.server, this.pin, '', '', '')) : 0);
        }
      }
      this.slots = slots;
      this.issued = issued;
      if (!same || before !== this.recordState()) {
        ++this.profileVersion;
        if (this.popup && this.dialogVersion >= 0) this.cancelChangedProfile();
      }
    }
    if (value < 0) this.message = '无法读取本机安全存储，未重置固定 ID。';
  }

  private updateProfile(action: number): void {
    if (!this.hostEnabled || !this.attached || !PcHostDemo.mayOpen() || this.active() || !this.sameServer() ||
      (action !== 1 && action !== 2)) return;
    if (action === 1 && (this.password !== this.repeated || !/^[!-~]{12,64}$/.test(this.password) ||
      !/[a-zA-Z]/.test(this.password) || !/[0-9]/.test(this.password))) {
      this.message = '请两次输入相同的 12–64 位密码，含英文字母和数字，不含空格。';
      return;
    }
    const result = native.fixed(action, this.server, this.pin, action === 1 ? this.password : '', '', '');
    this.clearPassword();
    this.message = result <= 0 ? '无法保存，请检查本机安全存储。' : '';
    this.loadProfile();
  }

  private async trustedShare(ticket: number): Promise<void> {
    try {
      if (await screenLock.isScreenLocked() !== false || !power.isActive() || ticket !== this.ticket ||
        !this.attached || !this.fixedMode || !this.sameServer() || !PcHostDemo.mayOpen() ||
        !PcHostDemo.stage?.getMainWindowSync().isFocused()) return;
      const status = native.status();
      if (status.state === 2 && status.access === 3) this.confirm();
    } catch (_) { /* Without a live, unlocked PC, never auto-approve. */ }
  }

  private async requestDesktop(docked: boolean): Promise<void> {
    if (!this.takeoverReady || this.trial.viewOnly) return;
    if (this.positioning || this.desktop.pending || this.desktop.enabled || !this.attached ||
      !PcHostDemo.mayOpen() || native.status().state !== 5) return;
    const ticket = ++this.ticket;
    if (docked || this.desktop.preferDock) {
      this.positioning = true;
      const allowed = (): boolean => this.attached && ticket === this.ticket && PcHostDemo.mayOpen() &&
        native.status().state === 5;
      try {
        const w = PcHostDemo.stage?.getMainWindowSync();
        if (!w || !await this.dock.park(w, allowed) || !allowed()) {
          await this.dock.restore();
          if (allowed()) this.desktop.note = '请将芝麻远控恢复为主屏上的普通窗口，再申请右侧小窗。';
          return;
        }
        this.compact = true;
      } catch (_) {
        await this.dock.restore();
        return;
      } finally {
        this.positioning = false;
      }
    }
    this.desktop.request();
    this.refresh();
  }

  private async restoreDock(): Promise<void> {
    this.compact = false;
    this.positioning = true;
    await this.dock.restore();
    this.positioning = false;
  }

  private approveDesktop(): void {
    if (!this.attached || !PcHostDemo.mayOpen()) return;
    if (this.compact) {
      if (this.dock.matches()) this.desktop.confirm();
      else this.desktop.cancel(53, '控制窗口位置已变化，请重新授权。');
    } else {
      this.desktop.confirmMinimized();
    }
    this.refresh();
  }

  private refresh(): void {
    if (!this.attached) return;
    if (this.standby.active()) {
      this.standby.tick();
      return;
    }
    if (this.suspended && PcHostDemo.mayOpen()) {
      this.suspended = false;
      native.foreground();
    }
    if (this.reveal && Date.now() >= this.hideAt) this.reveal = false;
    let status = native.status(this.reveal);
    if (this.fixedMode && this.hostEnabled && status.state > 0 && status.state < 6 && !this.sameServer()) {
      ++this.ticket;
      this.desktop.cancel(51);
      native.stop();
      this.message = '服务器设置已变化，已停止连接，请重新开启本机控制。';
      status = native.status();
    }
    if (!PcHostDemo.mayOpen() && !this.desktop.keepDuringHide() &&
      status.state > 0 && status.state < 6 && status.state !== 3) {
      native.stop();
      status = native.status();
    }
    if (status.state !== this.trial.state) {
      if (status.state === 5 || status.state >= 6) this.record(status);
      this.deadline = Date.now() + (status.state === 1 ? 90000 : 55000);
      this.reveal = false;
    }
    if (status.state === 1 && status.progress === 21 && this.trial.progress !== 21) {
      this.deadline = Date.now() + 75000;
    }
    if (this.pcHome && this.panel !== 'manual') {
      if ((status.trustCheck ?? 0) > 0 && (status.epoch !== this.trial.epoch || status.trustCheck !== this.trial.trustCheck)) {
        this.hostEvent('trust_result', status.trustCheck ?? 0);
      }
      if (status.epoch !== this.trial.epoch || status.state >= 6 || status.viewOnly || status.access === 2) this.channels = 0;
      if (status.state === 5 && (this.channels & 1) && !native.pasteAccess()) {
        this.channels &= 2;
        native.restrictMedia(status.epoch ?? 0, this.channels);
        this.message = '剪贴板权限未开启或已撤销，本次不再同步。';
      }
      if (status.state === 5) {
        this.channels &= status.allowedMedia ?? 0;
        if (this.trial.state !== 5 || this.trial.media !== status.media ||
          this.trial.allowedMedia !== status.allowedMedia) {
          this.hostEvent('media_effective', (status.allowedMedia ?? 0) & 3, (status.media ?? 0) & 3);
        }
      }
      const text = status.state === 5 && !!(this.channels & (status.media ?? 0) & 1);
      if (!this.clipboard.sync(text ? (status.epoch ?? 0) : 0)) {
        this.channels &= 2;
        native.restrictMedia(status.epoch ?? 0, this.channels);
        this.message = '无法访问系统剪贴板，本次同步已停止。';
      }
      this.grants = native.desktopPermissions();
      if (!(this.grants & 1) && status.state === 1) {
        this.message = '屏幕录制权限已关闭，本机已下线。';
        native.stop();
        status = native.status();
      }
      this.syncTrial(status);
    }
    const arrival = status.state === 2 && this.trial.state !== 2;
    const autoView = arrival && status.access === 3;
    const choose = arrival && !status.files && (status.admission === 2 || status.admission === 3) && status.access !== 2;
    this.remaining = Math.max(0, Math.ceil((this.deadline - Date.now()) / 1000));
    this.trial = status;
    if (arrival && status.admission === 5) {
      this.acceptTrustedVisit(status);
      return;
    }
    if (autoView && (!this.pcHome || this.panel === 'manual')) this.trustedShare(this.ticket);
    if (choose && this.pcHome && this.panel === 'home') this.requestPicker(this.ticket, status.epoch ?? 0);
    this.desktop.refresh(status.state === 5 && (status.frames > 0 || status.files === 1));
    if (this.desktop.mode !== 0) {
      const view = this.desktop.view();
      const old = this.desktopUi;
      if (view.enabled !== old.enabled || view.pending !== old.pending || view.ready !== old.ready ||
        view.permissions !== old.permissions || view.note !== old.note) {
        this.desktopUi = view;
      }
      this.controlling = view.enabled;
      if (this.pcHome && this.attemptControl && !status.viewOnly && status.state === 5 && status.frames > 0) {
        this.attemptControl = false;
        this.requestDesktop(false);
      }
      if (this.compact && !view.enabled && !view.pending) this.restoreDock();
    } else {
      this.controlling = status.state === 5 && native.inputStatus().enabled === 1;
    }
    if (!this.active() && !this.stopped) {
      this.stopped = true;
      const unchanged = this.sameServer();
      if (this.fixedMode) this.loadProfile();
      PcHostWindow.close();
      // One foreground enablement survives a remote disconnect. The persisted
      // preference is for the next launch, never for re-granting a session.
      if (this.pcHome && this.panel !== 'manual' && this.fixedMode && this.internet) {
        if (unchanged && !this.localStop && this.hostEnabled) this.queueListener(status);
        else this.hostEvent('wait_cancel', this.localStop ? 1 : 2);
      }
    }
    if (this.retryAt && !this.restarting && !this.active() && !this.online) {
      if (!this.hostEnabled || this.profileVersion !== this.retryProfile || !this.sameServer() ||
        !(this.grants & 1) || !power.isActive()) {
        this.retryAt = 0;
        this.message = '本机状态或配置已变化，请检查后重新上线。';
        this.hostEvent('wait_cancel', 3);
      } else if (Date.now() >= this.retryAt && this.pageVisible && this.panel === 'home' && !this.popup) {
        this.restoreWaiting(this.ticket, this.retryProfile, false);
      }
    }
  }

  private record(status: TrialStatus): void {
    const now = new Date();
    const time = now.getHours().toString().padStart(2, '0') + ':' + now.getMinutes().toString().padStart(2, '0');
    const outcome = status.state === 5 ? (status.files ? '开始文件传输' : '开始共享') : status.state === 7 ? '连接未完成' : '已结束';
    this.history = [time + '  ·  ' + routeLabel(status.route ?? 0) + '  ·  ' + outcome, ...this.history.slice(0, 4)];
  }

  private beginStandby(): void {
    if (!this.hostEnabled || !this.takeoverReady || !this.sameServer() || !this.trustedControl) return;
    if (!this.standbyPrompt || !this.attached || !this.fixedMode || this.active() || this.standby.active() ||
        this.positioning || !this.enrolled || this.editing || Date.now() < this.readyAt ||
        !PcHostDemo.mayOpen() || this.desktop.mode !== 2) return;
    this.standbyPrompt = false;
    this.runTrusted();
  }

  private runTrusted(visitEpoch?: number): void {
    const ticket = ++this.ticket;
    this.retryAt = 0;
    this.waitOnReturn = false;
    this.reveal = false;
    this.trustedVisit = visitEpoch !== undefined;
    this.attemptControl = false;
    this.channels = 0;
    this.clipboard.stop();
    this.online = true;
    this.message = '';
    this.standby.start(this.getUIContext().getHostContext() as common.UIAbilityContext,
      { server: this.server, pin: this.pin, id: this.fixedId, local: this.local.trim(), controller: this.peer.trim(),
        internet: this.internet, relay: this.relay, automatic: this.pcHome && this.panel !== 'manual', visitEpoch: visitEpoch },
      this.desktop, (note: string, resumeForeground: boolean): void => {
        if (!this.attached) return;
        this.trustedVisit = false;
        this.online = false;
        this.stopped = true;
        this.message = note;
        this.trial = native.status();
        if (this.trial.state >= 6) this.record(this.trial);
        const resume = resumeForeground && visitEpoch !== undefined && this.trial.epoch === visitEpoch &&
          this.trial.state >= 6 && this.hostEnabled && !this.localStop && this.ticket === ticket && this.sameServer();
        this.loadProfile();
        if (resume && this.trustedControl) this.queueListener(this.trial);
      });
  }

  private start(): void {
    if (!this.hostEnabled || !this.attached || !PcHostDemo.mayOpen() || this.active() || this.positioning || this.standby.active() ||
      this.standbyPrompt) return;
    this.desktop.note = '';
    if (this.desktop.mode === 2 && !(native.desktopPermissions() & 1)) {
      this.message = '请先在系统设置中为芝麻远控开启屏幕录制权限。';
      return;
    }
    const state = RustDeskNapi.getConnectionStatus();
    if (state !== ConnectionStatus.DISCONNECTED && state !== ConnectionStatus.FAILED) {
      this.message = '请先结束正在进行的远控连接。';
      return;
    }
    this.peer = this.peer.trim();
    this.local = this.local.trim();
    const automatic = this.pcHome && this.panel !== 'manual';
    if (automatic ? !privatePcAddress(this.local) : !validHostPair(this.local, this.peer, this.fixedMode && this.internet)) {
      this.message = this.internet ? '请填写本机局域网 IPv4 和指定主控的公网 IPv4。' :
        '请填写同一局域网内两个不同的 IPv4 地址，地址的前三段需相同。';
      return;
    }
    this.reveal = false;
    this.message = '';
    ++this.ticket;
    if (this.fixedMode) {
      if (!this.sameServer() || this.editing || !this.fixedId ||
        native.fixed(automatic ? 30 : 3, this.server, this.pin, '', this.local, this.peer, 0, this.internet, this.relay) !== 1) {
        this.message = '未能启用固定 ID，请检查自建服务器和本机安全存储。';
        return;
      }
    } else if (!native.arm(this.local, this.local, HOST_PORT, this.peer)) {
      this.message = '无法发起邀请，请检查局域网地址后重试。';
      return;
    }
    this.retryAt = 0;
    this.stopped = false;
    this.refresh();
  }

  private stop(): void {
    if (!this.attached) return;
    ++this.ticket;
    this.reveal = false;
    this.message = '';
    this.desktop.cancel(51);
    this.retryAt = 0;
    this.waitOnReturn = false;
    this.localStop = true;
    native.stop();
    this.refresh();
    this.localStop = false;
  }

  private confirm(): void {
    if (!this.hostEnabled || !this.attached || !PcHostDemo.mayOpen() || this.trial.state !== 2 || this.trial.files) return;
    if (this.fixedMode && !this.sameServer()) {
      this.stop();
      this.message = '服务器设置已变化，请重新连接。';
      return;
    }
    const home = this.pcHome && this.panel !== 'manual';
    if (this.trial.viewOnly || this.trial.access === 2 || !home) this.channels = 0;
    if (home) this.hostEvent('media_submit', this.channels & 3, this.attemptControl ? 1 : 0);
    const rc = home ? native.allowShare(this.trial.epoch ?? 0, this.channels) : native.allowShare();
    this.message = rc === 0 ? '' : '未能启动共享，请重新配对。';
    this.refresh();
  }

  private acceptTrustedVisit(s: TrialStatus): void {
    if (!this.pcHome || this.panel !== 'home' || !this.pageVisible || !PcHostDemo.mayOpen() ||
      !this.hostEnabled || !this.fixedMode || !this.trustedControl || !this.enrolled || !this.permanent ||
      this.admissionMode === 2 || this.online || this.positioning || !this.takeoverReady ||
      !this.sameServer() || this.grants !== 3 || s.state !== 2 || s.admission !== 5 || s.files ||
      s.access !== 3 || s.trustCheck !== 5 || !s.epoch || s.epoch < 1) {
      this.hostEvent('trusted_visit_blocked', 1);
      this.stop();
      this.message = '未能核实可信设备、接管监听或系统权限，本次连接已停止。';
      return;
    }
    this.hostEvent('trusted_visit', s.viewOnly ? 1 : 2);
    this.runTrusted(s.epoch);
  }

  private syncHome(): void {
    if (!this.attached) this.attached = PcHostDemo.attach(this.dispose, this.suspend);
    this.grants = native.desktopPermissions();
    if (!this.hostEnabled && this.attached && PcHostDemo.mayOpen()) this.loadProfile();
    if (this.hostEnabled && !this.sameServer()) this.configured = false;
  }

  // Persist only the wish to receive invitations, not a screen, local
  // approval, keyboard, channel or background lease. Never resume on unlock.
  private restoreListener(): void {
    if (this.restoreChecked || !this.attached || !PcHostDemo.mayOpen()) return;
    this.restoreChecked = true;
    if (this.resumeWaiting && this.fixedId && this.configured) {
      this.restoreWaiting(this.ticket, this.profileVersion, true);
    }
  }

  // All call sites use fixed stage names and bounded, non-identifying status
  // codes only. Never include an address, ID, login, input, token or clipboard.
  private hostEvent(stage: string, reason: number, value: number = 0): void {
    hilog.info(0x3331, 'SesameLanHost', 'stage=%{public}s reason=%{public}d value=%{public}d', stage, reason, value);
    RustDeskNapi.appendDiagnosticLog('pc-host', 'stage=' + stage + ' reason=' + reason + ' value=' + value);
  }

  private scheduleWait(delay: number): void {
    this.retryProfile = this.profileVersion;
    this.retryAt = Date.now() + delay;
  }

  private queueListener(s: TrialStatus): void {
    const normal = s.state === 6 || (s.state === 7 && s.reason === 13 && s.frames > 0);
    const fileInterrupted = s.state === 7 && s.files === 1 && s.reason === 13;
    const delay = normal ? 2500 : fileInterrupted ? Math.min(60000, 5000 * Math.pow(2, this.retryCount)) :
      s.state === 7 ? pcHostRetryDelay(s.reason, this.retryCount) : 0;
    this.retryAt = 0;
    this.restoreDeferrals = 0;
    this.hostEvent('wait_plan', s.reason ?? 0, delay);
    if (delay <= 0) return;
    this.retryCount = normal ? 0 : Math.min(4, this.retryCount + 1);
    this.scheduleWait(delay);
    this.message = normal ? '会话结束，正在重新等待来访。' : fileInterrupted ?
      '文件连接已中断，稍后重新等待。再次传输需重新授权。' : '连接未完成，稍后重新等待。每次均需重新验证。';
  }

  private deferRestore(reason: number): void {
    // A minimized desktop can become visible *after* the first timer. Only
    // defer this exact foreground lease; don't spin forever or restore on unlock.
    if (this.restoreDeferrals >= 12) {
      this.message = '窗口未恢复或远控仍在使用，请返回首页重新上线。';
      this.hostEvent('wait_cancel', 4);
      return;
    }
    this.restoreDeferrals++;
    this.scheduleWait(1000);
    this.hostEvent('wait_defer', reason, this.restoreDeferrals);
  }

  private async restoreWaiting(ticket: number, profile: number, opening: boolean): Promise<void> {
    if (this.restarting) return;
    this.restarting = true;
    this.retryAt = 0;
    const now = Date.now();
    try {
      const unlocked = await screenLock.isScreenLocked() === false;
      if (ticket !== this.ticket || profile !== this.profileVersion || !this.attached ||
        (opening && !this.resumeWaiting) || !this.fixedId || !this.configured || !this.sameServer() ||
        this.active() || this.online || this.standby.active() || this.hostEnabled === opening) return;
      if (!unlocked || !power.isActive() || Date.now() < now || Date.now() - now > 800 ||
        !(native.desktopPermissions() & 1)) {
        this.message = '未能确认屏幕已解锁且具备共享权限，请重新上线。';
        this.hostEvent('wait_cancel', 5);
        return;
      }
      const state = RustDeskNapi.getConnectionStatus();
      const busy = state !== ConnectionStatus.DISCONNECTED && state !== ConnectionStatus.FAILED;
      if (!this.pageVisible || !PcHostDemo.mayOpen() || this.panel !== 'home' || !!this.popup ||
        this.positioning || busy) {
        if (!opening) this.deferRestore(busy ? 2 : 1);
        return;
      }
      this.restoreDeferrals = 0;
      this.hostEvent('wait_begin', opening ? 1 : 2);
      await this.listen(false, true);
    } catch (_) {
      if (ticket !== this.ticket) return;
      this.message = '未能确认本机状态，未自动上线。';
      this.hostEvent('wait_cancel', 6);
    } finally { this.restarting = false; }
  }

  private closeListener(): void {
    this.waitOnReturn = false;
    const forget = this.resumeWaiting && this.sameServer();
    this.enableHost(false);
    this.syncHome();
    if (forget && this.resumeWaiting && this.configured) this.setup(80);
    if (this.resumeWaiting) this.message = '本次已下线，未能关闭启动时等待，请检查安全设置。';
  }

  private async requestPicker(ticket: number, epoch: number): Promise<void> {
    try {
      if (epoch <= 0 || await screenLock.isScreenLocked() !== false || !power.isActive() ||
        ticket !== this.ticket || !this.attached || !this.pageVisible || this.panel !== 'home' ||
        !this.sameServer() || !PcHostDemo.mayOpen() || !PcHostDemo.stage?.getMainWindowSync().isFocused()) return;
      const s = native.status();
      if (s.epoch === epoch && s.state === 2 && s.access !== 2 && (s.admission === 2 || s.admission === 3)) {
        this.confirm();
      }
    } catch (_) { /* A foreground user can still choose to share. */ }
  }

  private manualVisit(): void {
    const epoch = this.trial.epoch ?? 0;
    if (this.trial.admission !== 4 || this.admissionMode !== 3 || this.trial.state !== 1 ||
      !this.attached || !this.pageVisible || !this.sameServer() || !PcHostDemo.mayOpen() ||
      Date.now() < this.readyAt || !PcHostDemo.stage?.getMainWindowSync().isFocused()) return;
    if (!native.acceptClick(epoch)) this.message = '连接状态已变化，请重新核对来访。';
  }

  private cancelChangedProfile(): void {
    this.dismiss();
    this.message = '服务器或本机身份已变化，本次操作已取消。请核对设置后重试。';
  }

  private currentProfile(version: number): boolean {
    if (version === this.profileVersion && this.configured && this.serverStamp && this.sameServer()) return true;
    this.cancelChangedProfile();
    return false;
  }

  private dismiss(): void {
    ++this.promptGeneration;
    this.dialogVersion = -1;
    this.clearPassword();
    this.reveal = false;
    this.popup = '';
    this.standbyPrompt = false;
    this.removeIndex = -1;
  }

  private go(target: string): void {
    if (this.online || this.compact) return;
    if (target === 'settings' || target === 'manual' || this.panel === 'manual') {
      if (!this.canLeave()) return;
    }
    this.dismiss();
    this.message = '';
    this.getUIContext().animateTo({ duration: 260, curve: Curve.EaseOut }, () => {
      this.panel = target;
    });
    this.syncHome();
    if (target === 'files') this.refreshInbox();
    if (target === 'home' && this.waitOnReturn) {
      this.waitOnReturn = false;
      this.restoreWaiting(this.ticket, this.profileVersion, !this.hostEnabled);
    }
  }

  private dialTicket(target: string): number {
    if (!target || target === this.fixedId || !this.pageVisible || this.panel !== 'home' || this.popup ||
      this.online || this.positioning || this.busy()) return -1;
    return this.ticket;
  }

  private beforeDial(target: string, ticket: number): boolean {
    // A request can arrive while the controller is resolving an account or
    // the vault. Never tear it down using a stale home-page snapshot.
    if (ticket < 0 || this.dialTicket(target) !== ticket) return false;
    if (this.hostEnabled) this.refresh();
    return this.dialTicket(target) === ticket && this.canLeave();
  }

  private canLeave(): boolean {
    if (this.busy() || this.online || this.positioning) {
      this.message = '请先停止共享或结束当前请求。';
      return false;
    }
    if (this.hostEnabled) {
      this.enableHost(false);
      this.syncHome();
    }
    return true;
  }

  private busy(): boolean {
    return this.active() && (this.trial.state !== 1 || this.trial.progress >= 18);
  }

  private syncTrial(status: TrialStatus): void {
    if (this.trial.files && (status.epoch !== this.trial.epoch || status.state >= 6)) this.resetFiles();
    const changedFactor = (status.progress === 25) !== (this.trial.progress === 25);
    if (changedFactor || status.state !== 1) {
      this.reveal = false;
      status.code = '';
    }
    if (status.state === 1 && status.progress >= 20 && this.trial.progress < 20) {
      this.dismiss();
      this.panel = 'home';
    }
    if (status.admission === 4 && this.trial.admission !== 4) this.readyAt = Date.now() + 600;
    if (status.state === 2 && this.trial.state !== 2) {
      this.dismiss();
      this.panel = 'home';
      this.readyAt = Date.now() + 600;
    }
    if (status.state === 5) {
      if (this.trial.state !== 5) this.started = Date.now();
      const seconds = Math.floor((Date.now() - this.started) / 1000);
      this.elapsed = [Math.floor(seconds / 3600), Math.floor(seconds / 60) % 60, seconds % 60]
        .map((n: number): string => n.toString().padStart(2, '0')).join(':');
    } else if (status.state >= 6) this.attemptControl = false;
  }

  private changeTrustedControl(): void {
    if (!this.pcHome || !this.attached || !this.pageVisible || this.online ||
      this.positioning || !PcHostDemo.mayOpen()) return;
    this.syncHome();
    if (this.trustedControl) { this.setup(82); return; }
    if (this.busy()) { this.message = '请先结束当前连接。'; return; }
    if (!this.configured || !this.serverStamp) { this.ask('network'); return; }
    if (this.admissionMode === 2) { this.message = '请先把「仅手动确认」改为支持密码的验证方式。'; return; }
    if (!this.permanent) { this.ask('password'); return; }
    if (!this.enrolled) { this.go('trust'); return; }
    if (this.grants !== 3) { this.go('permission'); return; }
    this.ask('trustedControl');
    this.readyAt = Date.now() + 600;
  }

  private setup(action: number): void {
    const revoking = action === 2 || (action >= 20 && action <= 24);
    const dialog = action === 1 ? 'password' : action === 41 ? 'deletePassword' :
      revoking ? 'forget' : (action === 51 || action === 52) ? 'scope' : action === 83 ? 'trustedControl' : '';
    if (dialog && this.popup !== dialog) return;
    const version = dialog ? this.dialogVersion : this.profileVersion;
    if (!this.attached || !PcHostDemo.mayOpen()) return;
    if (!this.configured || !this.serverStamp) { this.ask('network'); return; }
    if (!this.currentProfile(version)) return;
    this.syncHome();
    if (!this.currentProfile(version) || (dialog && this.popup !== dialog)) return;
    // A local opt-out wins over an incoming handshake, just like removing a device.
    if ((!revoking && action !== 82 && this.busy()) || this.online || this.positioning) {
      this.message = '请先结束当前连接。'; return;
    }
    if (action === 83) {
      if (Date.now() < this.readyAt) return;
      if (!this.pcHome || !this.pageVisible || !this.permanent || !this.enrolled || this.admissionMode === 2 ||
        this.grants !== 3 || this.desktop.mode !== 2 || !PcHostDemo.stage?.getMainWindowSync().isFocused()) {
        this.dismiss();
        this.message = '请核对本机权限和可信设备后重新开启。';
        return;
      }
    }
    if (action === 1 && (this.password !== this.repeated || !/^[!-~]{12,64}$/.test(this.password) ||
      !/[a-zA-Z]/.test(this.password) || !/[0-9]/.test(this.password))) {
      this.message = '请两次输入相同的 12–64 位密码，含英文字母和数字，不含空格。';
      return;
    }
    if (action === 40 && !this.permanent) { this.ask('needPassword'); return; }
    if (action === 41 && (!this.permanent || !this.otpLength)) {
      this.message = '请先开启一次性密码，再删除永久密码。'; return;
    }
    const restart = this.active() && !this.busy() && action !== 41;
    if (this.active()) this.stop();
    if (this.active() || !this.currentProfile(version)) return;
    if (dialog && this.popup !== dialog) return;
    if ((!this.fixedId && action !== 1 && action !== 6 && native.fixed(6, this.server, this.pin, '', '', '') <= 0) ||
      native.fixed(action, this.server, this.pin, action === 1 ? this.password : '', '', '') <= 0) {
      this.message = '保存失败，未重新上线。请检查本机安全存储。';
      this.clearPassword();
      return;
    }
    this.dismiss();
    this.loadProfile();
    if ((action === 82 || action === 83) && (!this.configured || this.trustedControl !== (action === 83))) {
      this.message = '无法确认免确认控制的设置，未重新上线。请核对本机权限和可信设备。';
      return;
    }
    this.message = '';
    if (action === 80 || action === 41) {
      this.waitOnReturn = false;
      this.retryAt = 0;
    }
    if (action === 81 && !restart) {
      this.waitOnReturn = true;
      this.message = '返回首页后开始等待连接，仍需验证来访。';
    }
    if (restart) this.start();
    if (action === 82 || action === 83) {
      this.hostEvent('trusted_control_setting', this.trustedControl ? 1 : 0);
      if (!this.message) this.message = this.trustedControl ? '已启用可信设备免确认控制。' : '免确认控制已关闭，保留现有信任记录。';
    }
    if (action === 41) {
      if (this.hostEnabled) this.enableHost(false);
      this.syncHome();
      this.message = '永久密码及设备信任已删除，本机已下线。';
    }
  }

  private async listen(background: boolean = false, restoring: boolean = false): Promise<void> {
    if (!background && !restoring) {
      this.retryAt = 0;
      this.retryCount = 0;
      this.restoreDeferrals = 0;
      this.waitOnReturn = false;
    }
    this.dismiss();
    this.syncHome();
    if (!this.attached || !PcHostDemo.mayOpen() || this.online || this.busy()) {
      this.message = '请先结束当前连接或返回前台。';
      return;
    }
    if (!this.configured || !this.serverStamp) { this.ask('network'); return; }
    if (background && !this.trustedControl) { this.ask('needTrustedControl'); return; }
    if (!(this.grants & 1) || (background && this.grants !== 3)) { this.go('permission'); return; }
    if (background && !this.permanent) { this.ask('password'); return; }
    if (background && !this.enrolled) { this.go('trust'); return; }
    if (background) {
      // Keep any healthy invitation alive until the owner actually agrees.
      this.ask('standby');
      if (this.popup === 'standby') {
        this.standbyPrompt = true;
        this.readyAt = Date.now() + 600;
      }
      return;
    }
    const version = this.profileVersion;
    if (!this.currentProfile(version)) return;
    if (this.active()) this.stop();
    if (this.active()) return;
    this.local = '';
    if (!this.hostEnabled) this.enableHost(true);
    if (!this.hostEnabled || !this.currentProfile(version)) return;
    this.internet = true;
    this.peer = '';
    this.fixedMode = true;
    const check = ++this.ticket;
    await this.detectLocal();
    if (!this.attached || !this.hostEnabled || this.ticket !== check ||
      !this.currentProfile(version) || this.active() || this.online || this.standby.active()) return;
    if (!this.local) {
      this.message = '未找到本机局域网 IPv4，将在网络恢复后重试。';
      this.scheduleWait(15000);
      this.hostEvent('wait_network', 1, 15000);
      return;
    }
    // Address detection is asynchronous. Never register on stale consent
    // after leaving the page, changing profile, revoking a grant or locking.
    const checked = Date.now();
    let unlocked = false;
    try { unlocked = await screenLock.isScreenLocked() === false; } catch (_) {}
    if (!this.attached || this.ticket !== check || !this.hostEnabled || this.active() || this.online ||
      this.standby.active() || !this.currentProfile(version)) return;
    if (!unlocked || !power.isActive() || checked > Date.now() || Date.now() - checked > 800 ||
      !(native.desktopPermissions() & 1)) {
      this.message = '请确认本机解锁且具有屏幕录制权限后重新上线。';
      this.hostEvent('wait_cancel', 7);
      return;
    }
    if (!PcHostDemo.mayOpen() || !this.pageVisible || this.panel !== 'home' || !!this.popup || this.positioning) {
      if (restoring) this.deferRestore(3);
      return;
    }
    if (!this.fixedId) this.setup(6);
    if (this.fixedId && !this.active()) this.start();
  }

  private showCode(): void {
    if (!this.attached || !PcHostDemo.mayOpen() || this.trial.state !== 1) return;
    this.reveal = !this.reveal;
    this.hideAt = Date.now() + 15000;
    this.refresh();
  }

  private showId(): string { return this.fixedId.replace(/^(\d{3})(\d{3})(\d{3})$/, '$1 $2 $3'); }
  private trustCount(): number { return this.slots.filter((slot: number) => slot > 0).length; }
  private visitor(suffix: number): string {
    // Display only. The host authenticates the full ID with the server suffix.
    const qualified = suffix >= 20000 && suffix <= 30000;
    const tail = qualified ? suffix - 20000 : suffix;
    const label = tail > 0 && tail <= 10000 ? '设备 ID ··· ' + (tail - 1).toString().padStart(4, '0') : '远程设备';
    return qualified ? '跨服务器 · ' + label : label;
  }

  private async copyId(): Promise<void> {
    if (!this.fixedId || !this.active()) return;
    try {
      const ok = await RustDeskNapi.setClipboardTextAsync(this.fixedId);
      this.getUIContext().getPromptAction().showToast({ message: ok === 0 ? '已复制本机 ID' : '复制失败' });
    } catch (_) { this.message = '无法复制，请手动输入本机 ID。'; }
  }

  private trustDescription(index: number): string {
    const stamp = this.issued[index];
    if (!stamp) return '早期配对 · 设备 ' + (index + 1);
    const date = new Date(Math.floor(stamp / 10) * 1000);
    const network = stamp % 10 === 1 ? '局域网' : stamp % 10 === 2 ? '公网' : '原有设备';
    return network + ' · ' + (date.getMonth() + 1) + '/' + date.getDate() + ' ' +
      date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0') + ' 配对';
  }

  private ask(name: string, index: number = -1): void {
    this.dismiss();
    this.message = '';
    if (['password', 'deletePassword', 'scope', 'forget', 'standby', 'pair', 'trustedControl'].includes(name)) {
      if (!this.serverStamp) { this.popup = 'network'; return; }
      if (!this.currentProfile(this.profileVersion)) return;
      this.dialogVersion = this.profileVersion;
    }
    if (name === 'forget') this.removeIndex = index;
    this.getUIContext().animateTo({ duration: 265, curve: Curve.EaseOut }, () => {
      this.popup = name;
    });
  }

  private securityInfo(): string {
    if (this.trustedVisit) return '可信设备已连接';
    if (this.online) return '可信待机中';
    if (this.trial.files && this.trial.state === 5) return '文件传输中';
    if (!this.hostEnabled) return '未开启';
    if (this.trial.state === 1 && this.trial.progress === 17) return '已就绪，等待连接';
    if (!this.active()) return this.retryAt || this.restarting ? '正在恢复在线' : '未上线';
    if (this.trial.state === 1 && this.trial.progress === 21) return '已加密，等待输入连接密码';
    return pcHostState(this.trial.state, this.controlling, this.trial.progress, true, this.trial.access);
  }

  private canControlVisit(): boolean {
    return !this.trial.viewOnly && this.grants === 3 && this.takeoverReady && !this.positioning;
  }

  private acceptVisit(control: boolean): void {
    if (Date.now() < this.readyAt || this.trial.state !== 2 || !this.attached || !PcHostDemo.mayOpen()) return;
    this.grants = native.desktopPermissions();
    if (!(this.grants & 1)) { this.message = '屏幕录制权限已关闭，无法共享。'; return; }
    if (control && (!this.canControlVisit() || this.trial.access === 2)) {
      this.message = '当前不能启用键鼠控制，请选择仅观看。'; return;
    }
    // The enrolment dialog offers only trust and viewing. Do not carry over
    // channels selected earlier on the waiting page.
    if (this.trial.viewOnly || this.trial.access === 2) this.channels = 0;
    else if (!control) this.channels &= 2;
    this.attemptControl = control;
    this.confirm();
    if (this.trial.state === 2) this.attemptControl = false;
  }

  private resetFiles(): void {
    this.hostFiles.reset();
    this.selectedFiles = [];
    this.allowIncoming = false;
    this.picking = false;
    this.fileNote = '';
  }

  private async selectFiles(): Promise<void> {
    const epoch = this.trial.epoch ?? 0;
    if (this.picking || !this.trial.files || this.trial.state !== 2 || !epoch) return;
    this.picking = true;
    this.fileNote = '';
    try {
      const selected = await this.hostFiles.select(this.getUIContext().getHostContext() as common.UIAbilityContext, epoch);
      if (this.trial.epoch === epoch && this.trial.state === 2) this.selectedFiles = selected;
    } catch (_) {
      if (this.trial.epoch === epoch) this.fileNote = '未能选择文件。请使用不同名称的普通文件。';
    } finally {
      if (this.trial.epoch === epoch) this.picking = false;
    }
  }

  private async approveFiles(): Promise<void> {
    const epoch = this.trial.epoch ?? 0;
    const ticket = this.ticket;
    const chosen = this.selectedFiles;
    const receive = this.allowIncoming;
    const now = Date.now();
    if (!epoch || this.picking || now < this.readyAt || !this.trial.files || this.trial.state !== 2 ||
      !this.attached || !this.pageVisible || (!receive && !chosen.length)) return;
    try {
      if (await screenLock.isScreenLocked() !== false || !power.isActive() || !this.attached || !this.pageVisible ||
          !PcHostDemo.mayOpen() || !PcHostDemo.stage?.getMainWindowSync().isFocused() || !this.sameServer() ||
          ticket !== this.ticket || Date.now() < now || Date.now() - now > 800 ||
          this.selectedFiles !== chosen || receive !== this.allowIncoming || !this.trial.files ||
          this.picking || this.online || this.trial.epoch !== epoch || this.trial.state !== 2) return;
      if (this.hostFiles.accept(this.getUIContext().getHostContext() as common.UIAbilityContext, epoch,
        receive)) {
        this.refresh();
        return;
      }
    } catch (_) {}
    this.fileNote = '未获准传输，请核对文件名称、可用空间及连接状态。';
  }

  private async refreshInbox(): Promise<void> {
    const request = ++this.inboxGeneration;
    try {
      const result = await this.hostFiles.inbox(this.getUIContext().getHostContext() as common.UIAbilityContext);
      if (this.attached && this.panel === 'files' && this.inboxGeneration === request) this.inboxNames = result;
    } catch (_) {
      if (request === this.inboxGeneration) this.message = '未能读取本机收件箱。';
    }
  }

  private async saveInbox(name: string, remove: boolean): Promise<void> {
    if (!this.inboxNames.includes(name) || this.panel !== 'files' || this.fileBusy || this.busy()) return;
    if (remove && (this.popup !== 'eraseFile' || name !== this.inboxRemove)) return;
    this.fileBusy = true;
    this.dismiss();
    try {
      const ok = await this.hostFiles.save(this.getUIContext().getHostContext() as common.UIAbilityContext, name, remove);
      if (this.panel === 'files') {
        this.message = !ok ? '' : remove ? '文件已从收件箱移除。' : '已保存副本。';
        await this.refreshInbox();
      }
    } catch (_) {
      if (this.panel === 'files') this.message = '操作未完成，原文件仍保留在收件箱中。';
    } finally { this.fileBusy = false; }
  }

  private changeChannel(bit: number): void {
    if (!this.pcHome || !this.attached || !this.hostEnabled || this.online || !PcHostDemo.mayOpen() ||
      !this.pageVisible || this.panel !== 'home' || (bit !== 1 && bit !== 2) || !this.sameServer()) return;
    const current = native.status();
    if (!current.epoch || current.epoch !== this.trial.epoch || current.state !== this.trial.state ||
      current.viewOnly || current.access === 2 || current.files ||
      (current.state !== 1 && current.state !== 2 && current.state !== 5)) {
      this.hostEvent('media_blocked', bit, 1);
      this.refresh();
      return;
    }
    if (this.channels & bit) {
      this.channels &= (bit === 1 ? 2 : 1);
      if (bit === 1) this.clipboard.stop();
      if (current.state === 5) native.restrictMedia(current.epoch, this.channels);
    } else if (current.state !== 5) {
      if (bit === 1 && !native.pasteAccess()) {
        this.hostEvent('media_blocked', bit, 2);
        this.message = '请在系统设置中允许读取剪贴板。'; return;
      }
      if (bit === 1 && !this.canControlVisit()) {
        this.hostEvent('media_blocked', bit, 3);
        this.message = '文字剪贴板需要键鼠控制权限，当前只能观看。'; return;
      }
      this.channels |= bit;
    } else return;
    this.message = '';
    this.hostEvent('media_choice', bit, this.channels & 3);
  }

  private async confirmStandby(): Promise<void> {
    if (Date.now() < this.readyAt || !this.standbyPrompt || this.popup !== 'standby' || this.online) return;
    const version = this.dialogVersion;
    const prompt = ++this.promptGeneration;
    const ticket = this.ticket;
    if (!this.currentProfile(version)) return;
    const local = await this.localAddress();
    if (prompt !== this.promptGeneration || ticket !== this.ticket || !this.standbyPrompt ||
      this.popup !== 'standby' || !this.attached || !PcHostDemo.mayOpen() || this.online) return;
    if (!local) { this.message = '未找到本机局域网 IPv4，请检查网络后重试。'; return; }
    this.syncHome();
    if (!this.currentProfile(version) || this.busy() || this.grants !== 3 || !this.permanent ||
      !this.enrolled || !this.trustedControl || this.admissionMode === 2 || this.positioning || this.desktop.mode !== 2) {
      this.dismiss();
      this.message = '连接、权限或身份已变化，未开启无人值守。'; return;
    }
    const enabledHere = !this.hostEnabled;
    if (enabledHere) this.enableHost(true);
    if (this.hostEnabled && this.takeoverReady && this.standbyPrompt && this.currentProfile(version)) {
      this.refresh();
      if (this.standbyPrompt && this.active() && !this.busy()) this.stop();
      if (this.standbyPrompt && !this.active() && this.currentProfile(version)) {
        this.local = local;
        this.internet = true;
        this.peer = '';
        this.fixedMode = true;
        this.panel = 'home';
        this.popup = '';
        this.dialogVersion = -1;
        this.beginStandby();
      }
    }
    this.standbyPrompt = false;
    if (!this.online) {
      this.dismiss();
      if (enabledHere && this.hostEnabled) { this.enableHost(false); this.syncHome(); }
      if (!this.message) this.message = '接管监听或本机状态不可用，未开启无人值守。';
    }
  }

  private forgetTrusted(): void {
    if (this.popup !== 'forget' || this.online || !this.currentProfile(this.dialogVersion)) return;
    if (this.removeIndex < -1 || this.removeIndex >= 5 ||
        (this.removeIndex >= 0 && !this.slots[this.removeIndex])) return;
    this.setup(this.removeIndex === -1 ? 2 : 20 + this.removeIndex);
  }

  private async openEditor(): Promise<void> {
    if (this.desktop.mode !== 0 || !this.attached || !PcHostDemo.mayOpen() || native.status().state !== 5) return;
    this.message = await PcHostWindow.open() ? '' : '无法打开演示窗口，请确认主屏可用。';
  }

  @Builder
  heading(title: string, icon: string) {
    Row({ space: 10 }) {
      SettingsIcon({ icon: icon, iconSize: 18, ink: settingsPalette(this.dark).blue })
      Text(title).fontSize(18).fontWeight(700).fontColor(settingsPalette(this.dark).ink)
    }.width('100%')
  }

  @Builder
  detail(value: string) {
    Text(value).width('100%').fontSize(14).lineHeight(22).fontColor(settingsPalette(this.dark).muted)
  }

  @Builder
  address(label: string, host: boolean) {
    Row({ space: 14 }) {
      Text(label).width(115).fontSize(15).fontColor(settingsPalette(this.dark).ink)
      TextInput({ text: host ? this.local : this.peer, placeholder: host ? '本机 IPv4' : '仅允许这台电脑' })
        .id(host ? 'pc-host-local' : 'pc-host-peer').layoutWeight(1).maxLength(15)
        .fontColor(settingsPalette(this.dark).ink).backgroundColor(settingsPalette(this.dark).pill)
        .borderRadius(10).height(42).onChange((value: string) => {
          if (value === (host ? this.local : this.peer)) return;
          if (host) this.local = value;
          else this.peer = value;
          this.message = '';
        })
    }.width('100%')
  }

  @Builder
  desktopActions() {
    if (this.controlling) {
      this.detail('本次会话正在控制。打开芝麻远控可接管键鼠。')
    } else if (this.desktopUi.pending) {
      this.detail('确认后，' + this.peer + ' 可在本次会话中持续操作主屏键鼠，直到接管、撤销或断开。请勿打开敏感内容。')
      this.detail('本窗口将自动最小化。点任务栏图标可接管键鼠，也可从系统共享提示停止共享。')
      if (!this.desktopUi.ready) {
        this.detail('等待系统键鼠授权。即使系统已经允许，也需要你在此处再次确认。')
      }
      Row({ space: 12 }) {
        SettingsAction({ label: '仅观看', controlId: 'pc-desktop-cancel',
          onAction: () => { this.desktop.cancel(51); this.refresh(); } })
        SettingsAction({ label: '同意本次控制', tone: 'warn', controlId: 'pc-desktop-confirm',
          isEnabled: this.desktopUi.ready, onAction: () => { this.approveDesktop(); } })
      }.width('100%').justifyContent(FlexAlign.End)
    } else if (this.trial.viewOnly) {
      this.detail('对方选择了仅观看，本次连接无法启用键鼠。')
    } else {
      this.detail(this.desktopUi.note || '当前仅共享画面。授权后自动最小化，也可使用右侧小窗，保护本机控制区域。')
      if (this.desktop.mode === 2 && (this.desktopUi.permissions & 2) === 0) {
        this.detail('设备控制权限未开启，本次可继续仅观看。')
      }
      Row({ space: 12 }) {
        SettingsAction({ label: '使用右侧小窗', controlId: 'pc-desktop-dock',
          isEnabled: this.takeoverReady && !this.positioning && !this.desktop.preferDock &&
            (this.desktop.mode !== 2 || this.desktopUi.permissions === 3),
          onAction: () => { this.requestDesktop(true); } })
        SettingsAction({ label: '申请桌面控制', tone: 'primary', controlId: 'pc-desktop-request',
          isEnabled: this.takeoverReady && !this.positioning && (this.desktop.mode !== 2 || this.desktopUi.permissions === 3),
          onAction: () => { this.requestDesktop(false); } })
      }.width('100%').justifyContent(FlexAlign.End)
    }
  }

  @Builder
  fixedSettings() {
    if (!this.serverStamp) {
      this.detail('请先在设置中填写和 Windows 相同的自建 ID 服务器及公钥。')
    } else {
      Text('服务器标识 · ' + this.serverStamp).id('pc-fixed-server').fontSize(13)
        .fontColor(settingsPalette(this.dark).muted)
      if (this.editing) {
        this.detail('仅用于这台 PC。12–64 位，含英文字母和数字，不含空格。修改密码会撤销原设备信任。')
        TextInput({ text: this.password, placeholder: '设置永久密码' }).type(InputType.Password)
          .showPasswordIcon(false).enableAutoFill(false).copyOption(CopyOptions.None).maxLength(64)
          .onChange((v: string) => { this.password = v; })
        TextInput({ text: this.repeated, placeholder: '再次输入永久密码' }).type(InputType.Password)
          .showPasswordIcon(false).enableAutoFill(false).copyOption(CopyOptions.None).maxLength(64)
          .onChange((v: string) => { this.repeated = v; })
        Row({ space: 10 }) {
          SettingsAction({ label: '取消', onAction: () => { this.clearPassword(); this.message = ''; } })
          SettingsAction({ label: '保存到本机', tone: 'primary', onAction: () => { this.updateProfile(1); } })
        }.width('100%').justifyContent(FlexAlign.End)
      } else {
        Row({ space: 8 }) {
          Text(this.fixedId || '暂未设置').id('pc-fixed-id').fontSize(21).fontWeight(700).layoutWeight(1)
            .fontColor(settingsPalette(this.dark).ink)
          if (this.enrolled) {
            SettingsAction({ label: '撤销设备信任', tone: 'warn', onAction: () => { this.updateProfile(2); } })
          }
          SettingsAction({ label: this.fixedId ? '更改永久密码' : '设置永久密码', controlId: 'pc-fixed-edit',
            onAction: () => { this.editing = true; this.message = ''; } })
        }.width('100%')
        this.detail(this.enrolled ? '已信任 1 台主控。地址、密码与凭据都匹配时免本机观看确认。后台控制需单独开启。' :
          '首次连接需永久密码、本机验证码和本机确认。点击上线后，仅接受指定主控的一次连接。')
      }
    }
  }

  @Builder
  body() {
    if (this.online) {
      this.heading('可信设备后台控制', 'screen')
      this.detail('正在申请系统后台任务。恢复芝麻远控窗口即停止共享和键鼠，退出后台在线。')
      SettingsAction({ label: '停止并下线', tone: 'warn', controlId: 'pc-standby-stop',
        onAction: () => { this.standby.stop('本机已停止后台接入。'); } })
    } else if (this.standbyPrompt) {
      this.heading('允许这台可信设备后台控制？', 'screen')
      this.detail((this.internet ? '仅限公网出口 ' : '仅限局域网内的 ') + this.peer.trim() +
        '。每次连接都要验证永久密码和已绑定的设备凭据。')
      this.detail('最小化后保持在线。可信设备通过验证后可持续观看整个主屏（包括通知）并操作键鼠，不限单次时长。信任过期即停止。正常断开后可重新验证连接。')
      this.detail('从任务栏或后台运行通知打开芝麻远控即可停止并下线。请确认看到「后台控制已关闭」。锁屏、系统撤权或退出后不自动恢复。')
      Row({ space: 12 }) {
        SettingsAction({ label: '取消', onAction: () => { this.standbyPrompt = false; } })
        SettingsAction({ label: '同意并最小化', tone: 'warn', controlId: 'pc-standby-confirm',
          onAction: () => { this.beginStandby(); } })
      }.width('100%').justifyContent(FlexAlign.End)
    } else if (!this.active()) {
      if (this.desktop.mode !== 0) {
        Row({ space: 10 }) {
          SettingsAction({ label: '一次性邀请', tone: this.fixedMode ? 'normal' : 'primary',
            onAction: () => {
              this.clearPassword(); this.message = ''; this.fixedMode = false;
              if (this.internet) this.peer = '';
              this.internet = false;
            } })
          SettingsAction({ label: '固定 ID', tone: this.fixedMode ? 'primary' : 'normal', controlId: 'pc-fixed-mode',
            onAction: () => {
              this.clearPassword(); this.message = ''; this.fixedMode = true; this.loadProfile();
            } })
        }.width('100%')
      }
      if (this.fixedMode) {
        this.fixedSettings()
      } else {
        this.heading('邀请一台电脑', 'screen')
        this.detail('仅限同一局域网。每次连接单独确认，关闭页面即停止，不保留控制权限。')
      }
      if (this.desktop.mode === 2) {
        this.detail('系统授权  ·  屏幕录制' + ((this.desktopUi.permissions & 1) ? '已开启' : '未开启') +
          '  ·  设备控制' + ((this.desktopUi.permissions & 2) ? '已开启' : '未开启'))
        if (this.desktopUi.permissions !== 3) {
          this.detail('请在本机系统设置中手动授权。未开启设备控制时只能观看，不会自动换用其他授权方式。')
        }
      }
      if (!this.fixedMode || (this.fixedId && !this.editing)) {
        if (this.fixedMode) {
          Row({ space: 10 }) {
            Text('连接范围').fontColor(settingsPalette(this.dark).ink).fontSize(15).layoutWeight(1)
            SettingsAction({ label: '仅局域网', tone: this.internet ? 'normal' : 'primary',
              onAction: () => { if (this.internet) this.peer = ''; this.internet = false; this.message = ''; } })
            SettingsAction({ label: '指定公网', tone: this.internet ? 'primary' : 'normal',
              onAction: () => { if (!this.internet) this.peer = ''; this.internet = true; this.message = ''; } })
          }.width('100%')
          if (this.internet) {
            this.detail('填写主控网络的公网出口 IPv4。优先打洞，必要时通过自建中继连接。地址变化后需重新验证。')
            this.detail(this.relay ? '中继 · 使用服务器设置中的指定地址' : '中继 · 使用 ID 服务器的下一端口')
          }
        }
        this.address('本机地址', true)
        this.address(this.internet ? '主控公网地址' : '主控电脑地址', false)
        Row({ space: 10 }) {
          if (this.fixedMode && this.desktop.mode === 2 && this.enrolled) {
            SettingsAction({ label: '可信设备后台控制', controlId: 'pc-standby-review',
              isEnabled: this.takeoverReady && this.attached && !this.positioning && this.desktopUi.permissions === 3 &&
                validHostPair(this.local.trim(), this.peer.trim(), this.internet),
              onAction: () => {
                if (!this.trustedControl) {
                  this.message = '请先在「被控安全 → 身份验证」开启可信设备免确认控制。'; return;
                }
                this.message = '';
                this.readyAt = Date.now() + 600;
                this.standbyPrompt = true;
              } })
          }
          SettingsAction({ label: this.fixedMode ? '固定 ID 上线' : '生成一次性邀请', tone: 'primary', controlId: 'pc-host-start',
            isEnabled: this.attached && !this.positioning && (this.desktop.mode !== 2 || (this.desktopUi.permissions & 1) !== 0),
            onAction: () => { this.start(); } })
        }.width('100%').justifyContent(FlexAlign.End)
      }
    } else if (this.trial.state === 1) {
      this.heading('在主控端发起连接', 'screen')
      this.detail(this.fixedMode ? '在指定电脑的 RustDesk 输入下方固定 ID。首次验证时仅在本人设备勾选信任。' :
        '将下方完整连接地址填入指定电脑的 RustDesk。不要更改服务器配置。')
      Text(this.fixedMode ? this.trial.id : this.trial.id + '@' + this.local + ':' + HOST_PORT + '?key=' + this.trial.publicKey)
        .id('pc-host-invitation').copyOption(CopyOptions.LocalDevice).wordBreak(WordBreak.BREAK_ALL)
        .width('100%').fontSize(15).fontColor(settingsPalette(this.dark).ink)
        .backgroundColor(settingsPalette(this.dark).pill).padding(14).borderRadius(12)
      Row({ space: 16 }) {
        Text(this.reveal ? this.trial.code : '••••••').id('pc-host-pin')
          .fontSize(28).fontWeight(700).letterSpacing(5).fontColor(settingsPalette(this.dark).ink)
        SettingsAction({ label: this.reveal ? '隐藏' : (this.fixedMode ? '查看验证码' : '查看配对码'), controlId: 'pc-host-reveal',
          isEnabled: !this.fixedMode || this.trial.progress === 25,
          onAction: () => {
            this.reveal = !this.reveal;
            this.hideAt = Date.now() + 15000;
            this.refresh();
          } })
      }.width('100%')
      this.detail((this.fixedMode ? '验证码仅可尝试一次，请勿分享。' : '配对码仅可尝试一次，请勿保存或录入视频。') +
        (this.trial.progress >= 21 ? '验证剩余 ' : '等待连接剩余 ') + this.remaining + ' 秒。')
    } else if (this.trial.state === 2) {
      this.heading('是否共享主屏？', 'screen')
      if (this.trial.access === 2) {
        this.detail('主控申请信任。确认后将替换之前的可信主控。30 天内使用相同设备、密码和地址可免应用内观看确认。仅限本人设备，可随时撤销。')
      }
      this.detail('连接来自 ' + this.peer + '。对方将看到整个主屏，包括通知。请先关闭敏感窗口。此次确认不授予键鼠权限。')
      Row({ space: 12 }) {
        SettingsAction({ label: '拒绝', onAction: () => { this.stop(); } })
        SettingsAction({ label: this.trial.access === 2 ? '信任并选择主屏' : '同意并选择主屏', tone: 'primary', controlId: 'pc-host-share',
          onAction: () => { this.confirm(); } })
      }.width('100%').justifyContent(FlexAlign.End)

    } else if (this.trial.state === 5 && this.trial.frames > 0) {
      this.heading('本次连接', 'screen')
      this.detail('主控电脑  ' + this.peer + '    ·    加密连接    ·    H.264    ·    ' +
        this.trial.width + ' × ' + this.trial.height)
      if (this.desktop.mode !== 0) {
        this.desktopActions()
      } else {
        this.detail(this.controlling ? '对方可以在空白文本框内点击、打字及拖选。离开文本框焦点即停止控制。' :
          '目前只能观看。打开演示窗口后，由本机单独授权，键鼠仅在该窗口的文本框内生效。')
        Row({ space: 12 }) {
          if (this.controlling) {
            SettingsAction({ label: '撤销键鼠', tone: 'warn', onAction: () => {
              native.inputDisable(51);
              this.refresh();
            } })
          }
          SettingsAction({ label: '打开演示窗口', tone: 'primary', controlId: 'pc-host-editor',
            onAction: () => { this.openEditor(); } })
        }.width('100%').justifyContent(FlexAlign.End)
      }
    } else {
      this.detail(this.trial.state === 3 ? '请在系统共享窗口中选择主屏并允许。拒绝或取消将结束会话。' : '正在等待第一帧画面…')
    }
  }

  @Builder
  compactPage() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(this.controlling ? '桌面控制中' : '仅观看 · 等待确认')
          .id('pc-host-dock-state').fontSize(16).fontWeight(700).fontColor(settingsPalette(this.dark).ink).layoutWeight(1)
        SettingsAction({ label: '停止共享', tone: 'warn', controlId: 'pc-host-stop', onAction: () => { this.stop(); } })
      }.width('100%')
      if (this.controlling) {
        this.detail('请在小窗外操作。点回小窗立即接管键鼠。')
        SettingsAction({ label: '撤销键鼠', controlId: 'pc-desktop-revoke',
          onAction: () => { this.desktop.cancel(51, '已撤销键鼠，远端仅可观看。'); this.refresh(); } })
      } else {
        this.detail(this.peer + ' 将能在主屏小窗外点击、拖动和输入。请勿打开敏感内容。')
        Row({ space: 10 }) {
          SettingsAction({ label: '仅观看', controlId: 'pc-desktop-cancel',
            onAction: () => { this.desktop.cancel(51); this.refresh(); } })
          SettingsAction({ label: '同意本次控制', tone: 'warn', controlId: 'pc-desktop-confirm',
            isEnabled: this.desktopUi.ready, onAction: () => { this.approveDesktop(); } })
        }.width('100%').justifyContent(FlexAlign.End)
      }
    }.width('100%').height('100%').padding(14).backgroundColor(settingsPalette(this.dark).app)
  }

  build() {
    Stack() {
      if (this.compact) {
        this.compactPage()
      } else if (this.pcHome && this.panel !== 'manual') {
        this.deskPage()
      } else {
        this.regularPage()
      }
    }.width('100%').height('100%')
  }

  @Builder
  caption(title: string) {
    Text(title).fontSize(19).fontWeight(700).fontColor(desk(this.dark).ink)
  }

  @Builder
  hintLine(label: string, warn: boolean = false, liveMessage: boolean = false) {
    Row({ space: 9 }) {
      DeskIcon({ name: warn ? 'info' : 'shield', extent: 17, tint: warn ? desk(this.dark).red : desk(this.dark).blue })
      Text(liveMessage ? this.message : label).layoutWeight(1).fontSize(13).lineHeight(20).fontColor(warn ? desk(this.dark).red : desk(this.dark).shade)
    }.padding(13).width('100%').borderRadius(13)
      .backgroundColor(warn ? desk(this.dark).rose : desk(this.dark).soft)
  }

  @Builder
  statusDot(ok: () => boolean) {
    Row().width(8).height(8).borderRadius(5).backgroundColor(ok() ? '#16B388' : '#94A3B7')
  }

  @Builder
  liveState() {
    Row({ space: 7 }) {
      this.statusDot(() => this.active() && this.trial.progress >= 17 || this.online)
      Text(this.securityInfo()).fontSize(13).fontWeight(550).fontColor(this.active() ?
        desk(this.dark).green : desk(this.dark).dim).maxLines(2)
    }.margin({ top: 7 })
  }

  // Read @State in the two Row update callbacks. A boolean builder argument
  // would freeze the thumb, track and accessibility label at first render.
  @Builder
  flip(selected: () => boolean, action: () => void, title: string) {
    Row() {
      Row().width(20).height(20).borderRadius(12).backgroundColor('#FFFFFF')
        .translate({ x: selected() ? 18 : 0 }).animation({ duration: 260, curve: Curve.FastOutSlowIn })
    }.width(44).height(26).borderRadius(15).padding(3).backgroundColor(selected() ? desk(this.dark).solid : '#B7C4D8')
      .onClick(action).accessibilityText(title + (selected() ? '，已开启' : '，已关闭')).hoverEffect(HoverEffect.Highlight)
  }

  // Builder arguments are passed by value. Read the live panel inside the
  // nodes so both navigation bars update when the page changes in place.
  private navSelected(target: string, rail: boolean): boolean {
    return !rail && target === 'auth' ? this.sections.includes(this.panel) : this.panel === target;
  }

  @Builder
  navTab(title: string, icon: string, target: string, rail: boolean) {
    Row({ space: 8 }) {
      DeskIcon({ name: icon, tint: this.navSelected(target, rail) ? desk(this.dark).blue : desk(this.dark).shade })
      if (this.deskWidth > 610 || rail) {
        Text(title).fontSize(14).fontWeight(this.navSelected(target, rail) ? 650 : 500)
          .fontColor(this.navSelected(target, rail) ? desk(this.dark).blue : desk(this.dark).shade)
      }
    }.width(rail ? '100%' : this.deskWidth > 610 ? 115 : 46).height(rail ? 46 : 36)
      .padding({ left: rail ? 12 : 0 }).justifyContent(rail ? FlexAlign.Start : FlexAlign.Center)
      .borderRadius(12).accessibilityText(title).hoverEffect(HoverEffect.Highlight)
      .backgroundColor(this.navSelected(target, rail) ? rail ? desk(this.dark).soft : desk(this.dark).paper : Color.Transparent)
      .animation({ duration: 230, curve: Curve.EaseOut }).onClick(() => { this.go(target); })
  }

  @Builder
  desktopBar() {
    Row() {
      Row({ space: 10 }) {
        Image($r('app.media.starrustdesk_app_icon_1024'))
          .width(37).height(37).objectFit(ImageFit.Contain).borderRadius(11).clip(true)
          .shadow({ radius: 6, color: '#242467DF', offsetY: 3 })
          .draggable(false).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
        if (this.deskWidth > 490) {
          Text('芝麻远控').fontWeight(700).fontSize(21).fontColor(desk(this.dark).ink)
        }
      }.layoutWeight(1).onClick(() => { this.go('home'); })
      Row({ space: 2 }) {
        this.navTab('连接', 'link', 'home', false)
        this.navTab('被控安全', 'shield', 'auth', false)
      }.padding(4).backgroundColor(desk(this.dark).nav).borderRadius(16)
      Row() {
        Row({ space: 7 }) {
          this.statusDot(() => this.configured)
          Text(this.configured ? '自建网络' : '设置').fontSize(14).fontColor(desk(this.dark).shade).fontWeight(500)
          DeskIcon({ name: 'down', extent: 14, tint: desk(this.dark).dim })
        }.height(37).padding({ left: 8, right: 8 }).borderRadius(12).hoverEffect(HoverEffect.Highlight)
          .onClick(() => { this.ask('network'); })
      }.layoutWeight(1).justifyContent(FlexAlign.End)
    }.height(80).width('100%').padding({ left: 4 })
  }

  @Builder
  rowLabel(icon: string, title: string, detail: string, tone: string = '') {
    Row({ space: 12 }) {
      Row() {
        DeskIcon({ name: icon, extent: 19, tint: tone === 'mint' ? desk(this.dark).green :
          tone === 'lilac' ? desk(this.dark).purple : desk(this.dark).blue })
      }.width(36).height(36).justifyContent(FlexAlign.Center).borderRadius(12)
        .backgroundColor(tone === 'mint' ? desk(this.dark).greenBg :
          tone === 'lilac' ? desk(this.dark).lilac : desk(this.dark).soft)
      Column({ space: 4 }) {
        Text(title).fontSize(15).fontWeight(600).fontColor(desk(this.dark).ink)
        if (detail) {
          Text(detail).fontSize(13).lineHeight(18).fontColor(desk(this.dark).dim)
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.layoutWeight(1)
  }

  @Builder
  idleAccess() {
    Row({ space: 9 }) {
      this.rowLabel('shield', '可信设备免确认控制', this.admissionMode === 2 ? '仅手动确认时不可用' :
        this.trustedControl ? '本人设备验证通过后可控制主屏' : '仅限已配对的本人设备', 'mint')
      this.flip(() => this.trustedControl, () => { this.changeTrustedControl(); }, '可信设备免确认控制')
    }.width('100%').constraintSize({ minHeight: 72 })
    this.separator()
    Row({ space: 9 }) {
      this.rowLabel('moon', '无人值守', this.trustedControl ? '最小化后保持在线，仅等待可信设备' : '需先开启可信设备免确认控制', 'lilac')
      this.flip(() => this.online, () => { this.listen(true); }, '无人值守')
    }.width('100%').constraintSize({ minHeight: 72 })
  }

  @Builder
  trustedLink() {
    Row({ space: 7 }) {
      this.rowLabel('devices', '可信设备', '', 'mint')
      Text(this.trustCount() + ' 台').fontSize(14).fontColor(desk(this.dark).dim)
      DeskIcon({ name: 'right', extent: 15, tint: desk(this.dark).dim })
    }.width('100%').height(66).hoverEffect(HoverEffect.Highlight)
      .border({ width: { top: 1 }, color: desk(this.dark).rule }).onClick(() => { this.go('trust'); })
  }

  @Builder
  hostCap() {
    Row() {
      this.caption('允许控制本机')
      Blank()
      this.flip(() => this.hostEnabled, () => {
        if (this.hostEnabled) { this.closeListener(); }
        else this.listen();
      }, '允许控制本机')
    }.width('100%')
  }

  @Builder
  computerArt() {
    Image('resource://RAWFILE/pc/equipment.svg').width(150).height(104).objectFit(ImageFit.Contain).draggable(false)
  }

  @Builder
  offlinePanel() {
    Column() {
      this.hostCap()
      Column({ space: 10 }) {
        this.computerArt()
        Text(!this.hostEnabled ? '被控已关闭' : !(this.grants & 1) ? '等待授权' : this.retryAt || this.restarting ?
          '正在恢复在线' : '尚未上线').fontSize(19).fontWeight(700).fontColor(desk(this.dark).ink)
        Text(this.retryAt || this.restarting ? '只恢复等待，新的连接仍需验证' : !this.hostEnabled ? '关闭时，其他设备无法连接这台电脑' :
          !(this.grants & 1) ? '需要屏幕录制权限才能共享画面' : this.trial.state >= 6 ?
          this.trial.reason === 22 ? '连接密码不正确，请重新上线。' :
          this.trial.reason === 24 ? '输入连接密码超时。' : pcHostReason(this.trial.reason, true) :
          this.admissionMode === 2 ? '上线后，来访者需你手动确认' : '重新开启会生成新的一次性密码')
          .fontSize(13).lineHeight(19).fontColor(desk(this.dark).dim).textAlign(TextAlign.Center)
        DeskButton({ label: this.retryAt ? '立即重试' : this.hostEnabled ? '重新上线' : '开启临时协助', tone: 'main',
          active: !this.restarting, action: () => { this.listen(); } })
      }.width('100%').padding({ top: 19, bottom: 19 })
      this.idleAccess()
      this.trustedLink()
    }.padding(22).width('100%')
      .linearGradient({ angle: 164, colors: [[desk(this.dark).ice, 0], [desk(this.dark).paper, 0.68]] })
  }

  @Builder
  codeBox() {
    Row({ space: 6 }) {
      Column({ space: 5 }) {
        Text(this.trial.progress === 25 ? '本人配对验证码 · 请勿转发' : '一次性密码')
          .fontSize(13).fontColor(this.trial.progress === 25 ? desk(this.dark).red : desk(this.dark).dim)
        Text(!this.otpLength && this.trial.progress !== 25 ? '已关闭' :
          this.reveal && this.trial.code ? this.trial.code : '•'.repeat(this.trial.progress === 25 ? 6 : this.otpLength))
          .fontSize(!this.otpLength && this.trial.progress !== 25 ? 15 : 21).fontWeight(600).letterSpacing(2)
          .fontColor(desk(this.dark).ink).maxLines(1).minFontSize(13).maxFontSize(21)
          .privacySensitive(true).copyOption(CopyOptions.None)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (this.otpLength || this.trial.progress === 25) {
        DeskButton({ icon: this.reveal ? 'hide' : 'eye', tone: 'plain', hint: this.reveal ? '隐藏' : '查看',
          action: () => { this.showCode(); } })
        if (this.trial.progress !== 25) {
          DeskButton({ icon: 'refresh', tone: 'plain', hint: '刷新一次性密码', active: !this.busy(),
            action: () => { this.listen(); } })
        }
      } else {
        DeskButton({ label: '开启', tone: 'link', action: () => { this.setup(48); } })
      }
    }.width('100%').constraintSize({ minHeight: 78 }).padding({ left: 16, right: 12, top: 12, bottom: 12 })
      .backgroundColor(desk(this.dark).paper).borderRadius(15).border({ width: 1, color: desk(this.dark).rim })
  }

  @Builder
  waitingPanel() {
    Column() {
      Stack({ alignContent: Alignment.TopEnd }) {
        Image('resource://RAWFILE/pc/equipment.svg').width('38%').constraintSize({ maxWidth: 204 })
          .height(119).objectFit(ImageFit.Contain).margin({ right: 6, top: 49 })
          .hitTestBehavior(HitTestMode.None)
        Column() {
          this.hostCap()
          this.liveState()
          Text('本机 ID').fontSize(14).fontColor(desk(this.dark).dim).margin({ top: 28 })
          Row({ space: 5 }) {
            Text(this.showId()).fontSize(34).fontWeight(650).letterSpacing(0.8).fontColor(desk(this.dark).ink)
              .maxLines(1).minFontSize(18).maxFontSize(34).height(44).layoutWeight(1)
            DeskButton({ icon: 'copy', tone: 'plain', hint: '复制本机 ID', extent: 32,
              action: () => { this.copyId(); } })
          }.width('68%').margin({ bottom: 18 })
          if (this.admissionMode === 2) {
            this.hintLine('仅手动确认 · 无需向对方提供密码')
          } else {
            this.codeBox()
          }
        }.alignItems(HorizontalAlign.Start).padding({ top: 22, left: 22, right: 22 }).width('100%')
      }.width('100%').linearGradient({ angle: 152, colors: [[desk(this.dark).well, 0], [desk(this.dark).ice, 0.63],
        [desk(this.dark).paper, 1]] })
      Column() {
        if (this.trial.admission === 4) {
          this.hintLine(this.visitor(this.trial.peerTail ?? 0) + ' 正在申请访问。请通过其他方式核实对方身份。', true)
          Row({ space: 10 }) {
            DeskButton({ label: '拒绝', tone: 'danger', action: () => { this.stop(); } })
            DeskButton({ label: '手动确认本次', tone: 'main', action: () => { this.manualVisit(); } })
          }
        } else if (this.trial.progress === 25) {
          this.hintLine('只在你本人的主控端输入验证码。若不是本人发起，请拒绝。', true)
          if (pcHostTrustHint(this.trial.trustCheck ?? 0)) {
            Text(pcHostTrustHint(this.trial.trustCheck ?? 0)).fontSize(13).fontColor(desk(this.dark).shade)
          }
          DeskButton({ label: '拒绝连接', tone: 'danger', wide: true, action: () => { this.stop(); } })
        } else {
          if (!this.trustedControl && (this.admissionMode === 1 || this.admissionMode === 3) && this.trial.state === 1) {
            this.channelChoices(false)
          }
          this.idleAccess()
          this.trustedLink()
        }
        Row().height(15)
        DeskButton({ label: '被控安全设置', icon: 'shield', wide: true, action: () => { this.go('auth'); } })
      }.padding({ top: 9, right: 22, left: 22, bottom: 22 }).width('100%')
    }.width('100%')
  }

  @Builder
  channelChoices(live: boolean) {
    Column({ space: 8 }) {
      if (!live || (this.channels & 1) !== 0) {
        Row({ space: 8 }) {
          this.rowLabel('copy', '同步文字剪贴板', '仅同步授权键鼠后新复制的文字，仅观看时不共享')
          this.flip(() => (this.channels & 1) !== 0, () => { this.changeChannel(1); }, '同步文字剪贴板')
        }.width('100%').constraintSize({ minHeight: 52 })
      }
      if (!live || (this.channels & 2) !== 0) {
        Row({ space: 8 }) {
          this.rowLabel('controls', '共享系统声音', '仅本次播放声音，不采集麦克风')
          this.flip(() => (this.channels & 2) !== 0, () => { this.changeChannel(2); }, '共享系统声音')
        }.width('100%').constraintSize({ minHeight: 52 })
      }
      if (!live && this.channels) {
        Text(this.channels === 3 ? '本次已选择：文字剪贴板、系统声音' :
          this.channels === 1 ? '本次已选择：文字剪贴板' : '本次已选择：系统声音')
          .fontSize(13).fontColor(desk(this.dark).blue).width('100%')
      }
      if (live && (this.channels & 1) && !((this.trial.media ?? 0) & 1)) {
        Text(this.controlling ? '主控未开启文字同步' : '等待本机授权键鼠，暂未同步文字')
          .fontSize(13).fontColor(desk(this.dark).dim).width('100%')
      }
      if (live && (this.channels & 2) && !((this.trial.media ?? 0) & 2)) {
        Text('主控未开启声音，暂未传送音频').fontSize(13).fontColor(desk(this.dark).dim).width('100%')
      }
    }.padding(11).width('100%').backgroundColor(desk(this.dark).well).borderRadius(15)
  }

  @Builder
  sharingPanel() {
    Column({ space: 12 }) {
      Row() {
        Text(this.trustedVisit ? '可信设备已连接' : this.online ? '可信设备待机中' : this.controlling ? '正在被控制' : '正在共享屏幕').fontSize(19).fontWeight(700).fontColor(desk(this.dark).ink)
        Blank()
        if (this.trial.state === 5) {
          Text(this.elapsed).fontSize(14).fontWeight(600).fontColor(desk(this.dark).green)
        }
      }.width('100%')
      Row({ space: 7 }) {
        this.statusDot(() => true)
        Text(this.online ? '正在最小化' : '已加密 · ' + (this.controlling ? '允许键鼠' : '仅观看'))
          .fontSize(13).fontColor(desk(this.dark).green)
      }.width('100%')
      this.computerArt()
      this.caption(this.online ? this.showId() : this.visitor(this.trial.peerTail ?? 0))
      Text(this.online ? '仅可信设备可连接' : routeLabel(this.trial.route ?? 0))
        .fontSize(13).fontColor(desk(this.dark).dim)
      if (!this.online) {
        if (this.channels && this.trial.state === 5) { this.channelChoices(true) }
        if (this.desktopUi.pending) {
          this.hintLine('确认后窗口会最小化，对方可以用键鼠操作主屏。点回任务栏中的芝麻远控即可接管。')
          Row({ space: 10 }) {
            DeskButton({ label: '仅观看', action: () => { this.desktop.cancel(51); this.refresh(); } })
            DeskButton({ label: '同意本次控制', tone: 'main', active: this.desktopUi.ready,
              action: () => { this.approveDesktop(); } })
          }
        } else {
          this.hintLine('对方可以看到整个主屏，包括通知。你可以随时停止共享。')
          if (this.desktopUi.note) { this.detail(this.desktopUi.note) }
          DeskButton({ label: this.controlling ? '撤销键鼠，改为仅观看' : this.trial.viewOnly ? '对方选择了仅观看' : '允许本次键鼠控制',
            active: this.controlling || (this.trial.frames > 0 && this.canControlVisit()), wide: true,
            action: () => {
              if (this.controlling) { this.desktop.cancel(51); this.refresh(); }
              else this.requestDesktop(false);
            } })
        }
      }
      DeskButton({ label: this.online ? '本机接管并退出待机' : '停止共享', icon: 'stop', wide: true, tone: 'danger',
        action: () => { if (this.online) this.takeBack(9); else this.stop(); } })
    }.width('100%').padding(22)
      .linearGradient({ angle: 164, colors: [[desk(this.dark).ice, 0], [desk(this.dark).paper, 0.68]] })
  }

  @Builder
  policyChoices(names: string[], selected: () => number, base: number) {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      ForEach(names, (value: string, index: number) => {
        Text(value).fontSize(13).fontWeight(550).fontColor(index === selected() ?
          desk(this.dark).blue : desk(this.dark).dim).borderRadius(9)
          .padding({ top: 9, bottom: 9, left: 12, right: 12 }).margin(2)
          .backgroundColor(index === selected() ? desk(this.dark).paper : Color.Transparent)
          .accessibilityText(value + (index === selected() ? '，已选中' : ''))
          .onClick(() => { if (index !== selected()) this.setup(base + index); })
      }, (name: string): string => name)
    }.width('100%').backgroundColor(desk(this.dark).well).padding(4).borderRadius(13)
  }

  @Builder
  authPage() {
    Column({ space: 8 }) {
      this.caption('连接验证方式')
      this.policyChoices(this.modes, () => this.admissionMode, 60)
      this.detail(this.trustedControl ? '仅本人可信设备验证通过后可免确认。其他设备仍需本机批准；切到仅手动确认会关闭免确认。' :
        this.admissionMode === 0 ? '密码通过后，仍需你在本机确认来访。' :
        this.admissionMode === 1 ? '密码验证通过后进入系统选屏。首次配对仍需二次验证。' :
        this.admissionMode === 2 ? '由你在本机逐次批准，不接受密码登录或无人值守。' :
        '对方输入密码前，你可以直接批准本次来访。输错密码则拒绝。')
      this.detail('手动批准不能登记信任。普通来访仍需分别授权选屏和键鼠控制。')
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 16, bottom: 14 })
    this.separator()
    Row({ space: 8 }) {
      this.rowLabel('wifi', '自动等待连接', '打开应用时自动上线；手动上线后，正常断开也会继续等待')
      this.flip(() => this.resumeWaiting, () => { this.setup(this.resumeWaiting ? 80 : 81); }, '自动等待连接')
    }.width('100%').constraintSize({ minHeight: 72 })
    this.separator()
    Column({ space: 9 }) {
      this.caption('普通协助时长')
      this.policyChoices(this.limits, () => this.limitIndex, 70)
      this.detail('从会话开始计时。即使不限时，撤销权限、锁屏或断网仍会停止。')
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 15, bottom: 15 })
    this.separator()
    Row({ space: 10 }) {
      this.rowLabel('key', '一次性密码', this.admissionMode === 2 ? '保留设置，切回密码验证后生效' : '用于临时协助，使用后自动更新')
      this.flip(() => this.otpLength > 0, () => { this.setup(this.otpLength ? 40 : 48); }, '一次性密码')
    }.width('100%').constraintSize({ minHeight: 70 })
    if (this.otpLength > 0) {
      this.separator()
      Row() {
        this.rowLabel('controls', '密码长度', '')
        Row({ space: 3 }) {
          ForEach([6, 8, 10], (value: number) => {
            Text(value + ' 位').fontSize(13).fontWeight(550).fontColor(this.otpLength === value ?
              desk(this.dark).blue : desk(this.dark).dim).borderRadius(9).padding({ top: 7, bottom: 7, left: 11, right: 11 })
              .backgroundColor(this.otpLength === value ? desk(this.dark).paper : Color.Transparent)
              .onClick(() => { if (this.otpLength !== value) this.setup(40 + value); })
          })
        }.backgroundColor(desk(this.dark).well).padding(4).borderRadius(12)
      }.width('100%').constraintSize({ minHeight: 70 })
    }
    this.separator()
    Row({ space: 8 }) {
      this.rowLabel('lock', '永久密码', this.permanent ?
        (this.admissionMode === 2 ? '已设置 · 仅手动确认时不可用' : '已设置 · 仅用于本人设备') : '未设置 · 不影响临时协助')
      if (this.permanent) {
        DeskButton({ label: '删除', tone: 'danger', action: () => { this.ask('deletePassword'); } })
      }
      DeskButton({ label: this.permanent ? '更改' : '设置', tone: 'link', action: () => { this.ask('password'); } })
    }.width('100%').constraintSize({ minHeight: 70 })
    this.separator()
    this.idleAccess()
    this.separator()
    this.alwaysRow('shield', '二次验证', '新设备或来源变化时，需在本机重新确认', '始终开启')
    this.separator()
    Row({ space: 7 }) {
      this.rowLabel('wifi', 'IP 白名单', '仅限制来访地址，不替代身份验证')
      Text(this.lanOnly ? '仅本机网段' : '未限制').fontSize(14).fontColor(desk(this.dark).dim)
      DeskIcon({ name: 'right', tint: desk(this.dark).dim, extent: 15 })
    }.width('100%').constraintSize({ minHeight: 70 }).hoverEffect(HoverEffect.Highlight)
      .onClick(() => { this.ask('scope'); })
    this.hintLine('仅凭设备 ID 无法获得控制权。密码验证不代替键鼠授权。')
  }

  @Builder
  separator() {
    Divider().color(desk(this.dark).rule).strokeWidth(1)
  }

  @Builder
  alwaysRow(icon: string, label: string, description: string, stateText: string) {
    Row({ space: 9 }) {
      this.rowLabel(icon, label, description, 'mint')
      Text(stateText).fontWeight(600).fontSize(13).fontColor(desk(this.dark).green)
    }.width('100%').constraintSize({ minHeight: 70 })
  }

  @Builder
  grantRow(mask: number, icon: string, title: string, description: string) {
    Row({ space: 9 }) {
      this.rowLabel(icon, title, description)
      this.flip(() => (this.grants & mask) !== 0, () => { this.ask('permissions'); }, title)
    }.width('100%').constraintSize({ minHeight: 70 })
    this.separator()
  }

  @Builder
  permissionsPage() {
    this.grantRow(1, 'pc', '屏幕录制', '用于共享主屏，关闭后停止共享')
    this.grantRow(2, 'mouse', '设备控制', '允许授权键盘和鼠标，关闭后不可控制')
    this.alwaysRow('bell', '被控状态提示', '共享期间显示连接状态和停止入口', '始终显示')
    this.separator()
    this.alwaysRow('lock', '锁屏停止共享', '重新解锁后需手动开启服务', '始终开启')
    this.hintLine('请前往系统设置 → 应用 → 芝麻远控 → 权限，管理屏幕录制和设备控制。')
    Row({ space: 9 }) {
      DeskButton({ icon: 'refresh', label: '刷新授权状态', action: () => { this.syncHome(); } })
      DeskButton({ label: '开启临时协助', active: (this.grants & 1) !== 0 && !this.active(),
        tone: 'main', action: () => { this.go('home'); this.listen(); } })
    }.width('100%').margin({ top: 17 })
  }

  @Builder
  trustedPage() {
    if (!this.trustCount()) {
      Text('尚未添加可信设备').width('100%').textAlign(TextAlign.Center).fontSize(14)
        .fontColor(desk(this.dark).dim).padding(37)
    } else {
      ForEach(this.slots, (slot: number, index: number) => {
        if (slot > 0) {
          Row({ space: 8 }) {
            this.rowLabel('pc', (index + 1) + ' · ' + this.visitor(slot % 100000),
              this.trustDescription(index) + ' · 剩余 ' + Math.floor(slot / 100000) + ' 天', 'mint')
            DeskButton({ label: '移除', tone: 'danger', action: () => {
              this.ask('forget', index);
            } })
          }.width('100%').constraintSize({ minHeight: 70 })
          this.separator()
        }
      }, (slot: number, index: number) => index + ':' + slot + ':' + this.issued[index])
    }
    Row({ space: 10 }) {
      DeskButton({ label: '配对本人设备', icon: 'plus', tone: 'main', active: !this.busy() && !this.online,
        action: () => { this.ask(this.permanent ? 'pair' : 'password'); } })
      if (this.trustCount()) {
        DeskButton({ label: '全部移除', tone: 'plain', action: () => { this.ask('forget'); } })
      }
    }.width('100%').margin({ top: 14, bottom: 20 })
    this.hintLine('只信任你自己的设备。移除后需要重新配对。更改永久密码会清除所有设备信任。')
  }

  @Builder
  historyPage() {
    if (this.history.length) {
      ForEach(this.history, (item: string) => {
        Text(item).fontSize(14).fontColor(desk(this.dark).shade).width('100%').padding({ top: 16, bottom: 16 })
        this.separator()
      }, (item: string, i: number) => i + ':' + item)
    } else {
      Text('暂无连接记录').width('100%').textAlign(TextAlign.Center).fontSize(14)
        .fontColor(desk(this.dark).dim).padding(37)
    }
    this.hintLine('只在本机显示最近 5 条状态，不记录密码、输入内容或屏幕画面。')
  }

  @Builder
  rail() {
    Column({ space: 5 }) {
      this.navTab('身份验证', 'key', 'auth', true)
      this.navTab('系统权限', 'controls', 'permission', true)
      this.navTab('可信设备', 'devices', 'trust', true)
      this.navTab('文件收件箱', 'folder', 'files', true)
      this.navTab('连接记录', 'clock', 'log', true)
      Column() {
        Text('本机被控').fontSize(13).fontColor(desk(this.dark).dim)
        this.liveState()
        if (this.active() && this.trial.state >= 2) {
          DeskButton({ label: '本机接管', tone: 'danger', wide: true, action: () => { this.stop(); } })
            .margin({ top: 14 })
        }
      }.alignItems(HorizontalAlign.Start).width('100%').padding(12).margin({ top: 10 })
        .border({ width: { top: 1 }, color: desk(this.dark).rule })
    }.padding(14).width('100%').borderRadius(21).backgroundColor(desk(this.dark).paper)
      .border({ width: 1, color: desk(this.dark).rule })
  }

  @Builder
  preferences() {
    Column() {
      Row() {
        Column({ space: 5 }) {
          Text(this.titles[this.sections.indexOf(this.panel)] ?? '')
            .fontSize(19).fontWeight(700).fontColor(desk(this.dark).ink)
          Text(this.descriptions[this.sections.indexOf(this.panel)] ?? '').fontColor(desk(this.dark).dim).fontSize(13)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        DeskButton({ label: '首页', icon: 'back', tone: 'plain', action: () => { this.go('home'); } })
      }.width('100%').margin({ bottom: 14 })
      if (this.panel === 'permission') {
        this.permissionsPage()
      } else if (this.panel === 'trust') {
        this.trustedPage()
      } else if (this.panel === 'files') {
        this.inboxPage()
      } else if (this.panel === 'log') {
        this.historyPage()
      } else {
        this.authPage()
      }
      if (this.message && !this.popup) { this.hintLine('', true, true) }
    }.padding(23).width('100%').borderRadius(21).backgroundColor(desk(this.dark).paper)
      .border({ width: 1, color: desk(this.dark).rule })
  }

  @Builder
  modalTitle(label: string) {
    Row() {
      this.caption(label)
      Blank()
      DeskButton({ icon: 'close', hint: '关闭', tone: 'plain', extent: 32, action: () => {
        if (this.trial.state === 2) this.stop();
        this.dismiss();
      } })
    }.width('100%')
  }

  @Builder
  passwordField(again: boolean) {
    TextInput({ text: again ? this.repeated : this.password, placeholder: again ? '再次输入永久密码' : '输入新的永久密码' })
      .type(InputType.Password).enableAutoFill(false).maxLength(64).copyOption(CopyOptions.None)
      .fontSize(15).fontColor(desk(this.dark).ink).height(46).borderRadius(14)
      .backgroundColor(desk(this.dark).well).onChange((text: string) => {
        if (again) this.repeated = text;
        else this.password = text;
        this.message = '';
      })
  }

  @Builder
  filesVisit() {
    this.modalTitle('文件传输请求')
    this.caption(this.visitor(this.trial.peerTail ?? 0))
    this.detail('已加密 · ' + routeLabel(this.trial.route ?? 0) + '。不共享屏幕、键鼠或剪贴板。请核对对方身份。')
    if (this.trial.admission === 1 || this.trial.admission === 2) {
      this.hintLine('本次未经密码验证。请通过其他方式确认来访者身份。', true)
    }
    Row({ space: 8 }) {
      this.rowLabel('devices', '允许接收文件', '保存到本机收件箱，不自动打开或覆盖文件')
      this.flip(() => this.allowIncoming, () => { this.allowIncoming = !this.allowIncoming; }, '允许接收文件')
    }.width('100%')
    this.detail('只允许对方下载你选择的普通文件，最多选择 32 个。')
    if (this.selectedFiles.length) {
      Text(this.selectedFiles.join('、')).fontSize(13).fontColor(desk(this.dark).ink).width('100%')
        .privacySensitive(true)
    }
    Row({ space: 8 }) {
      DeskButton({ label: this.picking ? '选择中…' : '选择要分享的文件', icon: 'folder',
        active: !this.picking, action: () => { this.selectFiles(); } })
      if (this.selectedFiles.length) {
        DeskButton({ label: '清空', tone: 'link', active: !this.picking, action: () => {
          this.hostFiles.reset();
          this.selectedFiles = [];
        } })
      }
    }.width('100%')
    if (this.fileNote) { this.hintLine(this.fileNote, true) }
    Row({ space: 9 }) {
      DeskButton({ label: '拒绝', tone: 'danger', action: () => { this.stop(); } })
      Blank()
      DeskButton({ label: '允许本次传输', tone: 'main', active: !this.picking &&
        (this.allowIncoming || this.selectedFiles.length > 0), action: () => { this.approveFiles(); } })
    }.width('100%')
  }

  @Builder
  filesActive() {
    Column({ space: 14 }) {
      this.caption('正在传输文件')
      this.detail('已加密 · ' + routeLabel(this.trial.route ?? 0) + ' · ' + this.elapsed)
      this.detail(this.visitor(this.trial.peerTail ?? 0) + ' · 未共享桌面和键鼠')
      this.hintLine('本次接收 ' + (this.trial.received ?? 0) + ' 个 · 发出 ' + (this.trial.sentFiles ?? 0) +
        ' 个 · ' + ((this.trial.fileBytes ?? 0) / 1048576).toFixed(2) + ' MB')
      if (this.trial.rejectedFiles) {
        this.hintLine('已拒绝 ' + this.trial.rejectedFiles + ' 项。请核对文件名、大小和共享范围。', true)
      }
      this.detail('结束后在「被控安全 → 文件收件箱」另存。')
      DeskButton({ label: '停止文件传输', icon: 'stop', tone: 'danger', wide: true, action: () => { this.stop(); } })
    }.width('100%').padding(22)
  }

  @Builder
  inboxPage() {
    this.hintLine('只列出完整接收的文件。请核实来源后另存，收件箱中的文件不会自动分享。')
    if (!this.inboxNames.length) { this.detail('目前没有收到的文件') }
    ForEach(this.inboxNames, (name: string) => {
      Row({ space: 6 }) {
        Text(name).layoutWeight(1).fontSize(14).fontColor(desk(this.dark).ink).privacySensitive(true)
        DeskButton({ label: '另存为', tone: 'link', active: !this.fileBusy && !this.busy(),
          action: () => { this.saveInbox(name, false); } })
        DeskButton({ label: '移除', tone: 'danger', active: !this.fileBusy && !this.busy(),
          action: () => { this.ask('eraseFile'); this.inboxRemove = name; } })
      }.width('100%').constraintSize({ minHeight: 56 })
      this.separator()
    }, (name: string): string => name)
    DeskButton({ label: '刷新', icon: 'refresh', action: () => { this.refreshInbox(); } })
  }

  @Builder
  visit() {
    this.modalTitle('收到连接请求')
    Row({ space: 13 }) {
      Image('resource://RAWFILE/pc/device0.svg').width(64).height(52).objectFit(ImageFit.Contain)
      Column({ space: 6 }) {
        this.caption(this.visitor(this.trial.peerTail ?? 0))
        Text('已加密 · ' + routeLabel(this.trial.route ?? 0)).fontSize(13).fontColor(desk(this.dark).green)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.padding(12).borderRadius(14).backgroundColor(desk(this.dark).well).width('100%')
    if (this.trial.access === 2) {
      this.hintLine(this.trustedControl ? '只信任本人的主控。确认后该设备下次通过验证即可免确认查看和控制主屏。' :
        '请核对设备，只信任本人主控。登记信任不会自动开启免确认控制。', true)
    } else if (this.trial.admission === 1) {
      this.hintLine('对方未经密码验证。请另行核对来访者身份，只批准你认识的人。', true)
    } else if (!this.canControlVisit()) {
      this.hintLine(this.trial.viewOnly ? '对方选择了仅观看，本次不会启用键鼠。' : '键鼠权限或本机接管监听不可用，当前只能共享画面。')
    } else {
      this.hintLine('对方可看到主屏及通知。键鼠控制还需要在本机单独确认。')
    }
    if ([1, 4, 6, 7].includes(this.trial.trustCheck ?? 0) && this.trial.access !== 2) {
      Text('本次需现场确认。' + pcHostTrustHint(this.trial.trustCheck ?? 0))
        .fontSize(13).fontColor(desk(this.dark).shade).width('100%')
    }
    if (!this.trial.viewOnly && this.trial.access !== 2) { this.channelChoices(false) }
    Row({ space: 9 }) {
      DeskButton({ label: '拒绝', tone: 'danger', action: () => { this.stop(); } })
      Blank()
      if (this.trial.access === 2) {
        DeskButton({ label: '信任并共享主屏', tone: 'main', action: () => { this.acceptVisit(false); } })
      } else {
        DeskButton({ label: (this.channels & 2) ? '观看并收听' : '仅观看',
          tone: this.canControlVisit() ? 'plain' : 'main', action: () => { this.acceptVisit(false); } })
        if (this.canControlVisit()) {
          DeskButton({ label: '允许控制', tone: 'main', action: () => { this.acceptVisit(true); } })
        }
      }
    }.width('100%')
  }

  @Builder
  dialogContent() {
    if (this.trial.state === 2 && !this.online) {
      if (this.trial.files) { this.filesVisit() } else { this.visit() }
    } else if (this.popup === 'eraseFile') {
      this.modalTitle('从收件箱移除？')
      Text(this.inboxRemove).fontSize(14).fontColor(desk(this.dark).ink).privacySensitive(true)
      this.detail('仅删除本机收件箱中的文件，不会影响已另存的副本。')
      DeskButton({ label: '确认移除', tone: 'danger', wide: true,
        action: () => { this.saveInbox(this.inboxRemove, true); } })
    } else if (this.popup === 'password') {
      this.modalTitle(this.permanent ? '更改永久密码' : '设置永久密码')
      this.detail('12–64 位，包含英文字母和数字，不含空格。请勿与其他账号共用。')
      this.passwordField(false)
      this.passwordField(true)
      if (this.permanent) { this.hintLine('更改后，所有可信设备都需重新配对。', true) }
      DeskButton({ label: '保存到本机', tone: 'main', wide: true,
        active: !!this.password && !!this.repeated, action: () => { this.setup(1); } })
    } else if (this.popup === 'deletePassword') {
      this.modalTitle('删除永久密码？')
      this.detail('保留固定 ID，移除所有可信设备并停止等待。再次开启后只能用一次性密码请求临时协助。')
      if (!this.otpLength) { this.hintLine('请先开启一次性密码，再删除永久密码。', true) }
      DeskButton({ label: '确认删除', tone: 'danger', wide: true, active: this.otpLength > 0,
        action: () => { this.setup(41); } })
    } else if (this.popup === 'needPassword') {
      this.modalTitle('先设置永久密码')
      this.detail('使用密码验证时，关闭一次性密码前需先设置永久密码。')
      DeskButton({ label: '设置永久密码', tone: 'main', wide: true, action: () => { this.ask('password'); } })
    } else if (this.popup === 'forget') {
      this.modalTitle(this.removeIndex < 0 ? '移除全部可信设备？' : '移除此设备？')
      if (this.removeIndex >= 0) {
        this.detail((this.removeIndex + 1) + ' · ' + this.visitor(this.slots[this.removeIndex] % 100000) +
          ' · ' + this.trustDescription(this.removeIndex))
      }
      this.detail('移除后需要重新配对。正在进行的连接将停止。')
      DeskButton({ label: '确认移除', tone: 'danger', wide: true,
        action: () => { this.forgetTrusted(); } })
    } else if (this.popup === 'network') {
      this.modalTitle(this.configured ? '自建网络' : '网络与设置')
      this.detail(this.configured ? '本机被控仅使用已配置的自建 ID 服务。进入网络设置时会停止等待来访。' :
        '通过固定 ID 接收来访，需要先配置自建 ID 服务器和公钥。也可使用局域网邀请。')
      DeskButton({ label: '服务器设置', icon: 'wifi', wide: true, tone: 'main', action: () => {
        this.settingsCategory = 'network'; this.go('settings');
      } })
      DeskButton({ label: '全部设置', icon: 'controls', wide: true, action: () => {
        this.settingsCategory = 'home'; this.go('settings');
      } })
      DeskButton({ label: '高级 · 手动指定主控或局域网邀请', wide: true, tone: 'plain',
        action: () => { this.go('manual'); } })
    } else if (this.popup === 'scope') {
      this.modalTitle('IP 白名单')
      this.detail('仅本机网段：只接受与这台电脑 IPv4 前三段相同的局域网来源，不允许中继。')
      DeskButton({ label: '未限制', icon: !this.lanOnly ? 'check' : '', wide: true,
        action: () => { this.setup(51); } })
      DeskButton({ label: '仅本机网段', icon: this.lanOnly ? 'check' : '', wide: true,
        action: () => { this.setup(52); } })
    } else if (this.popup === 'permissions') {
      this.modalTitle('管理系统权限')
      this.detail('请打开鸿蒙系统设置 → 应用 → 芝麻远控 → 权限，分别管理屏幕录制和设备控制。关闭权限后请返回本页刷新。')
      DeskButton({ label: '刷新授权状态', icon: 'refresh', tone: 'main', wide: true,
        action: () => { this.syncHome(); this.dismiss(); } })
    } else if (this.popup === 'pair') {
      this.modalTitle('配对本人设备')
      this.detail('在支持可信设备 V2 的主控（如官方 RustDesk 1.5.3）输入本机 ID，使用永久密码连接。二次验证时勾选「信任此设备」，最后回到本机确认。')
      this.hintLine('不要使用一次性密码配对，也不要向他人提供验证码。')
      DeskButton({ label: this.active() ? '查看本机 ID' : '开启并等待配对', tone: 'main', wide: true,
        action: () => { this.go('home'); if (!this.active()) this.listen(); } })
    } else if (this.popup === 'needTrustedControl') {
      this.modalTitle('请先开启可信设备免确认控制')
      this.detail('无人值守只负责在后台持续等待可信设备。请先在「身份验证」开启免确认控制，再单独开启无人值守。')
      DeskButton({ label: '前往身份验证', tone: 'main', wide: true, action: () => { this.go('auth'); } })
    } else if (this.popup === 'trustedControl') {
      this.modalTitle('开启可信设备免确认控制？')
      this.detail('上线后，所有已配对的本人设备通过永久密码和可信凭证验证，即可查看主屏及通知、操作键鼠。连接时窗口会最小化，点击任务栏图标可立即接管。')
      this.hintLine('仅观看不会启用键鼠。不会自动共享剪贴板、声音或文件。其他设备仍需本机确认，无人值守需另行开启。')
      DeskButton({ label: '确认开启', tone: 'main', wide: true, action: () => { this.setup(83); } })
    } else if (this.popup === 'standby') {
      this.modalTitle('开启无人值守？')
      this.detail('窗口将最小化，在后台持续等待可信设备。每次仍验证永久密码和可信凭证，断开后继续等待。待机期间不接受临时协助。')
      this.hintLine('点击任务栏的芝麻远控即可接管。锁屏或撤销权限后停止，不自动恢复。')
      DeskButton({ label: '同意并最小化', tone: 'main', wide: true,
        action: () => { this.confirmStandby(); } })
    }
    if (this.message) { this.hintLine('', true, true) }
  }

  @Builder
  deskDialog() {
    Stack() {
      Row().width('100%').height('100%').backgroundColor('#5511223B')
        .onClick(() => { if (this.trial.state !== 2) this.dismiss(); })
      Scroll() {
        Column({ space: 16 }) {
          this.dialogContent()
        }.padding(24).width('100%')
      }.width('92%').constraintSize({ maxWidth: 458, maxHeight: '92%' })
        .backgroundColor(desk(this.dark).paper).borderRadius(22)
        .shadow({ radius: 34, color: '#24213760', offsetY: 12 })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.954, y: 0.954 }))
          .combine(TransitionEffect.translate({ y: 10 })).animation({
            duration: 320, curve: curves.cubicBezierCurve(0.21, 1.25, 0.35, 1) }))
    }.width('100%').height('100%').zIndex(20).transition(TransitionEffect.OPACITY.animation({ duration: 175 }))
  }

  @Builder
  hostColumn() {
    Column({ space: 12 }) {
      Column() {
        if (this.online || (this.hostEnabled && this.trial.state >= 3 && this.trial.state <= 5)) {
          if (this.trial.files && !this.online) { this.filesActive() } else { this.sharingPanel() }
        } else if (this.hostEnabled && this.active()) {
          this.waitingPanel()
        } else {
          this.offlinePanel()
        }
      }.width('100%').borderRadius(21).backgroundColor(desk(this.dark).paper)
        .border({ width: 1, color: desk(this.dark).rule }).clip(true)
        .shadow({ radius: 14, offsetY: 3, color: '#08163265' })
      if (this.message && !this.popup) { this.hintLine('', true, true) }
    }.width('100%').padding({ bottom: 12 })
  }

  @Builder
  controller() {
    ConnectionPage({ homeTabActive: this.pageVisible && this.panel === 'home', pcPane: true,
      pcWatch: this.outboundWatch, pcRelay: this.outboundRelay,
      onPcOptions: (watch: boolean, relay: boolean) => {
        this.outboundWatch = watch;
        this.outboundRelay = relay;
      },
      pcDialTicket: (target: string): number => this.dialTicket(target),
      beforeRemote: (target: string, ticket: number): boolean => this.beforeDial(target, ticket) })
  }

  @Builder
  workspace() {
    if (this.panel === 'settings') {
      SettingsPage({ settingsCategory: $settingsCategory, tabBarInset: 16,
        openHostSecurity: () => { this.go('auth'); } })
    } else if (this.panel === 'home') {
      if (this.deskWidth > 760) {
        Row({ space: this.deskWidth > 880 ? 18 : 13 }) {
          Scroll() { this.hostColumn() }.align(Alignment.Top).layoutWeight(0.84).height('100%').scrollBar(BarState.Off)
          Column() { this.controller() }.layoutWeight(1.16).height('100%')
        }.width('100%').height('100%').alignItems(VerticalAlign.Top)
      } else {
        Scroll() {
          Column() {
            this.hostColumn()
            Column() { this.controller() }.height(560).width('100%')
          }.width('100%')
        }.align(Alignment.Top).width('100%').height('100%')
      }
    } else {
      Scroll() {
        if (this.deskWidth > 760) {
          Row({ space: 18 }) {
            Column() { this.rail() }.layoutWeight(0.36)
            Column() { this.preferences() }.layoutWeight(1)
          }.width('100%').alignItems(VerticalAlign.Top)
        } else {
          Column({ space: 12 }) {
            this.rail()
            this.preferences()
          }.width('100%')
        }
      }.height('100%').width('100%').align(Alignment.Top)
    }
  }

  @Builder
  deskPage() {
    Stack() {
      Column() {
        this.desktopBar()
        Column() { this.workspace() }.width('100%').layoutWeight(1)
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 5 }))
            .animation({ duration: 260, curve: Curve.EaseOut }))
      }.width('100%').constraintSize({ maxWidth: 1320 }).height('100%')
        .padding({ left: this.deskWidth <= 760 ? 12 : 22, right: this.deskWidth <= 760 ? 12 : 22, bottom: 12 })
        .enabled(!this.popup && (this.trial.state !== 2 || this.trustedVisit))
      if (this.popup || (this.trial.state === 2 && !this.online)) { this.deskDialog() }
    }.width('100%').height('100%').backgroundColor(desk(this.dark).base)
      .radialGradient({ center: ['5%', '0%'], radius: '80%', colors: [[desk(this.dark).ice, 0], [desk(this.dark).base, 0.8]] })
      .onAreaChange((_old: Area, area: Area) => { this.deskWidth = Number(area.width); })
  }

  @Builder
  regularPage() {
    Column() {
      Row({ space: 14 }) {
        SettingsAction({ icon: 'back', accessibleLabel: '返回设置', onAction: () => {
          if (this.pcHome) { this.go('home'); return; }
          PcHostDemo.detach(this.dispose);
          this.getUIContext().getRouter().back();
        } })
        Text('允许控制本机').fontSize(24).fontWeight(700).fontColor(settingsPalette(this.dark).ink)
        Blank()
        Text('Beta').fontSize(13).fontColor(settingsPalette(this.dark).blue)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor(settingsPalette(this.dark).blueSoft).borderRadius(12)
      }.width('100%').constraintSize({ maxWidth: 720 }).padding({ top: 20, bottom: 18 })

      Row({ space: 10 }) {
        Row().width(9).height(9).borderRadius(5).backgroundColor(this.active() ?
          (this.controlling ? settingsPalette(this.dark).red : settingsPalette(this.dark).green) :
          settingsPalette(this.dark).muted)
        Text(!this.hostEnabled ? '本机被控已关闭' : this.online ? '正在开启可信设备后台控制' :
          this.trial.state === 0 ? '未上线 · 等待本机操作' :
          pcHostState(this.trial.state, this.controlling, this.trial.progress, this.desktop.mode !== 0, this.trial.access)).id('pc-host-state')
          .fontSize(16).fontWeight(600).layoutWeight(1).fontColor(settingsPalette(this.dark).ink)
        if (this.desktop.mode !== 0 && this.controlling) {
          SettingsAction({ label: '撤销键鼠', controlId: 'pc-desktop-revoke',
            onAction: () => { this.desktop.cancel(51, '已撤销键鼠，远端仅可观看。'); this.refresh(); } })
        }
        if (this.hostEnabled && this.active() && !this.online) {
          SettingsAction({ label: this.trial.state < 3 ? '取消邀请' : '停止共享', tone: 'warn',
            controlId: 'pc-host-stop', onAction: () => { this.stop(); } })
        }
      }.width('100%').constraintSize({ maxWidth: 720 }).padding(16)
        .backgroundColor(this.controlling ? settingsPalette(this.dark).redSoft : settingsPalette(this.dark).blueSoft)
        .borderRadius(16).margin({ bottom: 12 })
      Scroll() {
        Column({ space: 18 }) {
          Row({ space: 12 }) {
            Text('允许控制本机').fontSize(17).fontWeight(600).layoutWeight(1)
              .fontColor(settingsPalette(this.dark).ink)
            Toggle({ type: ToggleType.Switch, isOn: this.hostEnabled }).id('pc-host-enable')
              .selectedColor(settingsPalette(this.dark).blue).enabled(this.attached)
              .onChange((value: boolean) => { this.enableHost(value); })
          }.width('100%')
          if (!this.hostEnabled) {
            this.detail('仅本次开启，不会自动上线。可使用固定 ID 或一次性邀请共享主屏，键鼠控制需另行同意。')
          } else if (this.active() && this.trial.route) {
            this.detail(routeLabel(this.trial.route))
          }
          if (this.message.length > 0) {
            Text(this.message).width('100%').fontColor(settingsPalette(this.dark).red).fontSize(14)
          } else if (this.hostEnabled && !this.online && !this.standbyPrompt && this.trial.state >= 6) {
            this.detail(pcHostReason(this.trial.reason, this.trial.access > 0))
          }
          if (this.hostEnabled) {
            this.body()
          }
          if (this.history.length && !this.active() && !this.online && !this.standbyPrompt) {
            this.heading('本次记录', 'screen')
            ForEach(this.history, (item: string) => {
              this.detail(item)
            })
          }
        }.width('100%').padding(22).alignItems(HorizontalAlign.Start)
          .backgroundColor(settingsPalette(this.dark).surface)
          .border({ width: 1, color: settingsPalette(this.dark).line }).borderRadius(16)
      }.layoutWeight(1).align(Alignment.Top).width('100%').constraintSize({ maxWidth: 720 })
    }.width('100%').height('100%').padding({ left: 24, right: 24, bottom: 20 })
      .backgroundColor(settingsPalette(this.dark).app)
  }
}
