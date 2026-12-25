import { curves } from '@kit.ArkUI';
import { translate } from '../utils/I18n';
import { TabletGrid, tabletRow, tabletModifier, tabletDockLeft, TABLET_COMMANDS, TABLET_LETTERS } from '../model/TabletPortraitInput';

@Component
export struct TabletSessionBar {
  @Prop dark: boolean = false;
  @Prop split: boolean = true;
  @Prop widthVp: number = 552;
  @Prop language: string = 'zh-Hans';
  onTheme: () => void = () => {};
  onExpand: () => void = () => {};

  @Builder
  icon(image: Resource, label: string, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Image(image).width('62%').height('62%').fillColor(this.dark ? '#B3C7E2' : '#485D7C').draggable(false)
    }.width(this.widthVp * 0.062).height(this.widthVp * 0.062).padding(0)
    .borderRadius(10).backgroundColor(Color.Transparent).onClick(action)
    .accessibilityText(translate(label, this.language))
  }

  build() {
    Row({ space: this.widthVp * 0.0155 }) {
      Image($r('app.media.starrustdesk_app_icon_1024')).width(this.widthVp * 0.047).height(this.widthVp * 0.047)
        .borderRadius(this.widthVp * 0.014).draggable(false)
      Text(translate('芝麻远控', this.language)).fontSize(Math.min(20, this.widthVp * 0.03))
        .fontWeight(FontWeight.Bold).fontColor(this.dark ? '#EDF4FF' : '#14233B')
      Divider().vertical(true).height('38%').color('#508DA0BD')
      Row() {}.width(7).height(7).borderRadius(4).backgroundColor('#18BA89')
      Text(translate('已连接', this.language)).fontSize(Math.min(16, this.widthVp * 0.025))
        .fontColor(this.dark ? '#B3C7E2' : '#485D7C')
      Blank()
      this.icon(this.dark ? $r('app.media.deck_sun') : $r('app.media.deck_moon'), '切换深浅色', this.onTheme)
      this.icon(this.split ? $r('app.media.deck_expand') : $r('app.media.deck_shrink'),
        this.split ? '收起工作台' : '打开工作台', this.onExpand)
    }.width('100%').height(this.widthVp * 0.0942029)
    .backgroundColor(this.dark ? '#182438' : '#FFFFFF')
    .padding({ left: this.widthVp * 0.0265, right: this.widthVp * 0.017 })
  }
}

@Component
export struct TabletPortraitDeck {
  @Prop widthVp: number = 552;
  @Prop heightVp: number = 420;
  @Prop dark: boolean = false;
  @Prop language: string = 'zh-Hans';
  @Prop modifierMask: number = 0;
  @Prop padOpen: boolean = false;
  @Prop left: boolean = false;
  @Prop mac: boolean = false;
  onKey: (key: string) => void = () => {};
  onIme: () => void = () => {};
  onCloseSplit: () => void = () => {};
  onPadOpen: (open: boolean) => void = () => {};
  onEdge: (left: boolean) => void = () => {};
  onRelease: () => void = () => {};
  onPadTouch: (event: TouchEvent) => void = () => {};
  onMouseButton: (button: number, event: TouchEvent, height: number) => void = () => {};
  @State layer: string = 'abc';
  @State menu: string = '';
  @State drag: number = 0;
  @State moving: boolean = false;
  @State contacts: TouchObject[] = [];
  @State pressed: number = 0;

  grid(): TabletGrid { return new TabletGrid(this.widthVp, this.heightVp); }
  secondary(): string { return this.dark ? '#B3C7E2' : '#485D7C'; }
  ink(): string { return this.dark ? '#EDF4FF' : '#14233B'; }
  blue(): string { return this.dark ? '#87BCFF' : '#2466CF'; }
  tint(): string { return this.dark ? '#243F64' : '#D5E6FF'; }
  pretty(key: string): string {
    if (key === 'Win/Cmd') return this.mac ? 'Cmd' : 'Win';
    if (key === 'Delete') return 'Del';
    return translate(key === ' ' ? '空格' : key, this.language);
  }

