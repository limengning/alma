import { AppModel } from '../core/AppModel';
import { AgentChatModel, HerdrChatItem, HerdrChatKind } from '../core/herdr/HerdrModel';
import { HerdrPane, HerdrStatus, HerdrStatusUtil } from '../core/herdr/HerdrModels';
import { Palette, Theme } from './Theme';

@Component
export struct AgentPaneView {
  @Prop paneId: string = '';
  private app: AppModel = AppModel.shared();
  private listener: () => void = () => {};
  @State tick: number = 0;
  @State draft: string = '';
  @State expandedTool: string = '';
  @State busy: boolean = false;

  aboutToAppear(): void {
    this.listener = () => {
      this.tick = this.app.tick;
    };
    this.app.addListener('agent-pane', this.listener);
  }

  aboutToDisappear(): void {
    this.app.removeListener('agent-pane');
  }

  private p(): Palette {
    return Theme.palette(this.tick >= 0 && this.app.darkTheme());
  }

  private pane(): HerdrPane | null {
    if (this.tick < 0 || this.app.agents === null) {
      return null;
    }
    return this.app.agents.snapshot.pane(this.paneId);
  }

  private chat(): AgentChatModel | null {
    return this.tick >= 0 ? this.app.agentChatModel(this.paneId) : null;
  }

  private title(): string {
    const pane = this.pane();
    if (pane === null) {
      return this.paneId;
    }
    return this.app.agents === null ? pane.displayName() : this.app.agents.snapshot.name(pane);
  }

  private status(): HerdrStatus {
    const pane = this.pane();
    return pane === null ? HerdrStatus.Unknown : pane.status;
  }

  private statusColor(): string {
    const status = this.status();
    if (status === HerdrStatus.Blocked) {
      return this.p().destructive;
    }
    if (status === HerdrStatus.Working) {
      return this.p().statusWaiting;
    }
    if (status === HerdrStatus.Done) {
      return this.p().statusDone;
    }
    return this.p().mutedForeground;
  }

  private statusLabel(): string {
    const pane = this.pane();
    if (pane !== null && pane.exited()) {
      return 'Agent exited';
    }
    if (pane !== null && pane.sleeping) {
      return 'Sleeping';
    }
    return HerdrStatusUtil.label(this.status());
  }

  private phaseText(): string {
    const chat = this.chat();
    if (chat === null) {
      return 'Not connected';
    }
    if (chat.phase === 'loading') {
      return 'Loading conversation…';
    }
    if (chat.phase === 'unavailable') {
      return chat.errorText;
    }
    if (chat.phase === 'failed') {
      return chat.errorText;
    }
    if (chat.items.length === 0) {
      return 'No conversation yet';
    }
    return '';
  }

  private itemText(item: HerdrChatItem): string {
    if (item.text !== null && item.text.length > 0) {
      return item.text;
    }
    if (item.tool !== null) {
      return item.tool.summary ?? item.tool.name;
    }
    return '';
  }

  private rowKey(item: HerdrChatItem): string {
    const chat = this.chat();
    return chat === null ? item.id : chat.rowKey(item.id);
  }

  private canStop(): boolean {
    return this.status() === HerdrStatus.Working || this.status() === HerdrStatus.Blocked;
  }

  private send(): void {
    const chat = this.chat();
    const value = this.draft.trim();
    if (chat === null || value.length === 0 || this.busy) {
      return;
    }
    this.busy = true;
    chat.send(value, () => {
      this.tick = this.app.tick;
    }).then((ok: boolean) => {
      this.busy = false;
      if (ok) {
        this.draft = '';
      }
      this.tick = this.app.tick;
    }).catch((e: Error) => {
      this.busy = false;
      this.tick = this.app.tick;
    });
  }

  private stop(): void {
    const chat = this.chat();
    if (chat === null || this.busy) {
      return;
    }
    this.busy = true;
    chat.stop(() => {
      this.tick = this.app.tick;
    }).then((ok: boolean) => {
      this.busy = false;
      this.tick = this.app.tick;
    }).catch((e: Error) => {
      this.busy = false;
      this.tick = this.app.tick;
    });
  }

  private bubble(kind: HerdrChatKind): string {
    if (kind === HerdrChatKind.User) {
      return this.p().chatUser;
    }
    if (kind === HerdrChatKind.Tool) {
      return this.p().secondary;
    }
    return this.p().card;
  }

  private rowAlignment(kind: HerdrChatKind): HorizontalAlign {
    return kind === HerdrChatKind.User ? HorizontalAlign.End : HorizontalAlign.Start;
  }

  private maxWidth(kind: HerdrChatKind): string {
    return kind === HerdrChatKind.User ? '82%' : '94%';
  }

  private textColor(kind: HerdrChatKind): string {
    return kind === HerdrChatKind.Thinking ? this.p().mutedForeground : this.p().foreground;
  }

