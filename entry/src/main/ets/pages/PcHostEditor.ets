import { display, window } from '@kit.ArkUI';
import native from 'libsesame_lan_host.so';
import { HOST_EDITOR } from '../service/PcHostWindow';
import { PcHostDemo } from '../service/PcHostDemo';
import { settingsPalette } from '../theme/SettingsSkin';
import { SettingsAction } from '../widget/SettingsControls';

interface EditorBounds {
  left: number; top: number; right: number; bottom: number; displayId: number; windowId: number;
}

@Entry
@Component
struct PcHostEditor {
  @StorageLink('isDarkMode') dark: boolean = false;
  @State sharing: boolean = false;
  @State pending: boolean = false;
  @State approved: boolean = false;
  @State armed: boolean = false;
  @State error: string = '';
  @State chars: number = 0;
  @State selected: number = 0;
  private editing: boolean = false;
  private live: boolean = false;
  private nonce: number = 0;
  private heartbeat: number = -1;
  private pump: number = -1;
  private target?: window.Window;
  private boundsAtGrant?: EditorBounds;
  private readonly windowEvent = (event: window.WindowEventType): void => {
    if ((event === window.WindowEventType.WINDOW_INACTIVE && this.boundsAtGrant) ||
      event === window.WindowEventType.WINDOW_HIDDEN) { this.disarm(52); }
  };
  private readonly rectChanged = (_event: window.RectChangeOptions): void => {
    if (this.boundsAtGrant) { this.disarm(53); }
  };

  aboutToAppear(): void {
    if (!PcHostDemo.mayOpen() || native.status().state !== 5) return;
    this.live = true;
    try {
      this.target = window.findWindow(HOST_EDITOR);
      this.target.on('windowEvent', this.windowEvent);
      this.target.on('windowRectChange', this.rectChanged);
    } catch (_error) { this.target = undefined; }
    this.refresh();
    this.heartbeat = setInterval(() => { this.refresh(); }, 90);
    this.pump = setInterval(() => { this.forward(); }, 24);
  }

  aboutToDisappear(): void {
    this.live = false;
    clearInterval(this.heartbeat);
    clearInterval(this.pump);
    this.disarm(54);
    try {
      this.target?.off('windowEvent', this.windowEvent);
      this.target?.off('windowRectChange', this.rectChanged);
    } catch (_error) {}
  }

  private editorBounds(): EditorBounds | undefined {
    try {
      const target = this.target;
      if (!PcHostDemo.mayOpen() || !target || !target.isFocused()) { return undefined; }
      const props = target.getWindowProperties();
      const screen = display.getDefaultDisplaySync();
      if (props.displayId !== screen.id) { return undefined; }
      const rect = props.windowRect;
      const field = this.getUIContext().getComponentUtils().getRectangleById('desktop_text_field');
      const l = Math.ceil(field.screenOffset.x) + 8;
      const t = Math.ceil(field.screenOffset.y) + 8;
      const r = Math.floor(field.screenOffset.x + field.size.width) - 8;
      const b = Math.floor(field.screenOffset.y + field.size.height) - 8;
      if (r - l < 96 || b - t < 96 || l < Math.max(0, rect.left) || t < Math.max(0, rect.top) ||
        r > Math.min(screen.width, rect.left + rect.width) || b > Math.min(screen.height, rect.top + rect.height)) {
        return undefined;
      }
      return { left: l, top: t, right: r, bottom: b, displayId: props.displayId, windowId: props.id };
    } catch (_error) { return undefined; }
  }

  private refresh(): void {
    this.sharing = native.status().state === 5;
    if (this.pending) {
      const status = native.inputAuthorization();
      this.approved = status === 2;
      if (status < 0 || !this.sharing) {
        this.disarm(54);
        this.error = '系统授权未完成或已过期，请重新申请。';
      }
    }
    const pad = native.inputStatus();
    this.armed = pad.enabled !== 0 && this.boundsAtGrant !== undefined;
    if (!this.sharing) {
      this.closeLab();
      return;
    }
    if (!this.armed && this.boundsAtGrant) {
      this.boundsAtGrant = undefined;
      this.error = '控制已停止。继续操作需要本机重新授权。';
    }
  }

  private forward(): void {
    const allowed = this.boundsAtGrant;
    if (!allowed) { return; }
    const now = this.editorBounds();
    if (!this.editing || !now || now.windowId !== allowed.windowId || now.displayId !== allowed.displayId ||
      now.left !== allowed.left || now.top !== allowed.top || now.right !== allowed.right || now.bottom !== allowed.bottom) {
      this.disarm(53);
      return;
    }
    native.inputPump();
  }

