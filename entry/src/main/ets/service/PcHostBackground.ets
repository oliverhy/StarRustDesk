import { common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager as bg } from '@kit.BackgroundTasksKit';

// This lease belongs only to the PC host. Never stop the controller's task,
// silently restart after cancellation, or use an unrelated task type.
export class PcHostBackground {
  private context?: common.UIAbilityContext;
  private id: number = -1;
  private generation: number = 0;
  private end?: () => void;
  private subscribed: boolean = false;

  private readonly cancel = (info: bg.ContinuousTaskCancelInfo): void => {
    if (this.id === info.id || this.id < 0) this.end?.();
  };
  private readonly suspend = (info: bg.ContinuousTaskSuspendInfo): void => {
    if (info.suspendState && (this.id === info.continuousTaskId || this.id < 0)) this.end?.();
  };

  async acquire(context: common.UIAbilityContext, end: () => void): Promise<boolean> {
    if (this.context) return false;
    const token = ++this.generation;
    this.context = context;
    this.end = end;
    try {
      this.subscribed = true;
      bg.on('continuousTaskCancel', this.cancel);
      bg.on('continuousTaskSuspend', this.suspend);
      const request = new bg.ContinuousTaskRequest();
      request.backgroundTaskModes = [bg.BackgroundTaskMode.MODE_MULTI_DEVICE_CONNECTION];
      request.backgroundTaskSubmodes = [bg.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION];
      request.combinedTaskNotification = false;
      request.wantAgent = await wantAgent.getWantAgent({
        wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name }],
        actionType: wantAgent.OperationType.START_ABILITY, requestCode: 1001074,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      if (token !== this.generation || !request.isModeSupported()) return false;
      const result = await bg.startBackgroundRunning(context, request);
      const id = result.continuousTaskId ?? -1;
      if (id < 0) return false;
      if (token !== this.generation) {
        this.release(context, id);
        return false;
      }
      this.id = id;
      return true;
    } catch (_) { return false; }
  }

  async valid(): Promise<boolean> {
    const ctx = this.context;
    const id = this.id;
    const token = this.generation;
    if (!ctx || id < 0) return false;
    try {
      const tasks = await bg.getAllContinuousTasks(ctx, false);
      return token === this.generation && tasks.some((task: bg.ContinuousTaskInfo) =>
        task.continuousTaskId === id && !task.suspendState);
    } catch (_) { return false; }
  }

  private release(context: common.UIAbilityContext, id: number): void {
    try { bg.stopBackgroundRunning(context, id).catch(() => {}); } catch (_) {}
  }

  close(): void {
    ++this.generation;
    this.end = undefined;
    if (this.subscribed) {
      try { bg.off('continuousTaskCancel', this.cancel); } catch (_) {}
      try { bg.off('continuousTaskSuspend', this.suspend); } catch (_) {}
      this.subscribed = false;
    }
    if (this.context && this.id >= 0) this.release(this.context, this.id);
    this.id = -1;
    this.context = undefined;
  }
}
