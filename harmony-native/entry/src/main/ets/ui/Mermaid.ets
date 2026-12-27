import { webview } from '@kit.ArkWeb';
import { pasteboard } from '@kit.BasicServicesKit';
import { AppModel } from '../core/AppModel';
import { J } from '../core/Json';
import { MdCodeBlock } from './CodeBlock';
import { Palette, Theme } from './Theme';

const mermaidHeights: Map<string, number> = new Map<string, number>();
const mermaidFailed: Set<string> = new Set<string>();

function mermaidKey(code: string, dark: boolean): string {
  let hash = 2166136261;
  for (let i = 0; i < code.length; i++) {
    hash ^= code.charCodeAt(i);
    hash = Math.imul(hash, 16777619) >>> 0;
  }
  return (dark ? 'd:' : 'l:') + String(code.length) + ':' + String(hash >>> 0);
}

@Component
struct MermaidWeb {
  @Prop @Watch('onInputChanged') code: string = '';
  @Prop @Watch('onInputChanged') dark: boolean = false;
  @Prop @Watch('onInputChanged') bg: string = '';
  full: boolean = false;
  onSize: (height: number) => void = () => {
  };
  onError: () => void = () => {
  };
  private controller: webview.WebviewController = new webview.WebviewController();
  private attached: boolean = false;
  private startUrl: string = '';
  private loadedUrl: string = '';
  private seq: number = 0;

  aboutToAppear(): void {
    this.seq = 1;
    this.startUrl = this.pageUrl();
    this.loadedUrl = this.startUrl;
  }

  private pageUrl(): string {
    const cfg = '{"id":' + String(this.seq) + ',"code":' + JSON.stringify(this.code) +
      ',"dark":' + (this.dark ? 'true' : 'false') +
      ',"full":' + (this.full ? 'true' : 'false') +
      ',"bg":' + JSON.stringify(this.bg) + '}';
    return 'resource://rawfile/mermaid/index.html#' + encodeURIComponent(cfg);
  }

  onInputChanged(): void {
    if (!this.attached) {
      return;
    }
    this.seq++;
    const url = this.pageUrl();
    if (url === this.loadedUrl) {
      return;
    }
    this.loadedUrl = url;
    try {
      this.controller.loadUrl(url);
    } catch (e) {
      this.onError();
    }
  }

  private handleConsole(text: string): void {
    const prefix = 'ALMA_MERMAID:';
    if (!text.startsWith(prefix)) {
      return;
    }
    const parsed = J.parse(text.substring(prefix.length));
    if (parsed === null) {
      return;
    }
    if (parsed.int('id') !== this.seq) {
      return;
    }
    const type = parsed.str('type');
    if (type === 'size') {
      const height = parsed.num('height') ?? 0;
      if (height > 0) {
        this.onSize(Math.ceil(height));
      }
    } else if (type === 'error') {
      this.onError();
    }
  }

  build() {
    Web({ src: this.startUrl, controller: this.controller })
      .width('100%')
      .height('100%')
      .backgroundColor(this.bg.length > 0 ? this.bg : '#00000000')
      .javaScriptAccess(true)
      .zoomAccess(this.full)
      .horizontalScrollBarAccess(false)
      .verticalScrollBarAccess(false)
      .overScrollMode(OverScrollMode.NEVER)
      .onControllerAttached(() => {
        this.attached = true;
      })
      .onConsole((event: OnConsoleEvent) => {
        this.handleConsole(event.message.getMessage());
        return false;
      })
      .onErrorReceive((event: OnErrorReceiveEvent) => {
        if (event.request.isMainFrame()) {
          this.onError();
        }
      })
  }
}

@Component
export struct MermaidBlock {
  @Prop @Watch('onInputChanged') code: string = '';
  @Prop @Watch('onInputChanged') dark: boolean = false;
  @Prop textColor: string = '';
  @State diagramHeight: number = 0;
  @State failed: boolean = false;
  @State showCode: boolean = false;
  @State copied: boolean = false;
  private timer: number = -1;
  private app: AppModel = AppModel.shared();

