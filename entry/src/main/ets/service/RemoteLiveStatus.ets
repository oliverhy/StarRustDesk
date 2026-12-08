// 后台远控状态提示：退到后台时挂一条常驻通知，回到前台即撤掉。
// 说明：手机“灵动岛”对应的是华为实况窗（LiveView Kit），需要在华为侧申请
// 实况窗资质并配置卡片模板，三方侧载应用无法直接调用；这里用续航等价的
// 常驻通知承载“正在远控”状态，并保持长时任务，不让会话被系统冻结。
import { notificationManager } from '@kit.NotificationKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { RustDeskNapi } from './RustDeskNapi'

export class RemoteLiveStatus {
  private static readonly NOTIFICATION_ID: number = 10021
  private static shown: boolean = false
  private static title: string = '芝麻远控 远控中'

  static setTitle(title: string): void {
    if (title.length > 0) RemoteLiveStatus.title = title
  }

  static async show(text: string): Promise<void> {
    if (RemoteLiveStatus.shown) {
      await RemoteLiveStatus.refresh(text)
      return
    }
    try {
      await notificationManager.publish({
        id: RemoteLiveStatus.NOTIFICATION_ID,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: RemoteLiveStatus.title,
            text: text,
            additionalText: '后台保持连接'
          }
        },
        // 常驻通知：不可滑动清除，避免被误关后系统回收会话
        isOngoing: true,
        isUnremovable: false,
        tapDismissed: true,
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION
      })
      RemoteLiveStatus.shown = true
      RustDeskNapi.appendDiagnosticLog('background-task', `live_status_notification shown text_len=${text.length}`)
    } catch (error) {
      const businessError: BusinessError = error as BusinessError
      RustDeskNapi.appendDiagnosticLog('background-task',
        `live_status_notification_failed code=${businessError.code} message=${businessError.message}`)
    }
  }

  private static async refresh(text: string): Promise<void> {
    try {
      await notificationManager.publish({
        id: RemoteLiveStatus.NOTIFICATION_ID,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: RemoteLiveStatus.title, text: text, additionalText: '后台保持连接' }
        },
        isOngoing: true,
        tapDismissed: true,
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION
      })
    } catch (_error) {}
  }

  static async hide(): Promise<void> {
    if (!RemoteLiveStatus.shown) return
    RemoteLiveStatus.shown = false
    try {
      await notificationManager.cancel(RemoteLiveStatus.NOTIFICATION_ID)
      RustDeskNapi.appendDiagnosticLog('background-task', 'live_status_notification cancelled')
    } catch (error) {
      const businessError: BusinessError = error as BusinessError
      RustDeskNapi.appendDiagnosticLog('background-task', `live_status_cancel_failed code=${businessError.code}`)
    }
  }
}
