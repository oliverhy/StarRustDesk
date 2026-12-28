import { RelayProfile, RELAY_NAME_LIMIT, RELAY_PROFILE_LIMIT, makeRelayProfile, profileError } from '../model/RelayProfileModel'
import { ServerConfigModel } from '../model/ServerConfigModel'
import { EndpointTarget, endpointTarget, ID_TCP_PORT, RELAY_TCP_PORT } from '../model/EndpointTarget'
import { EndpointLatency, TcpTiming, timingKey, timingText } from '../service/EndpointLatency'
import { RelayProfileStore } from '../service/RelayProfileStore'
import { readableInputHeight } from '../theme/ReadableLayout'
import { settingsPalette } from '../theme/SettingsSkin'
import { translate } from '../utils/I18n'
import { SettingsAction } from './SettingsControls'

interface ProfileTiming {
  key: string
  timing?: TcpTiming
}

interface ProfileInput {
  title: string
  value: string
  hint: string
  limit: number
  change: (value: string) => void
}

@Component
export struct RelayProfileManager {
  @StorageLink('isDarkMode') private dark: boolean = false
  @StorageLink('uiLanguage') private lang: string = 'zh-Hans'
  @StorageLink('uiFontScale') private scaleFactor: number = 1
  draft: ServerConfigModel = new ServerConfigModel()
  onReturn: (selected?: RelayProfile) => void = () => {}
  private store: RelayProfileStore = new RelayProfileStore()
  @State private profiles: RelayProfile[] = []
  @State private revision: number = 0
  @State private unavailable: boolean = false
  @State private editing: boolean = false
  @State private index: number = -1
  @State private deleting: number = -1
  @State private name: string = ''
  @State private full: boolean = false
  @State private relay: string = ''
  @State private idServer: string = ''
  @State private api: string = ''
  @State private publicKey: string = ''
  @State private error: string = ''
  @State private timings: ProfileTiming[] = []
  @State private testing: boolean = false
  private meter: EndpointLatency = new EndpointLatency()
  private testRun: number = 0

  aboutToDisappear(): void {
    this.testRun++
    this.meter.stop()
  }

  private stopTesting(): void {
    this.testRun++
    this.meter.stop()
    this.testing = false
    this.timings = this.timings.filter((value: ProfileTiming) => value.timing !== undefined)
  }

  private async testProfiles(index: number): Promise<void> {
    if (this.testing || this.editing || this.unavailable) return
    const targets: EndpointTarget[] = []
    const items: ProfileTiming[] = []
    const add = (value: string, port: number): void => {
      const target = endpointTarget(value, port)
      if (!target || items.some((item: ProfileTiming) => item.key === timingKey(target))) return
      targets.push(target)
      items.push({ key: timingKey(target) })
    }
    this.profiles.forEach((p: RelayProfile, i: number) => {
      if (index !== -1 && i !== index) return
      add(p.relayServer, RELAY_TCP_PORT)
      if (p.full) add(p.idServer, ID_TCP_PORT)
    })
    if (!targets.length) return
    const run = ++this.testRun
    this.testing = true
    this.timings = items.concat(this.timings.filter((old: ProfileTiming) =>
      !items.some((item: ProfileTiming) => item.key === old.key)))
    try {
      await this.meter.run(targets, (key: string, timing: TcpTiming) => {
        if (run !== this.testRun) return
        this.timings = this.timings.map((item: ProfileTiming): ProfileTiming =>
          item.key === key ? { key: key, timing: timing } : item)
      })
    } finally {
      if (run === this.testRun) this.stopTesting()
    }
  }

  private result(value: string, port: number): string {
    if (!this.timings.length) return ''
    const target = endpointTarget(value, port)
    if (!target) return ''
    const item = this.timings.find((entry: ProfileTiming) => entry.key === timingKey(target))
    if (!item) return ''
    return ' · ' + (item.timing && !item.timing.error ? timingText(item.timing) :
      translate(item.timing?.error ?? '测试中…', this.lang))
  }

  aboutToAppear(): void {
    const items = this.store.load()
    this.unavailable = !items
    this.profiles = items ?? []
    if (items && !items.length) this.edit(-1)
  }

  private edit(index: number): void {
    this.stopTesting()
    const existing = this.profiles[index]
    this.index = index
    this.name = existing?.name ?? ''
    this.full = existing?.full ?? false
    this.relay = existing?.relayServer ?? this.draft.relayServer
    const source = existing?.full ? existing : this.draft
    this.idServer = source.idServer
    this.api = source.apiServer
    this.publicKey = source.serverKey
    this.error = ''
    this.deleting = -1
    this.editing = true
  }

  private back(): void {
    this.stopTesting()
    if (!this.editing || !this.profiles.length) {
      this.onReturn()
      return
    }
    this.editing = false
    this.error = ''
  }

