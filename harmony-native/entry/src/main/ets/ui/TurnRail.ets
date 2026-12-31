import { HerdrChatTurn } from '../core/herdr/HerdrModel';
import { Palette, Theme } from './Theme';

/** A message the reader sent, as the rail's card shows it: on one line. */
export class RailMark {
  id: string = '';
  text: string = '';

  constructor(id: string, text: string) {
    this.id = id;
    this.text = text;
  }

  /** The first `max` characters of `text` with every run of white space
   *  one space, and none before the first word. Read only that far: a
   *  pasted log goes by its head, not its every line. */
  static firstLine(text: string, max: number): string {
    let out = '';
    let gap = false;
    for (let i = 0; i < text.length; i++) {
      const c = text.charAt(i);
      if (c === ' ' || c === '\n' || c === '\r' || c === '\t' || c === '\f' || c === '\v') {
        if (out.length > 0) {
          gap = true;
        }
        continue;
      }
      if (gap) {
        gap = false;
        out = out + ' ';
      }
      if (out.length >= max) {
        break;
      }
      out = out + c;
      if (out.length >= max) {
        break;
      }
    }
    return out;
  }

  /** Bracketed-paste prompts come back wrapped in `<pasted_content …>`
   *  tags; strip them for the card, matching Android's AgentQueued.display. */
  static display(text: string): string {
    if (text.indexOf('pasted_content') < 0) {
      return text.trim();
    }
    return text.replace(/<\/?pasted_content[^>]*>/g, '').trim();
  }

  static of(id: string, text: string): RailMark {
    const line = RailMark.firstLine(RailMark.display(text), 400);
    return new RailMark(id, line.length > 0 ? line : 'Attachment');
  }

  /** A long thread's rail: `loaded`, the marks of the messages held (the
   *  latest part of the path), over `all`, every message sent on the path.
   *  The ones before the first held message it lists come first; then the
   *  held ones, in their order. A list that has none of the held ones
   *  (another session), or none at all, leaves the held ones alone. */
  static merged(loaded: RailMark[], all: RailMark[]): RailMark[] {
    if (all.length === 0 || loaded.length === 0) {
      return loaded;
    }
    const pos: Map<string, number> = new Map<string, number>();
    for (let i = 0; i < all.length; i++) {
      if (!pos.has(all[i].id)) {
        pos.set(all[i].id, i);
      }
    }
    let first = -1;
    for (const mark of loaded) {
      const at = pos.get(mark.id);
      if (at !== undefined && (first < 0 || at < first)) {
        first = at;
      }
    }
    if (first < 0) {
      return loaded;
    }
    const held: Set<string> = new Set<string>();
    for (const mark of loaded) {
      held.add(mark.id);
    }
    const out: RailMark[] = [];
    for (let i = 0; i < first; i++) {
      if (!held.has(all[i].id)) {
        out.push(all[i]);
      }
    }
    for (const mark of loaded) {
      out.push(mark);
    }
    return out;
  }

  /** The rail's marks for a herdr chat: every message sent in the session
   *  (`turns`, null while unknown), merged with the messages held — the
   *  loaded user messages (`read`), those being sent included (unless the
   *  transcript already lists them, per `listedIds`). A loaded message the
   *  list doesn't have yet goes in right after the nearest listed one
   *  before it. When none of the loaded ones is listed, only they count. */
  static forChat(turns: HerdrChatTurn[] | null, read: HerdrChatTurn[], sending: HerdrChatTurn[],
    listedIds: Set<string>): RailMark[] {
    const loaded: RailMark[] = [];
    for (const turn of read) {
      loaded.push(RailMark.of(turn.id, turn.text));
    }
    for (const turn of sending) {
      if (!listedIds.has(turn.id)) {
        loaded.push(RailMark.of(turn.id, turn.text));
      }
    }
    if (turns === null || turns.length === 0) {
      return loaded;
    }
    if (read.length > 0) {
      const known: Set<string> = new Set<string>();
      for (const turn of turns) {
        known.add(turn.id);
      }
      let any = false;
      for (const turn of read) {
        if (known.has(turn.id)) {
          any = true;
          break;
        }
      }
      if (!any) {
        return loaded;
      }
    }
    const all: RailMark[] = [];
    for (const turn of turns) {
      all.push(RailMark.of(turn.id, turn.text));
    }
    return RailMark.merged(loaded, all);
  }
}

