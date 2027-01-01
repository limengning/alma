import { AppModel } from '../core/AppModel';
import { HerdrModel } from '../core/herdr/HerdrModel';
import { J } from '../core/Json';
import { Palette, Theme } from './Theme';

class BoardRow {
  id: string = '';
  name: string = '';
  todo: number = 0;
  doing: number = 0;
  review: number = 0;
  done: number = 0;
  needsYou: number = 0;
  agent: string = '';
}

class CardRow {
  id: string = '';
  boardId: string = '';
  title: string = '';
  body: string = '';
  column: string = 'todo';
  order: number = 0;
  agent: string = '';
  model: string = '';
  lastReply: string = '';
  error: string = '';
  chatStatus: string = '';
  chatPaneId: string = '';
  needsYou: boolean = false;
}

const BOARD_COLUMNS: string[] = ['todo', 'doing', 'review', 'done'];
const BOARD_COLUMN_TITLES: string[] = ['To do', 'In progress', 'Review', 'Done'];

function columnTitle(raw: string): string {
  const i = BOARD_COLUMNS.indexOf(raw);
  return i >= 0 ? BOARD_COLUMN_TITLES[i] : raw;
}

@Component
export struct BoardsView {
  private app: AppModel = AppModel.shared();
  private listener: () => void = () => {};
  @State tick: number = 0;
  @State boards: BoardRow[] = [];
  @State boardId: string = '';
  @State boardName: string = '';
  @State boardAgent: string = '';
  @State boardParallel: number = 1;
  @State boardCwd: string = '';
  @State cards: CardRow[] = [];
  @State column: string = 'todo';
  @State busy: boolean = false;
  @State note: string = '';
  @State createOpen: boolean = false;
  @State newName: string = '';
  @State newAgent: string = '';
  @State newAgents: string[] = [];
  @State newCwd: string = '';
  @State cardOpen: CardRow | null = null;
  @State cardSendText: string = '';
  @State addOpen: boolean = false;
  @State addTitle: string = '';
  @State addBody: string = '';
  @State addColumn: string = 'todo';

  aboutToAppear(): void {
    this.listener = () => {
      this.tick = this.app.tick;
      if (this.boardId.length > 0) {
        this.loadBoard(this.boardId);
      }
    };
    this.app.addListener('boards-view', this.listener);
    this.refresh();
  }

  aboutToDisappear(): void {
    this.app.removeListener('boards-view');
  }

  private agents(): HerdrModel | null {
    return this.app.agents;
  }

  private p(): Palette {
    return Theme.palette(this.tick >= 0 && this.app.darkTheme());
  }

