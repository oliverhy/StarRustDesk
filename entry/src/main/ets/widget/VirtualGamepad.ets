import { translate } from '../utils/I18n'
import { VirtualGamepadRect, virtualGamepadRect, virtualGamepadButtonSize, virtualGamepadStickSize,
  virtualGamepadPadTop, virtualGamepadFaceLeft } from '../model/VirtualGamepadGeometry'
import { GamepadControlLayout } from '../model/VirtualGamepadLayout'

// Transparent touch controls use the same logical codes as GameControllerKit.
// The empty parts of the overlay do not consume remote-screen touches.
@Component
struct VirtualGamepadButton {
  @Prop label: string = ''
  @Prop code: number = 0
  @Prop controlSize: number = 44
  @State down: boolean = false
  private finger: number = -1
  onButton: (code: number, down: boolean) => void = () => {}

  aboutToDisappear(): void { this.release() }
  release(): void {
    if (this.down) this.onButton(this.code, false)
    this.down = false
    this.finger = -1
  }
  touch(event: TouchEvent): void {
    event.stopPropagation()
    if (event.type === TouchType.Down && this.finger < 0 && event.changedTouches.length > 0) {
      this.finger = event.changedTouches[0].id
      this.down = true
      this.onButton(this.code, true)
    } else if (event.type === TouchType.Cancel || (event.type === TouchType.Up &&
      event.changedTouches.some((touch: TouchObject) => touch.id === this.finger))) this.release()
  }
  build() {
    Stack({ alignContent: Alignment.Center }) {
      Text(this.label).fontSize(Math.max(9, this.controlSize * (this.label.length > 3 ? 0.2 : 0.28))).fontWeight(FontWeight.Medium)
        .fontColor(Color.White).hitTestBehavior(HitTestMode.None)
    }.width(this.controlSize).height(this.controlSize).borderRadius(this.controlSize / 2)
      .backgroundColor(this.down ? '#A05F9DEE' : '#7042526D')
      .border({ width: 1, color: '#AABDD3F3' }).hitTestBehavior(HitTestMode.Default)
      .onTouch((event: TouchEvent) => { this.touch(event) })
      .accessibilityText(this.label)
  }
}

@Component
struct VirtualGamepadStick {
  @StorageLink('uiLanguage') uiLanguage: string = 'zh-Hans'
  @Prop axis: number = 1
  @Prop controlSize: number = 96
  @State x: number = 0
  @State y: number = 0
  private finger: number = -1
  onAxis: (axis: number, x: number, y: number) => void = () => {}

  aboutToDisappear(): void { this.release() }
  release(): void {
    if (this.finger >= 0) this.onAxis(this.axis, 0, 0)
    this.finger = -1
    this.x = 0; this.y = 0
  }
  touch(event: TouchEvent): void {
    event.stopPropagation()
    if (event.type === TouchType.Down && this.finger < 0 && event.changedTouches.length > 0) {
      this.finger = event.changedTouches[0].id
    }
    if (event.type === TouchType.Cancel || (event.type === TouchType.Up &&
      event.changedTouches.some((touch: TouchObject) => touch.id === this.finger))) {
      this.release(); return
    }
    if (this.finger < 0) return
    const point: TouchObject | undefined = event.touches.find((touch: TouchObject) => touch.id === this.finger)
    if (!point) return
    let x: number = (point.x - this.controlSize / 2) / Math.max(1, this.controlSize * 0.34)
    let y: number = (point.y - this.controlSize / 2) / Math.max(1, this.controlSize * 0.34)
    const magnitude: number = Math.sqrt(x * x + y * y)
    if (magnitude > 1) { x /= magnitude; y /= magnitude }
    this.x = x; this.y = y
    // XInput 的 Y 轴向上为正，屏幕坐标向下为正，这里翻转后再上报
    this.onAxis(this.axis, x, -y)
  }
  build() {
    Stack() {
      Circle().width(this.controlSize * 0.44).height(this.controlSize * 0.44).fill('#A08AAFD9')
        .position({ x: this.controlSize * 0.28 + this.x * this.controlSize * 0.28,
          y: this.controlSize * 0.28 + this.y * this.controlSize * 0.28 }).hitTestBehavior(HitTestMode.None)
    }.width(this.controlSize).height(this.controlSize).borderRadius(this.controlSize / 2)
      .backgroundColor('#6042526D').border({ width: 1, color: '#AABDD3F3' })
      .hitTestBehavior(HitTestMode.Default)
      .onTouch((event: TouchEvent) => { this.touch(event) })
      .accessibilityText(translate(this.axis === 1 ? '左摇杆' : '右摇杆', this.uiLanguage))
  }
}

