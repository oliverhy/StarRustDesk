export interface TrialStatus {
  state: number;
  progress: number;
  route?: number;
  access: number;
  reason: number;
  nativeError: number;
  frames: number;
  width: number;
  height: number;
  id: string;
  code: string;
  publicKey: string;
}
export interface TargetStatus {
  enabled: number; visiblePointer: number; x: number; y: number;
  moves: number; down: number; up: number; wheel: number;
  keyDown: number; keyUp: number; buttons: number; keys: number;
  releasedKeys: number; releasedButtons: number; stopReason: number;
}
declare const native: {
  fixed(action: number, server: string, pin: string, password: string, local: string, controller: string,
    minimizedWindow?: number, internet?: boolean, relay?: string): number;
  arm(local: string, broker: string, port: number, controller: string): boolean;
  allowShare(): number;
  stop(): void;
  pageRemoved(): void;
  windowDestroyed(): void;
  abilityDestroyed(): void;
  background(): void;
  foreground(): void;
  status(revealCode?: boolean): TrialStatus;
  inputRequest(): number;
  desktopMode(): number;
  desktopPermissions(): number;
  desktopEnable(left: number, top: number, right: number, bottom: number, displayId: number,
    screenWidth: number, screenHeight: number, minimizedWindow: number): boolean;
  desktopPresence(unlocked: boolean): void;
  desktopPump(hostFocused: boolean): void;
  inputAuthorization(): number;
  inputPump(): void;
  inputEnable(left: number, top: number, right: number, bottom: number, displayId: number, windowId: number,
    textMode: boolean): boolean;
  inputDisable(reason: number): void;
  inputStatus(): TargetStatus;
};
export default native;
