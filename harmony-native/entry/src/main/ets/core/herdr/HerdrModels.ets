import { parseIsoOr } from '../Bytes';
import { J } from '../Json';
import { SocketChannel, SocketMessage } from '../RelayTunnel';
import { Backend } from '../Backend';

export enum HerdrStatus {
  Blocked = 0,
  Working = 1,
  Done = 2,
  Idle = 3,
  Unknown = 4
}

export class HerdrStatusUtil {
  static parse(value: string | null): HerdrStatus {
    if (value === 'blocked') {
      return HerdrStatus.Blocked;
    }
    if (value === 'working') {
      return HerdrStatus.Working;
    }
    if (value === 'done') {
      return HerdrStatus.Done;
    }
    if (value === 'idle') {
      return HerdrStatus.Idle;
    }
    return HerdrStatus.Unknown;
  }

  static label(status: HerdrStatus): string {
    if (status === HerdrStatus.Blocked) {
      return 'Needs input';
    }
    if (status === HerdrStatus.Working) {
      return 'Working';
    }
    if (status === HerdrStatus.Done) {
      return 'Done';
    }
    if (status === HerdrStatus.Idle) {
      return 'Idle';
    }
    return '—';
  }

  static rank(status: HerdrStatus): number {
    return status as number;
  }
}

export class HerdrWorkspace {
  id: string = '';
  label: string = '';
  tabCount: number = 0;
  machine: string | null = null;
  folder: string | null = null;

  title(): string {
    return this.machine === null || this.machine.length === 0 ? this.label : this.label + ' · ' + this.machine;
  }

  static parse(json: J): HerdrWorkspace | null {
    const id = json.str('workspace_id');
    if (id === null || id.length === 0) {
      return null;
    }
    const out = new HerdrWorkspace();
    out.id = id;
    out.label = json.str('label') ?? id;
    out.tabCount = json.int('tab_count') ?? 0;
    out.machine = json.str('machine');
    out.folder = json.str('folder');
    return out;
  }
}

export class HerdrTab {
  id: string = '';
  workspaceID: string = '';
  number: number = 0;
  label: string = '';
  status: HerdrStatus = HerdrStatus.Unknown;

  private genericLabel(): boolean {
    const trimmed = this.label.trim();
    return trimmed.length > 0 && /^[0-9]+$/.test(trimmed);
  }

  named(): boolean {
    return this.label.trim().length > 0 && !this.genericLabel();
  }

  displayName(): string {
    return this.named() ? this.label.trim() : 'Tab ' + String(this.number);
  }

  static parse(json: J): HerdrTab | null {
    const id = json.str('tab_id');
    const workspace = json.str('workspace_id');
    if (id === null || id.length === 0 || workspace === null || workspace.length === 0) {
      return null;
    }
    const out = new HerdrTab();
    out.id = id;
    out.workspaceID = workspace;
    out.number = json.int('number') ?? 0;
    out.label = json.str('label') ?? '';
    out.status = HerdrStatusUtil.parse(json.str('agent_status'));
    return out;
  }
}

export class HerdrPane {
  id: string = '';
  workspaceID: string = '';
  tabID: string = '';
  cwd: string | null = null;
  agent: string | null = null;
  title: string | null = null;
  label: string | null = null;
  turnTitle: string | null = null;
  status: HerdrStatus = HerdrStatus.Unknown;
  sessionAgent: string | null = null;
  sessionKind: string | null = null;
  sessionID: string | null = null;
  blockedKind: string | null = null;
  exitedAgent: string | null = null;
  exitedAt: number = 0;
  lastActive: number = 0;
  sleeping: boolean = false;
  parentPaneID: string | null = null;

  exited(): boolean {
    return this.agent === null && this.exitedAgent !== null;
  }

  agentPane(): boolean {
    return this.agent !== null;
  }

  needsYou(): boolean {
    return !this.sleeping && ((this.agent !== null &&
      (this.status === HerdrStatus.Blocked || this.status === HerdrStatus.Done)) || this.exited());
  }

  urgency(): number {
    if (this.exited()) {
      return 1;
    }
    return this.status === HerdrStatus.Blocked ? 0 : 2;
  }

  hasChat(): boolean {
    const supported = this.sessionAgent === 'claude' || this.sessionAgent === 'codex' ||
      this.sessionAgent === 'agy' || this.sessionAgent === 'opencode' ||
      this.sessionAgent === 'grok' || this.sessionAgent === 'pi';
    return supported && (this.sessionKind !== null || this.sessionAgent === 'pi');
  }

