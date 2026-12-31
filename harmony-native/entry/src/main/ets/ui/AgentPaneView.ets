import { AppModel } from '../core/AppModel';
import { AgentChatModel, HerdrChatItem, HerdrChatKind, HerdrChatTurn } from '../core/herdr/HerdrModel';
import { HerdrPane, HerdrStatus, HerdrStatusUtil } from '../core/herdr/HerdrModels';
import { Palette, Theme } from './Theme';
import { RailMark, TurnRail } from './TurnRail';

@Component
export struct AgentPaneView {
  @Prop paneId: string = '';
  private app: AppModel = AppModel.shared();
  private listener: () => void = () => {};
  @State tick: number = 0;
  @State draft: string = '';
  @State expandedTool: string = '';
  @State busy: boolean = false;
  @State railMarks: RailMark[] = [];
  @State railCurrent: number = -1;
  private scroller: Scroller = new Scroller();
  private followBottom: boolean = true;
  private lastAppendTick: number = -1;
  private listHeight: number = 0;
  private visibleStart: number = 0;
  private visibleEnd: number = 0;
  private listScrolling: boolean = false;
  private rowIndexCache: Map<string, number> = new Map<string, number>();
  private rowIndexKey: string = '';

  aboutToAppear(): void {
    this.listener = () => {
      this.tick = this.app.tick;
      this.syncChat();
    };
    this.app.addListener('agent-pane', this.listener);
    this.syncChat();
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

  /** Reloads the session's turn list when the session or its newest user
   *  message changes, follows the bottom on fresh content, and refreshes
   *  the rail. Kept out of build: it writes state. */
  private syncChat(): void {
    const chat = this.chat();
    if (chat === null) {
      if (this.railMarks.length > 0) {
        this.railMarks = [];
      }
      return;
    }
    if (chat.phase === 'ready' && !chat.busyTurns) {
      let newest = '';
      for (let i = chat.items.length - 1; i >= 0; i--) {
        if (chat.items[i].kind === HerdrChatKind.User) {
          newest = chat.items[i].id;
          break;
        }
      }
      const key = (chat.session === null ? '' : chat.session) + '|' + newest;
      if (key !== chat.turnsKey) {
        chat.turnsKey = key;
        chat.loadTurns(() => {
          this.tick = this.app.tick;
        }).then(() => {
          this.syncRailMarks();
        }).catch((e: Error) => {
        });
      }
    }
    if (chat.appendTick !== this.lastAppendTick) {
      const first = this.lastAppendTick < 0;
      this.lastAppendTick = chat.appendTick;
      if (chat.phase === 'ready' && chat.items.length > 0 && (first || this.followBottom)) {
        setTimeout(() => {
          if (first || this.followBottom) {
            this.scroller.scrollEdge(Edge.Bottom);
          }
        }, 60);
      }
    }
    this.syncRailMarks();
  }

  /** The rail's ticks: every message sent (as the computer lists them),
   *  merged with the user messages held and those on their way. */
  private syncRailMarks(): void {
    const chat = this.chat();
    if (chat === null) {
      if (this.railMarks.length > 0) {
        this.railMarks = [];
        this.railCurrent = -1;
      }
      return;
    }
    const listed: Set<string> = new Set<string>();
    const read: HerdrChatTurn[] = [];
    for (const item of chat.items) {
      listed.add(item.id);
      if (item.kind === HerdrChatKind.User) {
        const turn = new HerdrChatTurn();
        turn.id = item.id;
        turn.text = item.text === null ? '' : item.text;
        read.push(turn);
      }
    }
    const sending: HerdrChatTurn[] = [];
    for (const item of chat.sending) {
      if (item.kind === HerdrChatKind.User) {
        const turn = new HerdrChatTurn();
        turn.id = item.id;
        turn.text = item.text === null ? '' : item.text;
        sending.push(turn);
      }
    }
    this.railMarks = RailMark.forChat(chat.turns, read, sending, listed);
    this.syncRailCurrent();
  }

  /** Row of each list child by id: the older row first, then the chat's
   *  items, then those being sent. Cached until the list changes. */
  private ensureRowIndex(): void {
    const chat = this.chat();
    if (chat === null) {
      return;
    }
    const key = String(chat.appendTick) + ':' + String(chat.sending.length) + ':' +
      (chat.hasOlder() ? '1' : '0');
    if (key === this.rowIndexKey) {
      return;
    }
    this.rowIndexKey = key;
    const first = chat.hasOlder() ? 1 : 0;
    const map: Map<string, number> = new Map<string, number>();
    for (let i = 0; i < chat.items.length; i++) {
      const id = chat.items[i].id;
      if (!map.has(id)) {
        map.set(id, first + i);
      }
    }
    for (let j = 0; j < chat.sending.length; j++) {
      const id = chat.sending[j].id;
      if (!map.has(id)) {
        map.set(id, first + chat.items.length + j);
      }
    }
    this.rowIndexCache = map;
  }

  private rowOf(id: string): number {
    this.ensureRowIndex();
    const at = this.rowIndexCache.get(id);
    return at === undefined ? -1 : at;
  }

  /** The mark being read: the last one whose row sits above the reading
   *  line (40% down, or the viewport's end at the chat's end). Rows not
   *  loaded are above everything read. */
  private syncRailCurrent(): void {
    const marks = this.railMarks;
    if (marks.length <= 1 || this.listHeight <= 0) {
      if (this.railCurrent !== -1) {
        this.railCurrent = -1;
      }
      return;
    }
    const chat = this.chat();
    if (chat === null) {
      return;
    }
    this.ensureRowIndex();
    const rows: number[] = [];
    for (const mark of marks) {
      const at = this.rowIndexCache.get(mark.id);
      rows.push(at === undefined ? -1 : at);
    }
    const atEnd = this.scroller.isAtEnd();
    const line = atEnd ? this.listHeight : this.listHeight * 0.4;
    let found = -1;
    let firstPlaced = -1;
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      if (row < 0) {
        continue;
      }
      if (firstPlaced < 0) {
        firstPlaced = i;
      }
      let top: number;
      if (row < this.visibleStart) {
        top = -1e9;
      } else if (row > this.visibleEnd) {
        break;
      } else {
        const rect = this.scroller.getItemRect(row);
        if (rect.width <= 0 && rect.height <= 0) {
          break;
        }
        top = rect.y;
      }
      if (top <= line) {
        found = i;
      } else {
        break;
      }
    }
    let current = found;
    if (found < 0) {
      current = firstPlaced < 0 ? rows.length - 1 : Math.max(0, firstPlaced - 1);
    }
    if (current !== this.railCurrent) {
      this.railCurrent = current;
    }
  }

