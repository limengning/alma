import { AppModel } from '../core/AppModel';
import { HerdrModel } from '../core/herdr/HerdrModel';
import { J } from '../core/Json';
import { Palette, Theme } from './Theme';

class LegionOpRow {
  id: string = '';
  task: string = '';
  lead: string = '';
  state: string = '';
  paused: boolean = false;
  briefing: boolean = false;
  squadName: string = '';
  needsYou: number = 0;
  working: number = 0;
  members: LegionMemberRow[] = [];
  asks: LegionAskRow[] = [];
}

class LegionMemberRow {
  callsign: string = '';
  state: string = '';
  role: string = '';
}

class LegionAskRow {
  id: string = '';
  from: string = '';
  text: string = '';
  options: string[] = [];
  open: boolean = true;
}

class LegionSquadInfo {
  id: string = '';
  name: string = '';
  cwd: string = '';
  members: number = 0;
  activeOp: string = '';
  activeLead: string = '';
}

@Component
export struct LegionHomeView {
  private app: AppModel = AppModel.shared();
  private listener: () => void = () => {};
  @State tick: number = 0;
  @State ops: LegionOpRow[] = [];
  @State squads: LegionSquadInfo[] = [];
  @State loaded: boolean = false;
  @State note: string = '';
  @State deployFor: LegionSquadInfo | null = null;
  @State deployTask: string = '';
  @State deployBusy: boolean = false;
  @State opOpen: LegionOpRow | null = null;
  @State opAnswer: string = '';

  aboutToAppear(): void {
    this.listener = () => {
      this.tick = this.app.tick;
    };
    this.app.addListener('legion-view', this.listener);
    this.refresh();
  }

  aboutToDisappear(): void {
    this.app.removeListener('legion-view');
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
    agents.legionActive().then((json) => {
      const rows: LegionOpRow[] = [];
      const list = json === null ? null : json.arr('ops');
      if (list !== null) {
        for (const v of list) {
          const row = this.parseOp(v);
          if (row !== null) {
            rows.push(row);
          }
        }
      }
      this.ops = rows;
      this.loaded = true;
    }).catch((e: Error) => {
      this.ops = [];
      this.loaded = true;
      this.note = e.message;
    });
    agents.legionSquads().then((json) => {
      const rows: LegionSquadInfo[] = [];
      const list = json === null ? null : json.arr('squads');
      if (list !== null) {
        for (const s of list) {
          const row = new LegionSquadInfo();
          const id = s.str('id');
          if (id === null || id.length === 0) {
            continue;
          }
          row.id = id;
          row.name = s.str('name') ?? id;
          row.cwd = s.str('cwd') ?? '';
          const slots = s.arr('slots');
          if (slots !== null) {
            for (const slot of slots) {
              const unit = slot.str('unitId');
              if (unit !== null && unit.length > 0) {
                row.members++;
              }
            }
          }
          const active = s.get('activeOp');
          if (active !== null && active.isObj()) {
            row.activeOp = active.str('id') ?? '';
            row.activeLead = active.str('lead') ?? '';
          }
          rows.push(row);
        }
      }
      this.squads = rows;
    }).catch((e: Error) => {
      this.squads = [];
    });
  }

  private parseOp(v: J): LegionOpRow | null {
    const op = v.get('op');
    const squad = v.get('squad');
    if (op === null || !op.isObj()) {
      return null;
    }
    const id = op.str('id');
    if (id === null || id.length === 0) {
      return null;
    }
    const row = new LegionOpRow();
    row.id = id;
    row.task = op.str('task') ?? '';
    row.lead = op.str('lead') ?? '';
    row.state = op.str('state') ?? 'active';
    row.paused = op.bool('paused') ?? false;
    row.briefing = (op.str('phase') ?? '') === 'briefing';
    row.squadName = squad === null || !squad.isObj() ? '' : (squad.str('name') ?? '');
    const members = op.arr('members');
    if (members !== null) {
      for (const m of members) {
        const callsign = m.str('callsign');
        if (callsign === null) {
          continue;
        }
        const member = new LegionMemberRow();
        member.callsign = callsign;
        member.state = m.str('state') ?? 'pending';
        member.role = m.str('role') ?? 'eng';
        row.members.push(member);
        if (member.state === 'needs_you') {
          row.needsYou++;
        }
        if (member.state === 'working' || member.state === 'starting') {
          row.working++;
        }
      }
    }
    const asks = op.arr('asks');
    if (asks !== null) {
      for (const a of asks) {
        const askId = a.str('id');
        if (askId === null) {
          continue;
        }
        const ask = new LegionAskRow();
        ask.id = askId;
        ask.from = a.str('from') ?? '?';
        ask.text = a.str('text') ?? '';
        const answeredAt = a.num('answeredAt');
        ask.open = answeredAt === null || answeredAt === 0;
        const options = a.arr('options');
        if (options !== null) {
          for (const o of options) {
            const text = o.asString();
            if (text !== null) {
              ask.options.push(text);
            }
          }
        }
        row.asks.push(ask);
        if (ask.open) {
          row.needsYou++;
        }
      }
    }
    return row;
  }

