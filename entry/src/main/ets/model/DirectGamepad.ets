// Raw gamepad passthrough: forwards physical pad state to the controlled side
// in XInput layout, without any key mapping. The receiver replays it through a
// virtual Xbox 360 pad (ViGEmBus on Windows), so games see a real controller.
import { RustDeskNapi } from '../service/RustDeskNapi';

// XInput / XUSB_GAMEPAD_* button bits, identical to the wire protocol.
const GP_DPAD_UP: number = 1;
const GP_DPAD_DOWN: number = 2;
const GP_DPAD_LEFT: number = 4;
const GP_DPAD_RIGHT: number = 8;
const GP_START: number = 16;
const GP_BACK: number = 32;
const GP_LEFT_THUMB: number = 64;
const GP_RIGHT_THUMB: number = 128;
const GP_LEFT_SHOULDER: number = 256;
const GP_RIGHT_SHOULDER: number = 512;
const GP_GUIDE: number = 1024;
const GP_A: number = 4096;
const GP_B: number = 8192;
const GP_X: number = 16384;
const GP_Y: number = 32768;

// GameControllerKit button codes -> XInput bit. 2309/2310 are the analog
// triggers, handled as trigger values instead of bits; 2303 has no XInput peer.
const BUTTON_BITS: Map<number, number> = new Map<number, number>([
  [2301, GP_A], [2302, GP_B], [2304, GP_X], [2305, GP_Y],
  [2307, GP_LEFT_SHOULDER], [2308, GP_RIGHT_SHOULDER],
  [2311, GP_BACK], [2312, GP_START], [2313, GP_GUIDE],
  [2314, GP_LEFT_THUMB], [2315, GP_RIGHT_THUMB],
  [2012, GP_DPAD_UP], [2013, GP_DPAD_DOWN], [2014, GP_DPAD_LEFT], [2015, GP_DPAD_RIGHT]
]);
const CODE_LEFT_TRIGGER: number = 2309;
const CODE_RIGHT_TRIGGER: number = 2310;

// GamePad_AxisSourceType values from GameControllerKit.
const AXIS_DPAD: number = 0;
const AXIS_LEFT_STICK: number = 1;
const AXIS_RIGHT_STICK: number = 2;
const AXIS_LEFT_TRIGGER: number = 3;
const AXIS_RIGHT_TRIGGER: number = 4;
const DPAD_THRESHOLD: number = 0.5;

class PadState {
  buttons: number = 0;
  leftX: number = 0;
  leftY: number = 0;
  rightX: number = 0;
  rightY: number = 0;
  leftTrigger: number = 0;
  rightTrigger: number = 0;
  // 每个手柄的扳机静置基准，用来识别“松开但仍上报 128/255”的机型
  leftRest: number = Number.NaN;
  rightRest: number = Number.NaN;

  reset(): void {
    this.buttons = 0;
    this.leftX = 0; this.leftY = 0; this.rightX = 0; this.rightY = 0;
    this.leftTrigger = 0; this.rightTrigger = 0;
  }

  key(): string {
    return `${this.buttons},${this.leftX},${this.leftY},${this.rightX},${this.rightY},${this.leftTrigger},${this.rightTrigger}`;
  }
}

function toWire(value: number): number {
  const scaled: number = Math.round(value * 32767);
  return scaled > 32767 ? 32767 : (scaled < -32768 ? -32768 : scaled);
}

function toTrigger(value: number): number {
  // 扳机静置值各机型不一致：有的给 -1、有的给 0，还有的直接给 0..255 原始值。
  // 统一按“0 = 松开、255 = 按到底”归一化，静置时必须回到 0，
  // 不能出现松开还在 128（中点）或 255（满值）的情况。
  if (!Number.isFinite(value)) return 0;
  if (value <= 0) return 0;
  if (value <= 1) return Math.round(value * 255);
  const raw: number = Math.round(value);
  return raw >= 255 ? 255 : raw;
}

const TRIGGER_REST_TOLERANCE: number = 6;

export class DirectGamepad {
  private pads: Map<number, PadState> = new Map<number, PadState>();
  // 自定义键位：按键码 -> XInput 位（来自虚拟手柄布局）
  private overrides: Map<number, number> = new Map<number, number>();
  private sent: Map<number, string> = new Map<number, string>();
  // 实体手柄按接入顺序分配独立槽位，避免两只手柄抢同一个 pad
  private slots: Map<number, number> = new Map<number, number>();
  private static readonly PHYSICAL_SLOTS: number = 3;
  private static readonly VIRTUAL_SLOT: number = 3;
  private faceSwap: boolean = false;

  setBitOverrides(overrides: Map<number, number>): void {
    this.overrides = overrides;
  }

  // 翻转 A/B、X/Y：仅交换面板键的 XInput 位，不影响扳机、摇杆与方向键
  setFaceSwap(swap: boolean): void {
    this.faceSwap = swap;
  }