  aboutToAppear(): void {
    this.syncFromCache();
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  onInputChanged(): void {
    this.syncFromCache();
  }

  private syncFromCache(): void {
    const key = mermaidKey(this.code, this.dark);
    this.failed = mermaidFailed.has(key);
    this.diagramHeight = mermaidHeights.get(key) ?? 0;
  }

  private p(): Palette {
    return Theme.palette(this.dark);
  }

  private copyCode(): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.code);
      pasteboard.getSystemPasteboard().setData(data).catch((e: Error) => {
      });
    } catch (e) {
    }
    this.copied = true;
    if (this.timer >= 0) {
      clearTimeout(this.timer);
    }
    this.timer = setTimeout(() => {
      this.timer = -1;
      this.copied = false;
    }, 1500);
  }

  private onSize(height: number): void {
    const key = mermaidKey(this.code, this.dark);
    mermaidHeights.set(key, height);
    if (Math.abs(height - this.diagramHeight) >= 1) {
      this.diagramHeight = height;
    }
  }

  private onError(): void {
    const key = mermaidKey(this.code, this.dark);
    mermaidFailed.add(key);
    mermaidHeights.delete(key);
    this.failed = true;
  }

  build() {
    if (this.failed) {
      MdCodeBlock({
        code: this.code,
        lang: 'mermaid',
        dark: this.dark,
        textColor: this.textColor
      })
    } else {
      Column() {
        Row() {
          Text('mermaid')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().mutedForeground)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Button(this.showCode ? 'Diagram' : 'Code')
            .fontSize(11)
            .fontColor(this.p().mutedForeground)
            .backgroundColor(Color.Transparent)
            .height(24)
            .padding({ left: 6, right: 6 })
            .onClick(() => {
              this.showCode = !this.showCode;
            })
          Button(this.copied ? 'Copied' : 'Copy')
            .fontSize(11)
            .fontColor(this.p().mutedForeground)
            .backgroundColor(Color.Transparent)
            .height(24)
            .padding({ left: 6, right: 6 })
            .onClick(() => {
              this.copyCode();
            })
        }
        .width('100%')
        .padding({ left: 12, right: 8, top: 6, bottom: 6 })
        Divider()
          .color(this.p().codeEdge)
        if (this.showCode) {
          Scroll() {
            Text(this.code)
              .fontSize(13)
              .lineHeight(19)
              .fontFamily('monospace')
              .fontColor(this.textColor.length > 0 ? this.textColor : this.p().foreground)
              .padding(12)
              .copyOption(CopyOptions.LocalDevice)
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
          .align(Alignment.TopStart)
        } else {
          Stack() {
            MermaidWeb({
              code: this.code,
              dark: this.dark,
              bg: this.p().codeBlock,
              full: false,
              onSize: (height: number) => {
                this.onSize(height);
              },
              onError: () => {
                this.onError();
              }
            })
              .opacity(this.diagramHeight > 0 ? 1 : 0)
              .hitTestBehavior(HitTestMode.None)
            if (this.diagramHeight === 0) {
              LoadingProgress()
                .width(22)
                .height(22)
                .color(this.p().mutedForeground)
            }
          }
          .width('100%')
          .height(this.diagramHeight > 0 ? this.diagramHeight : 120)
          .onClick(() => {
            this.app.openMermaid(this.code);
          })
        }
      }
      .width('100%')
      .backgroundColor(this.p().codeBlock)
      .border({ width: 1, color: this.p().codeEdge })
      .borderRadius(Theme.codeRadius)
      .clip(true)
      .alignItems(HorizontalAlign.Start)
    }
  }
}

@Component
export struct MermaidViewer {
  @Prop code: string = '';
  @Prop dark: boolean = false;
  private app: AppModel = AppModel.shared();

  private p(): Palette {
    return Theme.palette(this.dark);
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      MermaidWeb({
        code: this.code,
        dark: this.dark,
        bg: this.p().codeBlock,
        full: true,
        onSize: (height: number) => {
        },
        onError: () => {
        }
      })
      Button('×')
        .fontSize(22)
        .fontColor(this.p().foreground)
        .backgroundColor(this.p().background)
        .width(40)
        .height(40)
        .borderRadius(20)
        .padding(0)
        .border({ width: 1, color: this.p().border })
        .shadow({ radius: 12, color: '#33000000', offsetY: 2 })
        .margin({ top: 16, right: 16 })
        .zIndex(1)
        .onClick(() => {
          this.app.closeMermaid();
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.p().codeBlock)
  }
}