@Component
export struct VirtualGamepad {
  @Prop viewportWidth: number = 360
  @Prop viewportHeight: number = 600
  // 自定义布局：位置偏移、缩放与键位覆盖
  @Prop layout: GamepadControlLayout[] = []
  // 键位编辑模式：显示可拖动/双指缩放的编辑框，不转发游戏输入
  @Prop editing: boolean = false
  @Prop editSelected: string = ''
  onButton: (code: number, down: boolean) => void = () => {}
  onAxis: (axis: number, x: number, y: number) => void = () => {}
  onEditSelect: (id: string) => void = () => {}
  onEditTransform: (id: string, dx: number, dy: number, scale: number) => void = () => {}
  onEditEnd: () => void = () => {}
  private dragBaseDx: number = 0
  private dragBaseDy: number = 0
  private pinchBaseScale: number = 1

  // Keep the top buttons, face buttons and sticks in separate vertical bands,
  // including short landscape windows. Full usability still needs device QA.
  buttonSize(): number { return virtualGamepadButtonSize(this.viewportWidth, this.viewportHeight) }
  stickSize(): number { return virtualGamepadStickSize(this.viewportWidth, this.viewportHeight) }
  padTop(): number { return virtualGamepadPadTop(this.viewportWidth, this.viewportHeight) }
  faceLeft(): number { return virtualGamepadFaceLeft(this.viewportWidth, this.viewportHeight) }
  controlRect(id: string): VirtualGamepadRect { return virtualGamepadRect(id, this.viewportWidth, this.viewportHeight) }

  visible(id: string): boolean {
    const custom: GamepadControlLayout | undefined = this.layoutOf(id);
    return custom === undefined || custom.visible !== false;
  }

  private layoutOf(id: string): GamepadControlLayout | undefined {
    return this.layout.find((item: GamepadControlLayout) => item.id === id)
  }

  controlSize(id: string): number {
    const base: number = id === 'leftStick' || id === 'rightStick' ? this.stickSize() : this.buttonSize();
    const custom: GamepadControlLayout | undefined = this.layoutOf(id);
    const scale: number = custom === undefined ? 1 : custom.scale;
    return Math.max(18, Math.min(base * 1.8, base * scale));
  }

  controlX(id: string): number {
    const custom: GamepadControlLayout | undefined = this.layoutOf(id);
    const dx: number = custom === undefined ? 0 : custom.dx;
    const size: number = this.controlSize(id);
    return Math.max(0, Math.min(Math.max(0, this.viewportWidth - size), this.controlRect(id).x + dx));
  }

  controlY(id: string): number {
    const custom: GamepadControlLayout | undefined = this.layoutOf(id);
    const dy: number = custom === undefined ? 0 : custom.dy;
    const size: number = this.controlSize(id);
    return Math.max(0, Math.min(Math.max(0, this.viewportHeight - size), this.controlRect(id).y + dy));
  }

  @Builder
  button(label: string, code: number, id: string) {
    VirtualGamepadButton({ label, code, controlSize: this.controlSize(id), onButton: (key: number, down: boolean) => { this.onButton(key, down) } })
      .position({ x: this.controlX(id), y: this.controlY(id) })
  }

  private layoutDx(id: string): number {
    const custom: GamepadControlLayout | undefined = this.layoutOf(id);
    return custom === undefined ? 0 : custom.dx;
  }

  private layoutDy(id: string): number {
    const custom: GamepadControlLayout | undefined = this.layoutOf(id);
    return custom === undefined ? 0 : custom.dy;
  }

  private layoutScale(id: string): number {
    const custom: GamepadControlLayout | undefined = this.layoutOf(id);
    return custom === undefined ? 1 : custom.scale;
  }

