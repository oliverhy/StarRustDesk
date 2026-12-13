import { translate } from '../utils/I18n'

// Custom frame-rate entry for the remote-experience settings.
@CustomDialog
export struct FrameRateDialog {
  @StorageLink('uiLanguage') uiLanguage: string = 'zh-Hans'
  @StorageLink('isDarkMode') dark: boolean = false
  controller?: CustomDialogController
  initial: number = 60
  onSubmit: (fps: number) => void = () => {}
  @State value: string = '60'

  aboutToAppear(): void {
    this.value = this.initial.toString()
  }

  private parsed(): number {
    return parseInt(this.value.trim())
  }

  private valid(): boolean {
    const fps: number = this.parsed()
    return Number.isFinite(fps) && fps >= 5 && fps <= 200
  }

  build() {
    Column({ space: 16 }) {
      Text(translate('自定义帧率', this.uiLanguage))
        .fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.dark ? '#EFF4FB' : '#17253D')
      TextInput({ text: this.value, placeholder: translate('5 - 200 FPS', this.uiLanguage) })
        .type(InputType.Number).maxLength(3)
        .onChange((text: string) => { this.value = text })
      Text(translate('有效范围 5 - 200 FPS，超过范围将自动修正', this.uiLanguage))
        .fontSize(12).fontColor(this.dark ? '#93A3B8' : '#5C6B82').width('100%')
      Row({ space: 12 }) {
        Button(translate('取消', this.uiLanguage)).layoutWeight(1)
          .onClick(() => { this.controller?.close() })
        Button(translate('确定', this.uiLanguage)).layoutWeight(1).enabled(this.valid())
          .onClick(() => {
            this.onSubmit(Math.round(this.parsed()))
            this.controller?.close()
          })
      }.width('100%')
    }
    .padding(24).width('90%').constraintSize({ maxWidth: 480 }).borderRadius(20)
    .backgroundColor(this.dark ? '#1E2A3A' : '#FFFFFF')
  }
}