  build() {
    Column() {
      Row() {
        Button('‹')
          .fontSize(24)
          .fontColor(this.p().foreground)
          .backgroundColor(Color.Transparent)
          .width(36)
          .height(38)
          .padding(0)
          .onClick(() => {
            this.app.closeAgentPane();
          })
        Column() {
          Text(this.title())
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row() {
            Text('')
              .width(7)
              .height(7)
              .backgroundColor(this.statusColor())
              .borderRadius(4)
              .margin({ right: 6 })
            Text(this.statusLabel())
              .fontSize(12)
              .fontColor(this.p().mutedForeground)
          }
          .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if (this.canStop()) {
          Button(this.busy ? 'Stopping…' : 'Stop')
            .fontSize(12)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(32)
            .borderRadius(16)
            .enabled(!this.busy)
            .onClick(() => {
              this.stop();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 16, right: 16, top: 16, bottom: 8 })

      Scroll() {
        Column() {
          if (this.phaseText().length > 0) {
            Text(this.phaseText())
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .width('100%')
              .padding(16)
          }
          if (this.chat() !== null && this.chat()!.queued.length > 0) {
            Text(String(this.chat()!.queued.length) + ' queued')
              .fontSize(12)
              .fontColor(this.p().statusWaiting)
              .width('100%')
              .padding({ left: 16, right: 16, bottom: 6 })
          }
          ForEach(this.chat() === null ? [] : this.chat()!.items, (item: HerdrChatItem) => {
            Column() {
              Column() {
                Text(this.itemText(item))
                  .fontSize(14)
                  .fontColor(this.textColor(item.kind))
                  .width('100%')
                if (item.tool !== null) {
                  Row() {
                    Text(item.tool.name + (item.tool.done ? '' : ' · running'))
                      .fontSize(12)
                      .fontColor(item.tool.isError ? this.p().destructive : this.p().mutedForeground)
                      .layoutWeight(1)
                    Text(this.expandedTool === item.id ? 'Hide' : 'Details')
                      .fontSize(12)
                      .fontColor(this.p().primary)
                      .onClick(() => {
                        this.expandedTool = this.expandedTool === item.id ? '' : item.id;
                      })
                  }
                  .width('100%')
                  .margin({ top: 5 })
                  if (this.expandedTool === item.id) {
                    Column() {
                      if (item.tool.summary !== null && item.tool.summary.length > 0) {
                        Text(item.tool.summary)
                          .fontSize(12)
                          .fontColor(this.p().foreground2)
                          .width('100%')
                      }
                      if (item.tool.result !== null && item.tool.result.length > 0) {
                        Text(item.tool.result)
                          .fontSize(12)
                          .fontColor(this.p().foreground2)
                          .width('100%')
                          .maxLines(12)
                          .margin({ top: 5 })
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .width('100%')
                    .margin({ top: 5 })
                  }
                }
              }
              .width(this.maxWidth(item.kind))
              .padding(11)
              .backgroundColor(this.bubble(item.kind))
              .borderRadius(16)
            }
            .width('100%')
            .alignItems(this.rowAlignment(item.kind))
            .padding({ top: 4, bottom: 4 })
          }, (item: HerdrChatItem) => this.rowKey(item) + ':' + this.itemText(item).length + ':' +
            (item.tool === null ? 'no-tool' : String(item.tool.done)))

          ForEach(this.chat() === null ? [] : this.chat()!.sending, (item: HerdrChatItem) => {
            Column() {
              Text(item.text ?? '')
                .fontSize(14)
                .fontColor(this.p().chatUserForeground)
                .width('100%')
              Text('Sending…')
                .fontSize(11)
                .fontColor(this.p().mutedForeground)
                .margin({ top: 3 })
            }
            .width('82%')
            .padding(11)
            .backgroundColor(this.p().chatUser)
            .borderRadius(16)
            .opacity(0.78)
          }, (item: HerdrChatItem) => item.id)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 20 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)

      Row({ space: 8 }) {
        TextArea({ text: this.draft, placeholder: 'Message the agent…' })
          .layoutWeight(1)
          .fontSize(14)
          .fontColor(this.p().foreground)
          .placeholderColor(this.p().mutedForeground)
          .backgroundColor(this.p().composer)
          .borderRadius(18)
          .constraintSize({ minHeight: 40, maxHeight: 120 })
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .onChange((value: string) => {
            this.draft = value;
          })
        Button('Send')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.draft.trim().length > 0 && !this.busy ? this.p().primaryForeground : this.p().mutedForeground)
          .backgroundColor(this.draft.trim().length > 0 && !this.busy ? this.p().primary : this.p().secondary)
          .height(40)
          .borderRadius(20)
          .padding({ left: 16, right: 16 })
          .enabled(this.draft.trim().length > 0 && !this.busy)
          .onClick(() => {
            this.send();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
      .padding({ left: 16, right: 16, top: 8, bottom: 16 })
    }
    .width('100%')
    .height('100%')
  }
}
