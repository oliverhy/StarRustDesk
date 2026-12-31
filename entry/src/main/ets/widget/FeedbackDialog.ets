import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { common } from '@kit.AbilityKit'
import { settingsPalette } from '../theme/SettingsSkin'
import { translate } from '../utils/I18n'
import { FeedbackClient, FeedbackAttachment } from '../service/FeedbackClient'
import { FeedbackCapture } from '../service/FeedbackCapture'
import { FeedbackTarget, feedbackReference } from '../service/FeedbackStatus'
import { attachmentLimit } from '../service/FeedbackPolicy'
import { SettingsAction } from './SettingsControls'
import { FeedbackHistoryView } from './FeedbackHistoryView'
import { RELEASE_NOTES_VERSION } from './ReleaseNotesDialog'

@CustomDialog
export struct FeedbackDialog {
  @StorageLink('uiLanguage') uiLanguage: string = 'zh-Hans'
  @StorageLink('isDarkMode') dark: boolean = false
  @State category: string = 'bug'
  @State message: string = ''
  @State files: FeedbackAttachment[] = []
  @State picking: boolean = false
  @State sending: boolean = false
  @State awaiting: boolean = false
  @State showLog: boolean = false
  @State progress: number = 0
  @State error: string = ''
  @State reference: string = ''
  @State history: boolean = false
  @State private target?: FeedbackTarget = undefined
  @State needsSave: boolean = false
  @State saving: boolean = false
  @State private askCapture: boolean = false
  @State private includeLog: boolean = true
  @State private logHint: string = ''
  @State private captureMs: number = 0
  private ticker: number = -1
  private active: boolean = false
  controller?: CustomDialogController
  private client: FeedbackClient = new FeedbackClient()

  aboutToAppear(): void {
    this.active = true
    try {
      const draft = FeedbackCapture.resume()
      if (draft) {
        this.category = draft.category
        this.message = draft.message
        this.files = draft.files
        this.target = draft.target
      }
      this.syncCapture()
      // A returning recording belongs to this draft. Prefer it even if
      // the user enabled regular diagnostics while reproducing the issue.
      this.prepareLog()
    } catch (_) {
      this.logFailed('unavailable')
    }
  }

  aboutToDisappear(): void {
    this.active = false
    this.client.cancel()
    if (this.ticker !== -1) clearInterval(this.ticker)
    this.ticker = -1
    if (this.captureMs !== 0 && !this.sending && !this.reference) {
      try { FeedbackCapture.keep(this.category, this.message, this.files, this.target) } catch (_) {}
    }
  }

  private syncCapture(): void {
    const last = this.captureMs
    this.captureMs = FeedbackCapture.remaining()
    if (this.captureMs === 0) {
      if (this.ticker !== -1) clearInterval(this.ticker)
      this.ticker = -1
      if (last !== 0 && !this.picking && this.count('log') === 0) this.includeLog = false
    } else if (this.ticker === -1) {
      // Display only. Native code enforces the deadline even if the UI is suspended.
      this.ticker = setInterval(() => { this.syncCapture() }, 1000)
    }
  }

  private beginCapture(): void {
    if (!this.askCapture || !this.editable() || this.captureMs !== 0 || this.count('log') > 0) return
    this.error = ''
    this.askCapture = false
    try {
      FeedbackCapture.begin()
      this.syncCapture()
      if (this.captureMs > 0) this.controller?.close()
    } catch (e) {
      if ((e as Error).message === 'enabled') this.prepareLog()
      else {
        this.includeLog = false
        this.logHint = translate('无法开启临时诊断，请重新打开反馈页后重试。', this.uiLanguage)
      }
    }
  }

  private discardCapture(): void {
    if (!this.editable()) return
    if (this.captureMs !== 0) FeedbackCapture.discard()
    this.includeLog = false
    this.logHint = ''
    this.askCapture = false
    this.showLog = false
    this.files = this.files.filter((f: FeedbackAttachment) => f.kind !== 'log')
    this.syncCapture()
    this.error = ''
  }

  private prepareLog(): void {
    if (!this.active || !this.editable() || this.count('log') > 0) return
    this.includeLog = true
    this.logHint = ''
    this.showLog = false
    try {
      if (this.captureMs === 0 && !FeedbackCapture.regularEnabled()) {
        this.askCapture = true
        return
      }
      this.pick('log')
    } catch (_) {
      this.logFailed('unavailable')
    }
  }