  opensInChat(): boolean {
    return this.hasChat() || (this.agent !== null && (
      this.agent === 'claude' || this.agent === 'codex' || this.agent === 'pi' ||
      this.agent === 'omp' || this.agent === 'agy' || this.agent === 'opencode' ||
      this.agent === 'grok'));
  }

  topicTitle(): string | null {
    const raw = this.title === null ? '' : this.title.trim();
    return raw.length === 0 || /^(claude code|powershell\.exe|zsh|bash|π.*)$/i.test(raw) ? null : raw;
  }

  displayName(): string {
    if (this.title !== null && this.title.length > 0) {
      return this.title;
    }
    if (this.agent !== null && this.agent.length > 0) {
      return this.agent.charAt(0).toUpperCase() + this.agent.substring(1);
    }
    if (this.cwd !== null && this.cwd.length > 0) {
      const parts = this.cwd.split('/');
      const last = parts[parts.length - 1];
      if (last.length > 0) {
        return last;
      }
    }
    return this.id;
  }

  shortCwd(): string {
    if (this.cwd === null || this.cwd.length === 0) {
      return '';
    }
    const home = '/Users/';
    if (this.cwd.startsWith(home)) {
      const at = this.cwd.indexOf('/', home.length);
      if (at >= 0) {
        return '~' + this.cwd.substring(at);
      }
    }
    return this.cwd;
  }

  static parse(json: J): HerdrPane | null {
    const id = json.str('pane_id');
    const workspace = json.str('workspace_id');
    const tab = json.str('tab_id');
    if (id === null || id.length === 0 || workspace === null || workspace.length === 0 ||
      tab === null || tab.length === 0) {
      return null;
    }
    const out = new HerdrPane();
    out.id = id;
    out.workspaceID = workspace;
    out.tabID = tab;
    out.cwd = json.str('cwd');
    out.agent = json.str('agent');
    out.title = json.str('terminal_title_stripped');
    out.label = json.str('label');
    out.turnTitle = json.str('turn_title');
    out.status = HerdrStatusUtil.parse(json.str('agent_status'));
    const session = json.get('agent_session');
    out.sessionAgent = session === null ? null : session.str('agent');
    out.sessionKind = session === null ? null : session.str('kind');
    out.sessionID = session === null ? null : session.str('value');
    out.blockedKind = json.str('blocked_kind');
    const exited = json.get('agent_exited');
    out.exitedAgent = exited === null ? null : exited.str('agent');
    out.exitedAt = exited === null ? 0 : (exited.num('at') ?? 0);
    out.lastActive = parseIsoOr(json.str('last_active'));
    out.sleeping = json.bool('sleeping') ?? false;
    out.parentPaneID = json.str('parent_pane_id');
    return out;
  }
}

export class HerdrSnapshot {
  version: string | null = null;
  workspaces: HerdrWorkspace[] = [];
  tabs: HerdrTab[] = [];
  panes: HerdrPane[] = [];
  raw: J = J.vObj(new Map<string, J>());

  private workspaceIndex: Map<string, HerdrWorkspace> = new Map<string, HerdrWorkspace>();
  private tabIndex: Map<string, HerdrTab> = new Map<string, HerdrTab>();
  private paneIndex: Map<string, HerdrPane> = new Map<string, HerdrPane>();

  private index(): void {
    this.workspaceIndex.clear();
    this.tabIndex.clear();
    this.paneIndex.clear();
    for (const workspace of this.workspaces) {
      this.workspaceIndex.set(workspace.id, workspace);
    }
    for (const tab of this.tabs) {
      this.tabIndex.set(tab.id, tab);
    }
    for (const pane of this.panes) {
      this.paneIndex.set(pane.id, pane);
    }
  }

  workspace(id: string): HerdrWorkspace | null {
    return this.workspaceIndex.get(id) ?? null;
  }

  tab(id: string): HerdrTab | null {
    return this.tabIndex.get(id) ?? null;
  }

  pane(id: string): HerdrPane | null {
    return this.paneIndex.get(id) ?? null;
  }

  tabsForWorkspace(workspace: HerdrWorkspace): HerdrTab[] {
    return this.tabs.filter((tab: HerdrTab): boolean => tab.workspaceID === workspace.id);
  }

  panesForTab(tab: HerdrTab): HerdrPane[] {
    return this.panes.filter((pane: HerdrPane): boolean => pane.tabID === tab.id);
  }

  leadPane(tab: HerdrTab): HerdrPane | null {
    const panes = this.panesForTab(tab);
    let anyAgent: HerdrPane | null = null;
    for (const pane of panes) {
      if (pane.agent !== null) {
        anyAgent = pane;
        break;
      }
    }
    return anyAgent ?? (panes.length > 0 ? panes[0] : null);
  }