  @Builder
  editBox(id: string, label: string) {
    Stack({ alignContent: Alignment.Center }) {
      Text(this.visible(id) ? label : `${label}·隐藏`).fontSize(11).fontColor(Color.White).maxLines(1)
        .minFontSize(7).maxFontSize(11).hitTestBehavior(HitTestMode.None)
    }
    .width(this.controlSize(id)).height(this.controlSize(id)).borderRadius(12)
    .backgroundColor(this.editSelected === id ? '#805F9DEE' : '#55303C52')
    .border({ width: this.editSelected === id ? 2 : 1, color: '#FFFFFF', style: BorderStyle.Dashed })
    .position({ x: this.controlX(id), y: this.controlY(id) })
    .accessibilityText(`${label} 键位，拖动调整位置，双指缩放调整大小`)
    .opacity(this.visible(id) ? 1 : 0.45)
    .onClick(() => { this.onEditSelect(id); })
    .gesture(GestureGroup(GestureMode.Parallel,
      PanGesture({ fingers: 1, direction: PanDirection.All, distance: 2 })
      .onActionStart(() => {
        this.onEditSelect(id);
        this.dragBaseDx = this.layoutDx(id);
        this.dragBaseDy = this.layoutDy(id);
        this.pinchBaseScale = this.layoutScale(id);
      })
      .onActionUpdate((event: GestureEvent) => {
        this.onEditTransform(id, this.dragBaseDx + event.offsetX, this.dragBaseDy + event.offsetY, this.pinchBaseScale);
      })
      .onActionEnd(() => { this.onEditEnd(); })
      .onActionCancel(() => { this.onEditEnd(); }),
      PinchGesture({ fingers: 2, distance: 5 })
      .onActionStart(() => {
        this.onEditSelect(id);
        this.dragBaseDx = this.layoutDx(id);
        this.dragBaseDy = this.layoutDy(id);
        this.pinchBaseScale = this.layoutScale(id);
      })
      .onActionUpdate((event: GestureEvent) => {
        this.onEditTransform(id, this.dragBaseDx, this.dragBaseDy, this.pinchBaseScale * event.scale);
      })
      .onActionEnd(() => { this.onEditEnd(); })))
  }

  @Builder
  editLayer() {
    Stack({ alignContent: Alignment.TopStart }) {
      this.editBox('LT', 'LT')
      this.editBox('LB', 'LB')
      this.editBox('Select', 'Select')
      this.editBox('Home', 'Home')
      this.editBox('Start', 'Start')
      this.editBox('RB', 'RB')
      this.editBox('RT', 'RT')
      this.editBox('up', '↑')
      this.editBox('left', '←')
      this.editBox('right', '→')
      this.editBox('down', '↓')
      this.editBox('Y', 'Y')
      this.editBox('X', 'X')
      this.editBox('B', 'B')
      this.editBox('A', 'A')
      this.editBox('leftStick', '左摇杆')
      this.editBox('rightStick', '右摇杆')
      this.editBox('L3', 'L3')
      this.editBox('R3', 'R3')
      this.editBox('C', 'C')
    }.width('100%').height('100%').hitTestBehavior(HitTestMode.Default)
  }

  build() {
    if (this.editing) {
      this.editLayer()
    } else {
      this.gamepadLayer()
    }
  }

  @Builder
  gamepadLayer() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.visible('LT')) { this.button('LT', 2309, 'LT') }
      if (this.visible('LB')) { this.button('LB', 2307, 'LB') }
      if (this.visible('Select')) { this.button('Select', 2311, 'Select') }
      if (this.visible('Home')) { this.button('Home', 2313, 'Home') }
      if (this.visible('Start')) { this.button('Start', 2312, 'Start') }
      if (this.visible('RB')) { this.button('RB', 2308, 'RB') }
      if (this.visible('RT')) { this.button('RT', 2310, 'RT') }
      if (this.visible('up')) { this.button('↑', 2012, 'up') }
      if (this.visible('left')) { this.button('←', 2014, 'left') }
      if (this.visible('right')) { this.button('→', 2015, 'right') }
      if (this.visible('down')) { this.button('↓', 2013, 'down') }
      if (this.visible('Y')) { this.button('Y', 2305, 'Y') }
      if (this.visible('X')) { this.button('X', 2304, 'X') }
      if (this.visible('B')) { this.button('B', 2302, 'B') }
      if (this.visible('A')) { this.button('A', 2301, 'A') }
      if (this.visible('leftStick')) {
        VirtualGamepadStick({ axis: 1, controlSize: this.controlSize('leftStick'), onAxis: (axis: number, x: number, y: number) => { this.onAxis(axis, x, y) } })
          .position({ x: this.controlX('leftStick'), y: this.controlY('leftStick') })
      }
      if (this.visible('rightStick')) {
        VirtualGamepadStick({ axis: 2, controlSize: this.controlSize('rightStick'), onAxis: (axis: number, x: number, y: number) => { this.onAxis(axis, x, y) } })
          .position({ x: this.controlX('rightStick'), y: this.controlY('rightStick') })
      }
      if (this.visible('L3')) { this.button('L3', 2314, 'L3') }
      if (this.visible('R3')) { this.button('R3', 2315, 'R3') }
      if (this.visible('C')) { this.button('C', 2303, 'C') }
    // Only the controls participate in hit testing. They block the underlying
    // remote viewport; empty areas still allow normal remote touch interaction.
    }.width('100%').height('100%').hitTestBehavior(HitTestMode.None)
  }
}
