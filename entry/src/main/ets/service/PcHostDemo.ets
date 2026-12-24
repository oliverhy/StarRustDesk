import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';

// The main ability must never import the optional shared library. Only an
// explicitly opened, device-specific PC page can attach a session.
export class PcHostDemo {
  static stage?: window.WindowStage;
  private static available: boolean = false;
  static desktopHome: boolean = false;
  private static foreground: boolean = false;
  private static onStop?: () => void;
  private static onSuspend?: () => void;

  static initialize(context: common.UIAbilityContext): void {
    const info = context.applicationInfo;
    PcHostDemo.available = false;
    if (info.name === 'com.yinhe.starrustdesk' &&
      deviceInfo.deviceType === '2in1' && deviceInfo.sdkApiVersion >= 26) {
      try { PcHostDemo.available = context.resourceManager.getBooleanByName(info.debug ? 'pc_host_demo' : 'pc_host_beta'); }
      catch (_e) { /* Ordinary packages have no host resources. */ }
    }
    PcHostDemo.desktopHome = PcHostDemo.available && !info.debug;
    if (PcHostDemo.available && info.debug) {
      try { PcHostDemo.desktopHome = context.resourceManager.getBooleanByName('pc_home_acl'); }
      catch (_) { /* The separate pre-ACL lab builds retain their original entry. */ }
    }
    AppStorage.setOrCreate('pcHostAvailable', PcHostDemo.available);
  }

  static resume(): void { PcHostDemo.foreground = true; }

  static mayOpen(): boolean {
    return PcHostDemo.available && PcHostDemo.foreground && PcHostDemo.stage !== undefined;
  }

  static attach(stop: () => void, suspend: () => void): boolean {
    if (!PcHostDemo.mayOpen() || PcHostDemo.onStop) return false;
    PcHostDemo.onStop = stop;
    PcHostDemo.onSuspend = suspend;
    return true;
  }

  static detach(stop: () => void): void {
    if (PcHostDemo.onStop !== stop) return;
    PcHostDemo.onStop = undefined;
    PcHostDemo.onSuspend = undefined;
    stop();
  }

  static background(): void {
    PcHostDemo.foreground = false;
    PcHostDemo.onSuspend?.();
  }

  static destroy(): void {
    PcHostDemo.foreground = false;
    PcHostDemo.stage = undefined;
    const stop = PcHostDemo.onStop;
    if (stop) PcHostDemo.detach(stop);
  }
}