/** Where the ticks sit in a rail `h` vp tall: one every 15vp, centred in
 *  the reading area, closer together when there are more than fit; clear
 *  of the scroll-to-end arrow. */
class RailGeometry {
  step: number = 15;
  span: number = 0;
  top: number = 0;

  constructor(h: number, n: number) {
    const room = Math.max(h - 160, 40);
    this.step = Math.min(15, room / Math.max(n - 1, 1));
    this.span = this.step * (n - 1);
    this.top = (h - this.span) / 2;
  }

  tickY(i: number): number {
    return this.top + i * this.step;
  }

  index(y: number, n: number): number {
    if (this.step <= 0 || n < 1) {
      return 0;
    }
    const at = (y - this.top) / this.step;
    if (!isFinite(at)) {
      return 0;
    }
    return Math.round(Math.min(Math.max(at, 0), n - 1));
  }
}

const GAP = 15;
const EDGE = 4;
const TICK = 6;
const LIT_TICK = 11;
const SWELL = 18;
const REACH = 26;
const TOUCH_WIDTH = 30;
const CANVAS_WIDTH = 46;
/** At rest a long chat shows this many ticks, the page holding the one
 *  being read; the whole rail, packed close, only while held. */
const REST_TICKS = 21;
const CARD_HEIGHT = 112;
const CARD_RADIUS = 18;
/** How far the card sits from the right edge: edge + lit tick + swell + 14. */
const CARD_RIGHT = 47;

function restingTicks(h: number): number {
  if (h <= 0) {
    return REST_TICKS;
  }
  return Math.min(REST_TICKS, Math.max(3, Math.floor((h - 16) / GAP) + 1));
}

/** The rail at a conversation's right edge: a tick for each message the
 *  reader sent, the one being read lit. Holding the edge strip shows a
 *  card with the message under the finger, the ticks nearest it swelling;
 *  letting go lands the conversation on that message. */
@Component
export struct TurnRail {
  @Prop @Watch('onStateRedraw') marks: RailMark[] = [];
  @Prop @Watch('onStateRedraw') current: number = -1;
  @Prop @Watch('onStateRedraw') dark: boolean = false;
  onJump: (id: string) => void = (id: string) => {
  };
  @State private pick: number = -1;
  @State private fingerY: number = -1;
  @State private lastPick: number = 0;
  @State private cardY: number = 0;
  @State private areaW: number = 0;
  @State private areaH: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  private p(): Palette {
    return Theme.palette(this.dark);
  }

  onStateRedraw(): void {
    this.redraw();
  }

  redraw(): void {
    if (this.areaH <= 0) {
      return;
    }
    const ctx = this.ctx;
    const w = ctx.width;
    const h = ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    const n = this.marks.length;
    ctx.clearRect(0, 0, w, h);
    if (n < 2) {
      return;
    }
    const ink = this.p().foreground;
    const geo = new RailGeometry(h, n);
    const lit = this.pick >= 0 ? this.pick : this.current;
    const litAt = lit < 0 ? -10 : lit;
    const held = this.pick >= 0 || this.fingerY >= 0;
    const resting = !held && n > REST_TICKS;
    const finger = this.fingerY >= 0 ? this.fingerY : -1000;
    const swellOn = this.fingerY >= 0 ? 1 : 0;
    const thick = geo.step < 5 ? 1.5 : 2;
    if (resting) {
      // A page of ticks around the one being read, at the usual spacing;
      // its ends fade where the chat goes on.
      const cap = restingTicks(h);
      const restStart = Math.min(Math.floor((lit < 0 ? n - 1 : lit) / cap) * cap, n - cap);
      const top = (h - GAP * (cap - 1)) / 2;
      for (let k = 0; k < cap; k++) {
        const i = restStart + k;
        const fromTop = restStart > 0 ? k : cap;
        const fromBottom = restStart + cap < n ? cap - 1 - k : cap;
        const fade = Math.min(1, (Math.min(fromTop, fromBottom) + 1) / 4);
        const on = Math.min(Math.max(1 - Math.abs(i - litAt), 0), 1);
        const width = TICK + (LIT_TICK - TICK) * on;
        const alpha = 0.28 * fade * (1 - on) + 0.95 * on;
        const y = top + k * GAP;
        ctx.fillStyle = this.rgba(ink, alpha);
        ctx.fillRect(w - EDGE - width, y - 1, width, 2);
      }
      return;
    }
    for (let i = 0; i < n; i++) {
      const y = geo.tickY(i);
      const d = (y - finger) / REACH;
      const near = Math.exp(-d * d) * swellOn;
      const on = Math.min(Math.max(1 - Math.abs(i - litAt), 0), 1);
      const width = TICK + (LIT_TICK - TICK) * on + SWELL * near;
      const alpha = (0.28 + 0.5 * near) * (1 - on) + 0.95 * on;
      ctx.fillStyle = this.rgba(ink, alpha);
      ctx.fillRect(w - EDGE - width, y - thick / 2, width, thick);
    }
  }

