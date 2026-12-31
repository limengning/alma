import { AppModel } from '../core/AppModel';
import { HerdrModel } from '../core/herdr/HerdrModel';
import {
  HerdrPane,
  HerdrSnapshot,
  HerdrStatus,
  HerdrStatusUtil,
  HerdrTab,
  HerdrWorkspace
} from '../core/herdr/HerdrModels';
import { randomUuid } from '../core/Bytes';
import { J } from '../core/Json';
import { Palette, Theme } from './Theme';

class ArchiveRow {
  id: string = '';
  title: string = '';
  when: number = 0;
}

@Component
export struct AgentsHomeView {
  private app: AppModel = AppModel.shared();
  private listener: () => void = () => {};
  @State tick: number = 0;
  @State query: string = '';
  @State menuTabId: string = '';
  @State menuPaneId: string = '';
  @State menuBusy: boolean = false;
  @State launchOpen: boolean = false;
  @State launchAgents: string[] = [];
  @State launchAgent: string = '';
  @State launchWorkspace: string = '';
  @State launchPrompt: string = '';
  @State launchBusy: boolean = false;
  @State launchNote: string = '';
  @State archivesOpen: boolean = false;
  @State archiveRows: ArchiveRow[] = [];
  @State archivesBusy: boolean = false;

  aboutToAppear(): void {
    this.listener = () => {
      this.tick = this.app.tick;
    };
    this.app.addListener('agents-home', this.listener);
  }

  aboutToDisappear(): void {
    this.app.removeListener('agents-home');
  }

  private p(): Palette {
    return Theme.palette(this.tick >= 0 && this.app.darkTheme());
  }

  private agents(): HerdrModel | null {
    return this.tick >= 0 ? this.app.agents : null;
  }

  private snapshot(): HerdrSnapshot {
    const model = this.agents();
    return model === null ? new HerdrSnapshot() : model.snapshot;
  }

  private statusColor(status: HerdrStatus): string {
    const palette = this.p();
    if (status === HerdrStatus.Blocked) {
      return palette.destructive;
    }
    if (status === HerdrStatus.Working) {
      return palette.statusWaiting;
    }
    if (status === HerdrStatus.Done) {
      return palette.statusDone;
    }
    return palette.mutedForeground;
  }

  private rowTitle(tab: HerdrTab): string {
    return this.snapshot().title(tab);
  }

  private workspaceTitle(workspace: HerdrWorkspace): string {
    return workspace.title();
  }

  private match(text: string): boolean {
    const q = this.query.trim().toLowerCase();
    return q.length === 0 || text.toLowerCase().includes(q);
  }

  private needsYou(): HerdrPane[] {
    return this.snapshot().needsYou().filter((pane: HerdrPane): boolean =>
      this.match(this.snapshot().name(pane)) || this.match(pane.agent ?? ''));
  }

  private workspaces(): HerdrWorkspace[] {
    return this.snapshot().workspaces.filter((workspace: HerdrWorkspace): boolean => {
      const tabs = this.snapshot().tabsForWorkspace(workspace);
      return tabs.some((tab: HerdrTab): boolean => this.match(this.rowTitle(tab)) ||
        this.match(workspace.label));
    });
  }

  private tabsFor(workspace: HerdrWorkspace): HerdrTab[] {
    return this.snapshot().tabsForWorkspace(workspace).filter((tab: HerdrTab): boolean =>
      this.match(this.rowTitle(tab)) || this.match(workspace.label));
  }

  private statusText(tab: HerdrTab): string {
    const snapshot = this.snapshot();
    const panes = snapshot.panesForTab(tab);
    if (panes.some((pane: HerdrPane): boolean => pane.status === HerdrStatus.Blocked)) {
      return HerdrStatusUtil.label(HerdrStatus.Blocked);
    }
    if (panes.some((pane: HerdrPane): boolean => pane.agent !== null && pane.status === HerdrStatus.Working)) {
      return HerdrStatusUtil.label(HerdrStatus.Working);
    }
    if (panes.some((pane: HerdrPane): boolean => pane.agent !== null && pane.status === HerdrStatus.Done)) {
      return HerdrStatusUtil.label(HerdrStatus.Done);
    }
    return HerdrStatusUtil.label(tab.status);
  }

