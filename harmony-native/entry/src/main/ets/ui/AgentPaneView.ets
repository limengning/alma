import { AppModel } from '../core/AppModel';
import { AgentChatModel, HerdrChatItem, HerdrChatKind, HerdrChatTool, HerdrChatTurn, HerdrPaneSettings, HerdrRewindInfo, HerdrRewindPoint, HerdrTodo } from '../core/herdr/HerdrModel';
import { HerdrPane, HerdrStatus, HerdrStatusUtil } from '../core/herdr/HerdrModels';
import { herdrImagePaths, herdrMediaUrl } from '../core/herdr/Media';
import { J } from '../core/Json';
import { PendingPrompt, PromptOption } from '../core/herdr/Prompt';
import { replyOffers } from '../core/ReplyOffers';
import { Reminders } from '../core/Reminders';
import { RemoteImage } from './RemoteImage';
import { Palette, Theme } from './Theme';
import { AgentDockView } from './AgentDockView';
import { RailMark, TurnRail } from './TurnRail';

class CommandRow {
  name: string = '';
  description: string = '';
  source: string = '';
}

class RowSpan {
  text: string = '';
  kind: string = 'plain';
}

/** One rendered row of the pane's chat: a single transcript item, or a
 *  run of tool calls and thinking folded into one step. */
class PaneRow {
  isGroup: boolean = false;
  item: HerdrChatItem | null = null;
  items: HerdrChatItem[] = [];
  key: string = '';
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
  @State sched: J | null = null;
  @State schedOpen: boolean = false;
  @State schedAt: number = 0;
  @State schedNote: string = '';
  @State schedBusy: boolean = false;
  @State menuOpen: boolean = false;
  @State resumeNote: string = '';
  @State replies: string[] = [];
  @State repliesKey: string = '';
  @State recapText: string = '';
  @State recapOpen: boolean = false;
  @State goalText: string = '';
  @State goalStatus: string = '';
  @State subOpen: boolean = false;
  @State subTitle: string = '';
  @State subItems: HerdrChatItem[] = [];
  @State subBusy: boolean = false;
  @State subBefore: number = -1;
  @State chatRows: PaneRow[] = [];
  @State expandedSteps: string[] = [];
  @State summaries: Map<string, string> = new Map<string, string>();
  private summariesTick: number = -1;
  private summariesBusy: boolean = false;
  @State subTool: string = '';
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
    this.fetchSched();
    this.fetchRecap();
    this.fetchGoal();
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