  private commit(next: RelayProfile[]): void {
    this.error = this.store.save(next)
    if (this.error) return
    this.stopTesting()
    this.timings = []
    this.profiles = next
    this.revision++
    this.editing = false
    this.deleting = -1
  }

  private save(): void {
    if (this.unavailable || !this.editing) return
    const fields = new ServerConfigModel(this.idServer, this.relay, this.api, this.publicKey)
    const item = makeRelayProfile(this.name, this.full, fields)
    this.error = profileError(item, this.profiles, this.index)
    if (this.error) return
    const next = this.profiles.slice()
    if (this.index < 0) next.unshift(item)
    else next[this.index] = item
    this.commit(next)
  }

  private remove(index: number): void {
    if (this.unavailable || this.editing || index < 0 || index >= this.profiles.length || this.deleting !== index) return
    const next = this.profiles.slice()
    next.splice(index, 1)
    this.commit(next)
  }

  @Builder
  private card(profile: RelayProfile, index: number) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(profile.name).fontSize(15).fontWeight(600).fontColor(settingsPalette(this.dark).ink)
          .wordBreak(WordBreak.BREAK_WORD).layoutWeight(1)
        Text(translate(profile.full ? '整套配置' : '仅中继', this.lang)).fontSize(11)
          .fontColor(settingsPalette(this.dark).blue).backgroundColor(settingsPalette(this.dark).blueSoft)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 }).borderRadius(8)
      }.width('100%')
      if (profile.full) {
        Text('ID · ' + profile.idServer + this.result(profile.idServer, ID_TCP_PORT)).fontSize(12).wordBreak(WordBreak.BREAK_WORD)
          .fontColor(settingsPalette(this.dark).muted).width('100%')
      }
      Text(translate('Relay Server', this.lang) + ' · ' + (profile.relayServer || translate('默认中继', this.lang)) +
        this.result(profile.relayServer, RELAY_TCP_PORT))
        .fontSize(12).wordBreak(WordBreak.BREAK_WORD).fontColor(settingsPalette(this.dark).muted).width('100%')
      if (this.deleting === index) {
        Text(translate('删除此方案？不会更改正在使用的服务器。', this.lang))
          .fontSize(13).fontColor(settingsPalette(this.dark).red).width('100%')
        Row({ space: 8 }) {
          SettingsAction({ label: translate('Cancel', this.lang),
            onAction: () => { this.deleting = -1; this.error = '' } })
          SettingsAction({ label: translate('删除', this.lang), tone: 'danger',
            onAction: () => { this.remove(index) } })
        }.width('100%').justifyContent(FlexAlign.End)
      } else {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
          Row({ space: 4 }) {
            SettingsAction({ icon: 'edit', tone: 'quiet', accessibleLabel: translate('编辑方案', this.lang) + ' ' + profile.name,
              onAction: () => { this.edit(index) } })
            SettingsAction({ icon: 'trash', tone: 'warn', accessibleLabel: translate('删除', this.lang) + ' ' + profile.name,
              onAction: () => { this.deleting = index; this.error = '' } })
          }
          Row({ space: 6 }) {
            SettingsAction({ label: translate('测延迟', this.lang), isEnabled: !this.testing, maxWidth: 86,
              controlId: 'profile-test-' + index, onAction: () => { this.testProfiles(index) } })
            SettingsAction({ label: translate('选用', this.lang), tone: 'primary', maxWidth: 72,
              onAction: () => { this.stopTesting(); this.onReturn(profile) } })
          }
        }.width('100%')
      }
    }.width('100%').padding(12).borderRadius(14).backgroundColor(settingsPalette(this.dark).app)
  }

  @Builder
  private editor() {
    Column({ space: 12 }) {
      this.input({ title: '服务器方案名称', hint: '例如：家庭、公司、备用', limit: RELAY_NAME_LIMIT,
        value: this.name, change: (s: string) => { this.name = s } })
      Row({ space: 6 }) {
        SettingsAction({ label: translate('仅中继', this.lang), icon: this.full ? '' : 'check',
          controlId: 'profile-relay-only', tone: this.full ? 'neutral' : 'primary', stretch: true,
          onAction: () => { this.full = false; this.error = '' } }).layoutWeight(1)
        SettingsAction({ label: translate('整套配置', this.lang), icon: this.full ? 'check' : '',
          controlId: 'profile-complete', tone: this.full ? 'primary' : 'neutral', stretch: true,
          onAction: () => { this.full = true; this.error = '' } }).layoutWeight(1)
      }.width('100%')
      Text(translate(this.full ? '包含 ID、中继、API 和公钥。切换网络后可能需要重新登录。' :
        '只替换中继地址，保留表单中的 ID、API 和公钥。', this.lang))
        .fontSize(12).fontColor(settingsPalette(this.dark).muted).width('100%')
      if (this.full) {
        this.input({ title: 'ID Server', hint: 'ID Server', limit: 260, value: this.idServer,
          change: (s: string) => { this.idServer = s } })
      }
      this.input({ title: 'Relay Server', hint: this.full ? '留空使用默认中继' : 'relay.example.com:21117',
        limit: 260, value: this.relay, change: (s: string) => { this.relay = s } })
      if (this.full) {
        this.input({ title: 'API Server', hint: 'API Server', limit: 2048, value: this.api,
          change: (s: string) => { this.api = s } })
        this.input({ title: 'Key', hint: 'Key', limit: 2048, value: this.publicKey,
          change: (s: string) => { this.publicKey = s } })
      }
    }.width('100%')
  }

  @Builder
  private input($$: ProfileInput) {
    Column({ space: 5 }) {
      Text(translate($$.title, this.lang)).width('100%').fontSize(12).fontColor(settingsPalette(this.dark).muted)
      TextInput({ text: $$.value, placeholder: translate($$.hint, this.lang) })
        .width('100%').height(readableInputHeight(44, this.scaleFactor, 18)).fontSize(14)
        .maxLength($$.limit).fontColor(settingsPalette(this.dark).ink)
        .placeholderColor(settingsPalette(this.dark).muted)
        .backgroundColor(settingsPalette(this.dark).app)
        .border({ width: 1, color: settingsPalette(this.dark).line, radius: 10 })
        .padding({ left: 12, right: 12 })
        .onChange((text: string) => { $$.change(text); this.error = '' })
    }.width('100%')
  }

  build() {
    Column() {
      Row({ space: 6 }) {
        SettingsAction({ icon: 'back', tone: 'quiet', accessibleLabel: translate('返回', this.lang),
          onAction: () => { this.back() } })
        Text(translate(this.editing ? (this.index < 0 ? '新建方案' : '编辑方案') : '服务器方案', this.lang))
          .fontSize(18).fontWeight(700).fontColor(settingsPalette(this.dark).ink).layoutWeight(1)
        if (!this.editing && !this.unavailable) {
          Text(this.profiles.length + ' / ' + RELAY_PROFILE_LIMIT).fontSize(13).fontColor(settingsPalette(this.dark).muted)
        }
      }.width('100%').padding({ left: 8, right: 16, top: 10, bottom: 8 })
      Divider().strokeWidth(1).color(settingsPalette(this.dark).hair)
      Scroll() {
        Column({ space: 12 }) {
          Text(translate(this.unavailable ? '无法读取服务器方案，原数据已保留' :
            '方案仅保存在本机。选用后请回到服务器设置点「确定」生效。', this.lang))
            .fontSize(13).fontColor(this.unavailable ? settingsPalette(this.dark).red :
              settingsPalette(this.dark).muted).width('100%')
          if (this.editing) {
            this.editor()
          } else if (!this.unavailable) {
            if (this.profiles.length > 0) {
              Row({ space: 8 }) {
                Text(translate('仅测指定服务器的 TCP 建连耗时，不代表设备会话延迟。', this.lang))
                  .fontSize(12).fontColor(settingsPalette(this.dark).muted).layoutWeight(1)
                SettingsAction({ label: translate(this.testing ? '停止测试' : '测试全部', this.lang),
                  icon: 'activity', controlId: 'profile-test-all', maxWidth: 118,
                  onAction: () => { if (this.testing) this.stopTesting(); else this.testProfiles(-1) } })
              }.width('100%')
            }
            ForEach(this.profiles, (profile: RelayProfile, index: number) => {
              this.card(profile, index)
            }, (_profile: RelayProfile, index: number) => this.revision + ':' + index)
          }
        }.width('100%').padding(16)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.None)
      Divider().strokeWidth(1).color(settingsPalette(this.dark).hair)
      if (this.error) {
        Text(translate(this.error, this.lang)).fontSize(13).fontColor(settingsPalette(this.dark).red)
          .padding({ left: 16, right: 16, top: 8 }).width('100%')
      }
      Row({ space: 8 }) {
        SettingsAction({ label: translate(this.editing ? 'Cancel' : '返回', this.lang),
          onAction: () => { this.back() } })
        if (this.editing) {
          SettingsAction({ label: translate('保存方案', this.lang), icon: 'check', tone: 'primary',
            controlId: 'profile-save', onAction: () => { this.save() } })
        } else if (!this.unavailable) {
          SettingsAction({ label: translate('新建方案', this.lang), tone: 'primary', controlId: 'profile-add',
            isEnabled: this.profiles.length < RELAY_PROFILE_LIMIT, onAction: () => { this.edit(-1) } })
        }
      }.width('100%').justifyContent(FlexAlign.End).padding(12)
    }.width('100%').height('100%')
  }
}
