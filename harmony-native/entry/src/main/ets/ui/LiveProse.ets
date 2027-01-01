import { MarkdownText } from './MarkdownText';
import { LiveBlock, LiveChunks, LiveCompose, LiveLangs, LiveMode, LiveTranslator } from '../core/LiveTranslate';
import { Palette, Theme } from './Theme';

// A prose part of an assistant reply, with its translation under it or in
// its place (port of chat/LiveTranslate.kt's LiveProse). With translation
// off but two languages set, prose in another language gets a small
// translate button under it (LiveProseOnDemand); the translation shows
// under the original on a tap and goes away on a second one.

@Component
export struct LiveProse {
  @Prop @Watch('onTextChanged') text: string = '';
  @Prop @Watch('onTextChanged') live: boolean = false;
  @Prop dark: boolean = false;
  @Prop textColor: string = '';
  @Prop fontSize: number = 16;
  @State version: number = 0;
  private tr: LiveTranslator = LiveTranslator.shared();
  private listenerId: string = '';
  private listener: () => void = () => {};
  private wanted: string[] = [];
  private wantedKey: string = '';
  private settled: string | null = null;
  private settleTimer: number = -1;
  private memoText: string = '\u0001';
  private memoBlocks: LiveBlock[] = [];

  aboutToAppear(): void {
    this.listenerId = 'prose-' + String(Math.random());
    this.listener = () => {
      this.version++;
      this.syncWanted();
    };
    this.tr.addListener(this.listenerId, this.listener);
    this.settled = this.text;
    this.syncWanted();
  }

  aboutToDisappear(): void {
    this.tr.release(this.wanted);
    this.wanted = [];
    this.wantedKey = '';
    this.tr.removeListener(this.listenerId);
    if (this.settleTimer >= 0) {
      clearTimeout(this.settleTimer);
      this.settleTimer = -1;
    }
  }

  onTextChanged(): void {
    if (this.settled === null) {
      this.settled = this.text;
    } else if (this.settled !== this.text) {
      if (this.settleTimer >= 0) {
        clearTimeout(this.settleTimer);
      }
      this.settleTimer = setTimeout(() => {
        this.settleTimer = -1;
        this.settled = this.text;
        this.syncWanted();
        this.version++;
      }, LiveCompose.SETTLE_MS);
    }
    this.syncWanted();
  }

  private blocks(): LiveBlock[] {
    if (this.memoText === this.text && this.memoBlocks.length > 0) {
      return this.memoBlocks;
    }
    const writing = this.live || (this.settled !== null && this.settled !== this.text);
    this.memoBlocks = LiveChunks.blocks(this.text, writing);
    this.memoText = this.text;
    return this.memoBlocks;
  }

  private wantedList(): string[] {
    const out: string[] = [];
    for (const b of this.blocks()) {
      if (b.done && b.translate) {
        out.push(b.text);
      }
    }
    return out;
  }

  private syncWanted(): void {
    const wanted = this.wantedList();
    let key = this.tr.source + '>' + this.tr.target + ':' + String(wanted.length);
    for (const t of wanted) {
      key += '|' + String(t.length) + ':' + t;
    }
    if (key === this.wantedKey) {
      return;
    }
    this.tr.release(this.wanted);
    this.wanted = wanted;
    this.wantedKey = key;
    this.tr.want(wanted);
  }

  private p(): Palette {
    return Theme.palette(this.dark);
  }

  private fg(): string {
    return this.textColor.length > 0 ? this.textColor : this.p().foreground;
  }

  /** A revision read, so a translation coming in redraws the page. */
  private rev(): number {
    return this.version;
  }

  private hasGot(): boolean {
    for (const t of this.wanted) {
      if (this.tr.got.has(t)) {
        return true;
      }
    }
    return false;
  }

  private anyTranslating(): boolean {
    for (const t of this.wanted) {
      if (this.tr.isTranslating(t)) {
        return true;
      }
    }
    return false;
  }

  private replacedText(): string {
    return LiveCompose.replacing(this.text, this.blocks(), this.tr.got);
  }

  private joinedText(): string {
    return LiveCompose.joined(this.blocks(), this.tr.got);
  }

