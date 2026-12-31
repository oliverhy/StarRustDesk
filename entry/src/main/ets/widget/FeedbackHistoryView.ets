import { FeedbackInbox, FeedbackItem, FeedbackPage } from '../service/FeedbackInbox'
import { FeedbackEvent, FeedbackProgress, FeedbackReply, FeedbackTarget, feedbackReference } from '../service/FeedbackStatus'
import { FeedbackStore } from '../service/FeedbackStore'
import { settingsPalette } from '../theme/SettingsSkin'
import { translate } from '../utils/I18n'
import { SettingsAction, SettingsIcon } from './SettingsControls'

function two(n: number): string {
  return n < 10 ? '0' + n : n.toString()
}

function stamp(time: number): string {
  const when = new Date(time)
  return when.getFullYear() + '-' + two(when.getMonth() + 1) + '-' + two(when.getDate()) +
    ' ' + two(when.getHours()) + ':' + two(when.getMinutes())
}

@Component
export struct FeedbackHistoryView {
  @StorageLink('uiLanguage') private lang: string = 'zh-Hans'
  @StorageLink('isDarkMode') private dark: boolean = false
  @State private items: FeedbackItem[] = []
  @State private page: number = 0
  @State private pages: number = 1
  @State private expanded: string = ''
  @State private busy: boolean = false
  @State private removing: boolean = false
  @State private confirm: string = ''
  @State private error: string = ''
  initialReference: string = ''
  onSupplement: (target: FeedbackTarget) => void = () => {}
  private seen: Map<string, number> = new Map()
  private inbox: FeedbackInbox = new FeedbackInbox()
  private epoch: number = 0
  private scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    this.refresh(0)
  }

  aboutToDisappear(): void {
    this.epoch++
    this.inbox.stop()
  }

  private async refresh(target: number): Promise<void> {
    const epoch = ++this.epoch
    this.busy = true
    this.error = ''
    this.confirm = ''
    if (target !== this.page) {
      this.expanded = ''
      this.scroller.scrollEdge(Edge.Top)
    }
    try {
      await this.inbox.refresh(target, (value: FeedbackPage): void => {
        if (epoch !== this.epoch) return
        if (this.initialReference) {
          const recent = value.items.find((item: FeedbackItem) => feedbackReference(item.row.id) === this.initialReference)
          if (recent) this.expanded = recent.row.id
          this.initialReference = ''
        }
        this.items = value.items
        const opened = value.items.find((item: FeedbackItem) => item.row.id === this.expanded)
        if (opened) this.read(opened)
        this.page = value.page
        this.pages = value.pages
        if (value.failed) this.error = translate('部分记录暂时无法读取，请稍后刷新。', this.lang)
      })
    } catch (_) {
      if (epoch === this.epoch) this.error = translate('无法访问安全存储，请解锁设备后重试。', this.lang)
    } finally {
      if (epoch === this.epoch) this.busy = false
    }
  }

  private unread(item: FeedbackItem): boolean {
    return (item.row.revision ?? 0) > Math.max(item.row.seen ?? 0, this.seen.get(item.row.id) ?? 0)
  }

  private read(item: FeedbackItem): void {
    const revision = item.progress?.revision ?? 0
    if (revision < 1 || !this.unread(item)) return
    this.seen.set(item.row.id, revision)
    FeedbackStore.mark(item.row.id, revision, item.row.state, true).catch(() => {
      if (this.seen.get(item.row.id) === revision) this.seen.delete(item.row.id)
    })
  }

  private supplement(item: FeedbackItem): void {
    const target = item.progress?.followup
    if (target && !this.removing) this.onSupplement(target)
  }

  private async remove(id: string): Promise<void> {
    if (this.removing || this.confirm !== id) return
    this.removing = true
    const epoch = ++this.epoch
    this.inbox.stop()
    this.busy = false
    try {
      await FeedbackStore.remove(id)
      if (epoch !== this.epoch) return
      this.expanded = ''
      this.items = this.items.filter((item: FeedbackItem) => item.row.id !== id)
      this.removing = false
      this.refresh(this.page)
    } catch (_) {
      if (epoch === this.epoch) this.error = translate('移除失败，请稍后重试。', this.lang)
    } finally {
      if (epoch === this.epoch) {
        this.confirm = ''
        this.removing = false
      }
    }
  }

  private category(code: string): string {
    if (code === 'idea') return translate('优化建议', this.lang)
    if (code === 'issue') return translate('使用问题', this.lang)
    return translate('故障反馈', this.lang)
  }

  private state(code: string): string {
    switch (code) {
      case 'unconfirmed': return translate('提交待确认', this.lang)
      case 'upload': return translate('尚未提交', this.lang)
      case 'queued': return translate('等待处理', this.lang)
      case 'running': return translate('处理中', this.lang)
      case 'manual': return translate('待人工处理', this.lang)
      case 'review': return translate('待复核', this.lang)
      case 'draft': return translate('已有修复草稿', this.lang)
      case 'declined': return translate('暂不采纳', this.lang)
      case 'failed': return translate('处理遇到问题', this.lang)
      case 'test_failed': return translate('测试未通过', this.lang)
      case 'done': return translate('已处理', this.lang)
      case 'need_info': return translate('需要补充信息', this.lang)
      case 'testing': return translate('验证中', this.lang)
      case 'fixed': return translate('已修复', this.lang)
      case 'released': return translate('已发布', this.lang)
      case 'cancelled': return translate('已取消', this.lang)
      default: return translate('状态待确认', this.lang)
    }
  }

  private issue(reason: string): string {
    if (reason === 'expired') return translate('记录已过期或不可用，显示本机记录。', this.lang)
    if (reason === 'later') return translate('查询较频繁，请稍后刷新。', this.lang)
    return translate('暂时无法更新，显示上次记录。', this.lang)
  }

  @Builder
  progress(value: FeedbackProgress) {
    if (value.timeline.length > 0) {
      Text(translate('处理记录', this.lang)).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor(settingsPalette(this.dark).ink)
      ForEach(value.timeline, (event: FeedbackEvent) => {
        Row({ space: 8 }) {
          Row().width(7).height(7).borderRadius(4).backgroundColor(settingsPalette(this.dark).blue)
          Text(stamp(event.at)).fontSize(12).fontColor(settingsPalette(this.dark).muted)
          Text(this.state(event.state)).fontSize(13).layoutWeight(1).fontColor(settingsPalette(this.dark).ink)
        }.width('100%')
      }, (event: FeedbackEvent, i: number) => i + ':' + event.at + ':' + event.state)
    } else if (value.updated > 0) {
      Text(translate('状态更新', this.lang) + '  ' + stamp(value.updated))
        .fontSize(13).fontColor(settingsPalette(this.dark).muted)
    }
    Text(translate('处理回复', this.lang)).fontSize(14).fontWeight(FontWeight.Medium)
      .fontColor(settingsPalette(this.dark).ink)
    if (!value.replies.length) {
      Text(translate('暂无回复', this.lang)).fontSize(13).fontColor(settingsPalette(this.dark).muted)
    }
    ForEach(value.replies, (reply: FeedbackReply) => {
      Column({ space: 5 }) {
        Text(translate(reply.source === 'assistant' ? '维护助手' : '开发者回复', this.lang) +
          (reply.at > 0 ? '  ·  ' + stamp(reply.at) : ''))
          .fontSize(12).fontColor(settingsPalette(this.dark).subtle)
        Text(reply.text).width('100%').fontSize(14).fontColor(settingsPalette(this.dark).ink)
          .copyOption(CopyOptions.InApp)
      }.width('100%').padding(11).alignItems(HorizontalAlign.Start).borderRadius(12)
        .backgroundColor(settingsPalette(this.dark).blueSoft)
    }, (reply: FeedbackReply, i: number) => i + ':' + reply.at)
  }

  @Builder
  detail(item: FeedbackItem) {
    Divider().color(settingsPalette(this.dark).line)
    Text(translate('反馈编号', this.lang) + '  ' + feedbackReference(item.row.id))
      .fontSize(13).fontColor(settingsPalette(this.dark).ink).copyOption(CopyOptions.InApp)
    Text(translate('提交版本', this.lang) + '  ' + item.row.version + '    ' +
      translate('附件数量', this.lang) + '  ' + item.row.files)
      .fontSize(13).fontColor(settingsPalette(this.dark).muted)
    if (item.row.checked > 0) {
      Text(translate('最近确认', this.lang) + '  ' + stamp(item.row.checked))
        .fontSize(13).fontColor(settingsPalette(this.dark).muted)
    }
    if (item.progress) {
      this.progress(item.progress)
      if (item.progress.followup) {
        SettingsAction({ label: translate(item.row.category === 'issue' ? '继续提问或补充' : '补充资料', this.lang),
          tone: 'primary', trailing: 'next',
          isEnabled: !this.removing, onAction: () => { this.supplement(item) } })
      }
    } else if (!item.error && this.busy) {
      Text(translate('查询中…', this.lang)).fontSize(13).fontColor(settingsPalette(this.dark).muted)
    }
    if (this.confirm === item.row.id) {
      Text(translate('仅移除本机记录和查询凭证，之后将无法查询此反馈。服务器上的反馈不会删除。', this.lang))
        .fontSize(13).fontColor(settingsPalette(this.dark).subtle)
      Row({ space: 8 }) {
        SettingsAction({ label: translate('取消', this.lang), tone: 'quiet', isEnabled: !this.removing,
          onAction: () => { this.confirm = '' } })
        SettingsAction({ label: translate('确认移除', this.lang), tone: 'danger', isEnabled: !this.removing,
          onAction: () => { this.remove(item.row.id) } })
      }.width('100%').justifyContent(FlexAlign.End)
    } else {
      SettingsAction({ label: translate('移除本机记录', this.lang), tone: 'warn', icon: 'trash',
        onAction: () => { this.confirm = item.row.id } })
    }
  }

  @Builder
  card(item: FeedbackItem) {
    Column({ space: 10 }) {
      Column({ space: 8 }) {
        Row({ space: 6 }) {
          Text(this.category(item.row.category)).fontSize(13).fontColor(settingsPalette(this.dark).subtle)
          if (this.expanded !== item.row.id && this.unread(item)) {
            Row().width(8).height(8).borderRadius(4).backgroundColor(settingsPalette(this.dark).red)
              .accessibilityText(translate('有新进展', this.lang))
          }
          Blank()
          Text(item.row.category === 'issue' && item.progress?.followup && item.progress.followup.prompt ?
            translate('已回复，可补充', this.lang) : this.state(item.row.state)).fontSize(12).fontWeight(FontWeight.Medium)
            .fontColor(settingsPalette(this.dark).blue).backgroundColor(settingsPalette(this.dark).blueSoft)
            .borderRadius(10).padding({ left: 9, right: 9, top: 5, bottom: 5 })
          SettingsIcon({ icon: 'next', iconSize: 14, ink: settingsPalette(this.dark).muted,
            angle: this.expanded === item.row.id ? 90 : 0 })
        }.width('100%')
        Text(item.row.summary).fontSize(15).fontColor(settingsPalette(this.dark).ink).width('100%')
          .maxLines(this.expanded === item.row.id ? 6 : 2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(stamp(item.row.created) + '   ·   ' + feedbackReference(item.row.id))
          .fontSize(12).fontColor(settingsPalette(this.dark).muted)
        if (item.error) {
          Text(this.issue(item.error)).fontSize(12).fontColor(settingsPalette(this.dark).red)
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
        .accessibilityGroup(true)
        .accessibilityDescription(translate(this.expanded === item.row.id ? '收起' : '展开', this.lang))
        .onClick(() => {
          if (this.removing) return
          this.confirm = ''
          this.expanded = this.expanded === item.row.id ? '' : item.row.id
          if (this.expanded) this.read(item)
        })
      if (this.expanded === item.row.id) {
        this.detail(item)
      }
    }.width('100%').padding(13).borderRadius(16).backgroundColor(settingsPalette(this.dark).app)
      .border({ width: 1, color: this.expanded === item.row.id ?
        settingsPalette(this.dark).blueLine : settingsPalette(this.dark).hair })
      .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(translate('本机提交的反馈', this.lang)).fontSize(14).layoutWeight(1)
          .fontColor(settingsPalette(this.dark).subtle)
        if (this.busy) {
          LoadingProgress().width(18).height(18).color(settingsPalette(this.dark).blue)
        }
        SettingsAction({ label: translate('刷新', this.lang), tone: 'quiet',
          isEnabled: !this.busy && !this.removing, onAction: () => { this.refresh(this.page) } })
      }.width('100%')
      if (this.error) {
        Text(this.error).width('100%').fontSize(13).fontColor(settingsPalette(this.dark).red)
      }
      Scroll(this.scroller) {
        Column({ space: 10 }) {
          if (!this.items.length && !this.busy && !this.error) {
            Text(translate('暂无反馈记录', this.lang)).fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor(settingsPalette(this.dark).ink).margin({ top: 30 })
            Text(translate('提交反馈后，可在这里查看处理进度、AI 和开发者的回复。', this.lang))
              .fontSize(13).fontColor(settingsPalette(this.dark).muted).textAlign(TextAlign.Center)
          }
          ForEach(this.items, (item: FeedbackItem) => {
            this.card(item)
          }, (item: FeedbackItem) => item.row.id + ':' + item.row.checked + ':' + item.error +
            (item.progress ? ':live' : ':cached'))
          if (this.items.length > 0) {
            Text(translate('仅本机可查。服务器当前暂存最多 14 天，过期后仅保留本机摘要和上次状态。', this.lang))
              .width('100%').fontSize(12).fontColor(settingsPalette(this.dark).muted)
          }
        }.width('100%').padding({ right: 3, bottom: 6 })
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto)
      if (this.pages > 1) {
        Row({ space: 8 }) {
          SettingsAction({ label: translate('上一页', this.lang), isEnabled: this.page > 0 && !this.removing,
            onAction: () => { this.refresh(this.page - 1) } })
          Text((this.page + 1) + ' / ' + this.pages).fontColor(settingsPalette(this.dark).subtle)
            .fontSize(13).layoutWeight(1).textAlign(TextAlign.Center)
          SettingsAction({ label: translate('下一页', this.lang), isEnabled: this.page + 1 < this.pages && !this.removing,
            onAction: () => { this.refresh(this.page + 1) } })
        }.width('100%')
      }
    }.width('100%').height('100%')
  }
}
