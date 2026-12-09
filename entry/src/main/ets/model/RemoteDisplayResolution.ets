export interface RemoteResolutionMode {
  width: number;
  height: number;
}

export class RemoteDisplayControlInfo {
  display: number = -1;
  modes: RemoteResolutionMode[] = [];
  activeMode: RemoteResolutionMode = { width: 0, height: 0 };
  displayCount: number = 0;
  virtualAvailable: boolean = false;
  virtualCount: number = 0;
  virtualError: number = 0;
  resizing: boolean = false;
}

export interface RemoteDisplayFrame {
  generation?: number;
  hasFrame: boolean;
  renderedFrames?: number;
  width: number;
  height: number;
}

const DISPLAY_CONTROL_TIMEOUT_MS: number = 12000;

export class RemoteResolutionSwitch {
  readonly display: number;
  readonly generation: number;
  readonly mode: RemoteResolutionMode;
  private readonly initialFrames: number;
  private readonly initialWidth: number;
  private readonly initialHeight: number;
  readonly deadline: number;

  constructor(display: number, mode: RemoteResolutionMode, frame: RemoteDisplayFrame, now: number) {
    this.display = display;
    this.generation = frame.generation ?? -1;
    this.mode = mode;
    this.initialFrames = frame.renderedFrames ?? 0;
    this.initialWidth = frame.width;
    this.initialHeight = frame.height;
    this.deadline = now + DISPLAY_CONTROL_TIMEOUT_MS;
  }

  canConfirm(display: number, frame: RemoteDisplayFrame): boolean {
    return display === this.display && frame.generation === this.generation && frame.hasFrame &&
      (frame.renderedFrames ?? 0) > this.initialFrames && frame.width > 0 && frame.height > 0 &&
      (frame.width !== this.initialWidth || frame.height !== this.initialHeight);
  }
}

export class RemoteVirtualDisplayRequest {
  readonly generation: number;
  private readonly count: number;
  private readonly virtualCount: number;
  private readonly failure: number;
  readonly deadline: number;

  constructor(generation: number, state: RemoteDisplayControlInfo, now: number) {
    this.generation = generation;
    this.count = state.displayCount;
    this.virtualCount = state.virtualCount;
    this.failure = state.virtualError;
    this.deadline = now + 30000; // The Windows driver may need local confirmation.
  }

  added(state: RemoteDisplayControlInfo): boolean {
    // A headless placeholder can be replaced rather than appended.
    return state.displayCount > 0 && state.virtualCount > this.virtualCount &&
      (state.displayCount >= this.count || this.count === 0);
  }

  failed(state: RemoteDisplayControlInfo): boolean {
    return state.virtualError !== this.failure;
  }
}
