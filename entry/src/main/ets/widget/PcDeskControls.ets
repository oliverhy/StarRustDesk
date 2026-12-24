import { LengthMetricsUnit } from '@kit.ArkUI'

export class DeskSkin {
  ink: string = '#162741'
  dim: string = '#60718B'
  shade: string = '#3F536E'
  paper: string = '#FFFFFF'
  base: string = '#F3F6FD'
  well: string = '#F3F6FB'
  rule: string = '#E4EAF5'
  rim: string = '#D9E3F4'
  soft: string = '#EAF2FF'
  blue: string = '#225FCD'
  solid: string = '#2366DF'
  green: string = '#087B5B'
  greenBg: string = '#DCF6EC'
  red: string = '#BF3B36'
  rose: string = '#FFF0ED'
  ice: string = '#E3EFFF'
  lilac: string = '#F0EDFF'
  purple: string = '#7356CA'
  nav: string = '#E3EBF7'
  constructor(dark: boolean) {
    if (!dark) return
    this.ink = '#EDF3FF'
    this.dim = '#ABBBD5'
    this.shade = '#C5D4EE'
    this.paper = '#212936'
    this.base = '#161D2A'
    this.well = '#19212F'
    this.rule = '#344155'
    this.rim = '#41516A'
    this.soft = '#283F61'
    this.blue = '#92BCFF'
    this.solid = '#245FC7'
    this.green = '#59DFAE'
    this.greenBg = '#153D38'
    this.red = '#FF938A'
    this.rose = '#422B32'
    this.ice = '#213955'
    this.lilac = '#413567'
    this.purple = '#C5B8FF'
    this.nav = '#111A26'
  }
}
const lightSkin = new DeskSkin(false)
const nightSkin = new DeskSkin(true)
export function desk(dark: boolean): DeskSkin { return dark ? nightSkin : lightSkin }

// 24-unit stroke paths from the desktop artwork. A fill on an open path
// closes it, turning chevrons into triangles and hiding the centres of rings.
// Resolve only for a mounted PC icon; the shared connection page also ships on mobile.
function deskIconPath(name: string): string {
  switch (name) {
    case 'back': return 'M20 12H4m7-7-7 7 7 7'
    case 'bell': return 'M3 18h18l-2-4v-3a7 7 0 0 0-14 0v3zM10 21h4M12 2v2'
    case 'check': return 'M4 12l5 5L20 6'
    case 'clock': return 'M3 5v5h5M3.3 10A9 9 0 1 1 4 16M12 7v5l3 2'
    case 'close': return 'M6 6l12 12M6 18L18 6'
    case 'controls': return 'M3 6h9m5 0h4M3 18h4m5 0h9M17 6a2.5 2.5 0 1 1-5 0 2.5 2.5 0 0 1 5 0ZM12 18a2.5 2.5 0 1 1-5 0 2.5 2.5 0 0 1 5 0Z'
    case 'copy': return 'M10 8h9q2 0 2 2v9q0 2-2 2h-9q-2 0-2-2v-9q0-2 2-2ZM4 16q-1 0-1-2V5q0-2 2-2h9q2 0 2 1'
    case 'devices': return 'M10 16H4q-2 0-2-2V6q0-2 2-2h13q2 0 2 2v1M6 20h4M9 16v4M15 10h5q2 0 2 2v7q0 2-2 2h-5q-2 0-2-2v-7q0-2 2-2ZM17 18h1'
    case 'down': return 'M5 9l7 7 7-7'
    case 'eye': return 'M2 12q4-7 10-7t10 7q-4 7-10 7T2 12ZM15 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z'
    case 'folder': return 'M3 7a2 2 0 0 1 2-2h4l2.4 2.4H19a2 2 0 0 1 2 2V17a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2ZM3 10.5h18'
    case 'go': return 'M4 12h16M13 5l7 7-7 7'
    case 'hide': return 'M3 3l18 18M10 5q7-1 12 7l-2.2 3M5.1 8Q3 10 2 12q6 10 14 6M9 10q-1 5 5 5'
    case 'info': return 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0ZM12 11v5m0-9v.3'
    case 'key': return 'M14 15a6 6 0 1 0-5-5l-7 7v5h5v-3h3v-3l2-2ZM16 8h.1'
    case 'link': return 'M4 8h16l-4-4m4 12H4l4 4'
    case 'lock': return 'M6 10h12q2 0 2 2v7q0 2-2 2H6q-2 0-2-2v-7q0-2 2-2ZM7 10V7a5 5 0 0 1 10 0v3M12 14v3'
    case 'moon': return 'M19 15A8 8 0 0 1 9 4a9 9 0 1 0 10 11ZM16 2v6m-3-3h6M20 8v4m-2-2h4'
    case 'mouse': return 'M12 2a7 7 0 0 1 7 7v6a7 7 0 1 1-14 0V9a7 7 0 0 1 7-7ZM12 6v4'
    case 'pc': return 'M4 4h16q2 0 2 2v10H2V6q0-2 2-2ZM8 20h8m-4-4v4'
    case 'plus': return 'M12 4v16M4 12h16'
    case 'refresh': return 'M20 9a8.4 8.4 0 1 0-.5 7M20 4v5h-5'
    case 'right': return 'M9 5l7 7-7 7'
    case 'search': return 'M17 10.5a6.8 6.8 0 1 1-13.6 0 6.8 6.8 0 0 1 13.6 0ZM15.5 15.5l5 5'
    case 'shield': return 'M12 2l8.5 3v6q0 7-8.5 11Q3.5 18 3.5 11V5ZM8.5 11.7l2.3 2.3 4.8-5'
    case 'stop': return 'M5 5h14v14H5Z'
    case 'wifi': return 'M2 8q10-8 20 0M5.5 12q6.5-5.5 13 0M9 16q3-3 6 0M12 20h.1'
    default: return ''
  }
}