  private request(): void {
    if (!this.live || !this.sharing || this.pending || this.armed) return;
    if (!this.editorBounds()) {
      this.error = '请将演示窗口完整放在主屏内，点一下窗口后重试。';
      return;
    }
    const rc = native.inputRequest();
    this.pending = rc === 0;
    this.error = rc === 0 ? '' : `系统授权未发起：${rc}`;
  }

  private confirmFromEditor(): void {
    if (!this.approved || !this.pending) { return; }
    const nonce = ++this.nonce;
    setTimeout(() => {
      if (!this.live || nonce !== this.nonce || !this.pending || !this.approved) return;
      const rect = this.editorBounds();
      if (!this.editing || !rect || !native.inputEnable(rect.left, rect.top, rect.right, rect.bottom,
        rect.displayId, rect.windowId, true)) {
        this.disarm(53);
        this.error = '编辑器未获焦点、位置不可用或系统授权已失效。';
        return;
      }
      this.error = '';
      this.pending = false;
      this.approved = false;
      this.armed = true;
      this.boundsAtGrant = rect;
    }, 100);
  }

  private disarm(reason: number): void {
    this.nonce++;
    this.boundsAtGrant = undefined;
    this.pending = false;
    this.approved = false;
    this.armed = false;
    this.error = '';
    native.inputDisable(reason);
  }

  private async closeLab(): Promise<void> {
    if (!this.live) return;
    this.live = false;
    clearInterval(this.heartbeat);
    clearInterval(this.pump);
    this.disarm(51);
    try { await this.target?.destroyWindow(); } catch (_error) {}
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        Text('空白文本').fontSize(20).fontWeight(700).fontColor(settingsPalette(this.dark).ink)
        Blank()
        Text(this.armed ? '正在被控制 · 仅此文本框' : this.sharing ? '正在共享主屏 · 仅观看' : '共享已停止')
          .id('pc-editor-status').fontSize(14).fontWeight(600)
          .fontColor(this.armed ? settingsPalette(this.dark).red : settingsPalette(this.dark).blue)
      }.width('100%')
      Text(this.error || (this.armed ? '可移动鼠标、单击、输入英文和数字或拖选文字。切换窗口将撤销控制。' :
        this.approved ? '已获系统授权。请用本机鼠标点下方文本框，确认允许本次控制。' :
        this.pending ? '请在系统弹窗中确认是否允许键鼠操作。' : '只有本机能开启键鼠。关闭窗口不保存文字。'))
        .fontSize(14).height(42).width('100%').fontColor(settingsPalette(this.dark).muted)
      TextArea({ placeholder: '仅供演示，请不要输入隐私信息' })
        .id('desktop_text_field').width('100%').layoutWeight(1).fontSize(22).maxLength(600)
        .enableKeyboardOnFocus(false).copyOption(CopyOptions.InApp).selectionMenuHidden(true)
        .onPaste((_ignored: string, event: PasteEvent) => { event.preventDefault?.(); })
        .fontColor(settingsPalette(this.dark).ink).backgroundColor(settingsPalette(this.dark).surface)
        .border({ width: 2, radius: 12, color: this.armed ? settingsPalette(this.dark).redEdge : settingsPalette(this.dark).blueLine })
        .onFocus(() => { this.editing = true; })
        .onBlur(() => { this.editing = false; if (this.boundsAtGrant) this.disarm(52); })
        .onClick(() => { this.confirmFromEditor(); })
        .onChange((value: string) => { this.chars = value.length; })
        .onTextSelectionChange((start: number, end: number) => { this.selected = Math.abs(end - start); })
      Row({ space: 10 }) {
        Text(this.chars + ' 字符 · 已选 ' + this.selected).layoutWeight(1)
          .fontSize(13).fontColor(settingsPalette(this.dark).muted)
        if (this.armed || this.pending) {
          SettingsAction({ label: this.armed ? '撤销键鼠' : '取消授权', tone: 'warn',
            controlId: 'pc-editor-revoke', onAction: () => { this.disarm(51); } })
        } else {
          SettingsAction({ label: '申请键鼠控制', tone: 'primary', controlId: 'pc-editor-grant',
            isEnabled: this.sharing, onAction: () => { this.request(); } })
        }
        SettingsAction({ label: '关闭窗口', onAction: () => { this.closeLab(); } })
        SettingsAction({ label: '停止共享', tone: 'warn', onAction: () => {
          this.disarm(51);
          native.stop();
          this.closeLab();
        } })
      }.width('100%').height(48)
    }.width('100%').height('100%').padding(20).alignItems(HorizontalAlign.Start)
      .backgroundColor(settingsPalette(this.dark).app)
  }
}
