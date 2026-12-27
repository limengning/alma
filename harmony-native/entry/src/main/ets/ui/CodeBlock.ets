import { pasteboard } from '@kit.BasicServicesKit';
import { HighlightSpan, Highlighter } from './Highlighter';
import { Palette, Theme } from './Theme';

@Component
export struct MdCodeBlock {
  @Prop code: string = '';
  @Prop lang: string = '';
  @Prop dark: boolean = false;
  @Prop textColor: string = '';
  @State copied: boolean = false;
  private timer: number = -1;

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  private p(): Palette {
    return Theme.palette(this.dark);
  }

  private spans(): HighlightSpan[] {
    const highlighted = Highlighter.highlight(this.code, this.lang, this.dark);
    if (highlighted !== null) {
      return highlighted;
    }
    const base = this.textColor.length > 0 ? this.textColor : this.p().foreground;
    return [new HighlightSpan(this.code, base)];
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

  build() {
    Column() {
      Row() {
        Text(this.lang.length > 0 ? this.lang : 'code')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().mutedForeground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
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
      Text() {
        ForEach(this.spans(), (s: HighlightSpan, index: number) => {
          Span(s.text)
            .fontColor(s.color)
        }, (s: HighlightSpan, index: number) => String(index) + ':' + s.color + ':' + s.text)
      }
      .width('100%')
      .fontSize(13)
      .lineHeight(19)
      .fontFamily('monospace')
      .fontColor(this.p().foreground)
      .padding(12)
      .copyOption(CopyOptions.LocalDevice)
    }
    .width('100%')
    .backgroundColor(this.p().codeBlock)
    .border({ width: 1, color: this.p().codeEdge })
    .borderRadius(Theme.codeRadius)
    .clip(true)
    .alignItems(HorizontalAlign.Start)
  }
}
