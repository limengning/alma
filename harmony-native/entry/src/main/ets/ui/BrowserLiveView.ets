import { BrowserLive } from '../core/BrowserLive';
import { Palette, Theme } from './Theme';

// The Mac's sidebar browser floating over the chat once the agent has
// opened a page there (port of chat/BrowserPIP.kt + PIPFrame.kt): a small
// live picture that drags to any corner, opens on a tap and closes for
// the turn with its × button. Tap it to take the page over full screen.

const CORNER_TL: number = 0;
const CORNER_TR: number = 1;
const CORNER_BL: number = 2;
const CORNER_BR: number = 3;

@Component
export struct BrowserPip {
  threadId: string = '';
  onOpen: () => void = () => {};
  onClose: () => void = () => {};
  @State dark: boolean = false;
  @State corner: number = CORNER_BR;
  @State dragX: number = 0;
  @State dragY: number = 0;
  @State version: number = 0;
  private live: BrowserLive = BrowserLive.shared();
  private listenerId: string = '';
  private listener: () => void = () => {};
  private lastPanX: number = 0;
  private lastPanY: number = 0;

  aboutToAppear(): void {
    this.listenerId = 'pip-' + String(Math.random());
    this.listener = () => {
      this.version++;
    };
    this.live.addListener(this.listenerId, this.listener);
    this.live.retain(this.threadId);
  }

  aboutToDisappear(): void {
    this.live.removeListener(this.listenerId);
    this.live.release();
  }

  private p(): Palette {
    return Theme.palette(this.dark);
  }

  private rev(): number {
    return this.version;
  }

  private cornerAlign(): Alignment {
    if (this.corner === CORNER_TL) {
      return Alignment.TopStart;
    }
    if (this.corner === CORNER_TR) {
      return Alignment.TopEnd;
    }
    if (this.corner === CORNER_BL) {
      return Alignment.BottomStart;
    }
    return Alignment.BottomEnd;
  }

  private frameAspect(): number {
    if (this.live.frameW > 0 && this.live.frameH > 0) {
      return this.live.frameW / this.live.frameH;
    }
    return 4 / 3;
  }

  private statusSymbol(): string {
    if (!this.live.connected && this.live.lastError.length > 0) {
      return '!';
    }
    if (this.live.connected && !this.live.bound) {
      return '·';
    }
    return '';
  }

  build() {
    Stack() {
      Column() {
        Stack() {
          if (this.rev() >= 0 && this.live.frame !== null) {
            Image(this.live.frame)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Fill)
          } else {
            Column() {
              if (this.statusSymbol().length > 0) {
                Text(this.statusSymbol())
                  .fontSize(22)
                  .fontColor(this.p().mutedForeground)
              } else {
                LoadingProgress()
                  .width(22)
                  .height(22)
                  .color(this.p().mutedForeground)
              }
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.p().background)
        .borderRadius(10)
        .clip(true)

        Button('×')
          .fontSize(12)
          .fontColor('#ffffff')
          .backgroundColor('rgba(0,0,0,0.55)')
          .width(22)
          .height(22)
          .borderRadius(11)
          .padding(0)
          .position({ x: 132, y: 4 })
      }
      .width(160)
      .height(120)
      .backgroundColor(this.p().background)
      .borderRadius(10)
      .border({ width: 1, color: this.p().border })
      .shadow({ radius: 10, color: 'rgba(0,0,0,0.35)', offsetX: 0, offsetY: 2 })
      .clip(true)
      .translate({ x: this.dragX, y: this.dragY })
      .onClick(() => {
        this.onOpen();
      })
      .gesture(PanGesture({ fingers: 1, distance: 6 })
        .onActionStart((e: GestureEvent) => {
          this.lastPanX = e.offsetX;
          this.lastPanY = e.offsetY;
        })
        .onActionUpdate((e: GestureEvent) => {
          this.dragX += e.offsetX - this.lastPanX;
          this.dragY += e.offsetY - this.lastPanY;
          this.lastPanX = e.offsetX;
          this.lastPanY = e.offsetY;
        })
        .onActionEnd((_e: GestureEvent) => {
          this.settle();
        })
        .onActionCancel(() => {
          this.settle();
        }))
    }
    .width('100%')
    .height('100%')
    .alignContent(this.cornerAlign())
    .hitTestBehavior(HitTestMode.Transparent)
  }

  private settle(): void {
    const right = this.dragX > 0 ||
      (this.corner === CORNER_TR || this.corner === CORNER_BR);
    const bottom = this.dragY > 0 ||
      (this.corner === CORNER_BL || this.corner === CORNER_BR);
    let next = CORNER_BR;
    if (!right && !bottom) {
      next = CORNER_TL;
    } else if (right && !bottom) {
      next = CORNER_TR;
    } else if (!right && bottom) {
      next = CORNER_BL;
    }
    this.corner = next;
    this.dragX = 0;
    this.dragY = 0;
  }
}

// The page full screen: the live still, taps and scrolls into the page,
// and the address bar to send it elsewhere.

@Component
export struct BrowserLiveView {
  threadId: string = '';
  onClosed: () => void = () => {};
  @State dark: boolean = false;
  @State address: string = '';
  @State version: number = 0;
  @State areaW: number = 0;
  @State areaH: number = 0;
  private live: BrowserLive = BrowserLive.shared();
  private listenerId: string = '';
  private listener: () => void = () => {};
  private lastPanX: number = 0;
  private lastPanY: number = 0;