  private toggleLog(checked: boolean): void {
    if (!this.active || !this.editable() || checked === this.includeLog) return
    if (checked) this.prepareLog()
    else this.discardCapture()
  }

  private logFailed(code: string): void {
    this.includeLog = this.captureMs !== 0
    this.showLog = false
    if (code === 'empty' || code === 'limit') this.logHint = this.failure(code)
    else this.logHint = translate('未能附上日志，可重新勾选或直接提交。', this.uiLanguage)
  }

  private async exportLog(): Promise<void> {
    if (!this.editable()) return
    const log = this.files.find((f: FeedbackAttachment) => f.kind === 'log')
    if (!log) return
    this.picking = true
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      if (await FeedbackCapture.saveLog(context, log) && this.active) {
        this.getUIContext().getPromptAction().showToast({ message: translate('诊断日志导出成功', this.uiLanguage) })
      }
    } catch (_) {
      this.error = translate('诊断日志导出失败，请重新选择保存位置', this.uiLanguage)
    } finally {
      this.picking = false
    }
  }

  private countdown(): string {
    const total = Math.ceil(this.captureMs / 1000)
    const seconds = total % 60
    return Math.floor(total / 60) + ':' + (seconds < 10 ? '0' : '') + seconds
  }

  private editable(): boolean {
    return !this.sending && !this.picking && !this.awaiting
  }

  private count(kind: string): number {
    return this.files.filter((f: FeedbackAttachment) => f.kind === kind).length
  }

  private fileTitle(kind: string): string {
    if (kind === 'image') return translate('图片附件', this.uiLanguage)
    if (kind === 'video') return translate('视频附件', this.uiLanguage)
    return translate('脱敏日志', this.uiLanguage)
  }

  private failure(code: string): string {
    if (code === 'stale' || code === 'expired') {
      return translate('反馈状态已变化，请返回「我的反馈」刷新后查看。', this.uiLanguage)
    }
    if (this.client.pending()) return translate('暂时未收到回执，请重试确认，无需再次上传。', this.uiLanguage)
    if (code === 'format') return translate('目前仅支持 JPG、PNG、MP4 和 MOV', this.uiLanguage)
    if (code === 'limit') return translate('附件数量或大小超出限制', this.uiLanguage)
    if (code === 'empty') return translate('未采集到可用记录，请复现问题后再添加。', this.uiLanguage)
    if (code === 'later') return translate('提交较频繁，请稍后重试', this.uiLanguage)
    if (this.picking || code === 'file') return translate('文件无法读取，请重新选择', this.uiLanguage)
    return translate('反馈未提交，请检查网络后重试', this.uiLanguage)
  }

  private async pick(kind: string): Promise<void> {
    if (!this.editable()) return
    if (kind === 'log' && this.count('log') > 0) return
    this.picking = true
    this.error = ''
    try {
      const next: FeedbackAttachment[] = this.files.slice()
      if (kind === 'log') {
        const result = await FeedbackCapture.attach(next, this.captureMs !== 0)
        if (!this.active) return
        this.files = result
        this.askCapture = false
        this.includeLog = true
        this.logHint = ''
        this.showLog = false
        return
      } else {
        const options = new photoAccessHelper.PhotoSelectOptions()
        options.MIMEType = kind === 'image' ? photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE :
          photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE
        options.maxSelectNumber = kind === 'image' ? 4 - this.count(kind) : 1
        const picker = new photoAccessHelper.PhotoViewPicker()
        const result = await picker.select(options)
        for (const uri of result.photoUris) {
          if (next.some((f: FeedbackAttachment) => f.uri === uri)) continue
          next.push(await FeedbackAttachment.pick(uri, kind))
        }
      }
      if (!attachmentLimit(next)) throw new Error('limit')
      this.files = next
    } catch (e) {
      const code = (e as Error).message
      if (!this.active) return
      if (kind === 'log') {
        this.syncCapture()
        if (code === 'disabled') {
          this.askCapture = true
        } else this.logFailed(code)
      } else this.error = this.failure(code)
    } finally {
      this.picking = false
      if (kind === 'log' && this.active) this.syncCapture()
    }
  }

  private beginFollowup(target: FeedbackTarget): void {
    if (!this.editable() || this.needsSave || this.target || this.message.trim() ||
      this.files.some((f: FeedbackAttachment) => f.kind !== 'log') ||
      this.captureMs !== 0) {
      this.error = translate('请先处理当前草稿，再补充资料。', this.uiLanguage)
      return
    }
    this.error = ''
    this.target = target
    this.message = ''
    this.files = []
    this.showLog = false
    this.logHint = ''
    this.includeLog = false
    this.reference = ''
    this.history = false
    this.askCapture = false
    if (target.log) this.prepareLog()
  }

  private canSend(): boolean {
    return this.target ? this.message.trim().length > 0 || this.files.length > 0 : this.message.trim().length >= 4
  }

  private askUsage(): void {
    if (!this.askCapture || !this.editable() || this.target || this.captureMs !== 0) return
    this.discardCapture()
    this.category = 'issue'
  }

  private messageHint(): string {
    if (this.target) return translate('请补充说明，或告诉我们试过哪些步骤、结果如何。', this.uiLanguage)
    if (this.category === 'issue') {
      return translate('想用什么功能，或卡在哪一步？例如：平板怎么打开触控板？远端分辨率怎么调？', this.uiLanguage)
    }
    return translate('你遇到了什么？请写下操作步骤、实际表现和预期效果。', this.uiLanguage)
  }

  // Follow-ups must not broaden the original ticket's processing scope.
  private analyze(): boolean {
    return !this.target || this.target.ai
  }

  private async send(): Promise<void> {
    if (!this.active || this.history || this.sending || this.picking || this.reference.length > 0) return
    if (this.askCapture || this.captureMs !== 0) return
    if (!this.canSend()) {
      this.error = translate('请至少输入 4 个字', this.uiLanguage)
      return
    }
    this.error = ''
    this.sending = true
    this.progress = 0
    const ai = this.analyze()
    try {
      if (this.target) {
        this.reference = await this.client.supplement(this.target, this.message, true,
          ai, this.files, (n: number) => { this.progress = n })
        this.target = undefined
      } else {
        this.reference = await this.client.send(this.category, RELEASE_NOTES_VERSION, this.message, true,
          ai, this.files, (n: number) => { this.progress = n })
      }
      this.needsSave = this.client.needsSave()
      this.askCapture = false
      this.files = []
      this.message = ''
      this.includeLog = false
      this.logHint = ''
      this.showLog = false
    } catch (e) {
      this.error = this.failure((e as Error).message)
    } finally {
      this.awaiting = this.client.pending()
      this.sending = false
    }
  }

  private async saveAgain(): Promise<void> {
    if (this.saving || !this.needsSave) return
    this.saving = true
    this.error = ''
    try {
      await this.client.retrySave()
      this.needsSave = false
    } catch (_) {
      this.error = translate('无法访问安全存储，请解锁设备后重试。', this.uiLanguage)
    } finally {
      this.saving = false
    }
  }

  private sendLabel(): string {
    if (this.sending) {
      if (this.progress > 0 && this.progress <= this.files.length) {
        return translate('正在上传附件', this.uiLanguage) + ' ' + this.progress + '/' + this.files.length
      }
      return translate('正在提交反馈', this.uiLanguage)
    }
    if (this.awaiting) return translate('确认提交结果', this.uiLanguage)
    if (this.target) return translate('提交补充', this.uiLanguage)
    return translate(this.category === 'issue' ? '提交问题' : '提交反馈', this.uiLanguage)
  }

  @Builder
  tab(history: boolean, label: string) {
    Text(label).fontSize(14).fontWeight(FontWeight.Medium)
      .fontColor(this.history === history ? settingsPalette(this.dark).blue : settingsPalette(this.dark).subtle)
      .backgroundColor(this.history === history ? settingsPalette(this.dark).surface : Color.Transparent)
      .layoutWeight(1).padding({ top: 10, bottom: 10 }).textAlign(TextAlign.Center).borderRadius(11)
      .accessibilityDescription(this.history === history ? translate('已选中', this.uiLanguage) : '')
      .onClick(() => {
        if (this.sending || this.picking || this.saving || this.history === history) return
        const fresh = !history && !!this.reference && !this.needsSave
        if (fresh) this.reference = ''
        this.history = history
        if (fresh) this.prepareLog()
      })
  }

  @Builder
  choice(value: string, label: string) {
    Text(label).fontSize(14).fontWeight(FontWeight.Medium)
      .fontColor(this.category === value ? settingsPalette(this.dark).blue : settingsPalette(this.dark).subtle)
      .backgroundColor(this.category === value ? settingsPalette(this.dark).blueSoft : settingsPalette(this.dark).pill)
      .borderRadius(12).padding({ top: 11, bottom: 11, left: 3, right: 3 })
      .layoutWeight(1).textAlign(TextAlign.Center)
      .border({ width: 1, color: this.category === value ? settingsPalette(this.dark).blueLine : Color.Transparent })
      .accessibilityDescription(this.category === value ? translate('已选中', this.uiLanguage) : '')
      .onClick(() => { this.category = value })
  }

  @Builder
  logChoice() {
    Row({ space: 5 }) {
      Checkbox({ name: 'feedbackLog' }).select(this.includeLog).width(19).height(19)
        .selectedColor(settingsPalette(this.dark).blue)
        .accessibilityText(translate('附诊断日志', this.uiLanguage))
        .onChange((value: boolean) => { this.toggleLog(value) })
      Text(translate('附诊断日志', this.uiLanguage)).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor(settingsPalette(this.dark).subtle)
        .onClick(() => { this.toggleLog(!this.includeLog) })
    }.constraintSize({ minHeight: 42 }).padding({ right: 6 }).margin({ bottom: 5 })
  }

  @Builder
  attachment(item: FeedbackAttachment, index: number) {
    Column({ space: 7 }) {
      Row({ space: 7 }) {
        if (item.kind === 'image') {
          Image(item.uri).width(42).height(42).objectFit(ImageFit.Cover).borderRadius(8)
        }
        Column({ space: 3 }) {
          Text(this.fileTitle(item.kind)).fontSize(14).fontColor(settingsPalette(this.dark).ink)
          Text(Math.ceil(item.size / 1024) + ' KB').fontSize(12).fontColor(settingsPalette(this.dark).muted)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        SettingsAction({ label: '×', accessibleLabel: translate('移除附件', this.uiLanguage),
          tone: 'quiet', onAction: () => {
            if (!this.editable()) return
            if (item.kind === 'log') this.discardCapture()
            else this.files = this.files.filter((f: FeedbackAttachment, i: number) => i !== index)
          } })
      }.width('100%')
      if (item.kind === 'log') {
        Flex({ wrap: FlexWrap.Wrap }) {
          SettingsAction({ label: this.showLog ? translate('收起日志', this.uiLanguage) :
            translate('查看日志', this.uiLanguage), tone: 'quiet',
            onAction: () => { this.showLog = !this.showLog } })
          SettingsAction({ label: translate('导出', this.uiLanguage), tone: 'quiet',
            onAction: () => { this.exportLog() } })
        }.width('100%')
      }
      if (item.kind === 'log' && this.showLog) {
        Scroll() {
          Text(item.preview).fontSize(12).width('100%').fontColor(settingsPalette(this.dark).subtle)
        }.width('100%').constraintSize({ maxHeight: 136 })
      }
    }.width('100%').padding(10).borderRadius(12).backgroundColor(settingsPalette(this.dark).app)
  }

  @Builder
  capturePrompt() {
    Column({ space: 14 }) {
      Text(translate('诊断日志未开启', this.uiLanguage)).fontSize(19).fontWeight(FontWeight.Bold)
        .fontColor(settingsPalette(this.dark).ink).width('100%')
      Text(translate('临时诊断只在本机记录 15 分钟，不改变常规设置。开启后请再复现一次问题，30 分钟内返回「意见反馈」，即可查看、导出或随反馈提交本次脱敏日志。', this.uiLanguage))
        .fontSize(14).fontColor(settingsPalette(this.dark).subtle).width('100%')
      SettingsAction({ label: translate('开启并去复现', this.uiLanguage), tone: 'primary', stretch: true,
        onAction: () => { this.beginCapture() } }).width('100%')
      if (!this.target && !this.message && !this.files.length) {
        SettingsAction({ label: translate('只问用法，不附日志', this.uiLanguage), tone: 'quiet', stretch: true,
          onAction: () => { this.askUsage() } }).width('100%')
      }
      SettingsAction({ label: translate('不附日志，继续填写', this.uiLanguage), tone: 'quiet', stretch: true,
        onAction: () => { this.discardCapture() } }).width('100%')
    }.width('90%').constraintSize({ maxWidth: 420 })
      .padding(20).backgroundColor(settingsPalette(this.dark).surface).borderRadius(22)
  }

  @Builder
  capturePanel() {
    Column({ space: 9 }) {
      Text(this.captureMs > 0 ? translate('临时诊断中', this.uiLanguage) + '  ' + this.countdown() :
        translate('临时诊断已结束', this.uiLanguage)).fontSize(15).fontWeight(FontWeight.Medium)
        .fontColor(settingsPalette(this.dark).blue)
      Text(translate('请在开启后 30 分钟内添加或丢弃本次日志，再提交反馈。', this.uiLanguage))
        .fontSize(13).fontColor(settingsPalette(this.dark).subtle)
      Flex({ wrap: FlexWrap.Wrap }) {
        if (this.captureMs > 0) {
          SettingsAction({ label: translate('去复现', this.uiLanguage), tone: 'quiet',
            onAction: () => { this.controller?.close() } }).margin({ right: 6, bottom: 4 })
        }
        SettingsAction({ label: this.captureMs > 0 ? translate('结束并添加', this.uiLanguage) :
          translate('添加本次日志', this.uiLanguage), tone: 'primary',
          onAction: () => { this.pick('log') } }).margin({ right: 6, bottom: 4 })
        SettingsAction({ label: translate('丢弃', this.uiLanguage), tone: 'warn',
          onAction: () => { this.discardCapture() } })
      }.width('100%')
    }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
      .backgroundColor(settingsPalette(this.dark).blueSoft).borderRadius(14)
  }
  @Builder
  form() {
    Column({ space: 12 }) {
      if (this.target) {
        Column({ space: 8 }) {
          Row({ space: 6 }) {
            Text(translate('补充资料', this.uiLanguage) + ' · ' + feedbackReference(this.target.id))
              .fontSize(14).layoutWeight(1).fontColor(settingsPalette(this.dark).blue)
            SettingsAction({ label: translate('取消补充', this.uiLanguage), tone: 'quiet',
              isEnabled: this.captureMs === 0, onAction: () => {
                this.target = undefined
                this.message = ''
                this.files = []
                this.error = ''
                this.includeLog = false
                this.logHint = ''
                this.showLog = false
                this.askCapture = false
                this.history = true
              } })
          }.width('100%')
          if (this.target.prompt) {
            Text(this.target.prompt).width('100%').fontSize(14).fontColor(settingsPalette(this.dark).ink)
          }
        }.width('100%').padding(10).borderRadius(12).backgroundColor(settingsPalette(this.dark).blueSoft)
      } else {
        Row({ space: 6 }) {
          this.choice('idea', translate('优化建议', this.uiLanguage))
          this.choice('issue', translate('使用问题', this.uiLanguage))
          this.choice('bug', translate('故障反馈', this.uiLanguage))
        }.width('100%')
        if (this.category === 'issue') {
          Text(translate('可以问芝麻远控的功能和用法，也可以描述遇到的问题。AI 会先分析，请到「我的反馈」查看回复。', this.uiLanguage))
            .fontSize(13).fontColor(settingsPalette(this.dark).subtle).width('100%')
        }
      }
      TextArea({ text: this.message, placeholder: this.messageHint() })
        .width('100%').height(130).maxLength(2400).fontSize(15).borderRadius(14)
        .fontColor(settingsPalette(this.dark).ink).backgroundColor(settingsPalette(this.dark).app)
        .placeholderColor(settingsPalette(this.dark).muted).showCounter(true)
        .onChange((v: string) => { this.message = v })
      Flex({ wrap: FlexWrap.Wrap }) {
        SettingsAction({ label: translate('添加图片', this.uiLanguage), tone: 'quiet',
          isEnabled: this.count('image') < 4, onAction: () => { this.pick('image') } }).margin({ right: 6, bottom: 5 })
        SettingsAction({ label: translate('添加视频', this.uiLanguage), tone: 'quiet',
          isEnabled: this.count('video') < 1, onAction: () => { this.pick('video') } }).margin({ right: 6, bottom: 5 })
        this.logChoice()
      }.width('100%')
      if (this.logHint) {
        Text(this.logHint).fontSize(13).fontColor(settingsPalette(this.dark).subtle).width('100%')
      }
      if (this.captureMs !== 0) {
        this.capturePanel()
      }
      Text(translate('最多 4 张 JPG/PNG（每张 8 MB）、1 段 MP4/MOV（40 MB），合计不超过 48 MB。', this.uiLanguage))
        .fontSize(12).fontColor(settingsPalette(this.dark).muted).width('100%')
      ForEach(this.files, (item: FeedbackAttachment, i: number) => {
        this.attachment(item, i)
      }, (item: FeedbackAttachment, i: number) => item.kind + ':' + i + ':' + item.uri)
      Divider().color(settingsPalette(this.dark).line)
      Text(translate('请勿提交密码、密钥、设备 ID 或私人画面。图片和视频按原文件上传，可能包含位置信息。', this.uiLanguage))
        .fontSize(13).fontColor(settingsPalette(this.dark).subtle).width('100%')
    }.width('100%').padding({ right: 4, bottom: 8 }).enabled(this.editable())
  }

  @Builder
  feedbackSheet() {
    Column({ space: 14 }) {
      Row({ space: 8 }) {
        Text(translate('意见反馈', this.uiLanguage)).fontSize(21).fontWeight(FontWeight.Bold)
          .fontColor(settingsPalette(this.dark).ink).layoutWeight(1)
        SettingsAction({ label: this.sending ? translate('停止上传', this.uiLanguage) : translate('关闭', this.uiLanguage),
          tone: 'quiet', isEnabled: !this.picking, onAction: () => {
            if (this.sending) this.client.cancel()
            else this.controller?.close()
          } })
      }.width('100%')
      Row({ space: 4 }) {
        this.tab(false, translate(this.target ? '补充资料' : '写反馈', this.uiLanguage))
        this.tab(true, translate('我的反馈', this.uiLanguage))
      }.width('100%').padding(4).borderRadius(14).backgroundColor(settingsPalette(this.dark).app)
        .enabled(!this.picking && !this.sending && !this.saving)
      if (this.history) {
        if (this.error) {
          Text(this.error).fontSize(13).fontColor(settingsPalette(this.dark).red).width('100%')
        }
        FeedbackHistoryView({ initialReference: this.reference,
          onSupplement: (target: FeedbackTarget) => { this.beginFollowup(target) } }).layoutWeight(1).width('100%')
      } else if (this.reference) {
        Scroll() {
          Column({ space: 12 }) {
            Text(translate('反馈已收到', this.uiLanguage)).fontSize(19).fontWeight(FontWeight.Medium)
              .fontColor(settingsPalette(this.dark).green)
            Text(translate('反馈编号', this.uiLanguage) + '  ' + this.reference).fontSize(15)
              .fontColor(settingsPalette(this.dark).ink).copyOption(CopyOptions.InApp)
            if (this.needsSave) {
              Text(translate('反馈已提交，但查询凭证未保存。关闭前请重试保存，无需重新提交。', this.uiLanguage))
                .fontSize(14).fontColor(settingsPalette(this.dark).subtle)
              if (this.error) {
                Text(this.error).fontSize(13).fontColor(settingsPalette(this.dark).red)
              }
              SettingsAction({ label: translate('重试保存', this.uiLanguage), tone: 'primary',
                isEnabled: !this.saving, onAction: () => { this.saveAgain() } })
            } else {
              SettingsAction({ label: translate('查看处理进度', this.uiLanguage), tone: 'primary', trailing: 'next',
                onAction: () => { this.history = true } })
            }
          }.width('100%')
        }.layoutWeight(1).width('100%')
      } else {
        Scroll() {
          this.form()
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
        if (this.error) {
          Text(this.error).fontSize(13).fontColor(settingsPalette(this.dark).red).width('100%')
        }
        if (!this.analyze()) {
          Text(translate('补充内容将上传至香港服务器，仅由维护者处理。', this.uiLanguage))
            .fontSize(12).fontColor(settingsPalette(this.dark).subtle).width('100%')
        }
        SettingsAction({ label: this.sendLabel(), tone: 'primary', stretch: true,
          isEnabled: !this.picking && !this.sending && this.captureMs === 0 && this.canSend(),
          onAction: () => { this.send() } })
      }
    }.width('92%').height('84%').constraintSize({ maxWidth: 600, maxHeight: 780 })
      .padding({ top: 18, bottom: 18, left: 18, right: 18 })
      .backgroundColor(settingsPalette(this.dark).surface).borderRadius(22)
  }

  build() {
    if (this.askCapture) {
      Scroll() {
        this.capturePrompt()
      }.width('100%').constraintSize({ maxHeight: '92%' }).scrollBar(BarState.Auto)
    } else {
      this.feedbackSheet()
    }
  }
}