@Component
export struct DeskIcon {
  @Prop @Watch('paintIcon') name: string = ''
  @Prop @Watch('paintIcon') tint: string = '#225FCD'
  @Prop extent: number = 18
  private painter: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true), LengthMetricsUnit.PX)
  private ready: boolean = false

  private paintIcon(): void {
    if (!this.ready) return
    const ctx = this.painter
    const width = ctx.width
    const height = ctx.height
    const side = Math.min(width, height)
    if (side <= 0) return
    ctx.clearRect(0, 0, width, height)
    const path = deskIconPath(this.name)
    if (!path) return
    ctx.save()
    ctx.translate((width - side) / 2, (height - side) / 2)
    ctx.scale(side / 24, side / 24)
    ctx.strokeStyle = this.tint
    ctx.lineWidth = 1.85
    ctx.lineCap = 'round'
    ctx.lineJoin = 'round'
    ctx.stroke(new Path2D(path, LengthMetricsUnit.PX))
    ctx.restore()
  }

  build() {
    Canvas(this.painter)
      .width(this.extent).height(this.extent).flexShrink(0)
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
      .onReady(() => {
        this.ready = true
        this.paintIcon()
      })
      .onSizeChange(() => { this.paintIcon() })
  }
}

@Component
export struct DeskButton {
  @StorageLink('isDarkMode') private dark: boolean = false
  @Prop label: string = ''
  @Prop icon: string = ''
  @Prop hint: string = ''
  @Prop tone: string = 'soft'
  @Prop extent: number = 38
  @Prop wide: boolean = false
  @Prop active: boolean = true
  @State private over: boolean = false
  @State private held: boolean = false
  action: () => void = () => {}

  private ink(): string {
    const p = desk(this.dark)
    return this.tone === 'main' ? '#FFFFFF' : this.tone === 'danger' ? p.red :
      this.tone === 'plain' && !this.over ? p.dim : p.blue
  }

  private fill(): string {
    const p = desk(this.dark)
    if (this.tone === 'main') return p.solid
    if (this.tone === 'danger') return p.rose
    if (this.tone === 'plain' || this.tone === 'link') return this.over ? p.soft : '#00000000'
    return p.soft
  }
  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 7 }) {
        if (this.icon && this.icon !== 'go') {
          DeskIcon({ name: this.icon, tint: this.ink(), extent: this.label ? 17 : 19 })
        }
        if (this.label) {
          Text(this.label).fontSize(this.extent >= 44 ? 15 : this.extent < 36 ? 13 : 14)
            .fontColor(this.ink()).fontWeight(550).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.icon === 'go') { DeskIcon({ name: 'go', tint: this.ink() }) }
      }.justifyContent(FlexAlign.Center)
    }
    .accessibilityText(this.hint || this.label)
    .height(this.extent).width(this.wide ? '100%' : !this.label ? this.extent : 'auto')
    .padding({ left: this.label ? 14 : 0, right: this.label ? 14 : 0 })
    .backgroundColor(this.fill()).borderRadius(this.extent >= 44 ? 14 : 12)
    .enabled(this.active).opacity(this.active ? 1 : 0.45)
    .scale({ x: this.held ? 0.95 : 1, y: this.held ? 0.95 : 1 })
    .translate({ y: this.over && !this.held && this.tone !== 'plain' ? -1 : 0 })
    .animation({ duration: 210, curve: Curve.FastOutSlowIn })
    .onHover((v: boolean) => { this.over = v; this.held = false })
    .onTouch((e: TouchEvent) => { this.held = e.type === TouchType.Down })
    .onClick(() => { this.action() })
  }
}