  /** A teammate item's one-line header: "Message from @who" + its summary
   *  or the text's first line, as Android's TeammateView reads. */
  private teammateHeader(item: HerdrChatItem): string {
    const preview = (item.summary ?? '').trim();
    const line = preview.length > 0 ? preview : (item.text ?? '').trim().split('\n')[0] ?? '';
    const who = item.from ?? '?';
    return 'Message from @' + who + (line.length > 0 ? ' · ' + line : '');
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
    if (this.status() === HerdrStatus.Done || this.status() === HerdrStatus.Idle) {
      this.fetchReplies();
    }
    this.rebuildChatRows();
    this.fetchSummaries();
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

  /** Forks the session at this message into a new branch, and opens the
   *  pane the computer answers with. */
  private forkHere(): void {
    const chat = this.chat();
    const id = this.takeBackId;
    const agents = this.app.agents;
    if (chat === null || agents === null || id.length === 0 || this.rewindBusy) {
      return;
    }
    this.rewindBusy = true;
    agents.forkPane(this.paneId, id, 'before').then((json) => {
      this.rewindBusy = false;
      this.takeBackId = '';
      const paneId = json === null ? null : json.str('pane_id');
      if (paneId !== null && paneId.length > 0) {
        this.app.openAgentPane(paneId);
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

  /** Folds runs of tool calls and thinking between two messages into one
   *  step row, the way Android's AgentChatGroup does. */
  private rebuildChatRows(): void {
    const chat = this.chat();
    if (chat === null) {
      if (this.chatRows.length > 0) {
        this.chatRows = [];
      }
      return;
    }
    const rows: PaneRow[] = [];
    let group: PaneRow | null = null;
    for (const item of chat.items) {
      const folds = item.kind === HerdrChatKind.Thinking || item.kind === HerdrChatKind.Tool;
      if (folds) {
        if (group === null) {
          group = new PaneRow();
          group.isGroup = true;
          group.key = 'g:' + item.id;
        }
        group.items.push(item);
        continue;
      }
      group = null;
      const row = new PaneRow();
      row.item = item;
      row.key = this.rowKey(item);
      rows.push(row);
    }
    if (group !== null) {
      rows.push(group);
    }
    this.chatRows = rows;
  }

  private groupSummary(items: HerdrChatItem[]): string {
    if (items.length === 0) {
      return '';
    }
    const key = items[0].id;
    const known = this.summaries.get(key);
    if (known !== undefined && known.length > 0) {
      return known;
    }
    const names: string[] = [];
    for (const item of items) {
      if (item.tool !== null && names.length < 3) {
        names.push(item.tool.name);
      }
    }
    let label = String(items.length) + ' step' + (items.length === 1 ? '' : 's');
    if (names.length > 0) {
      label += ' · ' + names.join(', ');
    }
    return label;
  }

  private toggleStep(key: string): void {
    if (this.expandedSteps.indexOf(key) >= 0) {
      this.expandedSteps = this.expandedSteps.filter((k: string): boolean => k !== key);
    } else {
      this.expandedSteps = this.expandedSteps.concat([key]);
    }
  }

  /** Asks the computer's tool model for summaries of the steps that lack
   *  one, a page at a time. */
  private fetchSummaries(): void {
    const chat = this.chat();
    const agents = this.app.agents;
    if (chat === null || agents === null || this.summariesBusy) {
      return;
    }
    if (chat.phase !== 'ready' || chat.session === null || chat.items.length === 0) {
      return;
    }
    if (this.summariesTick === chat.appendTick) {
      return;
    }
    const groups: J[] = [];
    let run: HerdrChatItem[] = [];
    const flush = (): void => {
      if (run.length === 0) {
        return;
      }
      if (this.summaries.has(run[0].id)) {
        run = [];
        return;
      }
      const tools: J[] = [];
      for (const item of run) {
        if (item.tool !== null) {
          const entry = new Map<string, J>();
          entry.set('id', J.vStr(item.tool.id));
          entry.set('name', J.vStr(item.tool.name));
          if (item.tool.summary !== null) {
            entry.set('summary', J.vStr(item.tool.summary));
          }
          const arg = this.toolPrimaryArg(item.tool);
          if (arg !== null) {
            entry.set('arg', J.vStr(arg));
          }
          entry.set('is_error', J.vBool(item.tool.isError));
          tools.push(J.vObj(entry));
        }
      }
      const group = new Map<string, J>();
      group.set('segment_key', J.vStr(run[0].id));
      group.set('first_item_id', J.vStr(run[0].id));
      group.set('tools', J.vArr(tools));
      groups.push(J.vObj(group));
      run = [];
    };
    for (const item of chat.items) {
      if (item.kind === HerdrChatKind.Thinking || item.kind === HerdrChatKind.Tool) {
        run.push(item);
      } else {
        flush();
      }
    }
    flush();
    if (groups.length === 0) {
      this.summariesTick = chat.appendTick;
      return;
    }
    this.summariesBusy = true;
    const capped = groups.slice(0, 20);
    agents.stepSummaries(this.paneId, chat.session as string, capped).then((json) => {
      this.summariesBusy = false;
      this.summariesTick = chat.appendTick;
      const map = json === null ? null : json.get('summaries');
      const fields = map === null ? null : map.asObject();
      if (fields !== null && fields.size > 0) {
        const next = new Map<string, string>(this.summaries);
        fields.forEach((value: J, key: string) => {
          const text = value.asString();
          if (text !== null && text.length > 0) {
            next.set(key, text);
          }
        });
        this.summaries = next;
        this.tick = this.app.tick;
      }
    }).catch((e: Error) => {
      this.summariesBusy = false;
    });
  }

  /** The tool's primary argument, for the summary request. */
  private toolPrimaryArg(tool: HerdrChatTool): string | null {
    const input = tool.input;
    if (input === null || !input.isObj()) {
      return null;
    }
    const keys: string[] = tool.name === 'Bash' ? ['command'] :
      tool.name === 'WebFetch' ? ['url'] : tool.name === 'WebSearch' ? ['query'] :
      tool.name === 'Grep' || tool.name === 'Glob' ? ['pattern'] : ['file_path'];
    for (const key of keys) {
      const value = input.str(key);
      if (value !== null && value.length > 0) {
        return value.length > 120 ? value.substring(0, 120) + '…' : value;
      }
    }
    return null;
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

  /** The pane's pending scheduled send, for the strip over the composer. */
  private fetchSched(): void {
    const agents = this.app.agents;
    if (agents === null || this.schedBusy) {
      return;
    }
    this.schedBusy = true;
    agents.scheduledSend(this.paneId).then((send) => {
      this.schedBusy = false;
      this.sched = send !== null && send.isObj() ? send : null;
    }).catch((e: Error) => {
      this.schedBusy = false;
    });
  }

  private schedTime(ms: number): string {
    const d = new Date(ms);
    const pad = (n: number): string => n < 10 ? '0' + String(n) : String(n);
    return String(d.getMonth() + 1) + '/' + String(d.getDate()) + ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes());
  }

  private schedPreset(minutes: number): void {
    this.schedAt = Date.now() + minutes * 60000;
  }

  private pickSchedTime(): void {
    const selected = new Date(this.schedAt > 0 ? this.schedAt : Date.now() + 3600000);
    DatePickerDialog.show({
      start: new Date(),
      end: new Date(Date.now() + 30 * 86400000),
      selected: selected,
      onDateAccept: (value: Date) => {
        const picked = new Date(value.getFullYear(), value.getMonth(), value.getDate(),
          selected.getHours(), selected.getMinutes());
        TimePickerDialog.show({
          selected: picked,
          onAccept: (time: TimePickerResult) => {
            let next = new Date(picked.getFullYear(), picked.getMonth(), picked.getDate(),
              time.hour, time.minute);
            if (next.getTime() < Date.now()) {
              next = new Date(Date.now() + 60000);
            }
            this.schedAt = next.getTime();
          }
        });
      }
    });
  }

  /** Schedules the composer's draft to go in at `at`. */
  private saveSched(): void {
    const agents = this.app.agents;
    const text = this.draft.trim();
    if (agents === null || text.length === 0 || this.schedAt <= Date.now()) {
      this.schedNote = text.length === 0 ? 'Write the message first.' : 'Pick a later time.';
      return;
    }
    this.schedNote = '';
    const at = this.schedAt;
    agents.setScheduledSend(this.paneId, text, at).then(() => {
      this.schedOpen = false;
      this.draft = '';
      Reminders.schedulePaneSend(this.paneId, this.title(), text, at).catch((e: Error) => {
      });
      this.fetchSched();
    }).catch((e: Error) => {
      this.schedNote = e.message;
    });
  }

  private sendSchedNow(): void {
    const agents = this.app.agents;
    if (agents === null || this.sched === null || this.busy) {
      return;
    }
    const text = this.sched!.str('text') ?? '';
    if (text.length === 0) {
      this.cancelSched();
      return;
    }
    this.busy = true;
    const chat = this.chat();
    const sent = chat === null ? Promise.resolve(true) : chat.send(text, () => {
      this.tick = this.app.tick;
    });
    Promise.all([agents.cancelScheduledSend(this.paneId), sent]).then(() => {
      this.busy = false;
      Reminders.cancelPaneSend(this.paneId).catch((e: Error) => {
      });
      this.fetchSched();
      this.tick = this.app.tick;
    }).catch((e: Error) => {
      this.busy = false;
    });
  }

  private cancelSched(): void {
    const agents = this.app.agents;
    if (agents === null) {
      return;
    }
    agents.cancelScheduledSend(this.paneId).then(() => {
      Reminders.cancelPaneSend(this.paneId).catch((e: Error) => {
      });
      this.fetchSched();
    }).catch((e: Error) => {
    });
  }

  /** Schedules the pane's agent to wake at `at`, with a prompt when given. */
  private saveResume(at: number): void {
    const agents = this.app.agents;
    if (agents === null || at <= Date.now()) {
      return;
    }
    this.resumeNote = '';
    agents.scheduleResume(this.paneId, at, null).then(() => {
      this.menuOpen = false;
      Reminders.schedulePaneWake(this.paneId, this.title(), at).catch((e: Error) => {
      });
    }).catch((e: Error) => {
      this.resumeNote = e.message;
    });
  }

  /** The goal the pane's agent keeps, for its chip. */
  private fetchGoal(): void {
    const agents = this.app.agents;
    if (agents === null) {
      return;
    }
    agents.ongoing(this.paneId).then((json) => {
      const map = json === null ? null : json.get('ongoing');
      const detail = map === null ? null : map.get(this.paneId);
      if (detail === null || !detail.isObj()) {
        this.goalText = '';
        this.goalStatus = '';
        return;
      }
      const goal = detail.get('goal');
      const loop = detail.get('loop');
      if (goal !== null && goal.isObj()) {
        this.goalText = goal.str('objective') ?? '';
        this.goalStatus = goal.str('status') ?? 'active';
      } else if (loop !== null && loop.isObj()) {
        this.goalText = 'Loop: ' + (loop.str('prompt') ?? '');
        this.goalStatus = 'loop';
      } else {
        this.goalText = '';
        this.goalStatus = '';
      }
    }).catch((e: Error) => {
    });
  }

  /** The recap written for when the reader comes back. */
  private fetchRecap(): void {
    const agents = this.app.agents;
    if (agents === null) {
      return;
    }
    agents.recap(this.paneId).then((json) => {
      if (json === null || !json.isObj()) {
        return;
      }
      const recaps = json.get('recaps');
      const list = recaps === null ? null : recaps.asArray();
      if (list !== null && list.length > 0) {
        this.recapText = list[list.length - 1].str('text') ?? '';
      }
    }).catch((e: Error) => {
    });
  }

  /** The replies a finished turn suggests, one tap each over the composer. */
  private fetchReplies(): void {
    const chat = this.chat();
    const agents = this.app.agents;
    if (chat === null || agents === null) {
      return;
    }
    let lastReply = '';
    let lastAsk = '';
    for (let i = chat.items.length - 1; i >= 0; i--) {
      const item = chat.items[i];
      if (lastReply.length === 0 && item.kind === HerdrChatKind.Assistant &&
        item.text !== null && item.text.trim().length > 0) {
        lastReply = item.text;
        continue;
      }
      if (lastReply.length > 0 && item.kind === HerdrChatKind.User &&
        item.text !== null && !item.queued) {
        lastAsk = item.text;
        break;
      }
    }
    if (lastReply.length === 0) {
      return;
    }
    const key = chat.rowKey(chat.items[chat.items.length - 1].id);
    if (key === this.repliesKey) {
      return;
    }
    this.repliesKey = key;
    agents.suggestedReplies(lastReply, lastAsk).then((json) => {
      if (json !== null && json.isObj() && (json.bool('made') ?? false) === true) {
        const list = json.arr('replies');
        const out: string[] = [];
        if (list !== null) {
          for (const item of list) {
            const text = item.asString() ?? '';
            if (text.length > 0 && out.length < 3) {
              out.push(text);
            }
          }
        }
        this.replies = out;
        return;
      }
      if (json !== null && json.isObj() && (json.str('reason') ?? '') === 'off') {
        // The computer's suggestions are off: no chips at all.
        this.replies = [];
        return;
      }
      // No tool model (or it failed): read what the message offered.
      this.replies = replyOffers(lastReply, 3);
    }).catch((e: Error) => {
    });
  }

  private openSubagent(tool: HerdrChatTool): void {
    const agents = this.app.agents;
    if (agents === null || this.subBusy) {
      return;
    }
    this.subOpen = true;
    this.subTool = tool.id;
    this.subTitle = tool.summary ?? tool.name;
    this.subBusy = true;
    agents.subagent(this.paneId, tool.id, -1, 60).then((json) => {
      this.subBusy = false;
      const rows: HerdrChatItem[] = [];
      const page = json === null ? null : json.get('page');
      const items = page === null ? null : page.arr('items');
      if (items !== null) {
        for (const item of items) {
          const parsed = HerdrChatItem.parse(item);
          if (parsed !== null) {
            rows.push(parsed);
          }
        }
      }
      const start = page === null ? null : page.num('start');
      this.subBefore = start === null ? -1 : Math.trunc(start);
      this.subItems = rows;
    }).catch((e: Error) => {
      this.subBusy = false;
    });
  }

  /** Earlier pages of the open subagent's transcript. */
  private subEarlier(): void {
    const agents = this.app.agents;
    if (agents === null || this.subBusy || this.subBefore <= 0) {
      return;
    }
    this.subBusy = true;
    agents.subagent(this.paneId, this.subTool, this.subBefore, 60).then((json) => {
      this.subBusy = false;
      const rows: HerdrChatItem[] = [];
      const page = json === null ? null : json.get('page');
      const items = page === null ? null : page.arr('items');
      if (items !== null) {
        for (const item of items) {
          const parsed = HerdrChatItem.parse(item);
          if (parsed !== null) {
            rows.push(parsed);
          }
        }
      }
      const start = page === null ? null : page.num('start');
      this.subBefore = start === null ? -1 : Math.trunc(start);
      if (rows.length > 0) {
        this.subItems = rows.concat(this.subItems);
      }
    }).catch((e: Error) => {
      this.subBusy = false;
    });
  }

  /** The find bar's match, split into spans: the hits marked. */
  private itemSpans(item: HerdrChatItem): RowSpan[] {
    const out: RowSpan[] = [];
    const text = this.itemText(item);
    const q = this.findQuery.trim().toLowerCase();
    if (q.length === 0) {
      const all = new RowSpan();
      all.text = text;
      out.push(all);
      return out;
    }
    const lower = text.toLowerCase();
    let at = 0;
    let hits = 0;
    while (at < text.length && hits < 200) {
      const found = lower.indexOf(q, at);
      if (found < 0) {
        break;
      }
      if (found > at) {
        const plain = new RowSpan();
        plain.text = text.substring(at, found);
        out.push(plain);
      }
      const hit = new RowSpan();
      hit.text = text.substring(found, found + q.length);
      hit.kind = 'hit';
      out.push(hit);
      at = found + q.length;
      hits++;
    }
    if (at < text.length) {
      const rest = new RowSpan();
      rest.text = text.substring(at);
      out.push(rest);
    }
    return out;
  }

  /** A Bash call's command, for its monospace block. */
  private toolCommand(tool: HerdrChatTool): string | null {
    if (tool.name !== 'Bash' && tool.name !== 'bash') {
      return null;
    }
    const input = tool.input;
    if (input === null || !input.isObj()) {
      return null;
    }
    const command = input.str('command');
    return command !== null && command.length > 0 ? command : null;
  }

  /** An Edit or Write call's change as +/- lines, colored per line. */
  private toolDiff(tool: HerdrChatTool): RowSpan[] | null {
    const input = tool.input;
    if (input === null || !input.isObj()) {
      return null;
    }
    const out: RowSpan[] = [];
    const push = (text: string, kind: string): void => {
      const lines = text.split('\n');
      const cap = Math.min(lines.length, 60);
      for (let i = 0; i < cap; i++) {
        const span = new RowSpan();
        span.text = lines[i].length === 0 ? ' ' : lines[i];
        span.kind = kind;
        out.push(span);
      }
      if (lines.length > cap) {
        const more = new RowSpan();
        more.text = '… ' + String(lines.length - cap) + ' more lines';
        more.kind = 'meta';
        out.push(more);
      }
    };
    const oldString = input.str('old_string');
    const newString = input.str('new_string');
    if (oldString !== null || newString !== null) {
      if (oldString !== null) {
        push(oldString, 'del');
      }
      if (newString !== null) {
        push(newString, 'add');
      }
      return out.length > 0 ? out : null;
    }
    const content = input.str('content');
    if (content !== null && content.length > 0) {
      push(content, 'add');
      return out;
    }
    return null;
  }

  private spanColor(kind: string): string {
    const p = this.p();
    if (kind === 'add') {
      return p.statusDone;
    }
    if (kind === 'del') {
      return p.destructive;
    }
    if (kind === 'meta' || kind === 'hit') {
      return kind === 'hit' ? this.p().primary : p.mutedForeground;
    }
    return p.foreground;
  }

  private isSubagentTool(tool: HerdrChatTool | null): boolean {
    if (tool === null) {
      return false;
    }
    return tool.name === 'Task' || tool.name === 'Agent' || tool.name === 'agent' ||
      tool.name === 'subagent';
  }

  /** The tool's call fields as labeled rows, for the per-tool views:
   *  Read's file, Grep's pattern, WebFetch's url, TodoWrite's list. */
  private toolFields(tool: HerdrChatTool): string[] {
    const input = tool.input;
    if (input === null || !input.isObj()) {
      return [];
    }
    const rows: string[] = [];
    const add = (label: string, key: string): void => {
      const value = input.str(key);
      if (value !== null && value.length > 0) {
        const capped = value.length > 200 ? value.substring(0, 200) + '…' : value;
        rows.push(label + ' ' + capped);
      }
    };
    if (tool.name === 'Read' || tool.name === 'NotebookEdit') {
      add('File', 'file_path');
      add('Notebook', 'notebook_path');
      add('Range', 'offset');
    } else if (tool.name === 'Grep') {
      add('Pattern', 'pattern');
      add('Path', 'path');
    } else if (tool.name === 'Glob') {
      add('Pattern', 'pattern');
      add('Path', 'path');
    } else if (tool.name === 'WebFetch') {
      add('URL', 'url');
      add('Ask', 'prompt');
    } else if (tool.name === 'WebSearch') {
      add('Query', 'query');
    } else if (tool.name === 'Skill') {
      add('Skill', 'skill');
    } else if (tool.name === 'TodoWrite') {
      const todos = input.get('todos');
      const list = todos === null ? null : todos.asArray();
      if (list !== null) {
        for (const todo of list) {
          const content = todo.str('content') ?? '';
          const status = todo.str('status') ?? 'pending';
          if (content.length > 0) {
            rows.push((status === 'completed' ? '✓ ' : status === 'in_progress' ? '▸ ' : '○ ') + content);
          }
        }
      }
    }
    return rows;
  }

  /** The images the item shows under its text: the ones it carries, plus
   *  the screenshots its words mention (HerdrMedia.imagePaths). */
  private itemImages(item: HerdrChatItem): string[] {
    const out: string[] = [];
    const seen = new Set<string>();
    const push = (ref: string): void => {
      if (ref.length === 0 || seen.has(ref)) {
        return;
      }
      seen.add(ref);
      out.push(herdrMediaUrl(ref));
    };
    if (item.kind === HerdrChatKind.User) {
      for (const img of item.images) {
        push(img);
      }
    }
    if (item.kind === HerdrChatKind.User || item.kind === HerdrChatKind.Assistant) {
      for (const p of herdrImagePaths(item.text ?? '')) {
        push(p);
      }
    }
    return out;
  }

  /** A tool result's own images (a screenshot a browser tool took). */
  private toolImages(tool: HerdrChatTool): string[] {
    const out: string[] = [];
    for (const img of tool.resultImages) {
      out.push(herdrMediaUrl(img));
    }
    return out;
  }

@Builder
  ItemBubble(item: HerdrChatItem) {
        Column() {
          if (item.kind === HerdrChatKind.Teammate && (item.from ?? '').length > 0) {
            Text(this.teammateHeader(item))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().primary)
              .width('100%')
              .margin({ bottom: 3 })
          }
          if (item.kind === HerdrChatKind.Notice && (item.command ?? '').length > 0) {
            Text('/' + (item.command ?? ''))
              .fontSize(12)
              .fontColor(this.p().mutedForeground)
              .width('100%')
              .margin({ bottom: 3 })
          }
          if (this.findOpen && this.findQuery.trim().length > 0) {
            Text() {
              ForEach(this.itemSpans(item), (span: RowSpan) => {
                Span(span.text)
                  .fontColor(this.spanColor(span.kind))
                  .backgroundColor(span.kind === 'hit' ? this.p().selection : Color.Transparent)
              }, (span: RowSpan) => span.kind + ':' + span.text)
            }
              .fontSize(14)
              .fontColor(this.textColor(item.kind))
              .width('100%')
          } else {
            Text(this.itemText(item))
              .fontSize(14)
              .fontColor(this.textColor(item.kind))
              .width('100%')
          }
          if (this.itemImages(item).length > 0) {
            Row({ space: 6 }) {
              ForEach(this.itemImages(item), (url: string) => {
                RemoteImage({ url: url, maxHeight: 160, maxWidth: 220, radius: 10,
                  onOpen: (u: string) => {
                    this.app.openLightbox(u);
                  } })
              }, (url: string) => url)
            }
            .width('100%')
            .margin({ top: 6 })
          }
          if (item.tool !== null && this.toolCommand(item.tool) !== null) {
            Text(this.toolCommand(item.tool) ?? '')
              .fontSize(11)
              .fontColor(this.p().foreground2)
              .width('100%')
              .maxLines(8)
              .margin({ top: 6 })
              .padding(7)
              .backgroundColor(this.p().codeBlock)
              .borderRadius(8)
          }
          if (item.tool !== null && this.toolFields(item.tool).length > 0) {
            Column() {
              ForEach(this.toolFields(item.tool), (field: string) => {
                Text(field)
                  .fontSize(11)
                  .fontColor(this.p().foreground2)
                  .width('100%')
                  .padding({ top: 1, bottom: 1 })
              }, (field: string) => field)
            }
            .width('100%')
            .margin({ top: 6 })
            .padding(7)
            .backgroundColor(this.p().codeBlock)
            .borderRadius(8)
          }
          if (item.tool !== null && this.toolDiff(item.tool) !== null) {
            Text() {
              ForEach(this.toolDiff(item.tool) ?? [], (span: RowSpan) => {
                Span(span.text + '\n')
                  .fontColor(this.spanColor(span.kind))
              }, (span: RowSpan) => span.kind + ':' + span.text)
            }
              .fontSize(11)
              .width('100%')
              .margin({ top: 6 })
              .padding(7)
              .backgroundColor(this.p().codeBlock)
              .borderRadius(8)
          }
          if (item.tool !== null && this.toolImages(item.tool).length > 0) {
            Row({ space: 6 }) {
              ForEach(this.toolImages(item.tool), (url: string) => {
                RemoteImage({ url: url, maxHeight: 150, maxWidth: 200, radius: 10,
                  onOpen: (u: string) => {
                    this.app.openLightbox(u);
                  } })
              }, (url: string) => url)
            }
            .width('100%')
            .margin({ top: 6 })
          }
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
                if (this.isSubagentTool(item.tool)) {
                  Text(this.subBusy && this.subTool === item.tool.id ? 'Reading…' : 'View subagent')
                    .fontSize(12)
                    .fontColor(this.p().primary)
                    .margin({ top: 6 })
                    .onClick(() => {
                      this.openSubagent(item.tool as HerdrChatTool);
                    })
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
        Button('···')
          .fontSize(15)
          .fontColor(this.p().foreground)
          .backgroundColor(this.p().secondary)
          .height(32)
          .borderRadius(16)
          .padding({ left: 10, right: 10 })
          .onClick(() => {
            this.menuOpen = true;
            this.resumeNote = '';
          })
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
          Button('Changes')
            .fontSize(12)
            .fontColor(this.dockMode === 'changed-files' ? this.p().primaryForeground : this.p().foreground)
            .backgroundColor(this.dockMode === 'changed-files' ? this.p().primary : this.p().secondary)
            .height(28)
            .borderRadius(14)
            .padding({ left: 12, right: 12 })
            .onClick(() => {
              this.dockMode = 'changed-files';
            })
          Button('Git')
            .fontSize(12)
            .fontColor(this.dockMode === 'changes' ? this.p().primaryForeground : this.p().foreground)
            .backgroundColor(this.dockMode === 'changes' ? this.p().primary : this.p().secondary)
            .height(28)
            .borderRadius(14)
            .padding({ left: 12, right: 12 })
            .onClick(() => {
              this.dockMode = 'changes';
            })
          Button('Outputs')
            .fontSize(12)
            .fontColor(this.dockMode === 'outputs' ? this.p().primaryForeground : this.p().foreground)
            .backgroundColor(this.dockMode === 'outputs' ? this.p().primary : this.p().secondary)
            .height(28)
            .borderRadius(14)
            .padding({ left: 12, right: 12 })
            .onClick(() => {
              this.dockMode = 'outputs';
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
        AgentDockView({ paneId: this.paneId, mode: this.dockMode === 'terminal' ? 'terminal' : this.dockMode === 'changes' ? 'changes' : this.dockMode === 'changed-files' ? 'changed-files' : this.dockMode === 'outputs' ? 'outputs' : 'files' })
          .width('100%')
          .layoutWeight(1)
      } else {
        Column() {
        if (this.goalText.length > 0) {
          Row() {
            Text('Goal')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().statusWaiting)
            Text(this.goalStatus)
              .fontSize(11)
              .fontColor(this.p().mutedForeground)
              .margin({ left: 6 })
            Text(this.goalText)
              .fontSize(12)
              .fontColor(this.p().foreground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ left: 8 })
              .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 6 })
        }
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
            if (this.recapText.length > 0) {
              ListItem() {
                Column() {
                  Row() {
                    Text('Recap')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.p().statusDone)
                      .layoutWeight(1)
                    Text(this.recapOpen ? 'Hide' : 'Show')
                      .fontSize(12)
                      .fontColor(this.p().primary)
                      .onClick(() => {
                        this.recapOpen = !this.recapOpen;
                      })
                  }
                  .width('100%')
                  if (this.recapOpen) {
                    Text(this.recapText)
                      .fontSize(12)
                      .lineHeight(17)
                      .fontColor(this.p().foreground)
                      .width('100%')
                      .margin({ top: 6 })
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

            ForEach(this.chatRows, (row: PaneRow) => {
              ListItem() {
                if (row.isGroup) {
                  Column() {
                    Row() {
                      Text(this.groupSummary(row.items))
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.p().mutedForeground)
                        .layoutWeight(1)
                      Text(this.expandedSteps.indexOf(row.key) >= 0 ? 'Hide' : 'Show')
                        .fontSize(12)
                        .fontColor(this.p().primary)
                        .onClick(() => {
                          this.toggleStep(row.key);
                        })
                    }
                    .width('100%')
                    .padding({ top: 4, bottom: 4 })
                    if (this.expandedSteps.indexOf(row.key) >= 0) {
                      Column() {
                        ForEach(row.items, (item: HerdrChatItem) => {
                          Column() {
                            this.ItemBubble(item)
                          }
                          .width('100%')
                          .alignItems(this.rowAlignment(item.kind))
                          .padding({ top: 3, bottom: 3 })
                        }, (item: HerdrChatItem) => this.rowKey(item) + ':g')
                      }
                      .width('100%')
                      .margin({ top: 2 })
                    }
                  }
                  .width('100%')
                  .padding({ top: 4, bottom: 4 })
                } else {
                  this.ItemBubble(row.item as HerdrChatItem)
                }
              }
            }, (row: PaneRow) => row.key + ':' + String(row.items.length))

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
              Button('Fork from here instead')
                .fontSize(12)
                .fontColor(this.p().primary)
                .backgroundColor(Color.Transparent)
                .height(30)
                .onClick(() => {
                  this.forkHere();
                })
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

          // The pane's menu: its schedule and its agent's wake-up.
          if (this.menuOpen) {
            Column({ space: 4 }) {
              Text('This chat')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().foreground)
                .margin({ bottom: 6 })
              Button('Schedule send…')
                .fontSize(12)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .height(34)
                .width('100%')
                .onClick(() => {
                  this.menuOpen = false;
                  this.schedOpen = true;
                  this.schedAt = 0;
                  this.schedNote = '';
                })
              Text('Wake the agent')
                .fontSize(11)
                .fontColor(this.p().mutedForeground)
                .margin({ top: 6 })
              Row({ space: 6 }) {
                Button('In 1h')
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().secondary)
                  .height(32)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.saveResume(Date.now() + 3600000);
                  })
                Button('In 12h')
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().secondary)
                  .height(32)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.saveResume(Date.now() + 12 * 3600000);
                  })
                Button('Tomorrow')
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().secondary)
                  .height(32)
                  .layoutWeight(1)
                  .onClick(() => {
                    const tomorrow = new Date();
                    tomorrow.setDate(tomorrow.getDate() + 1);
                    tomorrow.setHours(9, 0, 0, 0);
                    this.saveResume(tomorrow.getTime());
                  })
              }
              .width('100%')
              Button('Cancel the wake-up')
                .fontSize(12)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .height(34)
                .width('100%')
                .onClick(() => {
                  const agents = this.app.agents;
                  if (agents === null) {
                    return;
                  }
                  agents.cancelResume(this.paneId).then(() => {
                    this.menuOpen = false;
                    Reminders.cancelPaneWake(this.paneId).catch((e: Error) => {
                    });
                  }).catch((e: Error) => {
                    this.resumeNote = e.message;
                  });
                })
              if (this.resumeNote.length > 0) {
                Text(this.resumeNote)
                  .fontSize(12)
                  .fontColor(this.p().destructive)
                  .width('100%')
              }
              Button('Cancel')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .backgroundColor(Color.Transparent)
                .height(30)
                .width('100%')
                .onClick(() => {
                  this.menuOpen = false;
                })
            }
            .alignItems(HorizontalAlign.Start)
            .width('78%')
            .padding(16)
            .backgroundColor(this.p().popover)
            .borderRadius(18)
            .border({ width: 0.5, color: this.p().border })
            .shadow({ radius: 18, color: '#33000000', offsetY: 6 })
          }

          // Scheduling the composer's draft to go in later.
          if (this.schedOpen) {
            Column({ space: 8 }) {
              Text('Schedule send')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().foreground)
              Text(this.draft.trim().length > 0 ? this.draft.trim() : 'Write the message first, then schedule it.')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row({ space: 6 }) {
                Button('In 30m')
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().secondary)
                  .height(32)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.schedPreset(30);
                  })
                Button('In 1h')
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().secondary)
                  .height(32)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.schedPreset(60);
                  })
              }
              .width('100%')
              Row({ space: 6 }) {
                Button('In 3h')
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().secondary)
                  .height(32)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.schedPreset(180);
                  })
                Button('In 5h')
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().secondary)
                  .height(32)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.schedPreset(300);
                  })
                Button('Pick…')
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().secondary)
                  .height(32)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.pickSchedTime();
                  })
              }
              .width('100%')
              Text(this.schedAt > 0 ? 'Goes in ' + this.schedTime(this.schedAt) : 'No time picked yet.')
                .fontSize(12)
                .fontColor(this.p().foreground2)
                .width('100%')
              if (this.schedNote.length > 0) {
                Text(this.schedNote)
                  .fontSize(12)
                  .fontColor(this.p().destructive)
                  .width('100%')
              }
              Row({ space: 8 }) {
                Button('Schedule')
                  .fontSize(13)
                  .fontColor(this.draft.trim().length > 0 && this.schedAt > Date.now() ?
                    this.p().primaryForeground : this.p().mutedForeground)
                  .backgroundColor(this.draft.trim().length > 0 && this.schedAt > Date.now() ?
                    this.p().primary : this.p().secondary)
                  .height(36)
                  .layoutWeight(1)
                  .enabled(this.draft.trim().length > 0 && this.schedAt > Date.now())
                  .onClick(() => {
                    this.saveSched();
                  })
                Button('Cancel')
                  .fontSize(13)
                  .fontColor(this.p().mutedForeground)
                  .backgroundColor(this.p().secondary)
                  .height(36)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.schedOpen = false;
                  })
              }
              .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .width('82%')
            .padding(16)
            .backgroundColor(this.p().popover)
            .borderRadius(18)
            .border({ width: 0.5, color: this.p().border })
            .shadow({ radius: 18, color: '#33000000', offsetY: 6 })
          }

          // A subagent's transcript (an Agent/Task tool call).
          if (this.subOpen) {
            Column({ space: 8 }) {
              Row() {
                Text('Subagent')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.p().foreground)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text('×')
                  .fontSize(14)
                  .fontColor(this.p().mutedForeground)
                  .padding(6)
                  .onClick(() => {
                    this.subOpen = false;
                    this.subItems = [];
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              Text(this.subTitle)
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Scroll() {
                Column() {
                  if (this.subBusy && this.subItems.length === 0) {
                    Text('Reading the subagent…')
                      .fontSize(12)
                      .fontColor(this.p().mutedForeground)
                      .width('100%')
                      .padding(12)
                  }
                  ForEach(this.subItems, (item: HerdrChatItem) => {
                    Column() {
                      Text(this.itemText(item))
                        .fontSize(12)
                        .fontColor(this.textColor(item.kind))
                    }
                    .width('100%')
                    .alignItems(this.rowAlignment(item.kind))
                    .padding({ top: 3, bottom: 3 })
                  }, (item: HerdrChatItem) => item.id + ':' + this.itemText(item).length)
                  if (this.subBefore > 0) {
                    Button('Earlier…')
                      .fontSize(12)
                      .fontColor(this.p().primary)
                      .backgroundColor(this.p().secondary)
                      .height(30)
                      .borderRadius(15)
                      .margin({ top: 6 })
                      .onClick(() => {
                        this.subEarlier();
                      })
                  }
                }
                .width('100%')
              }
              .layoutWeight(1)
              .scrollBar(BarState.Auto)
            }
            .alignItems(HorizontalAlign.Start)
            .width('88%')
            .height('62%')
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

      if (this.sched !== null) {
        Row() {
          Text('⏰ ' + this.schedTime(this.sched!.num('at') ?? 0) + ' · ' +
            (this.sched!.str('text') ?? ''))
            .fontSize(11)
            .fontColor(this.p().foreground2)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text('Send now')
            .fontSize(11)
            .fontColor(this.p().primary)
            .margin({ left: 8 })
            .onClick(() => {
              this.sendSchedNow();
            })
          Text('Cancel')
            .fontSize(11)
            .fontColor(this.p().destructive)
            .margin({ left: 8 })
            .onClick(() => {
              this.cancelSched();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 16, right: 16, top: 6, bottom: 2 })
      }

      if (this.replies.length > 0 && !this.needsInput()) {
        Row({ space: 6 }) {
          ForEach(this.replies, (reply: string) => {
            Button(reply)
              .fontSize(12)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(30)
              .borderRadius(15)
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                const chat = this.chat();
                if (chat === null || this.busy) {
                  return;
                }
                this.busy = true;
                chat.send(reply, () => {
                  this.tick = this.app.tick;
                }).then((ok: boolean) => {
                  this.busy = false;
                  if (ok) {
                    this.replies = [];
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
                });
              })
          }, (reply: string) => reply)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 4 })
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
