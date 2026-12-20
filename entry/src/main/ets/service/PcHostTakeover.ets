import { AbilityLifecycleCallback, common, UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

// Page-scoped, local stop signals only. A dock relaunch (NewWant) need not
// produce an ability foreground transition on a PC. Conversely, restoring a
// minimized window need not deliver a new Want. Neither event grants anything.
export class PcHostTakeover {
  private app?: common.ApplicationContext;
  private listener: number = -1;
  private win?: window.Window;
  private status?: (value: window.WindowStatusType) => void;
  private visibility?: (shown: boolean) => void;
  private generation: number = 0;

  watch(context: common.UIAbilityContext, main: window.Window,
    take: (reason: number) => void): boolean {
    this.close();
    const token = ++this.generation;
    const signal = (reason: number): void => {
      if (token === this.generation) take(reason);
    };
    try {
      const name = context.abilityInfo.name;
      const local = (a: UIAbility, reason: number): void => {
        if (a.context.abilityInfo.name === name) signal(reason);
      };
      const callbacks: AbilityLifecycleCallback = {
        onAbilityCreate: () => {},
        onAbilityDestroy: () => {},
        onWindowStageCreate: () => {},
        onWindowStageDestroy: () => {},
        onWindowStageInactive: () => {},
        onAbilityBackground: () => {},
        onAbilityContinue: () => {},
        onWillNewWant: (a: UIAbility) => local(a, 1),
        onNewWant: (a: UIAbility) => local(a, 2),
        onAbilityWillForeground: (a: UIAbility) => local(a, 3),
        onAbilityForeground: (a: UIAbility) => local(a, 4),
        onWindowStageActive: (a: UIAbility) => local(a, 5),
        onWindowStageWillRestore: (a: UIAbility) => local(a, 6)
      };
      this.app = context.getApplicationContext();
      this.listener = this.app.on('abilityLifecycle', callbacks);
      if (this.listener < 0) {
        this.close();
        return false;
      }
      this.win = main;
      this.status = (value: window.WindowStatusType): void => {
        if (value !== window.WindowStatusType.MINIMIZE) signal(7);
      };
      this.visibility = (shown: boolean): void => { if (shown) signal(8); };
      main.on('windowStatusChange', this.status);
      main.on('windowVisibilityChange', this.visibility);
      return true;
    } catch (_) {
      this.close();
      return false;
    }
  }

  close(): void {
    ++this.generation;
    if (this.app && this.listener >= 0) {
      try { this.app.off('abilityLifecycle', this.listener).catch(() => {}); } catch (_) {}
    }
    try { if (this.status) this.win?.off('windowStatusChange', this.status); } catch (_) {}
    try { if (this.visibility) this.win?.off('windowVisibilityChange', this.visibility); } catch (_) {}
    this.status = undefined;
    this.visibility = undefined;
    this.win = undefined;
    this.app = undefined;
    this.listener = -1;
  }
}