  /** Foreign blocks that still want the button (not skipped). */
  private onDemandOpen(): string[] {
    if (this.live) {
      return [];
    }
    const out: string[] = [];
    for (const b of this.blocks()) {
      if (b.done && b.translate && !this.tr.isSkipped(b.text) &&
        LiveChunks.foreign(b.text, this.tr.target, this.tr.source)) {
        out.push(b.text);
      }
    }
    return out;
  }

  private onDemandAsked(): boolean {
    const open = this.onDemandOpen();
    if (open.length === 0) {
      return false;
    }
    for (const t of open) {
      if (!this.tr.asked.has(t)) {
        return false;
      }
    }
    return true;
  }

  private onDemandJoined(): string {
    const got: Map<string, string> = new Map<string, string>();
    for (const t of this.onDemandOpen()) {
      const v = this.tr.got.get(t);
      if (v !== undefined) {
        got.set(t, v);
      }
    }
    return LiveCompose.joined(this.blocks(), got);
  }

  private onDemandHasAll(): boolean {
    const open = this.onDemandOpen();
    for (const t of open) {
      if (!this.tr.got.has(t)) {
        return false;
      }
    }
    return open.length > 0;
  }

  private toggleOnDemand(): void {
    const open = this.onDemandOpen();
    if (open.length === 0) {
      return;
    }
    if (this.onDemandAsked()) {
      this.tr.unask(open);
    } else {
      this.tr.ask(open);
      this.tr.want(open);
    }
  }

  build() {
    Column({ space: 6 }) {
      if (this.rev() >= 0 && this.tr.active()) {
        this.liveBody()
      } else if (this.rev() >= 0 && LiveLangs.same(this.tr.source, this.tr.target)) {
        this.originalBody(1)
      } else if (this.rev() >= 0 && this.onDemandOpen().length === 0) {
        this.originalBody(1)
      } else {
        this.onDemandBody()
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private originalBody(alpha: number) {
    Column() {
      MarkdownText({
        markdown: this.text,
        dark: this.dark,
        textColor: this.fg(),
        fontSize: this.fontSize
      })
    }
    .width('100%')
    .opacity(alpha)
  }

  @Builder
  private liveBody() {
    if (this.rev() >= 0 && this.tr.mode === LiveMode.translation && this.hasGot()) {
      Column() {
        MarkdownText({
          markdown: this.replacedText(),
          dark: this.dark,
          textColor: this.fg(),
          fontSize: this.fontSize
        })
      }
      .width('100%')
    } else {
      Column() {
        MarkdownText({
          markdown: this.text,
          dark: this.dark,
          textColor: this.fg(),
          fontSize: this.fontSize
        })
      }
      .width('100%')
      .opacity(this.anyTranslating() ? 0.55 : 1)
      if (this.rev() >= 0 && this.tr.mode === LiveMode.bilingual && this.hasGot()) {
        Row() {
          Column()
            .width(2)
            .backgroundColor(this.p().mutedForeground)
            .opacity(0.35)
            .borderRadius(1)
          Column() {
            MarkdownText({
              markdown: this.joinedText(),
              dark: this.dark,
              textColor: this.fg(),
              fontSize: this.fontSize
            })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 10 })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
    }
  }

  @Builder
  private onDemandBody() {
    Column({ space: 6 }) {
      MarkdownText({
        markdown: this.text,
        dark: this.dark,
        textColor: this.fg(),
        fontSize: this.fontSize
      })
      if (this.rev() >= 0 && this.onDemandAsked() && this.onDemandHasAll()) {
        Row() {
          Column()
            .width(2)
            .backgroundColor(this.p().mutedForeground)
            .opacity(0.35)
            .borderRadius(1)
          Column() {
            MarkdownText({
              markdown: this.onDemandJoined(),
              dark: this.dark,
              textColor: this.fg(),
              fontSize: this.fontSize
            })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 10 })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      Row() {
        Button(this.onDemandAsked() && this.onDemandHasAll() ? 'Hide translation' : 'Translate')
          .fontSize(12)
          .fontColor(this.p().mutedForeground)
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: this.p().border })
          .borderRadius(13)
          .height(26)
          .padding({ left: 10, right: 10 })
          .onClick(() => {
            this.toggleOnDemand();
          })
      }
      .width('100%')
      .justifyContent(FlexAlign.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
