import { AppModel } from '../core/AppModel';
import { Attachments } from '../core/Attachments';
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
import { RemoteImage } from './RemoteImage';
import { Palette, Theme } from './Theme';

class ArchiveRow {
  id: string = '';
  title: string = '';
  when: number = 0;
}

/** One model the agent can start on, from `/api/herdr/models`. */
class LaunchModelRow {
  id: string = '';
  title: string = '';
  group: string = '';
  efforts: string[] = [];
  defaultEffort: string = '';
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
  @State groupsMap: Map<string, J> = new Map<string, J>();
  @State laterMap: Map<string, number> = new Map<string, number>();
  @State prMap: Map<string, J> = new Map<string, J>();
  @State metaFetched: boolean = false;
  @State groupNameOpen: boolean = false;
  @State groupNameFor: string = '';
  @State groupNameText: string = '';
  @State laterOpenFor: string = '';
  @State renameOpen: boolean = false;
  @State renameWs: string = '';
  @State renameText: string = '';
  @State launchWorktree: boolean = false;
  @State launchArgs: string = '';
  @State launchPerm: string = '';
  @State launchModels: LaunchModelRow[] = [];
  @State launchEfforts: string[] = [];
  @State launchModel: string = '';
  @State launchEffort: string = '';
  @State launchModelsNote: string = '';
  @State iconMap: Map<string, string> = new Map<string, string>();
  @State customIconIds: string[] = [];
  @State wsMenuFor: string = '';
  @State iconBusy: boolean = false;
  private launchModelArgs: string[] | null = null;
  private launchEffortArgs: string[] | null = null;
  private launchCatalogAgent: string = '';

  aboutToAppear(): void {
    this.listener = () => {
      this.tick = this.app.tick;
      this.fetchMeta();
    };
    this.app.addListener('agents-home', this.listener);
    this.fetchMeta();
  }