  aboutToAppear(): void {
    this.listenerId = 'blv-' + String(Math.random());
    this.listener = () => {
      this.address = this.live.url;
      this.version++;
    };
    this.live.addListener(this.listenerId, this.listener);
    this.live.retain(this.threadId);
    this.address = this.live.url;
  }

  aboutToDisappear(): void {
    this.live.removeListener(this.listenerId);
    this.live.release();
  }

  private p(): Palette {
    return Theme.palette(this.dark);
  }

  private rev(): number {
    return this.version;
  }

  private host(): string {
    const u = this.live.url;
    if (u.length === 0) {
      return 'No page yet';
    }
    const m = /^[a-z]+:\/\/([^/]+)/i.exec(u);
    if (m !== null) {
      let h = m[1];
      if (h.startsWith('www.')) {
        h = h.substring(4);
      }
      return h;
    }
    return u;
  }

  private aspect(): number {
    if (this.live.frameW > 0 && this.live.frameH > 0) {
      return this.live.frameW / this.live.frameH;
    }
    return 4 / 3;
  }

  /** Where the page sits on screen, letterboxed inside the stage. */
  private pageRect(): number[] {
    const aw = this.areaW;
    const ah = this.areaH;
    if (aw <= 0 || ah <= 0) {
      return [0, 0, 1, 1];
    }
    const a = this.aspect();
    let w = aw;
    let h = w / a;
    if (h > ah) {
      h = ah;
      w = h * a;
    }
    return [(aw - w) / 2, (ah - h) / 2, w, h];
  }