  icon(key: string): Resource {
    switch (key) {
      case '←': return $r('app.media.deck_arrowl');
      case '→': return $r('app.media.deck_arrowr');
      case '↑': return $r('app.media.deck_arrowu');
      case '↓': return $r('app.media.deck_arrowd');
      case '↵': return $r('app.media.deck_enter');
      case '⌫': return $r('app.media.deck_del');
      case 'Shift': return $r('app.media.deck_shift');
      case '中文': return $r('app.media.deck_globe');
      case '快捷键': return $r('app.media.deck_command');
      case '触控板': return $r('app.media.deck_wide');
      case '收起': return $r('app.media.deck_pad');
      case '选择滑入方向': return $r('app.media.deck_down');
      default: return $r('app.media.deck_close');
    }
  }

  active(key: string): boolean {
    return (this.modifierMask & tabletModifier(key)) !== 0;
  }

  blocked(row: number, i: number): boolean {
    return this.moving || (this.padOpen && this.grid().covered(row, i, this.layer, this.left));
  }

  resetTouch(): void {
    this.contacts = [];
    this.pressed = 0;
    this.onRelease();
  }

  dock(left: boolean): void {
    this.menu = '';
    this.resetTouch();
    this.drag = 0;
    this.moving = false;
    this.onEdge(left);
    if (!this.padOpen) this.onPadOpen(true);
  }

  act(action: string): void {
    this.resetTouch();
    const previous = this.menu;
    this.menu = '';
    if (action === '中文') this.onIme();
    else if (action === '退出分屏') this.onCloseSplit();
    else if (action === '触控板' || action === '收起') this.onPadOpen(!this.padOpen);
    else if (action === '符号' || action === 'Fn') {
      const next = action === 'Fn' ? 'fn' : 'symbols';
      this.layer = this.layer === next ? 'abc' : next;
    } else if (previous !== action) this.menu = action;
  }

  @Builder
  glyph(key: string, size: number, color: string) {
    Image(this.icon(key)).width(size).height(size).fillColor(color).objectFit(ImageFit.Contain).draggable(false)
  }

  @Builder
  keyCell(key: string, row: number, i: number) {
    Button({ type: ButtonType.Normal }) {
      if (['←', '→', '↑', '↓', '↵', '⌫', 'Shift'].includes(key)) {
        this.glyph(key, Math.min(29, this.widthVp * 0.043, this.grid().row * 0.69),
          this.active(key) || key === '↵' ? '#FFFFFF' : this.secondary())
      } else {
        Text(this.pretty(key)).maxLines(1).minFontSize(8)
          .maxFontSize(key.length > 1 || key === ' ' ? Math.min(18, this.widthVp * 0.027) : Math.min(25, this.widthVp * 0.034))
          .fontWeight(key.length > 1 ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.active(key) ? '#FFFFFF' : key.length > 1 || key === ' ' ? this.secondary() : this.ink())
      }
    }.height(this.grid().row).layoutWeight(key === ' ' ? 3.85 : row === 4 && i < 3 ? 1.2 :
      key === '↵' && this.layer !== 'fn' ? 2 + this.grid().gap * 10 / (this.grid().width - 9 * this.grid().gap) : 1)
    .padding(1).borderRadius(this.widthVp * 0.0145)
    .backgroundColor(this.active(key) || (key === '↵' && !this.blocked(row, i)) ? '#266AD6' :
      key.length > 1 || '←↑↓→⌫↵'.includes(key) ? (this.dark ? '#1D2B40' : '#D6E0EF') : (this.dark ? '#2A384E' : '#FFFFFF'))
    .shadow({ radius: 1, offsetY: 1.2, color: this.dark ? '#46000000' : '#425879A1' })
    .accessibilityText(this.pretty(key)).enabled(!this.blocked(row, i) && !this.menu)
    .opacity(this.blocked(row, i) ? 0.62 : 1)
    .onClick(() => {
      if (this.blocked(row, i) || this.menu) return;
      if (key === 'ABC') this.layer = 'abc';
      else this.onKey(key);
    })
  }

  @Builder
  keys(row: number) {
    Row({ space: this.grid().gap }) {
      ForEach(tabletRow(this.layer, row), (key: string, i: number) => {
        this.keyCell(key, row, i)
      }, (key: string, i: number) => this.layer + ':' + row + ':' + i + ':' + key)
    }.width('100%').height(this.grid().row)
  }

