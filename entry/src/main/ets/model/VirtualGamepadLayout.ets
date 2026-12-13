// 虚拟手柄布局：位置偏移、缩放与键位（XInput 位）覆盖，均可自定义并持久化。
import { RustDeskNapi } from '../service/RustDeskNapi';

export const VIRTUAL_GAMEPAD_LAYOUT_OPTION: string = 'virtual-gamepad-layout';

export interface GamepadControlLayout {
  id: string;
  dx: number;
  dy: number;
  scale: number;
  // 0 表示沿用默认 XInput 位
  bit: number;
  // 编辑时可以把不用的键位隐藏起来
  visible: boolean;
}

export const GAMEPAD_CONTROL_IDS: string[] = ['LT', 'LB', 'Select', 'Home', 'Start', 'RB', 'RT',
  'up', 'left', 'right', 'down', 'Y', 'X', 'B', 'A', 'leftStick', 'rightStick', 'L3', 'R3', 'C'];

export const GAMEPAD_CONTROL_LABELS: string[] = ['LT 扳机', 'LB 肩键', 'Select', 'Home', 'Start',
  'RB 肩键', 'RT 扳机', '方向键上', '方向键左', '方向键右', '方向键下', 'Y', 'X', 'B', 'A',
  '左摇杆', '右摇杆', 'L3', 'R3', 'C'];

// XInput 位候选，供键位自定义下拉使用
export const GAMEPAD_BIT_OPTIONS: number[] = [0, 1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024,
  4096, 8192, 16384, 32768];

export function gamepadBitLabel(bit: number): string {
  switch (bit) {
    case 0: return '默认';
    case 1: return 'A / 上';
    case 2: return 'B / 下';
    case 4: return 'X / 左';
    case 8: return 'Y / 右';
    case 16: return 'Start';
    case 32: return 'Back';
    case 64: return 'L3';
    case 128: return 'R3';
    case 256: return 'LB';
    case 512: return 'RB';
    case 1024: return 'Guide';
    case 4096: return 'A';
    case 8192: return 'B';
    case 16384: return 'X';
    case 32768: return 'Y';
    default: return `位 ${bit}`;
  }
}

export class VirtualGamepadLayout {
  static defaults(): GamepadControlLayout[] {
    return GAMEPAD_CONTROL_IDS.map((id: string): GamepadControlLayout =>
      ({ id, dx: 0, dy: 0, scale: 1, bit: 0, visible: true }));
  }

  static decode(raw: string): GamepadControlLayout[] {
    const result: GamepadControlLayout[] = VirtualGamepadLayout.defaults();
    if (raw.length === 0) return result;
    try {
      const parsed: GamepadControlLayout[] = JSON.parse(raw) as GamepadControlLayout[];
      for (const item of parsed) {
        const target: GamepadControlLayout | undefined = result.find((entry: GamepadControlLayout) => entry.id === item.id);
        if (target === undefined) continue;
        target.dx = Number.isFinite(item.dx) ? Math.max(-600, Math.min(600, item.dx)) : 0;
        target.dy = Number.isFinite(item.dy) ? Math.max(-600, Math.min(600, item.dy)) : 0;
        target.scale = Number.isFinite(item.scale) ? Math.max(0.6, Math.min(1.8, item.scale)) : 1;
        target.bit = Number.isFinite(item.bit) ? item.bit : 0;
        target.visible = item.visible !== false;
      }
    } catch (error) {
      return VirtualGamepadLayout.defaults();
    }
    return result;
  }

  static load(): GamepadControlLayout[] {
    return VirtualGamepadLayout.decode(RustDeskNapi.getOption(VIRTUAL_GAMEPAD_LAYOUT_OPTION));
  }

  static save(layout: GamepadControlLayout[]): void {
    RustDeskNapi.setOption(VIRTUAL_GAMEPAD_LAYOUT_OPTION, JSON.stringify(layout));
  }

  static reset(): void {
    RustDeskNapi.setOption(VIRTUAL_GAMEPAD_LAYOUT_OPTION, '');
  }

  static bitOverrides(layout: GamepadControlLayout[]): Map<number, number> {
    const map: Map<number, number> = new Map<number, number>();
    // 控件 id 与 GameControllerKit 按键码一一对应，直接在此换算成覆盖表
    const codeById: Map<string, number> = new Map<string, number>([
      ['LT', 2309], ['LB', 2307], ['Select', 2311], ['Home', 2313], ['Start', 2312],
      ['RB', 2308], ['RT', 2310], ['up', 2012], ['left', 2014], ['right', 2015], ['down', 2013],
      ['Y', 2305], ['X', 2304], ['B', 2302], ['A', 2301], ['L3', 2314], ['R3', 2315], ['C', 2303]
    ]);
    for (const item of layout) {
      if (item.bit <= 0) continue;
      const code: number | undefined = codeById.get(item.id);
      if (code !== undefined) map.set(code, item.bit);
    }
    return map;
  }
}