  private statusFor(tab: HerdrTab): HerdrStatus {
    const panes = this.snapshot().panesForTab(tab);
    if (panes.some((pane: HerdrPane): boolean => pane.status === HerdrStatus.Blocked)) {
      return HerdrStatus.Blocked;
    }
    if (panes.some((pane: HerdrPane): boolean => pane.agent !== null && pane.status === HerdrStatus.Working)) {
      return HerdrStatus.Working;
    }
    if (panes.some((pane: HerdrPane): boolean => pane.agent !== null && pane.status === HerdrStatus.Done)) {
      return HerdrStatus.Done;
    }
    return tab.status;
  }

  private lead(tab: HerdrTab): HerdrPane | null {
    return this.snapshot().leadPane(tab);
  }

  private subtitle(tab: HerdrTab): string {
    const snapshot = this.snapshot();
    const pane = snapshot.leadPane(tab);
    const parts: string[] = [];
    if (pane !== null && pane.agent !== null && pane.agent.length > 0) {
      parts.push(pane.agent);
    }
    if (pane !== null && pane.shortCwd().length > 0) {
      parts.push(pane.shortCwd());
    }
    if (parts.length === 0) {
      return this.statusText(tab);
    }
    return parts.join(' · ') + ' · ' + this.statusText(tab);
  }

  private availabilityText(): string {
    const model = this.agents();
    if (model === null) {
      return 'Connecting…';
    }
    if (model.available === false) {
      return 'Herdr isn’t available on this computer.';
    }
    if (!model.online) {
      return model.offlineReason.length > 0 ? model.offlineReason : 'Herdr isn’t running.';
    }
    if (!model.connected) {
      return 'Connecting…';
    }
    return '';
  }

  private closeMenu(): void {
    this.menuTabId = '';
    this.menuPaneId = '';
  }

  private menuAction(work: () => Promise<J | null>): void {
    if (this.menuBusy) {
      return;
    }
    this.menuBusy = true;
    work().then((_json) => {
      this.menuBusy = false;
      this.closeMenu();
    }).catch((e: Error) => {
      this.menuBusy = false;
      this.closeMenu();
    });
  }