  private statusOf(op: LegionOpRow): string {
    if (op.paused) {
      return 'Paused';
    }
    if (op.briefing) {
      return 'Briefing';
    }
    if (op.needsYou > 0) {
      return 'needs you · ' + String(op.needsYou);
    }
    return String(op.working) + ' working';
  }

  private squadFolder(s: LegionSquadInfo): string {
    const clean = s.cwd.replace(/\/+$/, '');
    const at = clean.lastIndexOf('/');
    return at >= 0 ? clean.substring(at + 1) : clean;
  }

  /** Opens the operation's commander chat: a herdr pane, or a main thread. */
  private openLead(lead: string): void {
    if (lead.startsWith('herdr:')) {
      this.app.openAgentPane(lead.substring('herdr:'.length));
      return;
    }
    if (lead.startsWith('alma:')) {
      this.app.openThread(lead.substring('alma:'.length));
      return;
    }
  }

  private openOp(op: LegionOpRow): void {
    if (op.lead.length > 0) {
      this.openLead(op.lead);
    }
  }

  private deploy(): void {
    const agents = this.agents();
    const squad = this.deployFor;
    const task = this.deployTask.trim();
    if (agents === null || squad === null || task.length === 0 || this.deployBusy) {
      return;
    }
    this.deployBusy = true;
    agents.legionDeploy(squad.id, task).then((json) => {
      this.deployBusy = false;
      const lead = json === null ? null : json.str('lead');
      this.deployFor = null;
      this.deployTask = '';
      this.refresh();
      if (lead !== null && lead.length > 0) {
        this.openLead(lead);
      }
    }).catch((e: Error) => {
      this.deployBusy = false;
      this.note = e.message;
    });
  }