  /** The computer's groups, later set and pull requests, once connected. */
  private fetchMeta(): void {
    const agents = this.agents();
    if (agents === null || !agents.connected) {
      return;
    }
    if (this.metaFetched) {
      return;
    }
    this.metaFetched = true;
    this.fetchIcons();
    agents.groups().then((json) => {
      const map: Map<string, J> = new Map<string, J>();
      const groups = json === null ? null : json.get('groups');
      const fields = groups === null ? null : groups.asObject();
      if (fields !== null) {
        fields.forEach((value: J, key: string) => {
          map.set(key, value);
        });
      }
      this.groupsMap = map;
    }).catch((e: Error) => {
    });
    agents.later().then((json) => {
      const map: Map<string, number> = new Map<string, number>();
      const tabs = json === null ? null : json.get('tabs');
      const fields = tabs === null ? null : tabs.asObject();
      if (fields !== null) {
        fields.forEach((value: J, key: string) => {
          const at = value.asNum();
          if (at !== null) {
            map.set(key, at);
          }
        });
      }
      this.laterMap = map;
    }).catch((e: Error) => {
    });
    agents.panePrs().then((json) => {
      const map: Map<string, J> = new Map<string, J>();
      const prs = json === null ? null : json.get('prs');
      const fields = prs === null ? null : prs.asObject();
      if (fields !== null) {
        fields.forEach((value: J, key: string) => {
          if (value.isObj()) {
            map.set(key, value);
          }
        });
      }
      this.prMap = map;
    }).catch((e: Error) => {
    });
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
        if (this.launchAgent.length === 0 && kinds.length > 0) {
          this.launchAgent = kinds[0];
        }
        this.fetchLaunchModels();
      }).catch((e: Error) => {
      });
    }
    this.fetchLaunchModels();
    if (this.launchWorkspace.length === 0) {
      const workspaces = this.snapshot().workspaces;
      this.launchWorkspace = workspaces.length > 0 ? workspaces[0].id : '';
    }
  }

  /** The picked agent's model catalog (`/api/herdr/models`), with the
   *  flags that start it on each and what its config starts on. */
  private fetchLaunchModels(): void {
    const agents = this.agents();
    if (agents === null || this.launchAgent.length === 0) {
      return;
    }
    if (this.launchCatalogAgent === this.launchAgent && this.launchModels.length > 0) {
      return;
    }
    const workspace = this.workspaceOf(this.launchWorkspace);
    const cwd = workspace === null ? '' : (workspace.folder ?? '');
    this.launchCatalogAgent = this.launchAgent;
    this.launchModels = [];
    this.launchEfforts = [];
    this.launchModel = '';
    this.launchEffort = '';
    this.launchModelsNote = '';
    agents.launchModels(this.launchAgent, cwd).then((json) => {
      if (json === null || !json.isObj()) {
        return;
      }
      const rows: LaunchModelRow[] = [];
      const list = json.arr('models');
      if (list !== null) {
        for (const m of list) {
          const id = m.str('id');
          if (id === null || id.length === 0) {
            continue;
          }
          const row = new LaunchModelRow();
          row.id = id;
          row.title = m.str('label') ?? id;
          row.group = m.str('group') ?? '';
          const mefforts = m.arr('efforts');
          if (mefforts !== null) {
            for (const e of mefforts) {
              const t = e.asString();
              if (t !== null) {
                row.efforts.push(t);
              }
            }
          }
          row.defaultEffort = m.str('defaultEffort') ?? '';
          rows.push(row);
        }
      }
      const effortList: string[] = [];
      const efforts = json.arr('efforts');
      if (efforts !== null) {
        for (const e of efforts) {
          const t = e.asString();
          if (t !== null) {
            effortList.push(t);
          }
        }
      }
      const launch = json.get('launch');
      if (launch !== null && launch.isObj()) {
        const lm = launch.arr('model');
        const le = launch.arr('effort');
        this.launchModelArgs = lm === null ? null : lm.map((x: J): string => x.asString() ?? '');
        this.launchEffortArgs = le === null ? null : le.map((x: J): string => x.asString() ?? '');
      } else {
        this.launchModelArgs = null;
        this.launchEffortArgs = null;
      }
      this.launchModels = rows;
      this.launchEfforts = effortList;
      const problem = json.get('problem');
      if (problem !== null && problem.isObj()) {
        const code = problem.str('code') ?? '';
        const command = problem.str('command') ?? '';
        if (code === 'missing') {
          this.launchModelsNote = '"' + command.split(' ')[0] + "\" isn't installed there";
        } else if (code === 'timeout') {
          this.launchModelsNote = '"' + command + '" took too long';
        } else if (code === 'empty') {
          this.launchModelsNote = '"' + command + '" listed no models';
        }
      }
    }).catch((e: Error) => {
    });
  }

  private workspaceOf(id: string): HerdrWorkspace | null {
    const workspaces = this.snapshot().workspaces;
    for (const w of workspaces) {
      if (w.id === id) {
        return w;
      }
    }
    return null;
  }

  /** The icons a workspace's card shows (`/api/herdr/workspace-icons`). */
  private fetchIcons(): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    agents.workspaceIcons().then((json) => {
      const map: Map<string, string> = new Map<string, string>();
      const icons = json === null ? null : json.get('icons');
      const fields = icons === null ? null : icons.asObject();
      if (fields !== null) {
        fields.forEach((value: J, key: string) => {
          const url = value.asString();
          if (url !== null && url.length > 0) {
            map.set(key, url);
          }
        });
      }
      this.iconMap = map;
      const custom: string[] = [];
      const list = json === null ? null : json.arr('custom');
      if (list !== null) {
        for (const item of list) {
          const id = item.asString();
          if (id !== null) {
            custom.push(id);
          }
        }
      }
      this.customIconIds = custom;
    }).catch((e: Error) => {
    });
  }

  private iconOf(workspaceId: string): string {
    return this.iconMap.get(workspaceId) ?? '';
  }

  private wsMenuTitle(): string {
    const w = this.snapshot().workspace(this.wsMenuFor);
    return w === null ? this.wsMenuFor : this.workspaceTitle(w);
  }

  private isCustomIcon(workspaceId: string): boolean {
    return this.customIconIds.includes(workspaceId);
  }

  /** A photo picked from the library becomes the workspace's own icon. */
  private pickWorkspaceIcon(workspaceId: string): void {
    const agents = this.agents();
    if (agents === null || this.iconBusy) {
      return;
    }
    this.iconBusy = true;
    Attachments.pickPhotos(0).then((result) => {
      const file = result.files.length > 0 ? result.files[0] : null;
      if (file === null) {
        this.iconBusy = false;
        return;
      }
      return agents.setWorkspaceIcon(workspaceId, file.dataURL).then(() => {
        this.iconBusy = false;
        this.wsMenuFor = '';
        this.launchCatalogAgent = '';
        this.fetchIcons();
      }).catch((e: Error) => {
        this.iconBusy = false;
        this.wsMenuFor = '';
      });
    }).catch((e: Error) => {
      this.iconBusy = false;
    });
  }

  private resetWorkspaceIcon(workspaceId: string): void {
    const agents = this.agents();
    if (agents === null || this.iconBusy) {
      return;
    }
    this.iconBusy = true;
    agents.setWorkspaceIcon(workspaceId, null).then(() => {
      this.iconBusy = false;
      this.wsMenuFor = '';
      this.fetchIcons();
    }).catch((e: Error) => {
      this.iconBusy = false;
      this.wsMenuFor = '';
    });
  }

  /** The model's levels: its own where it takes some, else the agent's. */
  private modelEfforts(id: string): string[] {
    for (const m of this.launchModels) {
      if (m.id === id) {
        return m.efforts.length > 0 ? m.efforts : this.launchEfforts;
      }
    }
    return this.launchEfforts;
  }

  /** The flags the picked model and level start the agent with, after
   *  the computer's own (AgentLaunch.args). */
  private modelLaunchArgs(): J[] {
    const out: J[] = [];
    const m = this.launchModel;
    if (m.length > 0 && this.launchModelArgs !== null) {
      for (const flag of this.launchModelArgs) {
        out.push(J.vStr(flag.replace('{model}', m)));
      }
    }
    const e = this.launchEffort;
    if (e.length > 0 && this.launchEffortArgs !== null) {
      const levels = this.modelEfforts(m);
      if (levels.length === 0 || levels.includes(e)) {
        for (const flag of this.launchEffortArgs) {
          out.push(J.vStr(flag.replace('{effort}', e)));
        }
      }
    }
    return out;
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
    if (this.launchWorktree) {
      body.set('worktree', J.vBool(true));
    }
    if (this.launchPerm.length > 0) {
      body.set('permission_mode', J.vStr(this.launchPerm));
    }
    const args = this.launchArgs.trim();
    if (args.length > 0) {
      const list: J[] = [];
      for (const part of args.split(/\s+/)) {
        if (part.length > 0) {
          list.push(J.vStr(part));
        }
      }
      body.set('args', J.vArr(list));
    }
    const modelArgs = this.modelLaunchArgs();
    if (modelArgs.length > 0) {
      const list = body.get('args');
      const existing: J[] = list !== null && list !== undefined && list.isArr() ? list.asArray() ?? [] : [];
      for (const flag of modelArgs) {
        existing.push(flag);
      }
      body.set('args', J.vArr(existing));
    }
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

  private groupNameOf(tabId: string): string {
    const group = this.groupsMap.get(tabId);
    if (group === undefined || !group.isObj()) {
      return '';
    }
    return group.str('name') ?? '';
  }

  /** Sets this tab's group, keeping the others (the map replaces all). */
  private saveGroup(): void {
    const agents = this.agents();
    const tabId = this.groupNameFor;
    const name = this.groupNameText.trim();
    if (agents === null || tabId.length === 0) {
      return;
    }
    const next: Map<string, J> = new Map<string, J>(this.groupsMap);
    if (name.length === 0) {
      next.delete(tabId);
    } else {
      const value = new Map<string, J>();
      value.set('id', J.vStr(name.toLowerCase().replace(/[^a-z0-9_-]+/g, '-').substring(0, 64)));
      value.set('name', J.vStr(name));
      next.set(tabId, J.vObj(value));
    }
    const fields = new Map<string, J>();
    next.forEach((value: J, key: string) => {
      fields.set(key, value);
    });
    agents.setGroups(J.vObj(fields)).then(() => {
      this.groupsMap = next;
      this.groupNameOpen = false;
    }).catch((e: Error) => {
      this.groupNameOpen = false;
    });
  }

  private setLater(tabId: string, atMs: number | null): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    const next: Map<string, number> = new Map<string, number>(this.laterMap);
    if (atMs === null) {
      next.delete(tabId);
    } else {
      next.set(tabId, atMs);
    }
    const value = new Map<string, J>();
    next.forEach((at: number, key: string) => {
      value.set(key, J.vNum(at));
    });
    agents.setLater(J.vObj(value)).then(() => {
      this.laterMap = next;
      this.laterOpenFor = '';
    }).catch((e: Error) => {
      this.laterOpenFor = '';
    });
  }

  private saveRename(): void {
    const agents = this.agents();
    const label = this.renameText.trim();
    if (agents === null || this.renameWs.length === 0 || label.length === 0) {
      this.renameOpen = false;
      return;
    }
    agents.renameWorkspace(this.renameWs, label).then(() => {
      this.renameOpen = false;
    }).catch((e: Error) => {
      this.renameOpen = false;
    });
  }

  private prOf(paneId: string): J | null {
    const pr = this.prMap.get(paneId);
    return pr === undefined ? null : pr;
  }

  /** The pane's open, mergeable pull request, or null. */
  private prMergeable(paneId: string): J | null {
    const pr = this.prOf(paneId);
    if (pr === null || !pr.isObj()) {
      return null;
    }
    if ((pr.str('state') ?? '') === 'OPEN' && (pr.str('mergeable') ?? '') === 'MERGEABLE') {
      return pr;
    }
    return null;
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

        Row({ space: 6 }) {
          Button('Boards')
            .fontSize(12)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(30)
            .borderRadius(15)
            .padding({ left: 10, right: 10 })
            .onClick(() => {
              this.app.openBoards();
            })
          Button('Legion')
            .fontSize(12)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(30)
            .borderRadius(15)
            .padding({ left: 10, right: 10 })
            .onClick(() => {
              this.app.openLegion();
            })
          Button('Past')
            .fontSize(12)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(30)
            .borderRadius(15)
            .padding({ left: 10, right: 10 })
            .onClick(() => {
              this.openArchives();
            })
          Column()
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 8 })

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
                Row({ space: 8 }) {
                  if (this.iconOf(workspace.id).length > 0) {
                    RemoteImage({ url: this.iconOf(workspace.id), maxHeight: 26, maxWidth: 26, radius: 7,
                      onOpen: (u: string) => {
                      } })
                  }
                  Text(this.workspaceTitle(workspace))
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.p().foreground2)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 6, bottom: 4 })
                .gesture(LongPressGesture({ duration: 450 })
                  .onAction(() => {
                    this.wsMenuFor = workspace.id;
                  }))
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
                        Row({ space: 6 }) {
                          if (this.groupNameOf(tab.id).length > 0) {
                            Text(this.groupNameOf(tab.id))
                              .fontSize(10)
                              .fontColor(this.p().statusMerged)
                              .backgroundColor(this.p().secondary)
                              .borderRadius(8)
                              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                          }
                          if (this.laterMap.has(tab.id)) {
                            Text('Later')
                              .fontSize(10)
                              .fontColor(this.p().statusWaiting)
                              .backgroundColor(this.p().secondary)
                              .borderRadius(8)
                              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                          }
                          ForEach(this.snapshot().panesForTab(tab), (pane: HerdrPane) => {
                            if (this.prOf(pane.id) !== null) {
                              Text('PR #' + String(this.prOf(pane.id)!.num('number') ?? 0))
                                .fontSize(10)
                                .fontColor(this.p().statusDone)
                                .backgroundColor(this.p().secondary)
                                .borderRadius(8)
                                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                            }
                          }, (pane: HerdrPane) => pane.id + ':pr')
                        }
                        .margin({ top: 3 })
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
            Button('Group…')
              .fontSize(12)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(34)
              .width('100%')
              .onClick(() => {
                this.groupNameFor = this.menuTabId;
                this.groupNameText = this.groupNameOf(this.menuTabId);
                this.groupNameOpen = true;
                this.closeMenu();
              })
            Button('Later…')
              .fontSize(12)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(34)
              .width('100%')
              .margin({ top: 4 })
              .onClick(() => {
                this.laterOpenFor = this.menuTabId;
                this.closeMenu();
              })
            if (this.laterMap.has(this.menuTabId)) {
              Button('Wake now')
                .fontSize(12)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .height(34)
                .width('100%')
                .margin({ top: 4 })
                .onClick(() => {
                  this.setLater(this.menuTabId, null);
                  this.closeMenu();
                })
            }
            Button('Rename workspace…')
              .fontSize(12)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(34)
              .width('100%')
              .margin({ top: 4 })
              .onClick(() => {
                const tab = this.menuTab();
                if (tab !== null) {
                  this.renameWs = tab.workspaceID;
                  this.renameText = '';
                  this.renameOpen = true;
                }
                this.closeMenu();
              })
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
            .margin({ top: 4 })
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
            if (this.prMergeable(this.menuPaneId) !== null) {
              Button('Merge PR #' + String(this.prMergeable(this.menuPaneId)!.num('number') ?? 0))
                .fontSize(12)
                .fontColor(this.p().primaryForeground)
                .backgroundColor(this.p().statusDone)
                .height(34)
                .width('100%')
                .margin({ top: 4 })
                .onClick(() => {
                  const agents = this.agents();
                  const target = this.prMergeable(this.menuPaneId);
                  if (agents === null || target === null) {
                    return;
                  }
                  const number = target.num('number') ?? 0;
                  agents.mergePr(this.menuPaneId, number).then(() => {
                    this.metaFetched = false;
                    this.fetchMeta();
                    this.closeMenu();
                  }).catch((e: Error) => {
                    this.closeMenu();
                  });
                })
            }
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
                    this.fetchLaunchModels();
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
          if (this.launchModels.length > 0 || this.launchModelsNote.length > 0) {
            Text('Model')
              .fontSize(11)
              .fontColor(this.p().mutedForeground)
            Flex({ wrap: FlexWrap.Wrap }) {
              Button('Default')
                .fontSize(12)
                .fontColor(this.launchModel.length === 0 ? this.p().primaryForeground : this.p().foreground)
                .backgroundColor(this.launchModel.length === 0 ? this.p().primary : this.p().secondary)
                .height(30)
                .margin({ right: 6, bottom: 6 })
                .onClick(() => {
                  this.launchModel = '';
                  this.launchEffort = '';
                })
              ForEach(this.launchModels, (m: LaunchModelRow) => {
                Button(m.title)
                  .fontSize(12)
                  .fontColor(this.launchModel === m.id ? this.p().primaryForeground : this.p().foreground)
                  .backgroundColor(this.launchModel === m.id ? this.p().primary : this.p().secondary)
                  .height(30)
                  .margin({ right: 6, bottom: 6 })
                  .onClick(() => {
                    this.launchModel = m.id;
                    const levels = this.modelEfforts(m.id);
                    if (this.launchEffort.length > 0 && !levels.includes(this.launchEffort)) {
                      this.launchEffort = '';
                    }
                  })
              }, (m: LaunchModelRow) => m.id)
            }
            .width('100%')
            if (this.launchModel.length > 0 && this.modelEfforts(this.launchModel).length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.modelEfforts(this.launchModel), (e: string) => {
                  Button(e)
                    .fontSize(11)
                    .fontColor(this.launchEffort === e ? this.p().primaryForeground : this.p().foreground)
                    .backgroundColor(this.launchEffort === e ? this.p().primary : this.p().secondary)
                    .height(26)
                    .margin({ right: 6, bottom: 6 })
                    .onClick(() => {
                      this.launchEffort = this.launchEffort === e ? '' : e;
                    })
                }, (e: string) => e)
              }
              .width('100%')
            }
            if (this.launchModelsNote.length > 0) {
              Text(this.launchModelsNote)
                .fontSize(11)
                .fontColor(this.p().mutedForeground)
            }
          }
          Row({ space: 6 }) {
            Button('Worktree')
              .fontSize(12)
              .fontColor(this.launchWorktree ? this.p().primaryForeground : this.p().foreground)
              .backgroundColor(this.launchWorktree ? this.p().primary : this.p().secondary)
              .height(30)
              .onClick(() => {
                this.launchWorktree = !this.launchWorktree;
              })
            Button('Ask')
              .fontSize(12)
              .fontColor(this.launchPerm === 'ask' ? this.p().primaryForeground : this.p().foreground)
              .backgroundColor(this.launchPerm === 'ask' ? this.p().primary : this.p().secondary)
              .height(30)
              .onClick(() => {
                this.launchPerm = this.launchPerm === 'ask' ? '' : 'ask';
              })
            Button('Auto')
              .fontSize(12)
              .fontColor(this.launchPerm === 'bypass' ? this.p().primaryForeground : this.p().foreground)
              .backgroundColor(this.launchPerm === 'bypass' ? this.p().primary : this.p().secondary)
              .height(30)
              .onClick(() => {
                this.launchPerm = this.launchPerm === 'bypass' ? '' : 'bypass';
              })
            Column()
              .layoutWeight(1)
          }
          .width('100%')
          TextInput({ text: this.launchArgs, placeholder: 'Launch arguments (optional)' })
            .width('100%')
            .height(36)
            .fontSize(13)
            .fontColor(this.p().foreground)
            .placeholderColor(this.p().mutedForeground)
            .backgroundColor(this.p().composer)
            .borderRadius(10)
            .onChange((value: string) => {
              this.launchArgs = value;
            })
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

      // A tab's group: a name shared with the computer and other clients.
      if (this.groupNameOpen) {
        Column({ space: 8 }) {
          Text('Group')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
          TextInput({ text: this.groupNameText, placeholder: 'Group name (empty removes it)' })
            .width('100%')
            .height(36)
            .fontSize(13)
            .fontColor(this.p().foreground)
            .placeholderColor(this.p().mutedForeground)
            .backgroundColor(this.p().composer)
            .borderRadius(10)
            .onChange((value: string) => {
              this.groupNameText = value;
            })
          Row({ space: 8 }) {
            Button('Save')
              .fontSize(13)
              .fontColor(this.p().primaryForeground)
              .backgroundColor(this.p().primary)
              .height(36)
              .layoutWeight(1)
              .onClick(() => {
                this.saveGroup();
              })
            Button('Cancel')
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .backgroundColor(this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .onClick(() => {
                this.groupNameOpen = false;
              })
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .width('78%')
        .padding(16)
        .backgroundColor(this.p().popover)
        .borderRadius(18)
        .border({ width: 0.5, color: this.p().border })
        .shadow({ radius: 18, color: '#33000000', offsetY: 6 })
      }

      // Putting a chat off until later: the computer wakes it.
      if (this.laterOpenFor.length > 0) {
        Column({ space: 6 }) {
          Text('Wake this chat')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
            .margin({ bottom: 4 })
          Row({ space: 6 }) {
            Button('In 1h')
              .fontSize(12)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(32)
              .layoutWeight(1)
              .onClick(() => {
                this.setLater(this.laterOpenFor, Date.now() + 3600000);
              })
            Button('In 12h')
              .fontSize(12)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(32)
              .layoutWeight(1)
              .onClick(() => {
                this.setLater(this.laterOpenFor, Date.now() + 12 * 3600000);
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
                this.setLater(this.laterOpenFor, tomorrow.getTime());
              })
          }
          .width('100%')
          Button('Remove')
            .fontSize(12)
            .fontColor(this.p().destructive)
            .backgroundColor(this.p().secondary)
            .height(32)
            .width('100%')
            .onClick(() => {
              this.setLater(this.laterOpenFor, null);
            })
          Button('Cancel')
            .fontSize(12)
            .fontColor(this.p().mutedForeground)
            .backgroundColor(Color.Transparent)
            .height(30)
            .width('100%')
            .onClick(() => {
              this.laterOpenFor = '';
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

      // A workspace's own icon: pick a picture, or go back to the logo found.
      if (this.wsMenuFor.length > 0) {
        Column({ space: 8 }) {
          Text(this.wsMenuTitle())
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.iconOf(this.wsMenuFor).length > 0) {
            RemoteImage({ url: this.iconOf(this.wsMenuFor), maxHeight: 72, maxWidth: 72, radius: 16,
              onOpen: (u: string) => {
              } })
          }
          Button('Set icon…')
            .fontSize(12)
            .fontColor(this.iconBusy ? this.p().mutedForeground : this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(34)
            .width('100%')
            .enabled(!this.iconBusy)
            .onClick(() => {
              this.pickWorkspaceIcon(this.wsMenuFor);
            })
          if (this.isCustomIcon(this.wsMenuFor)) {
            Button('Reset icon')
              .fontSize(12)
              .fontColor(this.p().destructive)
              .backgroundColor(this.p().secondary)
              .height(34)
              .width('100%')
              .enabled(!this.iconBusy)
              .onClick(() => {
                this.resetWorkspaceIcon(this.wsMenuFor);
              })
          }
          Button('Cancel')
            .fontSize(12)
            .fontColor(this.p().mutedForeground)
            .backgroundColor(Color.Transparent)
            .height(30)
            .width('100%')
            .onClick(() => {
              this.wsMenuFor = '';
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

      // A workspace's name, for the whole computer.
      if (this.renameOpen) {
        Column({ space: 8 }) {
          Text('Rename workspace')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().foreground)
          TextInput({ text: this.renameText, placeholder: 'New name' })
            .width('100%')
            .height(36)
            .fontSize(13)
            .fontColor(this.p().foreground)
            .placeholderColor(this.p().mutedForeground)
            .backgroundColor(this.p().composer)
            .borderRadius(10)
            .onChange((value: string) => {
              this.renameText = value;
            })
          Row({ space: 8 }) {
            Button('Rename')
              .fontSize(13)
              .fontColor(this.renameText.trim().length > 0 ? this.p().primaryForeground : this.p().mutedForeground)
              .backgroundColor(this.renameText.trim().length > 0 ? this.p().primary : this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .enabled(this.renameText.trim().length > 0)
              .onClick(() => {
                this.saveRename();
              })
            Button('Cancel')
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .backgroundColor(this.p().secondary)
              .height(36)
              .layoutWeight(1)
              .onClick(() => {
                this.renameOpen = false;
              })
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .width('78%')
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
