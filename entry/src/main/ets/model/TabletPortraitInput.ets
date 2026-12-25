// All units are vp. The pad is anchored to the grid, never to the video surface.
export const TABLET_PAD_EDGE_OPTION: string = 'tablet-pad-edge';

export function useTabletDeck(device: string, manual: boolean, width: number, height: number): boolean {
  return device === 'tablet' && manual && width >= 320 && height > width;
}

export const TABLET_KEYS: string[][] = [
  '1234567890'.split(''), 'QWERTYUIOP'.split(''), 'ASDFGHJKL⌫'.split(''),
  ['Shift', 'Z', 'X', 'C', 'V', 'B', 'N', 'M', '↵']
];
export const TABLET_SYMBOLS: string[][] = [
  '1234567890'.split(''), '!@#$%&*()-'.split(''), '：；，。！？、…/⌫'.split(''),
  ['ABC', '_', '=', '+', '[', ']', '<', '>', '↵']
];
export const TABLET_FN: string[][] = [
  ['Esc', 'Tab', 'F1', 'F2', 'F3', 'F4', 'F5', 'F6'],
  ['F7', 'F8', 'F9', 'F10', 'F11', 'F12'],
  ['Home', 'End', 'PgUp', 'PgDn', 'Delete', '⌫'],
  ['ABC', '全选', '复制', '粘贴', '撤销', '↵']
];
export const TABLET_MODS: string[] = ['Ctrl', 'Alt', 'Win/Cmd', ' ', '←', '↑', '↓', '→'];
export const TABLET_COMMANDS: string[] = ['全选', '复制', '粘贴', '撤销', '重做', '保存'];
export const TABLET_LETTERS: string[] = ['A', 'C', 'V', 'Z', 'Y', 'S'];

export function tabletModifier(key: string): number {
  return key === 'Shift' ? 2 : key === 'Ctrl' ? 1 : key === 'Alt' ? 4 : key === 'Win/Cmd' ? 8 : 0;
}

export function tabletRow(layer: string, index: number): string[] {
  if (index === 4) return TABLET_MODS;
  return (layer === 'fn' ? TABLET_FN : layer === 'symbols' ? TABLET_SYMBOLS : TABLET_KEYS)[index];
}

export class TabletGrid {
  inset: number;
  tools: number;
  gap: number;
  rowGap: number;
  width: number;
  keyTop: number;
  row: number;
  padWidth: number;
  padHeight: number;
  padTop: number;
  travel: number;
  head: number;
  buttons: number;

  constructor(w: number, h: number) {
    this.inset = w * 0.02;
    this.tools = Math.max(32, w * 0.071);
    this.gap = w * 0.0093;
    this.rowGap = w * 0.0118;
    this.width = w - 2 * this.inset;
    this.keyTop = this.inset + this.tools + w * 0.017;
    this.row = Math.max(1, (h - this.keyTop - 4 * this.rowGap - w * 0.035 - 3) / 5);
    this.padWidth = (this.width - this.gap) / 2;
    this.travel = this.padWidth + this.gap;
    this.padTop = this.keyTop + (w <= 410 ? 0 : this.row + this.rowGap);
    this.padHeight = this.keyTop + 4 * this.row + 3 * this.rowGap - this.padTop;
    this.head = Math.min(this.padHeight * 0.30, Math.max(26, Math.min(42, w * 0.071)));
    this.buttons = Math.min(this.padHeight * 0.32, Math.max(30, Math.min(48, w * 0.086)));
  }

  // Block every key intersecting the panel, including split Fn cells.
  covered(row: number, index: number, layer: string, left: boolean): boolean {
    if (row === 4 || (row === 0 && this.padTop > this.keyTop)) return false;
    const slots = layer !== 'fn' ? 10 : TABLET_FN[row].length;
    const end = row === 3 && layer !== 'fn' && index === 8 ? 10 : index + 1;
    return left ? index * 2 < slots : end * 2 > slots;
  }
}

export function tabletDockLeft(left: boolean, dx: number, travel: number): boolean {
  if (Math.abs(dx) < travel * 0.24) return left;
  return dx < 0;
}
