import { translate } from '../utils/I18n'
import { GAMEPAD_BIT_OPTIONS, GAMEPAD_CONTROL_IDS, GAMEPAD_CONTROL_LABELS, GamepadControlLayout,
  VirtualGamepadLayout, gamepadBitLabel } from '../model/VirtualGamepadLayout'

// 虚拟手柄自定义：选择控件后调整大小、水平/垂直位置与 XInput 键位。
@CustomDialog
export struct GamepadLayoutDialog {
  @StorageLink('uiLanguage') uiLanguage: string = 'zh-Hans'
  @StorageLink('isDarkMode') dark: boolean = false
  controller?: CustomDialogController
  onSaved: () => void = () => {}
  @State layout: GamepadControlLayout[] = []
  @State index: number = 0

  aboutToAppear(): void {
    this.layout = VirtualGamepadLayout.load()
  }

  private current(): GamepadControlLayout {
    return this.layout[this.index]
  }

  private update(scale: number, dx: number, dy: number, bit: number): void {
    const next: GamepadControlLayout[] = this.layout.map((item: GamepadControlLayout): GamepadControlLayout => {
      if (item.id !== this.current().id) return item
      return { id: item.id, scale, dx, dy, bit, visible: item.visible !== false }
    })
    this.layout = next
  }

  build() {
    Column({ space: 12 }) {
      Text(translate('虚拟手柄布局', this.uiLanguage))
        .fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.dark ? '#EFF4FB' : '#17253D').width('100%')
      Select(GAMEPAD_CONTROL_IDS.map((id: string, i: number) => {
        return { value: GAMEPAD_CONTROL_LABELS[i] } as SelectOption
      }))
        .selected(this.index)
        .value(GAMEPAD_CONTROL_LABELS[this.index])
        .onSelect((index: number) => { this.index = index })
        .width('100%')

      Text(translate('大小', this.uiLanguage) + `: ${this.current().scale.toFixed(2)}x`)
        .fontSize(13).width('100%').fontColor(this.dark ? '#C7D3E4' : '#42526B')
      Slider({ value: this.current().scale, min: 0.6, max: 1.8, step: 0.05 })
        .onChange((value: number) => {
          this.update(value, this.current().dx, this.current().dy, this.current().bit)
        }).width('100%')

      Text(translate('水平位置', this.uiLanguage) + `: ${Math.round(this.current().dx)}`)
        .fontSize(13).width('100%').fontColor(this.dark ? '#C7D3E4' : '#42526B')
      Slider({ value: this.current().dx, min: -400, max: 400, step: 5 })
        .onChange((value: number) => {
          this.update(this.current().scale, value, this.current().dy, this.current().bit)
        }).width('100%')

      Text(translate('垂直位置', this.uiLanguage) + `: ${Math.round(this.current().dy)}`)
        .fontSize(13).width('100%').fontColor(this.dark ? '#C7D3E4' : '#42526B')
      Slider({ value: this.current().dy, min: -400, max: 400, step: 5 })
        .onChange((value: number) => {
          this.update(this.current().scale, this.current().dx, value, this.current().bit)
        }).width('100%')

      Text(translate('键位', this.uiLanguage) + `: ${translate(gamepadBitLabel(this.current().bit), this.uiLanguage)}`)
        .fontSize(13).width('100%').fontColor(this.dark ? '#C7D3E4' : '#42526B')
      Select(GAMEPAD_BIT_OPTIONS.map((bit: number) => {
        return { value: gamepadBitLabel(bit) } as SelectOption
      }))
        .selected(GAMEPAD_BIT_OPTIONS.indexOf(this.current().bit))
        .value(gamepadBitLabel(this.current().bit))
        .onSelect((index: number) => {
          this.update(this.current().scale, this.current().dx, this.current().dy, GAMEPAD_BIT_OPTIONS[index])
        }).width('100%')

      Row({ space: 10 }) {
        Button(translate('恢复默认', this.uiLanguage)).layoutWeight(1).height(42)
          .onClick(() => { this.layout = VirtualGamepadLayout.defaults() })
        Button(translate('取消', this.uiLanguage)).layoutWeight(1).height(42)
          .onClick(() => { this.controller?.close() })
        Button(translate('保存', this.uiLanguage)).layoutWeight(1).height(42)
          .onClick(() => {
            VirtualGamepadLayout.save(this.layout)
            this.onSaved()
            this.controller?.close()
          })
      }.width('100%')
    }
    .padding(22).width('92%').constraintSize({ maxWidth: 520 }).borderRadius(20)
    .backgroundColor(this.dark ? '#1E2A3A' : '#FFFFFF')
  }
}
