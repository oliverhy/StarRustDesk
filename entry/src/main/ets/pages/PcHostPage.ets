import { connection } from '@kit.NetworkKit';
import { common } from '@kit.AbilityKit';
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
import { pcHostReason, pcHostState, privatePcAddress, validHostPair, routeLabel } from '../model/PcHostPolicy';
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
    this.clearPassword();
    this.attached = false;
    this.hostEnabled = false;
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
    if (!this.hostEnabled) return;
    this.clearPassword();
    this.standbyPrompt = false;
    if (this.standby.active() || this.desktop.keepDuringHide()) return;
    ++this.ticket;
    this.desktop.cancel(52);
    this.suspended = true;
    this.reveal = false;
    native.background();
    this.refresh();
  };

  aboutToAppear(): void {
    this.attached = PcHostDemo.attach(this.dispose, this.suspend);
    if (!this.attached) {
      this.message = '仅支持鸿蒙 PC，且只能打开一个被控窗口。';
      return;
    }
  }

  private enableHost(enable: boolean): void {
    if (!this.attached || this.hostEnabled === enable) return;
    if (!enable) {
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
      return;
    }
    if (!PcHostDemo.mayOpen()) return;
    this.hostEnabled = true;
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
    this.detectLocal();
    if (this.desktop.mode !== 0) this.loadProfile();
  }

  aboutToDisappear(): void { PcHostDemo.detach(this.dispose); }
  onPageShow(): void { this.takeBack(9); }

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
    this.clearPassword();
    this.standbyPrompt = false;
    if (this.standby.active()) return;
    ++this.ticket;
    if (!this.desktop.keepDuringHide()) this.desktop.cancel(52);
  }
  onBackPress(): boolean { PcHostDemo.detach(this.dispose); return false; }

  private async detectLocal(): Promise<void> {
    try {
      const net = await connection.getDefaultNet();
      const props = await connection.getConnectionProperties(net);
      for (const link of props.linkAddresses) {
        if (this.hostEnabled && this.attached && !this.local && privatePcAddress(link.address.address)) {
          this.local = link.address.address;
          return;
        }
      }
    } catch (_) { /* Manual IPv4 entry is available on multi-NIC PCs. */ }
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
      (!this.internet || this.relay === RustDeskNapi.getOption('relay-server').trim());
  }

  private loadProfile(): void {
    this.server = RustDeskNapi.getOption('custom-rendezvous-server').trim();
    this.pin = RustDeskNapi.getOption('key').trim();
    this.relay = RustDeskNapi.getOption('relay-server').trim();
    const stamp = native.fixed(4, this.server, this.pin, '', '', '');
    this.serverStamp = stamp < 0 ? '' : stamp.toString(16).padStart(8, '0');
    const value = this.serverStamp ? native.fixed(0, this.server, this.pin, '', '', '') : 0;
    this.fixedId = value > 0 ? Math.floor(value / 10).toString() : '';
    this.enrolled = value > 0 && value % 10 === 1;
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
    if (!this.takeoverReady) return;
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
    const autoView = status.state === 2 && this.trial.state !== 2 && status.access === 3;
    this.remaining = Math.max(0, Math.ceil((this.deadline - Date.now()) / 1000));
    this.trial = status;
    if (autoView) this.trustedShare(this.ticket);
    this.desktop.refresh(status.state === 5 && status.frames > 0);
    if (this.desktop.mode !== 0) {
      const view = this.desktop.view();
      const old = this.desktopUi;
      if (view.enabled !== old.enabled || view.pending !== old.pending || view.ready !== old.ready ||
        view.permissions !== old.permissions || view.note !== old.note) {
        this.desktopUi = view;
      }
      this.controlling = view.enabled;
      if (this.compact && !view.enabled && !view.pending) this.restoreDock();
    } else {
      this.controlling = status.state === 5 && native.inputStatus().enabled === 1;
    }
    if (!this.active() && !this.stopped) {
      this.stopped = true;
      if (this.fixedMode) this.loadProfile();
      PcHostWindow.close();
    }
  }

  private record(status: TrialStatus): void {
    const now = new Date();
    const time = now.getHours().toString().padStart(2, '0') + ':' + now.getMinutes().toString().padStart(2, '0');
    const outcome = status.state === 5 ? '开始共享' : status.state === 7 ? '连接未完成' : '已结束';
    this.history = [time + '  ·  ' + routeLabel(status.route ?? 0) + '  ·  ' + outcome, ...this.history.slice(0, 4)];
  }

  private beginStandby(): void {
    if (!this.hostEnabled || !this.takeoverReady || !this.sameServer()) return;
    if (!this.standbyPrompt || !this.attached || !this.fixedMode || this.active() || this.standby.active() ||
        this.positioning || !this.enrolled || this.editing || Date.now() < this.readyAt ||
        !PcHostDemo.mayOpen() || this.desktop.mode !== 2) return;
    this.standbyPrompt = false;
    ++this.ticket;
    this.reveal = false;
    this.online = true;
    this.message = '';
    this.standby.start(this.getUIContext().getHostContext() as common.UIAbilityContext,
      { server: this.server, pin: this.pin, id: this.fixedId, local: this.local.trim(), controller: this.peer.trim(),
        internet: this.internet, relay: this.relay },
      this.desktop, (note: string): void => {
        if (!this.attached) return;
        this.online = false;
        this.stopped = true;
        this.message = note;
        this.trial = native.status();
        if (this.trial.state >= 6) this.record(this.trial);
        this.loadProfile();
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
    if (!validHostPair(this.local, this.peer, this.fixedMode && this.internet)) {
      this.message = this.internet ? '请填写本机局域网 IPv4 和指定主控的公网 IPv4。' :
        '请填写同一局域网内两个不同的 IPv4 地址，地址的前三段需相同。';
      return;
    }
    this.reveal = false;
    this.message = '';
    ++this.ticket;
    if (this.fixedMode) {
      if (!this.sameServer() || this.editing || !this.fixedId ||
        native.fixed(3, this.server, this.pin, '', this.local, this.peer, 0, this.internet, this.relay) !== 1) {
        this.message = '未能启用固定 ID，请检查自建服务器和本机安全存储。';
        return;
      }
    } else if (!native.arm(this.local, this.local, HOST_PORT, this.peer)) {
      this.message = '无法发起邀请，请检查局域网地址后重试。';
      return;
    }
    this.stopped = false;
    this.refresh();
  }

  private stop(): void {
    if (!this.attached) return;
    ++this.ticket;
    this.reveal = false;
    this.message = '';
    this.desktop.cancel(51);
    native.stop();
    this.refresh();
  }

  private confirm(): void {
    if (!this.hostEnabled || !this.attached || !PcHostDemo.mayOpen() || this.trial.state !== 2) return;
    if (this.fixedMode && !this.sameServer()) {
      this.stop();
      this.message = '服务器设置已变化，请重新连接。';
      return;
    }
    this.message = native.allowShare() === 0 ? '' : '未能启动共享，请重新配对。';
    this.refresh();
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
      } else {
        this.regularPage()
      }
    }.width('100%').height('100%')
  }

  @Builder
  regularPage() {
    Column() {
      Row({ space: 14 }) {
        SettingsAction({ icon: 'back', accessibleLabel: '返回设置', onAction: () => {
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