  private answerAsk(op: LegionOpRow, ask: LegionAskRow, answer: string, dismiss: boolean): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    agents.legionAnswer(op.id, ask.id, answer, dismiss).then(() => {
      this.opAnswer = '';
      this.refresh();
    }).catch((e: Error) => {
      this.note = e.message;
    });
  }

  private pauseOp(op: LegionOpRow, paused: boolean): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    agents.legionPause(op.id, paused).then(() => {
      this.refresh();
    }).catch((e: Error) => {
      this.note = e.message;
    });
  }

  @Builder
  OpRow(op: LegionOpRow) {
    Column({ space: 2 }) {
      Row() {
        Text(op.squadName.length > 0 ? op.squadName : 'Operation')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().foreground)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.statusOf(op))
          .fontSize(11)
          .fontWeight(op.needsYou > 0 ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(op.needsYou > 0 ? this.p().primary : this.p().mutedForeground)
          .maxLines(1)
      }
      .width('100%')
      if (op.task.length > 0) {
        Text(op.task)
          .fontSize(12)
          .fontColor(this.p().mutedForeground)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(14)
    .backgroundColor(this.p().card)
    .borderRadius(14)
    .margin({ left: 16, right: 16, bottom: 8 })
    .onClick(() => {
      this.openOp(op);
    })
  }

  @Builder
  OpSheet(op: LegionOpRow) {
    Column({ space: 8 }) {
      Text(op.squadName.length > 0 ? op.squadName : 'Operation')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.p().foreground)
        .width('100%')
      if (op.task.length > 0) {
        Text(op.task)
          .fontSize(12)
          .fontColor(this.p().foreground2)
          .width('100%')
      }
      ForEach(op.members, (m: LegionMemberRow) => {
        Text(m.callsign + ' · ' + m.state)
          .fontSize(12)
          .fontColor(m.state === 'needs_you' ? this.p().destructive : this.p().mutedForeground)
          .width('100%')
      }, (m: LegionMemberRow) => m.callsign + ':' + m.state)
      ForEach(op.asks, (ask: LegionAskRow) => {
        if (ask.open) {
          Column({ space: 4 }) {
            Text('@' + ask.from)
              .fontSize(11)
              .fontColor(this.p().primary)
            Text(ask.text)
              .fontSize(12)
              .fontColor(this.p().foreground)
              .width('100%')
            if (ask.options.length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(ask.options, (option: string) => {
                  Button(option)
                    .fontSize(11)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(28)
                    .margin({ right: 6, bottom: 4 })
                    .onClick(() => {
                      this.answerAsk(op, ask, option, false);
                    })
                }, (option: string) => option)
              }
              .width('100%')
            } else {
              Row({ space: 6 }) {
                TextInput({ text: this.opAnswer, placeholder: 'Answer…' })
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .placeholderColor(this.p().mutedForeground)
                  .backgroundColor(this.p().composer)
                  .borderRadius(10)
                  .height(32)
                  .layoutWeight(1)
                  .onChange((value: string) => {
                    this.opAnswer = value;
                  })
                Button('Send')
                  .fontSize(11)
                  .fontColor(this.opAnswer.trim().length > 0 ? this.p().primaryForeground : this.p().mutedForeground)
                  .backgroundColor(this.opAnswer.trim().length > 0 ? this.p().primary : this.p().secondary)
                  .height(32)
                  .enabled(this.opAnswer.trim().length > 0)
                  .onClick(() => {
                    this.answerAsk(op, ask, this.opAnswer.trim(), false);
                  })
              }
              .width('100%')
            }
            Button('Skip — answer in the chat')
              .fontSize(10)
              .fontColor(this.p().mutedForeground)
              .backgroundColor(Color.Transparent)
              .height(24)
              .padding(0)
              .onClick(() => {
                this.answerAsk(op, ask, '', true);
              })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(10)
          .backgroundColor(this.p().card)
          .borderRadius(10)
        }
      }, (ask: LegionAskRow) => ask.id + ':' + String(ask.open))
      Row({ space: 8 }) {
        Button(op.paused ? 'Resume' : 'Pause')
          .fontSize(12)
          .fontColor(this.p().foreground)
          .backgroundColor(this.p().secondary)
          .height(34)
          .layoutWeight(1)
          .onClick(() => {
            this.pauseOp(op, !op.paused);
          })
        Button('Open chat')
          .fontSize(12)
          .fontColor(this.p().foreground)
          .backgroundColor(this.p().secondary)
          .height(34)
          .layoutWeight(1)
          .onClick(() => {
            this.openOp(op);
          })
      }
      .width('100%')
      Button('Close')
        .fontSize(12)
        .fontColor(this.p().mutedForeground)
        .backgroundColor(Color.Transparent)
        .height(30)
        .width('100%')
        .onClick(() => {
          this.opOpen = null;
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

  build() {
    Stack() {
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
              this.app.closeLegion();
            })
          Text('Legion')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.p().foreground)
            .layoutWeight(1)
          Button('Reload')
            .fontSize(12)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(32)
            .padding({ left: 10, right: 10 })
            .onClick(() => {
              this.refresh();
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
            if (this.ops.length > 0) {
              Text('In operation')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().mutedForeground)
                .width('100%')
                .padding({ left: 16, top: 4, bottom: 6 })
              ForEach(this.ops, (op: LegionOpRow) => {
                this.OpRow(op)
              }, (op: LegionOpRow) => op.id + ':' + this.statusOf(op))
            }
            if (this.squads.length > 0) {
              Text('Squads')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().mutedForeground)
                .width('100%')
                .padding({ left: 16, top: 8, bottom: 6 })
              ForEach(this.squads, (s: LegionSquadInfo) => {
                Row() {
                  Column({ space: 2 }) {
                    Text(s.name)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.p().foreground)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.squadFolder(s) + ' · ' + String(s.members) + ' members')
                      .fontSize(12)
                      .fontColor(this.p().mutedForeground)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  if (s.activeOp.length > 0) {
                    Text('in operation')
                      .fontSize(10)
                      .fontColor(this.p().mutedForeground)
                  }
                }
                .width('100%')
                .padding(14)
                .backgroundColor(this.p().card)
                .borderRadius(14)
                .margin({ left: 16, right: 16, bottom: 8 })
                .onClick(() => {
                  if (s.activeLead.length > 0) {
                    this.openLead(s.activeLead);
                  } else {
                    this.deployFor = s;
                    this.deployTask = '';
                  }
                })
              }, (s: LegionSquadInfo) => s.id + ':' + String(s.members) + ':' + s.activeOp)
            }
            if (!this.loaded) {
              Text('Loading…')
                .fontSize(14)
                .fontColor(this.p().mutedForeground)
                .width('100%')
                .padding(24)
            } else if (this.ops.length === 0 && this.squads.length === 0) {
              Text('No operations or squads on this computer')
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

      // A squad's new operation: the task, then go.
      if (this.deployFor !== null) {
        Column({ space: 8 }) {
          Text(this.deployFor.name)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
          TextArea({ text: this.deployTask, placeholder: 'What should the squad do?' })
            .width('100%')
            .fontSize(13)
            .fontColor(this.p().foreground)
            .placeholderColor(this.p().mutedForeground)
            .backgroundColor(this.p().composer)
            .borderRadius(10)
            .constraintSize({ minHeight: 84, maxHeight: 140 })
            .padding(10)
            .onChange((value: string) => {
              this.deployTask = value;
            })
          Row({ space: 8 }) {
            Button(this.deployBusy ? 'Deploying…' : 'Go')
              .fontSize(13)
              .fontColor(this.deployTask.trim().length > 0 && !this.deployBusy ?
                this.p().primaryForeground : this.p().mutedForeground)
              .backgroundColor(this.deployTask.trim().length > 0 && !this.deployBusy ?
                this.p().primary : this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .enabled(this.deployTask.trim().length > 0 && !this.deployBusy)
              .onClick(() => {
                this.deploy();
              })
            Button('Cancel')
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .backgroundColor(this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .enabled(!this.deployBusy)
              .onClick(() => {
                this.deployFor = null;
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

      // An operation's members and its open questions.
      if (this.opOpen !== null) {
        this.OpSheet(this.opOpen)
      }
    }
    .width('100%')
    .height('100%')
  }
}
