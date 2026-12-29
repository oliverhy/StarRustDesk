import { EndpointTarget, endpointTarget, ID_TCP_PORT, RELAY_TCP_PORT } from '../model/EndpointTarget'
import { EndpointLatency, TcpTiming, timingKey, timingText } from '../service/EndpointLatency'
import { settingsPalette } from '../theme/SettingsSkin'
import { translate } from '../utils/I18n'
import { SettingsAction } from './SettingsControls'

export interface QuickRow {
  name: string
  status: string
  recent: string
}

export interface QuickSnapshot {
  server: string
  relay: string
  rows: QuickRow[]
  pending: boolean
  enabled: boolean
}

// Mirrors vendored hbb_common RENDEZVOUS_SERVERS[0]. An automatically
// negotiated relay is NOT necessarily the ID server on port 21117.
const PUBLIC_BOOTSTRAP: string = 'rs-ny.rustdesk.com'

@CustomDialog
export struct SavedQuickCheck {
  controller?: CustomDialogController
  @StorageLink('isDarkMode') private dark: boolean = false
  @StorageLink('uiLanguage') private lang: string = 'zh-Hans'
  snapshot: (refresh: boolean) => QuickSnapshot | undefined = () => undefined
  @State private list: QuickRow[] = []
  @State private server: string = ''
  @State private relay: string = ''
  @State private running: boolean = false
  @State private pending: boolean = false
  @State private queryEnabled: boolean = false
  private meter: EndpointLatency = new EndpointLatency()
  private timer: number = -1
  private epoch: number = 0

  aboutToAppear(): void {
    this.start()
  }

  aboutToDisappear(): void {
    this.stop()
  }

  private stop(): void {
    this.epoch++
    this.meter.stop()
    clearTimeout(this.timer)
    this.timer = -1
    this.pending = false
    this.running = false
  }

  private close(): void {
    this.stop()
    this.controller?.close()
  }

  private update(value: QuickSnapshot, epoch: number, retries: number): void {
    if (this.epoch !== epoch) return
    this.list = value.rows
    this.queryEnabled = value.enabled
    this.pending = value.pending && retries > 0
    if (this.pending) {
      this.timer = setTimeout(() => {
        if (this.epoch !== epoch) return
        const latest = this.snapshot(false)
        if (!latest || latest.server !== value.server || latest.relay !== value.relay) {
          this.close()
          return
        }
        this.update(latest, epoch, retries - 1)
      }, 750)
    }
  }

  private async start(): Promise<void> {
    if (this.pending || this.running) return
    this.stop()
    const epoch = this.epoch
    const value = this.snapshot(true)
    if (!value) {
      this.close()
      return
    }
    this.update(value, epoch, 18)
    const id = endpointTarget(value.server || PUBLIC_BOOTSTRAP, ID_TCP_PORT)
    const relay = endpointTarget(value.relay, RELAY_TCP_PORT)
    const targets: EndpointTarget[] = []
    if (id) targets.push(id)
    if (relay) targets.push(relay)
    this.running = true
    this.server = translate(id ? '测试中…' : '地址无效', this.lang)
    this.relay = translate(relay ? '测试中…' : (value.relay ? '地址无效' : '自动分配'), this.lang)
    await this.meter.run(targets, (key: string, result: TcpTiming) => {
      if (this.epoch !== epoch) return
      const text = result.error ? translate(result.error, this.lang) : timingText(result)
      if (id && timingKey(id) === key) this.server = text
      if (relay && timingKey(relay) === key) this.relay = text
    })
    if (this.epoch === epoch) this.running = false
  }

  // Only pass the fixed card identity. ArkUI snapshots positional string
  // arguments, so read the live @State in Text's own update callback.
  @Builder
  private metric(isRelay: boolean) {
    Column({ space: 5 }) {
      Text(translate(isRelay ? '中继服务器' : 'ID 服务器', this.lang))
        .fontSize(13).fontColor(settingsPalette(this.dark).muted).width('100%')
      Text(isRelay ? this.relay : this.server)
        .fontSize(17).fontWeight(600).fontColor(settingsPalette(this.dark).blue).width('100%')
    }.layoutWeight(1).padding(12).borderRadius(14).backgroundColor(settingsPalette(this.dark).app)
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 8 }) {
        Text(translate('快速检测', this.lang)).fontSize(19).fontWeight(700)
          .fontColor(settingsPalette(this.dark).ink).layoutWeight(1)
        SettingsAction({ label: translate('关闭', this.lang), tone: 'quiet', onAction: () => this.close() })
      }.width('100%')
      Scroll() {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            this.metric(false)
            this.metric(true)
          }.width('100%')
          Text(translate('上方为服务器 TCP 建连耗时，不是设备延迟。本次检测不会连接远端设备。', this.lang))
            .fontSize(13).fontColor(settingsPalette(this.dark).muted).width('100%')
          if (!this.queryEnabled) {
            Text(translate('在线查询已关闭，未查询设备状态', this.lang))
              .fontSize(13).fontColor(settingsPalette(this.dark).blue).width('100%')
          }
          Text(translate('当前网络 · 最近会话延迟（30 分钟内）', this.lang))
            .fontSize(14).fontWeight(600).fontColor(settingsPalette(this.dark).ink).width('100%')
          if (!this.list.length) {
            Text(translate('当前网络没有已保存的设备 ID', this.lang))
              .fontSize(13).fontColor(settingsPalette(this.dark).muted).width('100%')
          }
          ForEach(this.list, (row: QuickRow) => {
            Row({ space: 8 }) {
              Column({ space: 3 }) {
                Text(row.name).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontSize(15).fontWeight(500).fontColor(settingsPalette(this.dark).ink).width('100%')
                if (this.queryEnabled) {
                  Text(translate(this.pending ? '查询中…' : row.status, this.lang)).fontSize(13)
                    .fontColor(!this.pending && row.status === '在线' ?
                      settingsPalette(this.dark).green : settingsPalette(this.dark).muted).width('100%')
                }
              }.layoutWeight(1)
              Text(row.recent || translate('暂无近期实测', this.lang)).fontSize(13)
                .fontColor(row.recent ? settingsPalette(this.dark).green : settingsPalette(this.dark).muted)
                .constraintSize({ maxWidth: '53%' })
            }.width('100%').padding(10).borderRadius(12).backgroundColor(settingsPalette(this.dark).app)
          })
        }.width('100%')
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
      SettingsAction({ label: translate(this.pending || this.running ? '测试中…' : '重新检测', this.lang),
        icon: 'activity', tone: 'primary', stretch: true, isEnabled: !this.running && !this.pending,
        controlId: 'saved-quick-recheck', onAction: () => { this.start() } })
    }.width('92%').height('82%').constraintSize({ maxWidth: 480, maxHeight: 556 })
      .padding(18).borderRadius(20).backgroundColor(settingsPalette(this.dark).surface)
  }
}