  name(pane: HerdrPane): string {
    const tab = this.tab(pane.tabID);
    if (tab !== null && tab.named()) {
      return tab.label.trim();
    }
    if (pane.label !== null && pane.label.trim().length > 0) {
      return pane.label.trim();
    }
    const topic = pane.topicTitle();
    if (topic !== null) {
      return topic;
    }
    if (pane.turnTitle !== null && pane.turnTitle.trim().length > 0) {
      return pane.turnTitle.trim();
    }
    return tab !== null ? tab.displayName() : pane.displayName();
  }

  title(tab: HerdrTab): string {
    if (tab.named()) {
      return tab.label.trim();
    }
    const lead = this.leadPane(tab);
    return lead === null ? tab.displayName() : this.name(lead);
  }

  needsYou(): HerdrPane[] {
    return this.panes.filter((pane: HerdrPane): boolean => pane.needsYou())
      .sort((left: HerdrPane, right: HerdrPane): number => left.urgency() - right.urgency());
  }

  anyBlocked(): boolean {
    return this.panes.some((pane: HerdrPane): boolean =>
      pane.agent !== null && pane.status === HerdrStatus.Blocked);
  }

  static from(json: J | null): HerdrSnapshot {
    const out = new HerdrSnapshot();
    if (json === null || !json.isObj()) {
      return out;
    }
    out.raw = json.clone();
    out.version = json.str('version');
    const workspaces = json.arr('workspaces');
    const tabs = json.arr('tabs');
    const panes = json.arr('panes');
    if (workspaces !== null) {
      for (const item of workspaces) {
        const value = HerdrWorkspace.parse(item);
        if (value !== null) {
          out.workspaces.push(value);
        }
      }
    }
    if (tabs !== null) {
      for (const item of tabs) {
        const value = HerdrTab.parse(item);
        if (value !== null) {
          out.tabs.push(value);
        }
      }
    }
    if (panes !== null) {
      for (const item of panes) {
        const value = HerdrPane.parse(item);
        if (value !== null) {
          out.panes.push(value);
        }
      }
    }
    out.index();
    return out;
  }
}

export class HerdrSnapshotDelta {
  private static readonly lists: Map<string, string> = new Map<string, string>([
    ['workspaces', 'workspace_id'],
    ['tabs', 'tab_id'],
    ['panes', 'pane_id'],
    ['layouts', 'tab_id'],
    ['agents', 'pane_id']
  ]);

  private static stringArray(value: J | null): string[] | null {
    const items = value === null ? null : value.asArray();
    if (items === null) {
      return null;
    }
    const out: string[] = [];
    for (const item of items) {
      const text = item.asString();
      if (text === null) {
        return null;
      }
      out.push(text);
    }
    return out;
  }

  private static ids(items: J[], key: string): string[] | null {
    const seen: Set<string> = new Set<string>();
    const out: string[] = [];
    for (const item of items) {
      const id = item.str(key);
      if (id === null || seen.has(id)) {
        return null;
      }
      seen.add(id);
      out.push(id);
    }
    return out;
  }

  static apply(delta: J, previous: J): J | null {
    const before = previous.asObject();
    if (before === null) {
      return null;
    }
    const next = new Map<string, J>();
    before.forEach((value: J, key: string) => {
      next.set(key, value.clone());
    });
    const unset = HerdrSnapshotDelta.stringArray(delta.get('unset'));
    if (unset === null && delta.has('unset')) {
      return null;
    }
    if (unset !== null) {
      for (const key of unset) {
        next.delete(key);
      }
    }
    const set = delta.get('set');
    if (set !== null) {
      const fields = set.asObject();
      if (fields === null) {
        return null;
      }
      fields.forEach((value: J, key: string) => {
        next.set(key, value.clone());
      });
    }
    const lists = delta.get('lists');
    if (lists !== null) {
      const deltas = lists.asObject();
      if (deltas === null) {
        return null;
      }
      let failed = false;
      deltas.forEach((change: J, key: string) => {
        if (failed) {
          return;
        }
        const idKey = HerdrSnapshotDelta.lists.get(key);
        if (idKey === undefined) {
          failed = true;
          return;
        }
        const oldList = next.get(key);
        const items = oldList === null || oldList === undefined ? null : oldList.asArray();
        if (items === null) {
          failed = true;
          return;
        }
        const oldOrder = HerdrSnapshotDelta.ids(items, idKey);
        if (oldOrder === null) {
          failed = true;
          return;
        }
        const byId = new Map<string, J>();
        for (let i = 0; i < items.length; i++) {
          byId.set(oldOrder[i], items[i].clone());
        }
        const remove = HerdrSnapshotDelta.stringArray(change.get('remove'));
        if (remove === null && change.has('remove')) {
          failed = true;
          return;
        }
        if (remove !== null) {
          for (const id of remove) {
            byId.delete(id);
          }
        }
        const upsert = change.get('upsert');
        if (upsert !== null) {
          const incoming = upsert.asArray();
          if (incoming === null) {
            failed = true;
            return;
          }
          for (const item of incoming) {
            const id = item.str(idKey);
            if (id === null) {
              failed = true;
              return;
            }
            byId.set(id, item.clone());
          }
        }
        const orderRaw = change.get('order');
        let order: string[] | null = orderRaw === null ? null : HerdrSnapshotDelta.stringArray(orderRaw);
        if (order === null && orderRaw === null) {
          order = oldOrder.filter((id: string): boolean => byId.has(id));
        }
        if (order === null || order.length !== byId.size || new Set<string>(order).size !== order.length) {
          failed = true;
          return;
        }
        const ordered: J[] = [];
        for (const id of order) {
          const item = byId.get(id);
          if (item === undefined) {
            failed = true;
            return;
          }
          ordered.push(item);
        }
        next.set(key, J.vArr(ordered));
      });
      if (failed) {
        return null;
      }
    }
    return J.vObj(next);
  }
}