  build() {
    Column() {
      // Top bar
      Row({ space: 8 }) {
        Button('‹')
          .fontSize(22)
          .fontColor(this.p().foreground)
          .backgroundColor(Color.Transparent)
          .width(34)
          .height(38)
          .padding(0)
          .onClick(() => {
            this.onClosed();
          })
        Column() {
          Text(this.host())
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Row({ space: 6 }) {
            Text(this.live.loading ? 'Loading…' : (this.live.title.length > 0 ? this.live.title : ' '))
              .fontSize(11)
              .fontColor(this.p().mutedForeground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (!this.live.connected) {
              Text('Reconnecting…')
                .fontSize(11)
                .fontColor(this.p().statusWaiting)
            }
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button('×')
          .fontSize(16)
          .fontColor(this.p().foreground)
          .backgroundColor(Color.Transparent)
          .width(32)
          .height(38)
          .padding(0)
          .onClick(() => {
            this.onClosed();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 10, right: 10, top: 8, bottom: 6 })

      // Address bar
      Row({ space: 8 }) {
        TextInput({ text: this.address, placeholder: 'Send the page somewhere' })
          .layoutWeight(1)
          .fontSize(13)
          .height(36)
          .backgroundColor(this.p().secondary)
          .fontColor(this.p().foreground)
          .onChange((v: string) => {
            this.address = v;
          })
          .onSubmit((_k: EnterKeyType) => {
            this.live.navigate(this.address);
          })
        Button('Go')
          .fontSize(13)
          .fontColor(this.p().foreground)
          .backgroundColor(this.p().secondary)
          .height(36)
          .padding({ left: 12, right: 12 })
          .onClick(() => {
            this.live.navigate(this.address);
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: 6 })

      // The page
      Stack() {
        if (this.rev() >= 0 && this.live.frame !== null) {
          Column() {
            Image(this.live.frame)
              .width(this.pageRect()[2])
              .height(this.pageRect()[3])
              .objectFit(ImageFit.Fill)
              .borderRadius(8)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .gesture(PanGesture({ fingers: 1, distance: 4 })
            .onActionStart((e: GestureEvent) => {
              this.lastPanX = e.offsetX;
              this.lastPanY = e.offsetY;
            })
            .onActionUpdate((e: GestureEvent) => {
              const r = this.pageRect();
              const px = r[0] + r[2] / 2;
              const py = r[1] + r[3] / 2;
              const sx = this.live.frameW > 0 ? this.live.frameW / Math.max(r[2], 1) : 1;
              const sy = this.live.frameH > 0 ? this.live.frameH / Math.max(r[3], 1) : 1;
              const dx = (e.offsetX - this.lastPanX) * sx;
              const dy = (e.offsetY - this.lastPanY) * sy;
              this.lastPanX = e.offsetX;
              this.lastPanY = e.offsetY;
              if (dx !== 0 || dy !== 0) {
                this.live.scroll(px * sx, py * sy, dx, dy);
              }
            }))
          .onClick((click: ClickEvent) => {
            const r = this.pageRect();
            const sx = this.live.frameW > 0 ? this.live.frameW / Math.max(r[2], 1) : 1;
            const sy = this.live.frameH > 0 ? this.live.frameH / Math.max(r[3], 1) : 1;
            const x = (click.x - r[0]) * sx;
            const y = (click.y - r[1]) * sy;
            if (x >= 0 && y >= 0 && x <= this.live.frameW && y <= this.live.frameH) {
              this.live.tap(x, y);
            }
          })
        } else {
          Column({ space: 10 }) {
            if (this.live.lastError.length > 0) {
              Text(this.live.lastError)
                .fontSize(13)
                .fontColor(this.p().mutedForeground)
            } else if (!this.live.connected) {
              Text('Connecting to the computer…')
                .fontSize(13)
                .fontColor(this.p().mutedForeground)
            } else if (!this.live.bound) {
              Text('The agent has no page open in its browser.')
                .fontSize(13)
                .fontColor(this.p().mutedForeground)
            } else {
              LoadingProgress()
                .width(30)
                .height(30)
                .color(this.p().mutedForeground)
            }
            if (this.live.loading && this.live.bound) {
              Text('Loading ' + this.host() + '…')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
            }
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .backgroundColor(this.p().background)
      .onAreaChange((_old: Area, neu: Area) => {
        const w = Number(neu.width);
        const h = Number(neu.height);
        if (w > 0 && h > 0) {
          this.areaW = w;
          this.areaH = h;
        }
      })

      // Bottom hint
      Text('Tap the page to click it · drag to scroll')
        .fontSize(11)
        .fontColor(this.p().mutedForeground)
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 6, bottom: 10 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.p().background)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }
}
