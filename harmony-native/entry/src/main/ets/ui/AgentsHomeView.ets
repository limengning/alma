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
import { Palette, Theme } from './Theme';

@Component
export struct AgentsHomeView {
  private app: AppModel = AppModel.shared();
  private listener: () => void = () => {};
  @State tick: number = 0;
  @State query: string = '';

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
  }
}