export type HerdrMessageHandler = (message: J) => boolean;

export class HerdrSocket {
  private backend: Backend;
  private handler: HerdrMessageHandler;
  private path: string;
  private channel: SocketChannel | null = null;
  private raw: J | null = null;
  private sequence: number = 0;
  private runID: number = 0;
  private running: boolean = false;
  connected: boolean = false;
  everConnected: boolean = false;

  constructor(backend: Backend, handler: HerdrMessageHandler, path: string = '/ws/herdr?delta=1') {
    this.backend = backend;
    this.handler = handler;
    this.path = path;
  }

  start(): void {
    if (this.running) {
      return;
    }
    this.running = true;
    const id = ++this.runID;
    this.run(id).catch((e: Error) => {
    });
  }

  stop(): void {
    const channel = this.channel;
    this.running = false;
    this.runID++;
    this.connected = false;
    this.everConnected = false;
    this.channel = null;
    this.raw = null;
    if (channel !== null) {
      channel.close().catch((e: Error) => {
      });
    }
  }

  redialNow(): void {
    const channel = this.channel;
    if (channel !== null) {
      channel.close().catch((e: Error) => {
      });
    }
  }

  private accept(message: J): boolean {
    const kind = message.str('type');
    if (kind === 'snapshot') {
      this.raw = message.get('snapshot');
      this.sequence = message.num('seq') ?? 0;
      return this.handler(message);
    }
    if (kind === 'snapshot_delta') {
      const sequence = message.num('seq');
      const previous = this.raw;
      if (sequence === null || previous === null || sequence !== this.sequence + 1) {
        this.raw = null;
        return false;
      }
      const next = HerdrSnapshotDelta.apply(message, previous);
      if (next === null) {
        this.raw = null;
        return false;
      }
      this.raw = next;
      this.sequence = sequence;
      return this.handler(J.vObj(new Map<string, J>([
        ['type', J.vStr('snapshot')],
        ['seq', J.vNum(sequence)],
        ['snapshot', next.clone()]
      ])));
    }
    return this.handler(message);
  }

  private async run(id: number): Promise<void> {
    let delay = 1;
    while (this.running && id === this.runID) {
      try {
        const channel = await this.backend.socket(this.path);
        if (!this.running || id !== this.runID) {
          await channel.close().catch((e: Error) => {
          });
          break;
        }
        this.channel = channel;
        this.raw = null;
        this.sequence = 0;
        this.connected = true;
        this.everConnected = true;
        let healthy = false;
        while (this.running && id === this.runID) {
          const message = await channel.next();
          if (message.kind === SocketMessage.TEXT) {
            const json = J.parse(message.text);
            if (json !== null && !this.accept(json)) {
              break;
            }
          } else if (message.kind === SocketMessage.CLOSED) {
            break;
          }
          healthy = true;
        }
        if (this.channel === channel) {
          this.channel = null;
        }
        this.connected = false;
        await channel.close().catch((e: Error) => {
        });
        delay = healthy ? 1 : Math.min(delay * 2, 8);
      } catch (e) {
        this.channel = null;
        this.connected = false;
        delay = Math.min(delay * 2, 8);
      }
      if (!this.running || id !== this.runID) {
        break;
      }
      await this.wait(delay * 1000);
    }
    if (id === this.runID) {
      this.running = false;
    }
  }

  private wait(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(resolve, ms);
    });
  }
}