  private jumpTo(row: number, smooth: boolean): void {
    this.scroller.scrollToIndex(row, smooth, ScrollAlign.START);
    // Again, where the row really is once what came with it measured.
    setTimeout(() => {
      if (!this.listScrolling) {
        this.scroller.scrollToIndex(row, false, ScrollAlign.START);
      }
    }, 350);
  }

  private railJump(id: string): void {
    const chat = this.chat();
    if (chat === null) {
      return;
    }
    this.followBottom = false;
    const row = this.rowOf(id);
    if (row >= 0) {
      this.jumpTo(row, chat.items.length <= 200);
      return;
    }
    if (!chat.hasOlder()) {
      return;
    }
    chat.loadUntil(id, () => {
      this.tick = this.app.tick;
    }).then((found: boolean) => {
      if (!found) {
        return;
      }
      const target = this.rowOf(id);
      if (target < 0) {
        return;
      }
      // The rows just loaded are in the list from the next frame.
      setTimeout(() => {
        this.jumpTo(target, false);
      }, 30);
    }).catch((e: Error) => {
    });
  }

  private loadEarlier(): void {
    const chat = this.chat();
    if (chat === null || chat.loadingOlder) {
      return;
    }
    this.followBottom = false;
    chat.loadEarlier(() => {
      this.tick = this.app.tick;
    }).catch((e: Error) => {
    });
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
        this.followBottom = true;
        setTimeout(() => {
          this.scroller.scrollEdge(Edge.Bottom);
        }, 80);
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

  private hasChat(): boolean {
    return this.chat() !== null;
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

      if (this.hasChat() && this.chat()!.queued.length > 0) {
        Text(String(this.chat()!.queued.length) + ' queued')
          .fontSize(12)
          .fontColor(this.p().statusWaiting)
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 6 })
      }

      Stack() {
        if (this.phaseText().length > 0) {
          Text(this.phaseText())
            .fontSize(13)
            .fontColor(this.p().mutedForeground)
            .width('100%')
            .padding(16)
        } else {
          List({ space: 0, scroller: this.scroller }) {
            if (this.hasChat() && this.chat()!.hasOlder()) {
              ListItem() {
                Row() {
                  Button(this.chat()!.loadingOlder ? 'Loading…' : 'Load earlier messages')
                    .fontSize(12)
                    .fontColor(this.p().foreground2)
                    .backgroundColor(this.p().secondary)
                    .height(32)
                    .borderRadius(14)
                    .enabled(!this.chat()!.loadingOlder)
                    .onClick(() => {
                      this.loadEarlier();
                    })
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .padding({ top: 8, bottom: 4 })
              }
            }
            ForEach(this.chat() === null ? [] : this.chat()!.items, (item: HerdrChatItem) => {
              ListItem() {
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
              }
            }, (item: HerdrChatItem) => this.rowKey(item) + ':' + this.itemText(item).length + ':' +
              (item.tool === null ? 'no-tool' : String(item.tool.done)))

            ForEach(this.chat() === null ? [] : this.chat()!.sending, (item: HerdrChatItem) => {
              ListItem() {
                Column() {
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
                }
                .width('100%')
                .alignItems(HorizontalAlign.End)
              }
            }, (item: HerdrChatItem) => item.id)
          }
          .width('100%')
          .height('100%')
          .padding({ left: 16, right: 16 })
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .maintainVisibleContentPosition(true)
          .onScrollStart(() => {
            this.listScrolling = true;
          })
          .onScrollStop(() => {
            this.listScrolling = false;
            this.followBottom = this.scroller.isAtEnd();
            this.syncRailCurrent();
          })
          .onDidScroll(() => {
            this.followBottom = this.scroller.isAtEnd();
            this.syncRailCurrent();
          })
          .onScrollIndex((start: number, end: number) => {
            this.visibleStart = start;
            this.visibleEnd = end;
          })
          .onAreaChange((_old: Area, area: Area) => {
            const h = Number(area.height);
            if (h > 0 && h !== this.listHeight) {
              this.listHeight = h;
              this.syncRailCurrent();
            }
          })

          if (this.railMarks.length > 1) {
            TurnRail({
              marks: this.railMarks,
              current: this.railCurrent,
              dark: this.tick >= 0 && this.app.darkTheme(),
              onJump: (id: string) => {
                this.railJump(id);
              }
            })
          }
        }
      }
      .width('100%')
      .layoutWeight(1)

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
