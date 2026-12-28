import { directDeviceTarget } from '../model/EndpointTarget'
import { SavedPeerIdentity } from '../model/SavedConnectionEditing'
import { EndpointLatency, TcpTiming, timingText } from '../service/EndpointLatency'
import { PeerLatency, SessionTiming } from '../service/PeerLatency'
import { settingsPalette } from '../theme/SettingsSkin'
import { translate } from '../utils/I18n'
import { SettingsAction } from './SettingsControls'

export interface LatencySubject extends SavedPeerIdentity {
  name: string
  key: string
  version: number
}

@CustomDialog
export struct SavedLatencyDialog {
  controller?: CustomDialogController
  @StorageLink('isDarkMode') private dark: boolean = false
  @StorageLink('uiLanguage') private lang: string = 'zh-Hans'
  subject: LatencySubject = { id: '', name: '', remoteId: '', key: '', version: -1 }
  current: (target: LatencySubject) => boolean = () => false
  connect: (target: LatencySubject) => void = () => {}
  @State private testing: boolean = false
  @State private port: number = 0
  @State private detail: string = ''
  @State private failed: boolean = false
  private session?: SessionTiming
  private meter: EndpointLatency = new EndpointLatency()

  aboutToAppear(): void {
    this.session = PeerLatency.latest(this.subject.key)
    this.testPort()
  }

  aboutToDisappear(): void {
    this.meter.stop()
  }

  private testPort(): void {
    if (this.testing || this.subject.linkedDeviceId !== undefined) return
    const target = directDeviceTarget(this.subject.remoteId)
    if (!target || !this.current(this.subject)) return
    this.port = target.port
    this.testing = true
    this.failed = false
    this.detail = translate('测试中…', this.lang)
    this.meter.run([target], (_key: string, result: TcpTiming) => {
      this.testing = false
      this.failed = !!result.error
      this.detail = result.error ? translate(result.error, this.lang) : timingText(result)
    })
  }

  private recentText(): string {
    const s = this.session
    if (!s) return translate('暂无近期实测', this.lang)
    const when = new Date(s.at)
    return s.ms + ' ms · ' + translate(s.route === 1 ? '直连' : '中继', this.lang) + ' · ' +
      String(when.getHours()).padStart(2, '0') + ':' + String(when.getMinutes()).padStart(2, '0')
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 10 }) {
        Text(translate('设备延迟', this.lang)).fontSize(19).fontWeight(700)
          .fontColor(settingsPalette(this.dark).ink).layoutWeight(1)
        SettingsAction({ label: translate('关闭', this.lang), tone: 'quiet',
          onAction: () => { this.meter.stop(); this.controller?.close() } })
      }.width('100%')
      Scroll() {
        Column({ space: 12 }) {
          Text(this.subject.name || this.subject.remoteId).wordBreak(WordBreak.BREAK_WORD)
            .fontSize(16).fontWeight(600).fontColor(settingsPalette(this.dark).ink).width('100%')
          if (this.subject.name || this.subject.linkedDeviceId) {
            Text(this.subject.remoteId + (this.subject.linkedDeviceId ? ' → ' + this.subject.linkedDeviceId : ''))
              .fontSize(13).fontColor(settingsPalette(this.dark).muted).width('100%').wordBreak(WordBreak.BREAK_WORD)
          }
          if (this.port > 0) {
            Row({ space: 6 }) {
              Column({ space: 5 }) {
                Text(translate('设备 TCP 建连', this.lang) + ' · ' + this.port)
                  .fontSize(13).fontColor(settingsPalette(this.dark).muted).width('100%')
                Text(this.detail).fontSize(18).fontWeight(600).width('100%')
                  .fontColor(this.failed ? settingsPalette(this.dark).red : settingsPalette(this.dark).blue)
              }.layoutWeight(1)
              SettingsAction({ label: translate('重测', this.lang), isEnabled: !this.testing,
                controlId: 'peer-test-tcp', onAction: () => { this.testPort() } })
            }.width('100%').padding(12).borderRadius(14).backgroundColor(settingsPalette(this.dark).app)
          }
          Column({ space: 5 }) {
            Text(translate('最近会话延迟（30 分钟内）', this.lang))
              .fontSize(13).fontColor(settingsPalette(this.dark).muted).width('100%')
            Text(this.recentText()).fontSize(18).fontWeight(600).width('100%')
              .fontColor(this.session ? settingsPalette(this.dark).green : settingsPalette(this.dark).ink)
          }.width('100%').padding(12).borderRadius(14).backgroundColor(settingsPalette(this.dark).app)
          Text(translate(this.port > 0 ? '端口测试不登录设备。会话延迟需正常连接，由远端回报。' :
            '设备 ID 无法离线测延迟。正常连接后可在「连接信息」查看远端回报的延迟。', this.lang))
            .fontSize(13).fontColor(settingsPalette(this.dark).muted).width('100%')
        }.width('100%')
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
      SettingsAction({ label: translate('连接并测量', this.lang), icon: 'activity', tone: 'primary', stretch: true,
        controlId: 'peer-test-session', onAction: () => {
          this.meter.stop()
          this.controller?.close()
          this.connect(this.subject)
        } })
    }.width('92%').height('85%').constraintSize({ maxWidth: 460, maxHeight: this.port > 0 ? 452 : 366 })
      .padding(18).borderRadius(20).backgroundColor(settingsPalette(this.dark).surface)
  }
}