  /** Draws the theme color with an alpha over it: the theme colors come
   *  as #rrggbb strings. */
  private rgba(color: string, alpha: number): string {
    const body = color.length === 7 ? color.substring(1) : color;
    const a = Math.round(Math.min(Math.max(alpha, 0), 1) * 255);
    const hex = a < 16 ? '0' + a.toString(16) : a.toString(16);
    return '#' + hex + body;
  }

  private follow(y: number): void {
    const n = this.marks.length;
    if (n < 2) {
      return;
    }
    this.fingerY = y;
    const geo = new RailGeometry(this.areaH, n);
    const at = geo.index(y, n);
    if (at !== this.pick) {
      this.pick = at;
      this.lastPick = at;
      this.placeCard(at);
    }
  }

  private placeCard(at: number): void {
    const n = Math.max(this.marks.length, 1);
    const geo = new RailGeometry(this.areaH, n);
    const y = geo.tickY(Math.min(Math.max(at, 0), n - 1));
    const half = CARD_HEIGHT / 2;
    this.cardY = Math.max(Math.min(Math.max(y, half + 14), this.areaH - half - 8), 0);
  }

  /** The finger's place in the strip: relative to the component's own
   *  top edge, where the rail's geometry reads it. */
  private fingerYOf(event: GestureEvent): number {
    const fingers = event.fingerList;
    return fingers.length > 0 ? fingers[0].localY : -1;
  }

  private release(lifted: boolean): void {
    const at = this.pick;
    this.fingerY = -1;
    this.pick = -1;
    if (lifted && at >= 0 && at < this.marks.length) {
      this.onJump(this.marks[at].id);
    }
  }

  private cardWidth(): number {
    return Math.max(Math.min(320, this.areaW - 71), 0);
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      Canvas(this.ctx)
        .width(CANVAS_WIDTH)
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
        .onReady(() => this.redraw())

      Column() {
        Text(String(this.lastPick + 1) + ' / ' + String(this.marks.length))
          .fontSize(11)
          .fontColor(this.p().mutedForeground)
          .maxLines(1)
        Text(this.marks.length > 0 ? this.marks[Math.min(Math.max(this.lastPick, 0), this.marks.length - 1)].text : '')
          .fontSize(13)
          .lineHeight(17)
          .fontColor(this.p().foreground)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 6 })
      }
      .alignItems(HorizontalAlign.Start)
      .width(this.cardWidth())
      .height(CARD_HEIGHT)
      .padding({ left: 16, right: 16, top: 13, bottom: 13 })
      .backgroundColor(this.p().card)
      .borderRadius(CARD_RADIUS)
      .border({ width: 0.5, color: this.p().border })
      .shadow({ radius: 14, color: '#22000000', offsetY: 5 })
      .hitTestBehavior(HitTestMode.None)
      .opacity(this.pick >= 0 ? 1 : 0)
      .animation({ duration: 150, curve: Curve.EaseOut })
      .position({ x: this.areaW - CARD_RIGHT - this.cardWidth(), y: this.cardY })

      Column()
        .width(TOUCH_WIDTH)
        .height('100%')
        .gesture(PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: 4 })
          .onActionStart((event: GestureEvent) => {
            this.follow(this.fingerYOf(event));
          })
          .onActionUpdate((event: GestureEvent) => {
            this.follow(this.fingerYOf(event));
          })
          .onActionEnd(() => {
            this.release(true);
          })
          .onActionCancel(() => {
            this.release(false);
          }))
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
    .onAreaChange((_old: Area, area: Area) => {
      const w = Number(area.width);
      const h = Number(area.height);
      if (w > 0 && h > 0 && (w !== this.areaW || h !== this.areaH)) {
        this.areaW = w;
        this.areaH = h;
        if (this.pick >= 0) {
          this.placeCard(this.pick);
        }
        this.redraw();
      }
    })
  }
}
