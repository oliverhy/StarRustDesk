import { directDeviceTarget } from '../model/EndpointTarget'
import { SavedConnectionEditing, SavedPeerIdentity } from '../model/SavedConnectionEditing'
import { PeerPreflight, preflightTip } from '../service/PeerPreflight'
import { EndpointLatency, TcpTiming, timingText } from '../service/EndpointLatency'
import { PeerLatency, SessionTiming } from '../service/PeerLatency'
import { settingsPalette } from '../theme/SettingsSkin'
import { translate } from '../utils/I18n'
import { SettingsAction } from './SettingsControls'

export interface LatencySubject extends SavedPeerIdentity {
  name: string
  key: string
  version: number
  relayOnly?: boolean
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
  @State private probing: boolean = false
  @State private report: string = ''
  @State private success: boolean = false
  private probe?: PeerPreflight
  private epoch: number = 0
  private session?: SessionTiming
  private meter: EndpointLatency = new EndpointLatency()

  aboutToAppear(): void {
    this.session = PeerLatency.latest(this.subject.key)
    this.testPort()
  }

  aboutToDisappear(): void {
    this.cancelProbe()
    this.meter.stop()
  }

  private cancelProbe(): void {
    this.epoch++
    this.probe?.stop()
    this.probe = undefined
    this.probing = false
  }

  private peerId(): string {
    return SavedConnectionEditing.endpoint(this.subject.linkedDeviceId ?? this.subject.remoteId)
  }

  private async measure(): Promise<void> {
    if (this.probing || this.testing || !this.current(this.subject)) return
    const epoch = ++this.epoch
    const target = this.subject
    this.probing = true
    this.report = ''
    this.success = false
    this.probe = new PeerPreflight()
    try {
      const result = await this.probe.run(this.peerId(), target.relayOnly === true,
        (): boolean => epoch === this.epoch && this.current(target))
      if (epoch !== this.epoch || !this.current(target)) return
      this.success = result.reason === 'ok'
      this.report = this.success ?
        result.ms + ' ms · ' + translate(result.route === 1 ? '直连' : '中继', this.lang) :
        translate(preflightTip(result.reason), this.lang)
    } catch (_) {
      if (epoch === this.epoch) this.report = translate('预测速失败，请稍后重试', this.lang)
    } finally {
      if (epoch === this.epoch) this.cancelProbe()
    }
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
          onAction: () => { this.cancelProbe(); this.meter.stop(); this.controller?.close() } })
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
          if (this.port === 0 && PeerPreflight.available(this.peerId())) {
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                Text(translate('设备预测速', this.lang)).fontSize(15).fontWeight(600)
                  .fontColor(settingsPalette(this.dark).ink).layoutWeight(1)
                SettingsAction({ label: translate(this.probing ? '取消' : '开始预测速', this.lang),
                  controlId: 'peer-test-preflight', onAction: () => {
                    if (this.probing) this.cancelProbe()
                    else this.measure()
                  } })
              }.width('100%')
              Text(translate('仅测试获准连接的设备。会按 ID 短暂建立加密链路，远端可能有连接记录。不发送设备密码，不进入桌面。', this.lang))
                .fontSize(13).fontColor(settingsPalette(this.dark).muted).width('100%')
              if (this.report || this.probing) {
                Text(this.probing ? translate('测试中…', this.lang) : this.report)
                  .fontSize(this.success ? 18 : 14).fontWeight(600).width('100%')
                  .fontColor(this.success ? settingsPalette(this.dark).green : settingsPalette(this.dark).blue)
              }
            }.width('100%').padding(12).borderRadius(14).backgroundColor(settingsPalette(this.dark).app)
          }
          Column({ space: 5 }) {
            Text(translate('最近会话延迟（30 分钟内）', this.lang))
              .fontSize(13).fontColor(settingsPalette(this.dark).muted).width('100%')
            Text(this.recentText()).fontSize(18).fontWeight(600).width('100%')
              .fontColor(this.session ? settingsPalette(this.dark).green : settingsPalette(this.dark).ink)
          }.width('100%').padding(12).borderRadius(14).backgroundColor(settingsPalette(this.dark).app)
          Text(translate(this.port > 0 ? '端口测试不登录设备。会话延迟需正常连接，由远端回报。' :
            '预测速只反映本次链路。正式连接时的路径和延迟可能不同。', this.lang))
            .fontSize(13).fontColor(settingsPalette(this.dark).muted).width('100%')
        }.width('100%')
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
      SettingsAction({ label: translate('连接并测量', this.lang), icon: 'activity', tone: 'primary', stretch: true,
        controlId: 'peer-test-session', isEnabled: !this.probing, onAction: () => {
          if (this.probing) return
          this.meter.stop()
          this.controller?.close()
          this.connect(this.subject)
        } })
    }.width('92%').height('85%').constraintSize({ maxWidth: 460, maxHeight: this.port > 0 ? 452 : 544 })
      .padding(18).borderRadius(20).backgroundColor(settingsPalette(this.dark).surface)
  }
}