  private bitFor(code: number): number | undefined {
    const override: number | undefined = this.overrides.get(code);
    if (override !== undefined) return override;
    if (this.faceSwap) {
      if (code === 2301) return GP_B;
      if (code === 2302) return GP_A;
      if (code === 2304) return GP_Y;
      if (code === 2305) return GP_X;
    }
    return BUTTON_BITS.get(code);
  }

  private state(device: number): PadState {
    let state: PadState | undefined = this.pads.get(device);
    if (state === undefined) {
      state = new PadState();
      this.pads.set(device, state);
    }
    return state;
  }

  button(device: number, code: number, down: boolean): void {
    const state: PadState = this.state(device);
    if (code === CODE_LEFT_TRIGGER) {
      state.leftTrigger = down ? 255 : 0;
    } else if (code === CODE_RIGHT_TRIGGER) {
      state.rightTrigger = down ? 255 : 0;
    } else {
      const bit: number | undefined = this.bitFor(code);
      if (bit === undefined) return;
      state.buttons = down ? (state.buttons | bit) : (state.buttons & ~bit);
    }
    this.flushDevice(device);
  }

  axis(device: number, control: number, x: number, y: number): void {
    const state: PadState = this.state(device);
    // 物理手柄：系统上报的 Y 轴向下为正，XInput 向上为正，这里翻转；
    // 虚拟手柄已在触摸层翻转过，device < 0 时不再重复处理
    if (device >= 0 && (control === AXIS_LEFT_STICK || control === AXIS_RIGHT_STICK)) {
      y = -y;
    }
    if (control === AXIS_LEFT_STICK) {
      state.leftX = toWire(x); state.leftY = toWire(y);
    } else if (control === AXIS_RIGHT_STICK) {
      state.rightX = toWire(x); state.rightY = toWire(y);
    } else if (control === AXIS_LEFT_TRIGGER) {
      if (Number.isNaN(state.leftRest)) state.leftRest = x;
      const value: number = Math.abs(x - state.leftRest) <= TRIGGER_REST_TOLERANCE ? 0 : toTrigger(x);
      state.leftTrigger = value;
    } else if (control === AXIS_RIGHT_TRIGGER) {
      if (Number.isNaN(state.rightRest)) state.rightRest = x;
      const value: number = Math.abs(x - state.rightRest) <= TRIGGER_REST_TOLERANCE ? 0 : toTrigger(x);
      state.rightTrigger = value;
    } else if (control === AXIS_DPAD) {
      let buttons: number = state.buttons & ~(GP_DPAD_UP | GP_DPAD_DOWN | GP_DPAD_LEFT | GP_DPAD_RIGHT);
      if (y < -DPAD_THRESHOLD) buttons |= GP_DPAD_UP;
      if (y > DPAD_THRESHOLD) buttons |= GP_DPAD_DOWN;
      if (x < -DPAD_THRESHOLD) buttons |= GP_DPAD_LEFT;
      if (x > DPAD_THRESHOLD) buttons |= GP_DPAD_RIGHT;
      state.buttons = buttons;
    } else {
      return;
    }
    this.flushDevice(device);
  }

  private slotFor(device: number): number {
    if (device < 0) return DirectGamepad.VIRTUAL_SLOT;
    let slot: number | undefined = this.slots.get(device);
    if (slot === undefined) {
      const used: Set<number> = new Set<number>();
      this.slots.forEach((value: number) => { used.add(value); });
      let candidate: number = 0;
      while (candidate < DirectGamepad.PHYSICAL_SLOTS && used.has(candidate)) candidate++;
      slot = candidate < DirectGamepad.PHYSICAL_SLOTS ? candidate : 2;
      this.slots.set(device, slot);
    }
    return slot;
  }

  private flushDevice(device: number): void {
    const state: PadState | undefined = this.pads.get(device);
    if (state === undefined) return;
    const key: string = state.key();
    if (this.sent.get(device) === key) return;
    this.sent.set(device, key);
    // 实体手柄各占一个独立槽位（0..2），屏幕虚拟手柄固定用 3 号槽
    const padIndex: number = this.slotFor(device);
    RustDeskNapi.sendGamepadEvent(padIndex, state.buttons, state.leftX, state.leftY,
      state.rightX, state.rightY, state.leftTrigger, state.rightTrigger, 1);
  }

  releaseDevice(device: number): void {
    const state: PadState | undefined = this.pads.get(device);
    if (state === undefined) return;
    state.reset();
    this.pads.delete(device);
    this.sent.delete(device);
    const padIndex: number = this.slotFor(device);
    this.slots.delete(device);
    RustDeskNapi.sendGamepadEvent(padIndex, 0, 0, 0, 0, 0, 0, 0, 0);
  }

  releaseAll(): void {
    if (this.pads.size === 0) return;
    this.pads.clear();
    this.sent.clear();
    this.slots.clear();
    for (let slot: number = 0; slot <= DirectGamepad.VIRTUAL_SLOT; slot++) {
      RustDeskNapi.sendGamepadEvent(slot, 0, 0, 0, 0, 0, 0, 0, 0);
    }
  }
}