  @Builder
  tool(label: string, width: number, selected: boolean, group: boolean = false) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: this.widthVp * 0.009 }) {
        if (label !== '符号' && label !== 'Fn') {
          this.glyph(label, Math.min(24, Math.max(14, this.widthVp * 0.034)),
            group ? (this.padOpen ? this.blue() : '#FFFFFF') : selected ? this.blue() : this.secondary())
        }
        if (label !== '选择滑入方向' && label !== '退出分屏' && (label !== '快捷键' || this.widthVp > 450)) {
          Text(translate(label, this.language)).maxLines(1).minFontSize(8).maxFontSize(Math.min(18, this.widthVp * 0.026))
            .fontWeight(FontWeight.Medium)
            .fontColor(group ? (this.padOpen ? this.blue() : '#FFFFFF') : selected ? this.blue() : this.secondary())
        }
      }.justifyContent(FlexAlign.Center).width('100%').height('100%')
    }.width(width).height(this.grid().tools).padding(0).accessibilityText(translate(label, this.language))
    .backgroundColor(selected ? this.tint() : label === '退出分屏' ?
      (this.dark ? '#2A384E' : '#FFFFFF') : Color.Transparent)
    .borderRadius(group ? 0 : label === '退出分屏' ? this.grid().tools / 2 : this.widthVp * 0.0185)
    .onClick(() => { this.act(label); })
  }

  @Builder
  buildDeckTools() {
    Row({ space: this.widthVp * 0.0082 }) {
      this.tool('中文', this.widthVp * 0.135, false)
      this.tool('符号', this.widthVp * 0.088, this.layer === 'symbols')
      this.tool('Fn', this.widthVp * 0.071, this.layer === 'fn')
      this.tool('快捷键', this.widthVp * (this.widthVp > 450 ? 0.17 : 0.09), this.menu === '快捷键')
      Blank()
      Row() {
        this.tool(this.padOpen ? '收起' : '触控板', Math.max(62, this.widthVp * 0.177), false, true)
        Divider().vertical(true).height('53%').color(this.padOpen ? '#40266AD6' : '#66FFFFFF')
        this.tool('选择滑入方向', Math.max(26, this.widthVp * 0.066), false, true)
      }.height(this.grid().tools).borderRadius(this.widthVp * 0.021).clip(true)
      .linearGradient({ angle: 165, colors: [[this.padOpen ? this.tint() : '#387FEE', 0],
        [this.padOpen ? this.tint() : '#205DCC', 1]] })
      this.tool('退出分屏', this.grid().tools, false)
    }.height(this.grid().tools).width(this.grid().width)
    .position({ x: this.grid().inset, y: this.grid().inset })
  }

  @Builder
  grip() {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 3 }) {
          this.glyph(this.left ? '→' : '←', Math.min(17, this.widthVp * 0.03), this.blue())
          Text(translate(this.left ? '移到右侧' : '移到左侧', this.language))
            .fontColor(this.blue()).maxLines(1).minFontSize(8).maxFontSize(Math.min(15, this.widthVp * 0.023))
        }
      }.width('39%').height('100%').padding(0).borderRadius(10)
      .backgroundColor(Color.Transparent).onClick(() => { this.dock(!this.left); })
      Stack() {
        Divider().strokeWidth(4).color(this.dark ? '#85B6CAEF' : '#6F485D7C').width('45%').lineCap(LineCapStyle.Round)
      }.width('22%').height('100%').hitTestBehavior(HitTestMode.Block)
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
        .onActionStart(() => { this.resetTouch(); this.moving = true; })
        .onActionUpdate((e: GestureEvent) => {
          const span = this.grid().travel;
          this.drag = this.left ? Math.min(span, Math.max(0, e.offsetX)) : Math.max(-span, Math.min(0, e.offsetX));
        })
        .onActionEnd((e: GestureEvent) => { this.dock(tabletDockLeft(this.left, e.offsetX, this.grid().travel)); })
        .onActionCancel(() => { this.dock(this.left); }))
      Blank()
      Button({ type: ButtonType.Circle }) {
        this.glyph('收起触控板', Math.min(20, this.widthVp * 0.035), this.secondary())
      }.width(this.grid().head).height(this.grid().head).padding(0)
      .backgroundColor(Color.Transparent).accessibilityText(translate('收起触控板', this.language))
      .onClick(() => { this.act('收起'); })
    }.height(this.grid().head).width('100%')
  }

  mouseIcon(button: number): Resource {
    if (this.dark) {
      return button === 1 ? $r('app.media.deck_dark_left') :
        button === 2 ? $r('app.media.deck_dark_right') : $r('app.media.deck_dark_middle');
    }
    return button === 1 ? $r('app.media.deck_left') :
      button === 2 ? $r('app.media.deck_right') : $r('app.media.deck_middle');
  }

  @Builder
  mouse(button: number) {
    Stack() {
      Image(this.mouseIcon(button)).width('85%').height('57%').objectFit(ImageFit.Contain)
        .draggable(false).hitTestBehavior(HitTestMode.None)
    }.height('100%').layoutWeight(1)
    .accessibilityText(translate(button === 1 ? '左键' : button === 2 ? '右键' : '中键 / 滚轮', this.language))
    .backgroundColor(this.pressed === button ? '#383A85F9' : Color.Transparent)
    .hitTestBehavior(HitTestMode.Block)
    .onTouch((e: TouchEvent) => {
      if (!this.padOpen || this.moving || this.menu) return;
      if (e.type === TouchType.Down) this.pressed = button;
      if (e.type === TouchType.Up || e.type === TouchType.Cancel) this.pressed = 0;
      this.onMouseButton(button, e, this.grid().buttons);
    })
  }

  @Builder
  pad() {
    Column() {
      this.grip()
      Stack() {
        Image($r('app.media.deck_mark')).width(this.widthVp * 0.07).height('59%')
          .objectFit(ImageFit.Contain).fillColor(this.dark ? '#A4CDFF' : '#1A58B8')
          .opacity(this.contacts.length ? 0.11 : 0.7).draggable(false).hitTestBehavior(HitTestMode.None)
        ForEach(this.contacts, (p: TouchObject) => {
          Stack() {
            Row() {}.width(5).height(5).borderRadius(3).backgroundColor('#347BFF')
          }.width(this.widthVp * 0.066).height(this.widthVp * 0.066)
          .borderRadius(100).backgroundColor('#2B4083FF').border({ width: 1, color: '#B33082FD' })
          .position({ x: p.x - this.widthVp * 0.033, y: p.y - this.widthVp * 0.033 })
          .hitTestBehavior(HitTestMode.None)
        }, (p: TouchObject) => p.id + ':' + p.x + ':' + p.y)
      }.layoutWeight(1).width('100%').clip(true)
      .backgroundImage($r('app.media.deck_dots'), ImageRepeat.XY)
      .backgroundImageSize({ width: this.widthVp * 0.0185, height: this.widthVp * 0.0185 })
      .hitTestBehavior(HitTestMode.Block)
      .onTouch((e: TouchEvent) => {
        if (!this.padOpen || this.moving || this.menu) return;
        this.contacts = e.type === TouchType.Cancel ? [] : e.touches.filter((p: TouchObject) =>
          e.type !== TouchType.Up || !e.changedTouches.some((v: TouchObject) => v.id === p.id));
        this.onPadTouch(e);
      })
      Row() {
        this.mouse(1)
        Divider().vertical(true).height('60%').color('#406886AB')
        this.mouse(3)
        Divider().vertical(true).height('60%').color('#406886AB')
        this.mouse(2)
      }.width('100%').height(this.grid().buttons)
      .border({ width: { top: 1 }, color: '#47819FC1' }).backgroundColor(this.dark ? '#8F12223B' : '#88FFFFFF')
    }.width(this.grid().padWidth).height(this.grid().padHeight).clip(true)
    .backdropBlur(this.widthVp * 0.0054)
    .backgroundColor(this.dark ? '#99182C48' : '#99E5F1FF')
    .border({ radius: this.widthVp * 0.034, width: 1, color: this.dark ? '#6BABCFFF' : '#DEFFFFFF' })
    .shadow({ radius: this.widthVp * 0.035, offsetY: this.widthVp * 0.015, color: this.dark ? '#8A000714' : '#381C468C' })
    .position({ x: this.grid().inset, y: this.grid().padTop })
    .hitTestBehavior(this.padOpen ? HitTestMode.Default : HitTestMode.None)
    .accessibilityLevel(this.padOpen ? 'auto' : 'no-hide-descendants')
    .translate({ x: this.padOpen ? (this.left ? 0 : this.grid().travel) + this.drag :
      (this.left ? -this.grid().padWidth - this.widthVp * 0.05 : this.widthVp * 1.05) })
    .opacity(this.padOpen ? 1 : 0)
    .animation({ duration: this.moving ? 0 : this.padOpen ? 410 : 260, curve: this.padOpen ?
      curves.cubicBezierCurve(0.2, 0.95, 0.28, 1.075) : curves.cubicBezierCurve(0.48, 0.05, 0.7, 0.46) })
  }

  @Builder
  popup() {
    Stack() {}
      .width('100%').height('100%').hitTestBehavior(HitTestMode.Block)
      .onClick(() => { this.menu = ''; })
    Column({ space: 2 }) {
      if (this.menu === '快捷键') {
        ForEach(TABLET_COMMANDS, (command: string, i: number) => {
          Button({ type: ButtonType.Normal }) {
            Row() {
              Text(translate(command, this.language)).fontColor(this.ink()).fontSize(13)
              Blank()
              Text(this.mac && i === 4 ? '⇧ ⌘ Z' : (this.mac ? '⌘ ' : 'Ctrl + ') + TABLET_LETTERS[i])
                .fontSize(12).fontColor(this.secondary())
            }.width('100%')
          }.width('100%').height(Math.min(44, this.grid().row * 0.75)).borderRadius(9)
          .backgroundColor(Color.Transparent).padding({ left: 10, right: 10 })
          .onClick(() => { this.menu = ''; this.onKey(command); })
        }, (command: string) => command)
      } else {
        ForEach([true, false], (left: boolean) => {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 6 }) {
              this.glyph(left ? '←' : '→', 16, this.blue())
              Text(translate(this.padOpen ? (left ? '移到左侧' : '移到右侧') :
                (left ? '从左侧滑入' : '从右侧滑入'), this.language))
                .maxLines(1).minFontSize(9).maxFontSize(14).fontColor(this.ink())
              Blank()
              if (this.left === left) {
                Image($r('app.media.deck_check')).fillColor(this.blue()).width(16).height(16)
              }
            }.width('100%')
          }.width('100%').height(40).padding({ left: 8, right: 8 }).borderRadius(9)
          .backgroundColor(this.left === left ? this.tint() : Color.Transparent)
          .onClick(() => { this.dock(left); })
        }, (left: boolean) => left ? 'left' : 'right')
      }
    }.width(this.menuWidth()).padding(6).backgroundColor(this.dark ? '#1D2B40' : '#FFFFFF')
    .borderRadius(14).shadow({ radius: 24, offsetY: 6, color: '#360B1C40' })
    .position({ x: this.menu === '快捷键' ? this.widthVp * 0.28 :
      this.widthVp - this.grid().inset - this.grid().tools - this.menuWidth(), y: this.grid().keyTop - 2 })
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.93, y: 0.93 }))
      .animation({ duration: 220, curve: curves.cubicBezierCurve(0.16, 0.95, 0.38, 1.3) }))
  }

  menuWidth(): number {
    return Math.max(156, this.widthVp * 0.32);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column({ space: this.grid().rowGap }) {
        this.keys(0)
        this.keys(1)
        this.keys(2)
        this.keys(3)
        this.keys(4)
      }.width(this.grid().width).position({ x: this.grid().inset, y: this.grid().keyTop })
      this.pad()
      if (this.menu !== '') {
        this.popup()
      }
      this.buildDeckTools()
    }.width('100%').height('100%').clip(true)
    .backgroundColor(this.dark ? '#101927' : '#E8EEF7')
  }
}
