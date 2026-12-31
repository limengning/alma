import { AppModel } from '../core/AppModel';
import { AgentChatModel, HerdrChatItem, HerdrChatKind, HerdrChatTurn, HerdrPaneSettings, HerdrRewindInfo, HerdrRewindPoint, HerdrTodo } from '../core/herdr/HerdrModel';
import { HerdrPane, HerdrStatus, HerdrStatusUtil } from '../core/herdr/HerdrModels';
import { PendingPrompt, PromptOption } from '../core/herdr/Prompt';
import { Palette, Theme } from './Theme';
import { AgentDockView } from './AgentDockView';
import { RailMark, TurnRail } from './TurnRail';

class CommandRow {
  name: string = '';
  description: string = '';
  source: string = '';
}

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
  @State todosOpen: boolean = true;
  @State prompt: PendingPrompt | null = null;
  @State answerText: string = '';
  @State questionBusy: boolean = false;
  @State findOpen: boolean = false;
  @State findQuery: string = '';
  @State findIndex: number = -1;
  @State findTotal: number = 0;
  @State takeBackId: string = '';
  @State rewind: HerdrRewindInfo | null = null;
  @State rewindBusy: boolean = false;
  @State commands: CommandRow[] = [];
  @State dockMode: string = 'chat';
  private scroller: Scroller = new Scroller();
  private followBottom: boolean = true;
  private lastAppendTick: number = -1;
  private listHeight: number = 0;
  private visibleStart: number = 0;
  private visibleEnd: number = 0;
  private listScrolling: boolean = false;
  private rowIndexCache: Map<string, number> = new Map<string, number>();
  private rowIndexKey: string = '';
  private promptTimer: number = -1;
  private commandsFor: string = '';

  aboutToAppear(): void {
    this.listener = () => {
      this.tick = this.app.tick;
      this.syncChat();
    };
    this.app.addListener('agent-pane', this.listener);
    this.syncChat();
    this.promptTimer = setInterval(() => {
      this.refreshPrompt();
    }, 4000);
  }

  aboutToDisappear(): void {
    this.app.removeListener('agent-pane');
    if (this.promptTimer >= 0) {
      clearInterval(this.promptTimer);
      this.promptTimer = -1;
    }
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

  /** The model and effort the session runs on, as its transcript records. */
  private settingsLine(): string {
    const chat = this.chat();
    if (chat === null || chat.settings === null) {
      return '';
    }
    const settings: HerdrPaneSettings = chat.settings as HerdrPaneSettings;
    const parts: string[] = [];
    if (settings.model !== null && settings.model.length > 0) {
      parts.push(settings.model);
    }
    if (settings.effort !== null && settings.effort.length > 0) {
      parts.push('effort ' + settings.effort);
    }
    if (settings.permissionMode !== null && settings.permissionMode.length > 0) {
      parts.push(settings.permissionMode);
    }
    return parts.join(' · ');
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
      if (chat.errorCode === 'no_agent_session' || chat.errorCode === 'transcript_not_found') {
        return 'The agent hasn’t begun. Send a message to start it.';
      }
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

  /** Whether a question waits: the pane is blocked, or its latest turn's
   *  question tool has no result yet. */
  private needsInput(): boolean {
    if (this.status() === HerdrStatus.Blocked) {
      return true;
    }
    const chat = this.chat();
    if (chat === null) {
      return false;
    }
    for (let i = chat.items.length - 1; i >= Math.max(0, chat.items.length - 6); i--) {
      const item = chat.items[i];
      if (item.kind === HerdrChatKind.User) {
        return false;
      }
      if (item.tool !== null && !item.tool.done &&
        (item.tool.name === 'AskUserQuestion' || item.tool.name === 'ask_user_question')) {
        return true;
      }
    }
    return false;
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
          try {
            if (first || this.followBottom) {
              this.scroller.scrollEdge(Edge.Bottom);
            }
          } catch (e) {
            // The list isn't mounted (the dock is up); nothing to follow.
          }
        }, 60);
      }
    }
    if (this.findOpen) {
      this.runFind();
    }
    this.syncRailMarks();
  }

  /** Reads the question off the pane's screen, when one waits. */
  private refreshPrompt(): void {
    const chat = this.chat();
    if (chat === null || !this.needsInput() || this.questionBusy) {
      return;
    }
    chat.readPrompt().then((prompt: PendingPrompt | null) => {
      this.prompt = prompt;
    }).catch((e: Error) => {
    });
  }

  private answer(option: number | null, text: string | null, submit: boolean): void {
    const chat = this.chat();
    if (chat === null || this.questionBusy) {
      return;
    }
    this.questionBusy = true;
    chat.answer(option, text, submit).then((next: PendingPrompt | null) => {
      this.questionBusy = false;
      this.prompt = next;
      this.answerText = '';
    }).catch((e: Error) => {
      this.questionBusy = false;
    });
  }

  /** Skips what waits: Esc on the pane, as the banner's skip does. */
  private skipQuestion(): void {
    const chat = this.chat();
    if (chat === null || this.questionBusy) {
      return;
    }
    this.questionBusy = true;
    chat.stop(() => {
      this.tick = this.app.tick;
    }).then((ok: boolean) => {
      this.questionBusy = false;
      this.prompt = null;
    }).catch((e: Error) => {
      this.questionBusy = false;
    });
  }

  private openTakeBack(itemId: string): void {
    const chat = this.chat();
    if (chat === null || this.rewindBusy) {
      return;
    }
    this.takeBackId = itemId;
    if (this.rewind === null) {
      this.rewindBusy = true;
      chat.rewindPoints().then((info: HerdrRewindInfo) => {
        this.rewind = info;
        this.rewindBusy = false;
      }).catch((e: Error) => {
        this.rewind = new HerdrRewindInfo();
        this.rewindBusy = false;
      });
    }
  }

  private takeBackPoint(): HerdrRewindPoint | null {
    const info = this.rewind;
    if (info === null) {
      return null;
    }
    for (const point of info.points) {
      if (point.id === this.takeBackId) {
        return point;
      }
    }
    return null;
  }

  private takeBack(mode: string): void {
    const chat = this.chat();
    const id = this.takeBackId;
    if (chat === null || id.length === 0 || this.rewindBusy) {
      return;
    }
    this.rewindBusy = true;
    chat.takeBack(id, mode).then((ok: boolean) => {
      this.rewindBusy = false;
      this.takeBackId = '';
      if (ok) {
        chat.startOver();
        this.tick = this.app.tick;
        this.syncChat();
      }
    }).catch((e: Error) => {
      this.rewindBusy = false;
    });
  }

  /** The slash commands the agent runs on the computer, fetched once per
   *  pane, filtered by what's typed. */
  private commandMatches(): CommandRow[] {
    const draft = this.draft;
    if (draft.length < 2 || draft.charAt(0) !== '/') {
      return [];
    }
    const at = draft.indexOf(' ');
    if (at >= 0) {
      return [];
    }
    const q = draft.substring(1).toLowerCase();
    return this.commands.filter((row: CommandRow): boolean => row.name.toLowerCase().startsWith(q))
      .slice(0, 8);
  }

  private loadCommands(): void {
    const pane = this.pane();
    const agents = this.app.agents;
    if (pane === null || agents === null) {
      return;
    }
    const agent = pane.sessionAgent ?? pane.agent ?? 'claude';
    const key = this.paneId + '|' + agent;
    if (key === this.commandsFor) {
      return;
    }
    this.commandsFor = key;
    agents.commands(this.paneId, agent).then((json) => {
      const rows: CommandRow[] = [];
      const list = json === null ? null : json.arr('commands');
      if (list !== null) {
        for (const item of list) {
          const row = new CommandRow();
          row.name = item.str('name') ?? '';
          row.description = item.str('description') ?? '';
          row.source = item.str('source') ?? '';
          if (row.name.length > 0) {
            rows.push(row);
          }
        }
      }
      this.commands = rows;
    }).catch((e: Error) => {
    });
  }

  private insertCommand(name: string): void {
    this.draft = '/' + name + ' ';
    this.loadCommands();
  }

  /** The rows the find's matches sit on, first match at `findIndex`. */
  private findRows(): number[] {
    const chat = this.chat();
    if (chat === null) {
      return [];
    }
    const q = this.findQuery.trim().toLowerCase();
    if (q.length === 0) {
      return [];
    }
    const rows: number[] = [];
    for (let i = 0; i < chat.items.length; i++) {
      if (this.itemText(chat.items[i]).toLowerCase().includes(q)) {
        const row = this.rowOf(chat.items[i].id);
        if (row >= 0) {
          rows.push(row);
        }
      }
    }
    return rows;
  }

  private runFind(): void {
    const rows = this.findRows();
    this.findTotal = rows.length;
    if (rows.length === 0) {
      this.findIndex = -1;
      return;
    }
    if (this.findIndex < 0 || this.findIndex >= rows.length) {
      this.findIndex = rows.length - 1;
    }
    const target = rows[this.findIndex];
    this.followBottom = false;
    try {
      this.scroller.scrollToIndex(target, false, ScrollAlign.CENTER);
    } catch (e) {
    }
  }

  private findStep(d: number): void {
    const rows = this.findRows();
    if (rows.length === 0) {
      return;
    }
    let at = this.findIndex < 0 ? rows.length - 1 : this.findIndex;
    at = ((at + d) % rows.length + rows.length) % rows.length;
    this.findIndex = at;
    this.runFind();
  }

  /** Loads an earlier page for the find, then looks again. */
  private findOlder(): void {
    const chat = this.chat();
    if (chat === null || chat.loadingOlder || !chat.hasOlder()) {
      return;
    }
    this.followBottom = false;
    chat.loadEarlier(() => {
      this.tick = this.app.tick;
    }).then((added: number) => {
      this.runFind();
    }).catch((e: Error) => {
    });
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

  private jumpTo(row: number, smooth: boolean, align: ScrollAlign): void {
    try {
      this.scroller.scrollToIndex(row, smooth, align);
    } catch (e) {
      return;
    }
    // Again, where the row really is once what came with it measured.
    setTimeout(() => {
      try {
        if (!this.listScrolling) {
          this.scroller.scrollToIndex(row, false, align);
        }
      } catch (e) {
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
      this.jumpTo(row, chat.items.length <= 200, ScrollAlign.START);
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
        this.jumpTo(target, false, ScrollAlign.START);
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
          try {
            this.scroller.scrollEdge(Edge.Bottom);
          } catch (e) {
          }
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

  private todoDot(status: string): string {
    if (status === 'completed') {
      return this.p().statusDone;
    }
    if (status === 'in_progress') {
      return this.p().statusWaiting;
    }
    return this.p().mutedForeground;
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
            if (this.settingsLine().length > 0) {
              Text(this.settingsLine())
                .fontSize(11)
                .fontColor(this.p().mutedForeground)
                .maxLines(1)
                .margin({ left: 8 })
                .layoutWeight(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button(this.findOpen ? '×' : 'Find')
          .fontSize(13)
          .fontColor(this.p().foreground)
          .backgroundColor(this.p().secondary)
          .height(32)
          .borderRadius(16)
          .padding({ left: 12, right: 12 })
          .margin({ left: 6 })
          .onClick(() => {
            this.findOpen = !this.findOpen;
            this.findQuery = '';
            this.findIndex = -1;
            this.findTotal = 0;
          })
        if (this.canStop()) {
          Button(this.busy ? 'Stopping…' : 'Stop')
            .fontSize(12)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(32)
            .borderRadius(16)
            .enabled(!this.busy)
            .margin({ left: 6 })
            .onClick(() => {
              this.stop();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 16, right: 16, top: 16, bottom: 8 })

      Row({ space: 6 }) {
          Button('Chat')
            .fontSize(12)
            .fontColor(this.dockMode === 'chat' ? this.p().primaryForeground : this.p().foreground)
            .backgroundColor(this.dockMode === 'chat' ? this.p().primary : this.p().secondary)
            .height(28)
            .borderRadius(14)
            .padding({ left: 12, right: 12 })
            .onClick(() => {
              this.dockMode = 'chat';
            })
          Button('Files')
            .fontSize(12)
            .fontColor(this.dockMode === 'files' ? this.p().primaryForeground : this.p().foreground)
            .backgroundColor(this.dockMode === 'files' ? this.p().primary : this.p().secondary)
            .height(28)
            .borderRadius(14)
            .padding({ left: 12, right: 12 })
            .onClick(() => {
              this.dockMode = 'files';
            })
          Button('Screen')
            .fontSize(12)
            .fontColor(this.dockMode === 'terminal' ? this.p().primaryForeground : this.p().foreground)
            .backgroundColor(this.dockMode === 'terminal' ? this.p().primary : this.p().secondary)
            .height(28)
            .borderRadius(14)
            .padding({ left: 12, right: 12 })
            .onClick(() => {
              this.dockMode = 'terminal';
            })
          Column()
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 8 })

      if (this.dockMode !== 'chat') {
        AgentDockView({ paneId: this.paneId, mode: this.dockMode === 'terminal' ? 'terminal' : 'files' })
          .width('100%')
          .layoutWeight(1)
      } else {
        Column() {
        if (this.findOpen) {
        Row({ space: 8 }) {
          TextInput({ text: this.findQuery, placeholder: 'Find in conversation' })
            .layoutWeight(1)
            .height(34)
            .fontSize(13)
            .fontColor(this.p().foreground)
            .placeholderColor(this.p().mutedForeground)
            .backgroundColor(this.p().secondary)
            .borderRadius(10)
            .onChange((value: string) => {
              this.findQuery = value;
              this.findIndex = -1;
              this.runFind();
            })
          Text(this.findTotal > 0 ? String(this.findIndex + 1) + '/' + String(this.findTotal) : '0/0')
            .fontSize(12)
            .fontColor(this.p().mutedForeground)
          Button('<')
            .fontSize(14)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .width(30)
            .height(30)
            .borderRadius(15)
            .enabled(this.findTotal > 0)
            .onClick(() => {
              this.findStep(-1);
            })
          Button('>')
            .fontSize(14)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .width(30)
            .height(30)
            .borderRadius(15)
            .enabled(this.findTotal > 0)
            .onClick(() => {
              this.findStep(1);
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 16, right: 16, bottom: 6 })
        if (this.findTotal === 0 && this.findQuery.trim().length > 0 && this.hasChat() && this.chat()!.hasOlder()) {
          Button('Search earlier messages')
            .fontSize(12)
            .fontColor(this.p().primary)
            .backgroundColor(this.p().secondary)
            .height(30)
            .borderRadius(15)
            .enabled(!this.chat()!.loadingOlder)
            .margin({ left: 16, bottom: 6 })
            .onClick(() => {
              this.findOlder();
            })
        }
      }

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
            if (this.hasChat() && this.chat()!.todos.length > 0) {
              ListItem() {
                Column() {
                  Row() {
                    Text('Plan')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.p().mutedForeground)
                      .layoutWeight(1)
                    Text(this.todosOpen ? 'Hide' : 'Show')
                      .fontSize(12)
                      .fontColor(this.p().primary)
                      .onClick(() => {
                        this.todosOpen = !this.todosOpen;
                      })
                  }
                  .width('100%')
                  if (this.todosOpen) {
                    ForEach(this.chat()!.todos, (todo: HerdrTodo) => {
                      Row() {
                        Text(todo.status === 'completed' ? '✓' : todo.status === 'in_progress' ? '▸' : '○')
                          .fontSize(13)
                          .fontColor(this.todoDot(todo.status))
                          .width(20)
                        Text(todo.status === 'in_progress' && todo.activeForm !== null && todo.activeForm.length > 0 ?
                          todo.activeForm : todo.content)
                          .fontSize(13)
                          .fontColor(todo.status === 'completed' ? this.p().mutedForeground : this.p().foreground)
                          .layoutWeight(1)
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Top)
                      .padding({ top: 3, bottom: 3 })
                    }, (todo: HerdrTodo) => todo.content + ':' + todo.status)
                  }
                }
                .width('94%')
                .padding(11)
                .backgroundColor(this.p().cardSoft)
                .borderRadius(14)
                .alignItems(HorizontalAlign.Start)
                .margin({ top: 6, bottom: 6 })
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
                  .gesture(LongPressGesture({ duration: 450 })
                    .onAction(() => {
                      if (item.kind === HerdrChatKind.User && !item.queued) {
                        this.openTakeBack(item.id);
                      }
                    }))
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

          // Take-back sheet: how the session can go back before the message.
          if (this.takeBackId.length > 0) {
            Column({ space: 10 }) {
              Text('Take back')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().foreground)
              Text(this.rewindBusy ? 'Asking the computer…' :
                (this.rewind !== null && this.rewind.supported ?
                  'The session goes back to before this message.' :
                  'This session can’t go back.'))
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
              if (!this.rewindBusy && this.rewind !== null && this.rewind.supported) {
                Row({ space: 8 }) {
                  if (this.takeBackPoint() !== null && this.takeBackPoint()!.modes.indexOf('both') >= 0) {
                    Button('Everything')
                      .fontSize(12)
                      .fontColor(this.p().primaryForeground)
                      .backgroundColor(this.p().primary)
                      .height(34)
                      .onClick(() => {
                        this.takeBack('both');
                      })
                  }
                  if (this.takeBackPoint() !== null && this.takeBackPoint()!.modes.indexOf('conversation') >= 0) {
                    Button('Conversation only')
                      .fontSize(12)
                      .fontColor(this.p().foreground)
                      .backgroundColor(this.p().secondary)
                      .height(34)
                      .onClick(() => {
                        this.takeBack('conversation');
                      })
                  }
                  if (this.takeBackPoint() !== null && this.takeBackPoint()!.modes.indexOf('code') >= 0) {
                    Button('Code only')
                      .fontSize(12)
                      .fontColor(this.p().foreground)
                      .backgroundColor(this.p().secondary)
                      .height(34)
                      .onClick(() => {
                        this.takeBack('code');
                      })
                  }
                }
              }
              Button('Cancel')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .backgroundColor(Color.Transparent)
                .height(30)
                .onClick(() => {
                  this.takeBackId = '';
                })
            }
            .alignItems(HorizontalAlign.Center)
            .width('82%')
            .padding(16)
            .backgroundColor(this.p().popover)
            .borderRadius(18)
            .border({ width: 0.5, color: this.p().border })
            .shadow({ radius: 18, color: '#33000000', offsetY: 6 })
          }
        }
      }
      .width('100%')
      .layoutWeight(1)

      if (this.needsInput()) {
        Column({ space: 8 }) {
          Row() {
            Text('The agent needs your input')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().statusWaiting)
              .layoutWeight(1)
            if (this.prompt !== null && this.prompt.options.length > 0) {
              Text(this.questionBusy ? 'Sending…' : 'Skip')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .onClick(() => {
                  this.skipQuestion();
                })
            }
          }
          .width('100%')
          if (this.prompt !== null && this.prompt.options.length > 0) {
            ForEach(this.prompt.options, (option: PromptOption, index: number) => {
              Button(option.selected ? '▸ ' + option.number + '. ' + option.label :
                option.number + '. ' + option.label)
                .fontSize(13)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .width('100%')
                .height(36)
                .borderRadius(10)
                .enabled(!this.questionBusy)
                .margin({ top: 2 })
                .onClick(() => {
                  this.answer(index + 1, null, this.prompt !== null && this.prompt.submitLabel !== null);
                })
            }, (option: PromptOption) => option.number + ':' + option.label + ':' + String(option.selected))
          } else {
            Row({ space: 8 }) {
              TextInput({ text: this.answerText, placeholder: 'Your answer…' })
                .layoutWeight(1)
                .height(36)
                .fontSize(13)
                .fontColor(this.p().foreground)
                .placeholderColor(this.p().mutedForeground)
                .backgroundColor(this.p().composer)
                .borderRadius(10)
                .onChange((value: string) => {
                  this.answerText = value;
                })
              Button(this.questionBusy ? '…' : 'Send')
                .fontSize(12)
                .fontColor(this.answerText.trim().length > 0 && !this.questionBusy ?
                  this.p().primaryForeground : this.p().mutedForeground)
                .backgroundColor(this.answerText.trim().length > 0 && !this.questionBusy ?
                  this.p().primary : this.p().secondary)
                .height(36)
                .borderRadius(10)
                .enabled(this.answerText.trim().length > 0 && !this.questionBusy)
                .onClick(() => {
                  this.answer(null, this.answerText.trim(), false);
                })
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 4 })
        .border({ width: { top: 0.5 }, color: this.p().border })
      }

      if (this.commandMatches().length > 0) {
        Column() {
          ForEach(this.commandMatches(), (row: CommandRow) => {
            Row() {
              Text('/' + row.name)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().foreground)
              Text(row.description)
                .fontSize(11)
                .fontColor(this.p().mutedForeground)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ left: 8 })
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .onClick(() => {
              this.insertCommand(row.name);
            })
          }, (row: CommandRow) => row.name)
        }
        .width('calc(100% - 32px)')
        .backgroundColor(this.p().popover)
        .borderRadius(12)
        .border({ width: 0.5, color: this.p().border })
        .shadow({ radius: 12, color: '#22000000', offsetY: 4 })
        .margin({ left: 16, right: 16, bottom: 4 })
      }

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
            this.loadCommands();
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
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
  }
}