  private pinTab(tabId: string, pinned: boolean): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    this.menuAction((): Promise<J | null> => agents.setPins([tabId], pinned));
  }

  private muteTab(tabId: string, muted: boolean): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    this.menuAction((): Promise<J | null> => agents.setMute(null, tabId, muted));
  }

  private sleepTab(paneId: string, sleep: boolean): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    this.menuAction((): Promise<J | null> => sleep ? agents.sleepPane(paneId) : agents.wakePane(paneId));
  }

  private archiveTab(paneId: string): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    this.menuAction((): Promise<J | null> => agents.archivePane(paneId));
  }

  private restartTab(paneId: string): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    this.menuAction((): Promise<J | null> => agents.restartAgent(paneId, null, null));
  }

  private permissionTab(paneId: string, mode: string): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    this.menuAction((): Promise<J | null> => agents.setPermissionMode(paneId, mode));
  }

  private openLaunch(): void {
    const agents = this.agents();
    if (agents === null || this.launchBusy) {
      return;
    }
    this.launchOpen = true;
    this.launchNote = '';
    if (this.launchAgents.length === 0) {
      agents.agentsInstalled().then((json) => {
        const kinds: string[] = [];
        const list = json === null ? null : json.arr('installed');
        if (list !== null) {
          for (const item of list) {
            const text = item.asString();
            if (text !== null) {
              kinds.push(text);
            }
          }
        }
        this.launchAgents = kinds;
        this.launchAgent = kinds.length > 0 ? kinds[0] : '';
      }).catch((e: Error) => {
      });
    }
    if (this.launchWorkspace.length === 0) {
      const workspaces = this.snapshot().workspaces;
      this.launchWorkspace = workspaces.length > 0 ? workspaces[0].id : '';
    }
  }

  private launch(): void {
    const agents = this.agents();
    if (agents === null || this.launchBusy || this.launchAgent.length === 0) {
      return;
    }
    this.launchBusy = true;
    this.launchNote = '';
    if (this.launchWorkspace.length === 0) {
      // No workspace on the computer yet: open one, then start the agent in it.
      agents.createWorkspace(null, null).then((paneId: string | null) => {
        if (paneId === null) {
          this.launchBusy = false;
          this.launchNote = 'The computer couldn’t open a workspace.';
          return;
        }
        agents.startAgent(paneId, this.launchAgent).then(() => {
          this.launchBusy = false;
          this.launchOpen = false;
          this.launchPrompt = '';
          this.app.openAgentPane(paneId);
        }).catch((e: Error) => {
          this.launchBusy = false;
          this.app.openAgentPane(paneId);
        });
      }).catch((e: Error) => {
        this.launchBusy = false;
        this.launchNote = e.message;
      });
      return;
    }
    const body = new Map<string, J>();
    body.set('id', J.vStr('harm-' + randomUuid()));
    body.set('workspace_id', J.vStr(this.launchWorkspace));
    body.set('agent', J.vStr(this.launchAgent));
    body.set('prompt', J.vStr(this.launchPrompt));
    agents.launch(J.vObj(body)).then((json) => {
      this.launchBusy = false;
      if (json !== null) {
        const paneId = json.str('pane_id');
        if (paneId !== null && paneId.length > 0) {
          this.launchOpen = false;
          this.launchPrompt = '';
          this.app.openAgentPane(paneId);
          return;
        }
        const state = json.str('state');
        if (state === 'failed') {
          const error = json.get('error');
          this.launchNote = error === null || !error.isObj() ? 'The computer couldn’t start it.' :
            (error.str('message') ?? 'The computer couldn’t start it.');
        } else {
          this.launchNote = 'Starting…';
        }
      } else {
        this.launchNote = 'The computer didn’t answer.';
      }
    }).catch((e: Error) => {
      this.launchBusy = false;
      this.launchNote = e.message;
    });
  }

  private openArchives(): void {
    const agents = this.agents();
    if (agents === null || this.archivesBusy) {
      return;
    }
    this.archivesOpen = true;
    this.archivesBusy = true;
    agents.archives().then((json) => {
      this.archivesBusy = false;
      const rows: ArchiveRow[] = [];
      const chats = json === null ? null : json.arr('chats');
      if (chats !== null) {
        for (const chat of chats) {
          const row = new ArchiveRow();
          row.id = chat.str('id') ?? '';
          row.title = chat.str('label') ?? chat.str('workspace') ?? row.id;
          row.when = chat.num('archived_at') ?? 0;
          if (row.id.length > 0) {
            rows.push(row);
          }
        }
      }
      this.archiveRows = rows;
    }).catch((e: Error) => {
      this.archivesBusy = false;
    });
  }

  private reopenArchive(id: string): void {
    const agents = this.agents();
    if (agents === null || this.archivesBusy) {
      return;
    }
    this.archivesBusy = true;
    agents.reopenArchive(id).then((json) => {
      this.archivesBusy = false;
      this.archivesOpen = false;
      const paneId = json === null ? null : json.str('pane_id');
      if (paneId !== null && paneId.length > 0) {
        this.app.openAgentPane(paneId);
      }
    }).catch((e: Error) => {
      this.archivesBusy = false;
    });
  }

  private menuTab(): HerdrTab | null {
    return this.menuTabId.length === 0 ? null : this.snapshot().tab(this.menuTabId);
  }

  private menuPane(): HerdrPane | null {
    return this.menuPaneId.length === 0 ? null : this.snapshot().pane(this.menuPaneId);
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
              this.app.closeAgents();
            })
          Column() {
            Text('Agents')
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.p().foreground)
            Row() {
              Text('')
                .width(7)
                .height(7)
                .backgroundColor(this.agents() === null ? this.p().mutedForeground :
                  this.agents()!.statusColor(this.p().statusWaiting, this.p().statusDone,
                    this.p().mutedForeground, this.p().statusFailed))
                .borderRadius(4)
                .margin({ right: 6 })
              Text(this.app.pairing === null ? '' : this.app.pairing.title())
                .fontSize(13)
                .fontColor(this.p().mutedForeground)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .margin({ top: 4 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Button('Past')
            .fontSize(12)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(32)
            .borderRadius(16)
            .padding({ left: 10, right: 10 })
            .onClick(() => {
              this.openArchives();
            })
          Button('New')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().primaryForeground)
            .backgroundColor(this.p().primary)
            .height(32)
            .borderRadius(16)
            .padding({ left: 12, right: 12 })
            .margin({ left: 6 })
            .onClick(() => {
              this.openLaunch();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 16, right: 16, top: 16, bottom: 8 })

        TextInput({ text: this.query, placeholder: 'Search agents' })
          .width('100%')
          .height(38)
          .fontSize(14)
          .fontColor(this.p().foreground)
          .placeholderColor(this.p().mutedForeground)
          .backgroundColor(this.p().secondary)
          .borderRadius(12)
          .margin({ left: 16, right: 16, bottom: 8 })
          .onChange((value: string) => {
            this.query = value;
          })

        Scroll() {
          Column() {
            if (this.availabilityText().length > 0) {
              Text(this.availabilityText())
                .fontSize(13)
                .fontColor(this.p().mutedForeground)
                .width('100%')
                .padding(16)
            }
            if (this.needsYou().length > 0) {
              Text('Needs You')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().mutedForeground)
                .width('100%')
                .padding({ left: 16, right: 16, bottom: 6 })
              ForEach(this.needsYou(), (pane: HerdrPane) => {
                Button() {
                  Row() {
                    Text('')
                      .width(7)
                      .height(7)
                      .backgroundColor(this.statusColor(HerdrStatus.Blocked))
                      .borderRadius(4)
                    Column() {
                      Text(this.snapshot().name(pane))
                        .fontSize(15)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.p().foreground)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(pane.agent ?? 'Agent')
                        .fontSize(12)
                        .fontColor(this.p().mutedForeground)
                        .maxLines(1)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    .margin({ left: 8 })
                    Text('Open')
                      .fontSize(12)
                      .fontColor(this.p().mutedForeground)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                }
                .width('calc(100% - 32px)')
                .height(58)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().card)
                .borderRadius(14)
                .margin({ left: 16, right: 16, bottom: 6 })
                .onClick(() => {
                  this.app.openAgentPane(pane.id);
                })
              }, (pane: HerdrPane) => pane.id + ':' + this.snapshot().name(pane))
            }

            Text('All chats')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().mutedForeground)
              .width('100%')
              .padding({ left: 16, top: 8, bottom: 6 })
            ForEach(this.workspaces(), (workspace: HerdrWorkspace) => {
              Column() {
                Text(this.workspaceTitle(workspace))
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.p().foreground2)
                  .width('100%')
                  .padding({ left: 16, right: 16, top: 6, bottom: 4 })
                ForEach(this.tabsFor(workspace), (tab: HerdrTab) => {
                  Button() {
                    Row() {
                      Text('')
                        .width(7)
                        .height(7)
                        .backgroundColor(this.statusColor(this.statusFor(tab)))
                        .borderRadius(4)
                      Column() {
                        Text(this.rowTitle(tab))
                          .fontSize(15)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.p().foreground)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(this.subtitle(tab))
                          .fontSize(12)
                          .fontColor(this.p().mutedForeground)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                      .margin({ left: 8 })
                      Text('⋯')
                        .fontSize(15)
                        .fontColor(this.p().mutedForeground)
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)
                  }
                  .width('calc(100% - 32px)')
                  .height(62)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().card)
                  .borderRadius(14)
                  .margin({ left: 16, right: 16, bottom: 6 })
                  .onClick(() => {
                    const pane = this.lead(tab);
                    if (pane !== null && pane.opensInChat()) {
                      this.app.openAgentPane(pane.id);
                    }
                  })
                  .gesture(LongPressGesture({ duration: 450 })
                    .onAction(() => {
                      const pane = this.lead(tab);
                      this.menuTabId = tab.id;
                      this.menuPaneId = pane === null ? '' : pane.id;
                    }))
                }, (tab: HerdrTab) => tab.id + ':' + this.rowTitle(tab) + ':' + this.statusFor(tab))
              }
              .width('100%')
            }, (workspace: HerdrWorkspace) => workspace.id + ':' + this.workspaceTitle(workspace))
            if (this.workspaces().length === 0 && this.availabilityText().length === 0) {
              Text('No agent chats yet')
                .fontSize(14)
                .fontColor(this.p().mutedForeground)
                .width('100%')
                .padding(16)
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

      // A tab's menu: pin, mute, sleep, restart, permission mode, archive.
      if (this.menuTab() !== null) {
        Column({ space: 4 }) {
          Text(this.rowTitle(this.menuTab() as HerdrTab))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ bottom: 6 })
          if (this.menuBusy) {
            Text('Working…')
              .fontSize(12)
              .fontColor(this.p().mutedForeground)
              .margin({ bottom: 6 })
          }
          Row({ space: 8 }) {
            Button('Pin')
              .fontSize(12)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(34)
              .layoutWeight(1)
              .onClick(() => {
                this.pinTab(this.menuTabId, true);
              })
            Button('Mute')
              .fontSize(12)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(34)
              .layoutWeight(1)
              .onClick(() => {
                this.muteTab(this.menuTabId, true);
              })
          }
          .width('100%')
          if (this.menuPane() !== null) {
            Row({ space: 8 }) {
              Button(this.menuPane()!.sleeping ? 'Wake' : 'Sleep')
                .fontSize(12)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .height(34)
                .layoutWeight(1)
                .onClick(() => {
                  this.sleepTab(this.menuPaneId, !this.menuPane()!.sleeping);
                })
              Button('Restart')
                .fontSize(12)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .height(34)
                .layoutWeight(1)
                .onClick(() => {
                  this.restartTab(this.menuPaneId);
                })
            }
            .width('100%')
            Row({ space: 8 }) {
              Button('Ask mode')
                .fontSize(12)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .height(34)
                .layoutWeight(1)
                .onClick(() => {
                  this.permissionTab(this.menuPaneId, 'ask');
                })
              Button('Auto mode')
                .fontSize(12)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .height(34)
                .layoutWeight(1)
                .onClick(() => {
                  this.permissionTab(this.menuPaneId, 'bypass');
                })
            }
            .width('100%')
            Button('Archive')
              .fontSize(12)
              .fontColor(this.p().destructive)
              .backgroundColor(this.p().secondary)
              .height(34)
              .width('100%')
              .onClick(() => {
                this.archiveTab(this.menuPaneId);
              })
          }
          Button('Cancel')
            .fontSize(12)
            .fontColor(this.p().mutedForeground)
            .backgroundColor(Color.Transparent)
            .height(30)
            .width('100%')
            .onClick(() => {
              this.closeMenu();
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

      // A new agent chat: the computer's agents, a workspace, and a first prompt.
      if (this.launchOpen) {
        Column({ space: 10 }) {
          Text('New agent chat')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
          if (this.launchAgents.length === 0) {
            Text('Asking the computer which agents it has…')
              .fontSize(12)
              .fontColor(this.p().mutedForeground)
          } else {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.launchAgents, (agent: string) => {
                Button(agent)
                  .fontSize(12)
                  .fontColor(this.launchAgent === agent ? this.p().primaryForeground : this.p().foreground)
                  .backgroundColor(this.launchAgent === agent ? this.p().primary : this.p().secondary)
                  .height(30)
                  .margin({ right: 6, bottom: 6 })
                  .onClick(() => {
                    this.launchAgent = agent;
                  })
              }, (agent: string) => agent)
            }
            .width('100%')
          }
          if (this.snapshot().workspaces.length > 0) {
            Text('Workspace')
              .fontSize(11)
              .fontColor(this.p().mutedForeground)
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.snapshot().workspaces, (workspace: HerdrWorkspace) => {
                Button(workspace.label)
                  .fontSize(12)
                  .fontColor(this.launchWorkspace === workspace.id ?
                    this.p().primaryForeground : this.p().foreground)
                  .backgroundColor(this.launchWorkspace === workspace.id ?
                    this.p().primary : this.p().secondary)
                  .height(30)
                  .margin({ right: 6, bottom: 6 })
                  .onClick(() => {
                    this.launchWorkspace = workspace.id;
                  })
              }, (workspace: HerdrWorkspace) => workspace.id)
            }
            .width('100%')
          }
          TextArea({ text: this.launchPrompt, placeholder: 'First prompt (optional)' })
            .width('100%')
            .fontSize(13)
            .fontColor(this.p().foreground)
            .placeholderColor(this.p().mutedForeground)
            .backgroundColor(this.p().composer)
            .borderRadius(10)
            .constraintSize({ minHeight: 60, maxHeight: 110 })
            .padding(10)
            .onChange((value: string) => {
              this.launchPrompt = value;
            })
          if (this.launchNote.length > 0) {
            Text(this.launchNote)
              .fontSize(12)
              .fontColor(this.p().destructive)
          }
          Row({ space: 8 }) {
            Button(this.launchBusy ? 'Starting…' :
              (this.launchWorkspace.length === 0 ? 'Start in a new workspace' : 'Start'))
              .fontSize(13)
              .fontColor(!this.launchBusy && this.launchAgent.length > 0 ?
                this.p().primaryForeground : this.p().mutedForeground)
              .backgroundColor(!this.launchBusy && this.launchAgent.length > 0 ?
                this.p().primary : this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .enabled(!this.launchBusy && this.launchAgent.length > 0)
              .onClick(() => {
                this.launch();
              })
            Button('Cancel')
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .backgroundColor(this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .onClick(() => {
                this.launchOpen = false;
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

      // Archived chats: open one again in its workspace.
      if (this.archivesOpen) {
        Column({ space: 8 }) {
          Row() {
            Text('Archived chats')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().foreground)
              .layoutWeight(1)
            Text(this.archivesBusy ? '…' : '×')
              .fontSize(14)
              .fontColor(this.p().mutedForeground)
              .onClick(() => {
                this.archivesOpen = false;
              })
          }
          .width('100%')
          if (this.archiveRows.length === 0) {
            Text(this.archivesBusy ? 'Asking the computer…' : 'Nothing archived.')
              .fontSize(12)
              .fontColor(this.p().mutedForeground)
          } else {
            Scroll() {
              Column() {
                ForEach(this.archiveRows, (row: ArchiveRow) => {
                  Column() {
                    Text(row.title)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.p().foreground)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text('Open again')
                      .fontSize(11)
                      .fontColor(this.p().primary)
                      .margin({ top: 2 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 9, bottom: 9 })
                  .borderRadius(10)
                  .backgroundColor(this.p().secondary)
                  .margin({ bottom: 6 })
                  .onClick(() => {
                    this.reopenArchive(row.id);
                  })
                }, (row: ArchiveRow) => row.id + ':' + row.title)
              }
              .width('100%')
            }
            .height(260)
            .scrollBar(BarState.Auto)
          }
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