  private refresh(): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    this.busy = true;
    agents.boards().then((json) => {
      this.busy = false;
      const rows: BoardRow[] = [];
      const list = json === null ? null : json.arr('boards');
      if (list !== null) {
        for (const b of list) {
          const id = b.str('id');
          if (id === null || id.length === 0) {
            continue;
          }
          const row = new BoardRow();
          row.id = id;
          row.name = b.str('name') ?? id;
          const counts = b.get('counts');
          row.todo = counts === null ? 0 : counts.num('todo') ?? 0;
          row.doing = counts === null ? 0 : counts.num('doing') ?? 0;
          row.review = counts === null ? 0 : counts.num('review') ?? 0;
          row.done = counts === null ? 0 : counts.num('done') ?? 0;
          row.needsYou = counts === null ? 0 : counts.num('needsYou') ?? 0;
          row.agent = b.str('agent') ?? '';
          rows.push(row);
        }
      }
      this.boards = rows;
    }).catch((e: Error) => {
      this.busy = false;
      this.note = e.message;
    });
  }

  private countsLine(row: BoardRow): string {
    const parts: string[] = [];
    if (row.doing > 0) {
      parts.push(String(row.doing) + ' in progress');
    }
    if (row.review > 0) {
      parts.push(String(row.review) + ' to review');
    }
    if (row.todo > 0) {
      parts.push(String(row.todo) + ' to do');
    }
    if (row.done > 0) {
      parts.push(String(row.done) + ' done');
    }
    return parts.length > 0 ? parts.join(' · ') : 'No cards';
  }

  private openBoard(id: string): void {
    this.boardId = id;
    this.cards = [];
    this.column = 'todo';
    this.note = '';
    this.loadBoard(id);
  }

  private loadBoard(id: string): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    agents.board(id).then((json) => {
      const board = json === null ? null : json.get('board');
      if (board !== null && board.isObj()) {
        this.boardName = board.str('name') ?? id;
        this.boardAgent = board.str('agent') ?? '';
        this.boardParallel = board.num('parallel') ?? 1;
        this.boardCwd = board.str('cwd') ?? '';
      }
      const rows: CardRow[] = [];
      const list = json === null ? null : json.arr('cards');
      if (list !== null) {
        for (const c of list) {
          const card = this.parseCard(c, id);
          if (card !== null) {
            rows.push(card);
          }
        }
      }
      rows.sort((a: CardRow, b: CardRow): number => a.order - b.order);
      this.cards = rows;
    }).catch((e: Error) => {
      this.note = e.message;
    });
  }

  private parseCard(c: J, boardId: string): CardRow | null {
    const id = c.str('id');
    if (id === null || id.length === 0) {
      return null;
    }
    const row = new CardRow();
    row.id = id;
    row.boardId = c.str('boardId') ?? boardId;
    row.title = c.str('title') ?? '';
    row.body = c.str('body') ?? '';
    row.column = c.str('column') ?? 'todo';
    row.order = c.num('order') ?? 0;
    row.agent = c.str('agent') ?? '';
    row.model = c.str('model') ?? '';
    row.lastReply = c.str('lastReply') ?? '';
    row.error = c.str('error') ?? '';
    const chat = c.get('chat');
    if (chat !== null && chat.isObj()) {
      row.chatStatus = chat.str('status') ?? '';
      row.chatPaneId = chat.str('paneId') ?? '';
    }
    row.needsYou = c.bool('needsYou') ?? false;
    return row;
  }

  private cardsIn(column: string): CardRow[] {
    return this.cards.filter((c: CardRow): boolean => c.column === column);
  }

  private runCard(card: CardRow): void {
    const agents = this.agents();
    if (agents === null || this.busy) {
      return;
    }
    this.busy = true;
    agents.runCard(card.id).then(() => {
      this.busy = false;
      this.loadBoard(this.boardId);
    }).catch((e: Error) => {
      this.busy = false;
      this.note = e.message;
    });
  }

  private sendCard(card: CardRow, text: string): void {
    const agents = this.agents();
    if (agents === null || this.busy || text.trim().length === 0) {
      return;
    }
    this.busy = true;
    agents.sendCard(card.id, text.trim()).then(() => {
      this.busy = false;
      this.cardSendText = '';
      this.loadBoard(this.boardId);
    }).catch((e: Error) => {
      this.busy = false;
      this.note = e.message;
    });
  }

  private moveCard(card: CardRow, to: string): void {
    const agents = this.agents();
    if (agents === null || to === card.column) {
      return;
    }
    const fields = new Map<string, J>();
    fields.set('column', J.vStr(to));
    agents.patchCard(card.id, J.vObj(fields)).then(() => {
      this.loadBoard(this.boardId);
    }).catch((e: Error) => {
      this.note = e.message;
    });
  }

  private deleteCard(card: CardRow): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    agents.deleteCard(card.id).then(() => {
      this.cardOpen = null;
      this.loadBoard(this.boardId);
    }).catch((e: Error) => {
      this.note = e.message;
    });
  }

  private addCard(): void {
    const agents = this.agents();
    const title = this.addTitle.trim();
    if (agents === null || title.length === 0 || this.boardId.length === 0) {
      return;
    }
    const fields = new Map<string, J>();
    fields.set('title', J.vStr(title));
    fields.set('body', J.vStr(this.addBody.trim()));
    fields.set('column', J.vStr(this.addColumn));
    agents.addCard(this.boardId, J.vObj(fields)).then(() => {
      this.addOpen = false;
      this.addTitle = '';
      this.addBody = '';
      this.loadBoard(this.boardId);
    }).catch((e: Error) => {
      this.note = e.message;
    });
  }

  private gather(): void {
    const agents = this.agents();
    if (agents === null || this.busy || this.boardId.length === 0) {
      return;
    }
    this.busy = true;
    agents.gatherBoard(this.boardId).then((json) => {
      this.busy = false;
      const error = json === null ? null : json.get('error');
      if (error !== null && error.isObj()) {
        this.note = error.str('message') ?? "Couldn't sync from agents";
      }
      this.loadBoard(this.boardId);
    }).catch((e: Error) => {
      this.busy = false;
      this.note = e.message;
    });
  }

  private createBoard(): void {
    const agents = this.agents();
    const name = this.newName.trim();
    if (agents === null || name.length === 0 || this.busy) {
      return;
    }
    this.busy = true;
    const fields = new Map<string, J>();
    fields.set('name', J.vStr(name));
    if (this.newAgent.length > 0) {
      fields.set('agent', J.vStr(this.newAgent));
    }
    const cwd = this.newCwd.trim();
    if (cwd.length > 0) {
      fields.set('cwd', J.vStr(cwd));
    }
    agents.newBoard(J.vObj(fields)).then((json) => {
      this.busy = false;
      const board = json === null ? null : json.get('board');
      const id = board === null ? null : board.str('id');
      this.createOpen = false;
      this.newName = '';
      this.newCwd = '';
      this.refresh();
      if (id !== null && id.length > 0) {
        this.openBoard(id);
      }
    }).catch((e: Error) => {
      this.busy = false;
      this.note = e.message;
    });
  }

  private fetchAgents(): void {
    const agents = this.agents();
    if (agents === null || this.newAgents.length > 0) {
      return;
    }
    agents.agentsInstalled().then((json) => {
      const out: string[] = [];
      const list = json === null ? null : json.arr('installed');
      if (list !== null) {
        for (const item of list) {
          const text = item.asString();
          if (text !== null) {
            out.push(text);
          }
        }
      }
      this.newAgents = out;
      if (this.newAgent.length === 0 && out.length > 0) {
        this.newAgent = out[0];
      }
    }).catch((e: Error) => {
    });
  }

  private deleteBoard(): void {
    const agents = this.agents();
    if (agents === null || this.boardId.length === 0 || this.busy) {
      return;
    }
    this.busy = true;
    agents.deleteBoard(this.boardId).then(() => {
      this.busy = false;
      this.boardId = '';
      this.refresh();
    }).catch((e: Error) => {
      this.busy = false;
      this.note = e.message;
    });
  }

  @Builder
  BoardList() {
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
            this.app.closeBoards();
          })
        Text('Boards')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().foreground)
          .layoutWeight(1)
        Button('＋ New')
          .fontSize(12)
          .fontColor(this.p().primaryForeground)
          .backgroundColor(this.p().primary)
          .height(32)
          .padding({ left: 10, right: 10 })
          .onClick(() => {
            this.fetchAgents();
            this.createOpen = true;
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      if (this.note.length > 0) {
        Text(this.note)
          .fontSize(12)
          .fontColor(this.p().destructive)
          .width('100%')
          .padding({ left: 16, bottom: 6 })
      }
      Scroll() {
        Column() {
          ForEach(this.boards, (row: BoardRow) => {
            Row() {
              Column({ space: 2 }) {
                Text(row.name)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.p().foreground)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(this.countsLine(row))
                  .fontSize(12)
                  .fontColor(this.p().mutedForeground)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              if (row.needsYou > 0) {
                Text('needs you · ' + String(row.needsYou))
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.p().primaryForeground)
                  .backgroundColor(this.p().primary)
                  .borderRadius(9)
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              }
              Text('›')
                .fontSize(16)
                .fontColor(this.p().mutedForeground)
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.p().card)
            .borderRadius(14)
            .margin({ left: 16, right: 16, bottom: 8 })
            .onClick(() => {
              this.openBoard(row.id);
            })
          }, (row: BoardRow) => row.id + ':' + this.countsLine(row))
          if (this.boards.length === 0) {
            Text(this.busy ? 'Loading…' : 'No boards yet')
              .fontSize(14)
              .fontColor(this.p().mutedForeground)
              .width('100%')
              .padding(24)
          }
        }
        .width('100%')
        .padding({ bottom: 24 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  CardRowView(card: CardRow) {
    Row() {
      Column({ space: 2 }) {
        Text(card.title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().foreground)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          if (card.chatStatus.length > 0) {
            Text(card.chatStatus)
              .fontSize(10)
              .fontColor(card.chatStatus === 'working' ? this.p().statusWaiting :
                (card.chatStatus === 'blocked' ? this.p().destructive : this.p().statusDone))
          }
          if (card.error.length > 0) {
            Text('error')
              .fontSize(10)
              .fontColor(this.p().destructive)
          }
          if (card.lastReply.length > 0) {
            Text(card.lastReply)
              .fontSize(10)
              .fontColor(this.p().mutedForeground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (card.needsYou) {
        Text('!')
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().primaryForeground)
          .backgroundColor(this.p().primary)
          .width(18)
          .height(18)
          .borderRadius(9)
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .padding(11)
    .backgroundColor(this.p().card)
    .borderRadius(12)
    .margin({ bottom: 6 })
    .onClick(() => {
      this.cardOpen = card;
      this.cardSendText = '';
    })
  }

  @Builder
  BoardDetail() {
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
            this.boardId = '';
            this.refresh();
          })
        Text(this.boardName)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().foreground)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('Sync')
          .fontSize(12)
          .fontColor(this.p().foreground)
          .backgroundColor(this.p().secondary)
          .height(32)
          .padding({ left: 10, right: 10 })
          .onClick(() => {
            this.gather();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 6 })
      Scroll() {
        Row({ space: 8 }) {
          ForEach(BOARD_COLUMNS, (c: string) => {
            Button(columnTitle(c) + ' · ' + String(this.cardsIn(c).length))
              .fontSize(11)
              .fontColor(this.column === c ? this.p().primaryForeground : this.p().foreground)
              .backgroundColor(this.column === c ? this.p().primary : this.p().secondary)
              .height(28)
              .padding({ left: 8, right: 8 })
              .onClick(() => {
                this.column = c;
              })
          }, (c: string) => c)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 8 })
      }
      .scrollBar(BarState.Off)
      if (this.note.length > 0) {
        Text(this.note)
          .fontSize(12)
          .fontColor(this.p().destructive)
          .width('100%')
          .padding({ left: 16, bottom: 6 })
      }
      List() {
        ForEach(this.cardsIn(this.column), (card: CardRow) => {
          ListItem() {
            this.CardRowView(card)
          }
        }, (card: CardRow) => card.id + ':' + card.column + ':' + card.chatStatus + ':' + card.lastReply)
        ListItem() {
          Button('＋ Add card')
            .fontSize(12)
            .fontColor(this.p().mutedForeground)
            .backgroundColor(this.p().secondary)
            .height(36)
            .width('calc(100% - 0px)')
            .onClick(() => {
              this.addColumn = this.column;
              this.addTitle = '';
              this.addBody = '';
              this.addOpen = true;
            })
            .margin({ bottom: 16 })
        }
      }
      .layoutWeight(1)
      .padding({ left: 16, right: 16 })
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      if (this.boardId.length === 0) {
        this.BoardList()
      } else {
        this.BoardDetail()
      }

      // The open card: its words, the chat's reply, and what the card can do.
      if (this.cardOpen !== null) {
        Column({ space: 8 }) {
          Text(this.cardOpen.title)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
            .width('100%')
          if (this.cardOpen.body.length > 0) {
            Text(this.cardOpen.body)
              .fontSize(12)
              .fontColor(this.p().foreground2)
              .width('100%')
              .constraintSize({ maxHeight: 110 })
          }
          if (this.cardOpen.error.length > 0) {
            Text(this.cardOpen.error)
              .fontSize(12)
              .fontColor(this.p().destructive)
              .width('100%')
          }
          Row({ space: 6 }) {
            ForEach(BOARD_COLUMNS, (c: string) => {
              Button(columnTitle(c))
                .fontSize(10)
                .fontColor(this.cardOpen!.column === c ? this.p().primaryForeground : this.p().foreground)
                .backgroundColor(this.cardOpen!.column === c ? this.p().primary : this.p().secondary)
                .height(26)
                .layoutWeight(1)
                .onClick(() => {
                  const card = this.cardOpen;
                  if (card !== null) {
                    this.moveCard(card, c);
                  }
                })
            }, (c: string) => c)
          }
          .width('100%')
          Row({ space: 8 }) {
            Button(this.busy ? 'Working…' : 'Run')
              .fontSize(12)
              .fontColor(this.busy ? this.p().mutedForeground : this.p().primaryForeground)
              .backgroundColor(this.busy ? this.p().secondary : this.p().primary)
              .height(34)
              .layoutWeight(1)
              .enabled(!this.busy)
              .onClick(() => {
                const card = this.cardOpen;
                if (card !== null) {
                  this.runCard(card);
                }
              })
            if (this.cardOpen !== null && this.cardOpen.chatPaneId.length > 0) {
              Button('Open chat')
                .fontSize(12)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .height(34)
                .layoutWeight(1)
                .onClick(() => {
                  const open = this.cardOpen;
                  if (open === null) {
                    return;
                  }
                  const paneId = open.chatPaneId;
                  this.cardOpen = null;
                  this.app.openAgentPane(paneId);
                })
            }
          }
          .width('100%')
          Row({ space: 6 }) {
            TextInput({ text: this.cardSendText, placeholder: 'Send a message to its chat…' })
              .fontSize(12)
              .fontColor(this.p().foreground)
              .placeholderColor(this.p().mutedForeground)
              .backgroundColor(this.p().composer)
              .borderRadius(10)
              .height(34)
              .layoutWeight(1)
              .onChange((value: string) => {
                this.cardSendText = value;
              })
            Button('Send')
              .fontSize(12)
              .fontColor(this.cardSendText.trim().length > 0 && !this.busy ?
                this.p().primaryForeground : this.p().mutedForeground)
              .backgroundColor(this.cardSendText.trim().length > 0 && !this.busy ?
                this.p().primary : this.p().secondary)
              .height(34)
              .enabled(this.cardSendText.trim().length > 0 && !this.busy)
              .onClick(() => {
                const card = this.cardOpen;
                if (card !== null) {
                  this.sendCard(card, this.cardSendText);
                }
              })
          }
          .width('100%')
          Button('Delete card')
            .fontSize(12)
            .fontColor(this.p().destructive)
            .backgroundColor(this.p().secondary)
            .height(34)
            .width('100%')
            .onClick(() => {
              const card = this.cardOpen;
              if (card !== null) {
                this.deleteCard(card);
              }
            })
          Button('Close')
            .fontSize(12)
            .fontColor(this.p().mutedForeground)
            .backgroundColor(Color.Transparent)
            .height(30)
            .width('100%')
            .onClick(() => {
              this.cardOpen = null;
            })
        }
        .alignItems(HorizontalAlign.Start)
        .width('82%')
        .padding(16)
        .backgroundColor(this.p().popover)
        .borderRadius(18)
        .border({ width: 0.5, color: this.p().border })
        .shadow({ radius: 18, color: '#33000000', offsetY: 6 })
      }

      // A new card in one of the board's columns.
      if (this.addOpen) {
        Column({ space: 8 }) {
          Text('New card')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
          TextInput({ text: this.addTitle, placeholder: 'Title' })
            .width('100%')
            .height(36)
            .fontSize(13)
            .fontColor(this.p().foreground)
            .placeholderColor(this.p().mutedForeground)
            .backgroundColor(this.p().composer)
            .borderRadius(10)
            .onChange((value: string) => {
              this.addTitle = value;
            })
          TextArea({ text: this.addBody, placeholder: 'What it should do (optional)' })
            .width('100%')
            .fontSize(13)
            .fontColor(this.p().foreground)
            .placeholderColor(this.p().mutedForeground)
            .backgroundColor(this.p().composer)
            .borderRadius(10)
            .constraintSize({ minHeight: 60, maxHeight: 110 })
            .padding(10)
            .onChange((value: string) => {
              this.addBody = value;
            })
          Row({ space: 6 }) {
            ForEach(BOARD_COLUMNS, (c: string) => {
              Button(columnTitle(c))
                .fontSize(10)
                .fontColor(this.addColumn === c ? this.p().primaryForeground : this.p().foreground)
                .backgroundColor(this.addColumn === c ? this.p().primary : this.p().secondary)
                .height(26)
                .layoutWeight(1)
                .onClick(() => {
                  this.addColumn = c;
                })
            }, (c: string) => c)
          }
          .width('100%')
          Row({ space: 8 }) {
            Button('Add')
              .fontSize(13)
              .fontColor(this.addTitle.trim().length > 0 ? this.p().primaryForeground : this.p().mutedForeground)
              .backgroundColor(this.addTitle.trim().length > 0 ? this.p().primary : this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .enabled(this.addTitle.trim().length > 0)
              .onClick(() => {
                this.addCard();
              })
            Button('Cancel')
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .backgroundColor(this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .onClick(() => {
                this.addOpen = false;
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

      // A new board: its name, its agent, where it works.
      if (this.createOpen) {
        Column({ space: 8 }) {
          Text('New board')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
          TextInput({ text: this.newName, placeholder: 'Name' })
            .width('100%')
            .height(36)
            .fontSize(13)
            .fontColor(this.p().foreground)
            .placeholderColor(this.p().mutedForeground)
            .backgroundColor(this.p().composer)
            .borderRadius(10)
            .onChange((value: string) => {
              this.newName = value;
            })
          if (this.newAgents.length > 0) {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.newAgents, (agent: string) => {
                Button(agent)
                  .fontSize(12)
                  .fontColor(this.newAgent === agent ? this.p().primaryForeground : this.p().foreground)
                  .backgroundColor(this.newAgent === agent ? this.p().primary : this.p().secondary)
                  .height(30)
                  .margin({ right: 6, bottom: 6 })
                  .onClick(() => {
                    this.newAgent = agent;
                  })
              }, (agent: string) => agent)
            }
            .width('100%')
          }
          TextInput({ text: this.newCwd, placeholder: 'Working folder (optional)' })
            .width('100%')
            .height(36)
            .fontSize(13)
            .fontColor(this.p().foreground)
            .placeholderColor(this.p().mutedForeground)
            .backgroundColor(this.p().composer)
            .borderRadius(10)
            .onChange((value: string) => {
              this.newCwd = value;
            })
          Row({ space: 8 }) {
            Button('Create')
              .fontSize(13)
              .fontColor(this.newName.trim().length > 0 && !this.busy ?
                this.p().primaryForeground : this.p().mutedForeground)
              .backgroundColor(this.newName.trim().length > 0 && !this.busy ?
                this.p().primary : this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .enabled(this.newName.trim().length > 0 && !this.busy)
              .onClick(() => {
                this.createBoard();
              })
            Button('Cancel')
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .backgroundColor(this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .onClick(() => {
                this.createOpen = false;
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
    }
    .width('100%')
    .height('100%')
  }
}
