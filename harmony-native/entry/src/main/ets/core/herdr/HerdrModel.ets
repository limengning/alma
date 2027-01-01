import { parseIsoOr } from '../Bytes';
import { Backend } from '../Backend';
import { Idempotency } from '../Backend';
import { CardSync } from '../CardSync';
import { APIError } from '../Errors';
import { J } from '../Json';
import { randomUuid } from '../Bytes';
import { encodeQueryComponent } from '../AlmaAPI';
import {
  HerdrPane,
  HerdrSnapshot,
  HerdrSocket,
  HerdrStatus
} from './HerdrModels';
import { parsePrompt, PendingPrompt } from './Prompt';

export class HerdrApiError extends Error {
  code: string;

  constructor(message: string, code: string) {
    super(message);
    this.code = code;
  }
}

/** The first string under `key` anywhere in the value's tree. */
function findKey(value: J, key: string): string | null {
  if (value.isObj()) {
    const at = value.get(key);
    const direct = at === null ? null : at.asString();
    if (direct !== null && direct.length > 0) {
      return direct;
    }
    const fields = value.asObject();
    if (fields !== null) {
      const found: [string, J][] = [];
      fields.forEach((child: J, name: string) => {
        found.push([name, child]);
      });
      for (const entry of found) {
        const deep = findKey(entry[1], key);
        if (deep !== null) {
          return deep;
        }
      }
    }
    return null;
  }
  if (value.isArr()) {
    const items = value.asArray();
    if (items !== null) {
      for (const item of items) {
        const deep = findKey(item, key);
        if (deep !== null) {
          return deep;
        }
      }
    }
  }
  return null;
}

export class HerdrModel {
  backend: Backend;
  available: boolean | null = null;
  connected: boolean = false;
  online: boolean = true;
  offlineReason: string = '';
  snapshot: HerdrSnapshot = new HerdrSnapshot();
  private socket: HerdrSocket | null = null;
  private listener: (() => void) | null = null;
  private runID: number = 0;

  constructor(backend: Backend) {
    this.backend = backend;
  }

  setListener(listener: () => void): void {
    this.listener = listener;
  }

  private notify(): void {
    const listener = this.listener;
    if (listener !== null) {
      listener();
    }
  }

  start(): void {
    const id = ++this.runID;
    this.checkInfo(id).catch((e: Error) => {
    });
  }

  stop(): void {
    this.runID++;
    if (this.socket !== null) {
      this.socket.stop();
      this.socket = null;
    }
    this.connected = false;
  }

  redialNow(): void {
    if (this.socket !== null) {
      this.socket.redialNow();
    }
  }

  private async checkInfo(id: number): Promise<void> {
    while (this.available === null && id === this.runID) {
      try {
        const response = await this.backend.get('/api/herdr/info');
        if (response.status === 404) {
          this.available = false;
          break;
        }
        if (response.isOK()) {
          const json = response.json();
          const online = json === null ? null : json.bool('online');
          this.available = online !== null;
          break;
        }
      } catch (e) {
      }
      await this.wait(3000);
    }
    if (id !== this.runID || this.available !== true) {
      return;
    }
    const socket = new HerdrSocket(this.backend, (message: J): boolean => this.handle(message),
      '/ws/herdr?delta=1');
    this.socket = socket;
    socket.start();
  }

  private handle(message: J): boolean {
    const kind = message.str('type');
    if (kind === 'snapshot') {
      const raw = message.get('snapshot');
      this.snapshot = HerdrSnapshot.from(raw);
      this.connected = true;
      CardSync.updateNeeds(this.snapshot.needsYou().length).catch((e: Error) => {
      });
      this.notify();
      return true;
    }
    if (kind === 'herdr') {
      const online = message.bool('online') ?? true;
      this.online = online;
      this.offlineReason = online ? '' : (message.str('reason') ?? '');
      if (!online) {
        this.snapshot = new HerdrSnapshot();
        CardSync.updateNeeds(0).catch((e: Error) => {
        });
      }
      this.notify();
      return true;
    }
    return true;
  }

  rows(): HerdrPane[] {
    return this.snapshot.panes.filter((pane: HerdrPane): boolean => pane.opensInChat());
  }

  statusColor(waiting: string, done: string, muted: string, failed: string): string {
    if (this.available === false) {
      return failed;
    }
    if (!this.online) {
      return failed;
    }
    if (this.snapshot.anyBlocked()) {
      return waiting;
    }
    if (this.snapshot.panes.some((pane: HerdrPane): boolean =>
      pane.agent !== null && pane.status === HerdrStatus.Working)) {
      return waiting;
    }
    if (this.snapshot.panes.some((pane: HerdrPane): boolean =>
      pane.agent !== null && pane.status === HerdrStatus.Done)) {
      return done;
    }
    return muted;
  }

  async rpc(method: string, params: J, keyed: boolean = false): Promise<J> {
    const body = new Map<string, J>();
    body.set('method', J.vStr(method));
    body.set('params', params);
    const payload = J.vObj(body);
    const response = keyed
      ? await this.backend.postIdempotent('/api/herdr/rpc', payload, Idempotency.newKey())
      : await this.backend.post('/api/herdr/rpc', payload);
    const json = response.json();
    const error = json === null ? null : json.get('error');
    if (error !== null) {
      throw new HerdrApiError(error.str('message') ?? 'herdr error', error.str('code') ?? '');
    }
    if (!response.isOK()) {
      throw new APIError(response.status, 'The computer answered with HTTP ' + String(response.status));
    }
    const result = json === null ? null : json.get('result');
    return result === null ? J.vNull() : result;
  }

  async prompt(paneID: string, text: string): Promise<void> {
    const params = new Map<string, J>();
    params.set('target', J.vStr(paneID));
    params.set('text', J.vStr(text));
    await this.rpc('agent.prompt', J.vObj(params), true);
  }

  async stopPane(paneID: string): Promise<void> {
    const keys: J[] = [J.vStr('esc')];
    const params = new Map<string, J>();
    params.set('pane_id', J.vStr(paneID));
    params.set('keys', J.vArr(keys));
    await this.rpc('pane.send_keys', J.vObj(params), true);
  }

  private async restGet(path: string): Promise<J | null> {
    const response = await this.backend.get(path);
    const json = response.json();
    if (json === null) {
      return null;
    }
    const error = json.get('error');
    if (error !== null && error.isObj()) {
      throw new HerdrApiError(error.str('message') ?? 'herdr error', error.str('code') ?? '');
    }
    return json;
  }

  private async restPost(path: string, body: J): Promise<J | null> {
    const response = await this.backend.post(path, body);
    const json = response.json();
    if (json === null) {
      return null;
    }
    const error = json.get('error');
    if (error !== null && error.isObj()) {
      throw new HerdrApiError(error.str('message') ?? 'herdr error', error.str('code') ?? '');
    }
    return json;
  }

  private async restPut(path: string, body: J): Promise<J | null> {
    const response = await this.backend.put(path, body);
    const json = response.json();
    if (json === null) {
      return null;
    }
    const error = json.get('error');
    if (error !== null && error.isObj()) {
      throw new HerdrApiError(error.str('message') ?? 'herdr error', error.str('code') ?? '');
    }
    return json;
  }

  private async restDelete(path: string): Promise<J | null> {
    const response = await this.backend.del(path);
    const json = response.json();
    if (json === null) {
      return null;
    }
    const error = json.get('error');
    if (error !== null && error.isObj()) {
      throw new HerdrApiError(error.str('message') ?? 'herdr error', error.str('code') ?? '');
    }
    return json;
  }

  /** The agent's slash commands and skills on the computer, for the
   *  composer's "/" list (`listAgentCommands`). */
  async commands(paneID: string, agent: string): Promise<J | null> {
    return this.restGet('/api/herdr/commands?agent=' + encodeQueryComponent(agent) + '&pane=' +
      encodeQueryComponent(paneID));
  }

  /** Starts an agent on the computer (`launchRequest`): the launched
   *  pane's id, or an error object. */
  async launch(params: J): Promise<J | null> {
    return this.restPost('/api/herdr/launch', params);
  }

  /** Restarts a pane's agent, then sends `thenPrompt` when given. */
  async restartAgent(paneID: string, thenPrompt: string | null, permissionMode: string | null): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane_id', J.vStr(paneID));
    if (thenPrompt !== null && thenPrompt.trim().length > 0) {
      body.set('then_prompt', J.vStr(thenPrompt.trim()));
    }
    if (permissionMode !== null) {
      body.set('permission_mode', J.vStr(permissionMode));
    }
    return this.restPost('/api/herdr/restart-agent', J.vObj(body));
  }

  /** Switches the pane's permission mode (ask / bypass). */
  async setPermissionMode(paneID: string, mode: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane_id', J.vStr(paneID));
    body.set('mode', J.vStr(mode));
    return this.restPost('/api/herdr/permission-mode', J.vObj(body));
  }

  /** Puts a pane's agent to sleep / wakes it again. */
  async sleepPane(paneID: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane', J.vStr(paneID));
    return this.restPost('/api/herdr/sleep', J.vObj(body));
  }

  async wakePane(paneID: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane', J.vStr(paneID));
    return this.restPost('/api/herdr/wake', J.vObj(body));
  }

  /** Archives a chat by hand, or opens an archived one again. */
  async archivePane(paneID: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane', J.vStr(paneID));
    return this.restPost('/api/herdr/archive', J.vObj(body));
  }

  async deletePane(paneID: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane', J.vStr(paneID));
    return this.restPost('/api/herdr/delete', J.vObj(body));
  }

  async reopenArchive(id: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('id', J.vStr(id));
    return this.restPost('/api/herdr/archive/reopen', J.vObj(body));
  }

  async archives(): Promise<J | null> {
    return this.restGet('/api/herdr/archive');
  }

  /** The archive chat's page (`/api/herdr/archive/chat`). */
  async archiveChat(id: string, before: number | null, limit: number): Promise<J | null> {
    let path = '/api/herdr/archive/chat?id=' + encodeQueryComponent(id) + '&limit=' + String(limit);
    if (before !== null && before >= 0) {
      path += '&before=' + String(before);
    }
    return this.restGet(path);
  }

  /** Pinned tabs and workspaces; `pinned` false unpins. */
  async pins(): Promise<J | null> {
    return this.restGet('/api/herdr/pins');
  }

  async setPins(tabs: string[] | null, pinned: boolean): Promise<J | null> {
    const body = new Map<string, J>();
    if (tabs !== null) {
      const list: J[] = [];
      for (const tab of tabs) {
        list.push(J.vStr(tab));
      }
      body.set('tabs', J.vArr(list));
    }
    body.set('pinned', J.vBool(pinned));
    return this.restPut('/api/herdr/pins', J.vObj(body));
  }

  /** Thread groups on the computer; `groups` replaces the list. */
  async groups(): Promise<J | null> {
    return this.restGet('/api/herdr/groups');
  }

  /** Replaces the groups map (tab id → group name). */
  async setGroups(groups: J): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('groups', groups);
    return this.restPut('/api/herdr/groups', J.vObj(body));
  }

  /** Renames a tab (`tab.rename`). */
  async renameTab(tabID: string, label: string): Promise<void> {
    const params = new Map<string, J>();
    params.set('tab_id', J.vStr(tabID));
    params.set('label', J.vStr(label));
    await this.rpc('tab.rename', J.vObj(params));
  }

  /** Renames a workspace (`workspace.rename`). */
  async renameWorkspace(workspaceID: string, label: string): Promise<void> {
    const params = new Map<string, J>();
    params.set('workspace_id', J.vStr(workspaceID));
    params.set('label', J.vStr(label));
    await this.rpc('workspace.rename', J.vObj(params));
  }

  /** Tabs set aside for later; `tabs` maps a tab id to its wake time. */
  async later(): Promise<J | null> {
    return this.restGet('/api/herdr/later');
  }

  async setLater(tabs: J): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('tabs', tabs);
    return this.restPut('/api/herdr/later', J.vObj(body));
  }

  /** Mutes (workspace- or tab-wide) on the computer. */
  async mutes(): Promise<J | null> {
    return this.restGet('/api/herdr/mutes');
  }

  async setMute(workspace: string | null, tab: string | null, muted: boolean): Promise<J | null> {
    const body = new Map<string, J>();
    if (workspace !== null) {
      body.set('workspace', J.vStr(workspace));
    }
    if (tab !== null) {
      body.set('tab', J.vStr(tab));
    }
    body.set('muted', J.vBool(muted));
    return this.restPut('/api/herdr/mutes', J.vObj(body));
  }

  /** The pane's scheduled send, or null when none waits. */
  async scheduledSend(paneID: string): Promise<J | null> {
    const json = await this.restGet('/api/herdr/scheduled-send?pane_id=' + encodeQueryComponent(paneID));
    return json === null ? null : json.get('result');
  }

  async setScheduledSend(paneID: string, text: string, atMs: number): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane_id', J.vStr(paneID));
    body.set('text', J.vStr(text));
    body.set('at', J.vNum(atMs));
    const json = await this.restPut('/api/herdr/scheduled-send', J.vObj(body));
    return json === null ? null : json.get('result');
  }

  async cancelScheduledSend(paneID: string): Promise<boolean> {
    const json = await this.restDelete('/api/herdr/scheduled-send?pane_id=' + encodeQueryComponent(paneID));
    return json !== null && (json.bool('cancelled') ?? false);
  }

  /** Schedules the pane's agent to resume at a time (`schedule-resume`). */
  async scheduleResume(paneID: string, atMs: number, prompt: string | null): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane', J.vStr(paneID));
    body.set('at', J.vNum(atMs));
    if (prompt !== null && prompt.trim().length > 0) {
      body.set('prompt', J.vStr(prompt.trim()));
    }
    return this.restPost('/api/herdr/schedule-resume', J.vObj(body));
  }

  async cancelResume(paneID: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane', J.vStr(paneID));
    return this.restPost('/api/herdr/cancel-resume', J.vObj(body));
  }

  /** Starts an agent in a pane (`agent.start`). */
  async startAgent(paneID: string, agent: string): Promise<void> {
    const params = new Map<string, J>();
    params.set('pane_id', J.vStr(paneID));
    params.set('agent', J.vStr(agent));
    await this.rpc('agent.start', J.vObj(params));
  }

  /** Opens a workspace on the computer (`workspace.create`), as the New
   *  Workspace menu does; returns the pane that came with it. The answer
   *  nests the pane id (as Herdr Core and the old herdr differ), so the
   *  tree is searched, as Android's first("pane_id") does. */
  async createWorkspace(label: string | null, cwd: string | null): Promise<string | null> {
    const params = new Map<string, J>();
    params.set('focus', J.vBool(false));
    if (label !== null && label.length > 0) {
      params.set('label', J.vStr(label));
    }
    if (cwd !== null && cwd.length > 0) {
      params.set('cwd', J.vStr(cwd));
    }
    const result = await this.rpc('workspace.create', J.vObj(params));
    return findKey(result, 'pane_id');
  }

  /** The agents a new tab can start on the computer. */
  async agentsInstalled(): Promise<J | null> {
    return this.restGet('/api/herdr/agents');
  }

  /** The folder a pane works in, browsed for the dock's files. */
  async dirs(path: string): Promise<J | null> {
    return this.restGet('/api/herdr/dirs?path=' + encodeQueryComponent(path));
  }

  /** The pull request each agent's folder is on, by pane id. */
  async prs(): Promise<J | null> {
    return this.restGet('/api/herdr/prs');
  }

  /** One folder of the pane's working directory, for the dock's files
   *  (`dir` empty: the root). */
  async paneFiles(paneID: string, dir: string): Promise<J | null> {
    return this.restGet('/api/herdr/files?pane=' + encodeQueryComponent(paneID) +
      '&showHiddenFiles=false&dir=' + encodeQueryComponent(dir));
  }

  /** A text file of the pane's folder, as the dock's viewer reads it. */
  async paneFileContent(paneID: string, path: string): Promise<J | null> {
    return this.restGet('/api/herdr/files/content?pane=' + encodeQueryComponent(paneID) +
      '&path=' + encodeQueryComponent(path) + '&maxBytes=400000');
  }

  /** Puts a file into the pane's folder, as the dock's upload does: base64
   *  in one part (small files only; the relay caps a message at 32 MiB). */
  async panePut(paneID: string, name: string, base64: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane', J.vStr(paneID));
    body.set('name', J.vStr(name));
    body.set('data', J.vStr(base64));
    return this.restPost('/api/herdr/put', J.vObj(body));
  }

  /** The workspace row a folder belongs to, for its git
   *  (`/api/workspaces/resolve-path`). */
  async resolveWorkspace(path: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('path', J.vStr(path));
    return this.restPost('/api/workspaces/resolve-path', J.vObj(body));
  }

  /** The folder's git: branch, ahead/behind, staged and unstaged files. */
  async gitStatus(workspaceId: string): Promise<J | null> {
    return this.restGet('/api/workspaces/' + encodeQueryComponent(workspaceId) + '/git/status');
  }

  /** One file's diff, or the whole working tree's when `path` is null. */
  async gitDiff(workspaceId: string, path: string | null, staged: boolean): Promise<string> {
    let query = '?staged=' + (staged ? 'true' : 'false');
    if (path !== null) {
      query += '&path=' + encodeQueryComponent(path);
    }
    const json = await this.restGet('/api/workspaces/' + encodeQueryComponent(workspaceId) + '/git/diff' + query);
    return json === null ? '' : (json.str('diff') ?? '');
  }

  async gitStage(workspaceId: string, paths: string[], staged: boolean): Promise<J | null> {
    const body = new Map<string, J>();
    const list: J[] = [];
    for (const path of paths) {
      list.push(J.vStr(path));
    }
    body.set('paths', J.vArr(list));
    const route = staged ? 'stage' : 'unstage';
    return this.restPost('/api/workspaces/' + encodeQueryComponent(workspaceId) + '/git/' + route, J.vObj(body));
  }

  async gitStageAll(workspaceId: string, staged: boolean): Promise<J | null> {
    const route = staged ? 'stage-all' : 'unstage-all';
    return this.restPost('/api/workspaces/' + encodeQueryComponent(workspaceId) + '/git/' + route, J.vObj(new Map<string, J>()));
  }

  async gitDiscard(workspaceId: string, paths: string[]): Promise<J | null> {
    const body = new Map<string, J>();
    const list: J[] = [];
    for (const path of paths) {
      list.push(J.vStr(path));
    }
    body.set('paths', J.vArr(list));
    return this.restPost('/api/workspaces/' + encodeQueryComponent(workspaceId) + '/git/discard', J.vObj(body));
  }

  async gitCommit(workspaceId: string, message: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('message', J.vStr(message));
    return this.restPost('/api/workspaces/' + encodeQueryComponent(workspaceId) + '/git/commit', J.vObj(body));
  }

  async gitPush(workspaceId: string): Promise<J | null> {
    return this.restPost('/api/workspaces/' + encodeQueryComponent(workspaceId) + '/git/push', J.vObj(new Map<string, J>()));
  }

  async gitPull(workspaceId: string): Promise<J | null> {
    return this.restPost('/api/workspaces/' + encodeQueryComponent(workspaceId) + '/git/pull', J.vObj(new Map<string, J>()));
  }

  /** Forks the session at a message into a new branch
   *  (mode: 'before' | 'after'; the answer carries the pane to open). */
  async forkPane(paneID: string, messageId: string, mode: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane_id', J.vStr(paneID));
    body.set('message_id', J.vStr(messageId));
    body.set('mode', J.vStr(mode));
    return this.restPost('/api/herdr/branch', J.vObj(body));
  }

  /** Merges the pane's open pull request (`gh pr merge`). */
  async mergePr(paneID: string, number: number): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane', J.vStr(paneID));
    body.set('number', J.vNum(number));
    return this.restPost('/api/herdr/pr/merge', J.vObj(body));
  }

  /** The pull request on each pane's folder, by pane id. */
  async panePrs(): Promise<J | null> {
    return this.restGet('/api/herdr/prs');
  }

  /** The goal and loop each pane keeps, by pane id. */
  async ongoing(paneID: string): Promise<J | null> {
    return this.restGet('/api/herdr/ongoing?pane=' + encodeQueryComponent(paneID));
  }

  /** A chat's recap, for when the reader comes back. */
  async recap(paneID: string): Promise<J | null> {
    return this.restGet('/api/herdr/recap?pane=' + encodeQueryComponent(paneID));
  }

  /** The replies a finished turn suggests, from its last reply and the ask
   *  before it (`replies.ts`). */
  async suggestedReplies(reply: string, ask: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('reply', J.vStr(reply));
    body.set('ask', J.vStr(ask));
    return this.restPost('/api/herdr/replies', J.vObj(body));
  }

  /** A subagent's transcript (an Agent/Task tool call), one page. */
  async subagent(paneID: string, tool: string, before: number, limit: number): Promise<J | null> {
    let path = '/api/herdr/subagent?pane=' + encodeQueryComponent(paneID) +
      '&tool=' + encodeQueryComponent(tool) + '&limit=' + String(limit);
    if (before >= 0) {
      path += '&before=' + String(before);
    }
    return this.restGet(path);
  }

  /** Asks the computer's tool model for one summary per step group
   *  (`/api/herdr/step-summaries`); without a tool model: empty. */
  /** The models an agent can start on here (`/api/herdr/models`), with
   *  the flags that start it on each and what its config starts on. */
  async launchModels(agent: string, cwd: string): Promise<J | null> {
    let path = '/api/herdr/models?agent=' + encodeQueryComponent(agent);
    if (cwd.length > 0) {
      path += '&cwd=' + encodeQueryComponent(cwd);
    }
    return this.restGet(path);
  }

  /** The icons a workspace's card shows (`/api/herdr/workspace-icons`):
   *  `{ icons: { [workspace_id]: data: URL }, custom: [workspace_id] }`. */
  async workspaceIcons(): Promise<J | null> {
    return this.restGet('/api/herdr/workspace-icons');
  }

  // Legion: the operations in progress and the squads, reached from the
  // agents list like the boards (AgentLegionView.kt, legion/routes.ts).

  /** Every operation in progress (`/api/legion/active`). */
  async legionActive(): Promise<J | null> {
    return this.restGet('/api/legion/active');
  }

  /** Every squad; null from a computer without legions (404). */
  async legionSquads(): Promise<J | null> {
    return this.restGet('/api/legion/squads');
  }

  /** Starts an operation: the commander's ref and the operation's id. */
  async legionDeploy(squad: string, task: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('squad', J.vStr(squad));
    body.set('task', J.vStr(task));
    return this.restPost('/api/legion/deploy', J.vObj(body));
  }

  /** An operation the ref commands or serves in; null when there is none. */
  async legionOp(ref: string): Promise<J | null> {
    const json = await this.restGet('/api/legion/op?ref=' + encodeQueryComponent(ref));
    return json;
  }

  /** Pauses or resumes an operation. */
  async legionPause(op: string, paused: boolean): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('op', J.vStr(op));
    body.set('paused', J.vBool(paused));
    return this.restPost('/api/legion/pause', J.vObj(body));
  }

  /** Confirms an operation that waits on the user's go. */
  async legionConfirm(op: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('op', J.vStr(op));
    return this.restPost('/api/legion/confirm', J.vObj(body));
  }

  /** Answers (or dismisses) one of an operation's open questions. */
  async legionAnswer(op: string, askId: string, answer: string, dismiss: boolean): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('op', J.vStr(op));
    body.set('ask', J.vStr(askId));
    if (dismiss) {
      body.set('dismiss', J.vBool(true));
    } else {
      body.set('answer', J.vStr(answer));
    }
    return this.restPost('/api/legion/answer', J.vObj(body));
  }

  /** Sets (or clears, with a null image) a workspace's own icon. */
  async setWorkspaceIcon(workspace: string, image: string | null): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('workspace', J.vStr(workspace));
    body.set('image', image === null ? J.vNull() : J.vStr(image));
    return this.restPut('/api/herdr/workspace-icons', J.vObj(body));
  }

  /** A board list as `/api/boards` hands it; null from an older computer. */
  async boards(): Promise<J | null> {
    return this.restGet('/api/boards');
  }

  /** One board with its cards' live chat statuses (`/api/boards/:id`). */
  async board(boardId: string): Promise<J | null> {
    return this.restGet('/api/boards/' + encodeQueryComponent(boardId));
  }

  async newBoard(fields: J): Promise<J | null> {
    return this.restPost('/api/boards', fields);
  }

  async patchBoard(boardId: string, fields: J): Promise<J | null> {
    return this.restPatch('/api/boards/' + encodeQueryComponent(boardId), fields);
  }

  async deleteBoard(boardId: string): Promise<J | null> {
    return this.restDelete('/api/boards/' + encodeQueryComponent(boardId));
  }

  async addCard(boardId: string, fields: J): Promise<J | null> {
    return this.restPost('/api/boards/' + encodeQueryComponent(boardId) + '/cards', fields);
  }

  async patchCard(cardId: string, fields: J): Promise<J | null> {
    return this.restPatch('/api/boards/cards/' + encodeQueryComponent(cardId), fields);
  }

  async deleteCard(cardId: string): Promise<J | null> {
    return this.restDelete('/api/boards/cards/' + encodeQueryComponent(cardId));
  }

  /** Runs a card's chat on its prompt (`/api/boards/cards/:id/run`). */
  async runCard(cardId: string): Promise<J | null> {
    return this.restPost('/api/boards/cards/' + encodeQueryComponent(cardId) + '/run', J.vObj(new Map<string, J>()));
  }

  /** Sends text to a card's running chat (`/api/boards/cards/:id/send`). */
  async sendCard(cardId: string, text: string): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('text', J.vStr(text));
    return this.restPost('/api/boards/cards/' + encodeQueryComponent(cardId) + '/send', J.vObj(body));
  }

  /** Fills the board in from the agents' work (`/api/boards/:id/gather`). */
  async gatherBoard(boardId: string): Promise<J | null> {
    return this.restPost('/api/boards/' + encodeQueryComponent(boardId) + '/gather', J.vObj(new Map<string, J>()));
  }

  /** A PATCH as `restPut` makes it; the boards' edits are PATCHes. */
  private async restPatch(path: string, body: J): Promise<J | null> {
    const response = await this.backend.patch(path, body);
    const json = response.json();
    if (json === null) {
      return null;
    }
    const error = json.get('error');
    if (error !== null && error.isObj()) {
      throw new HerdrApiError(error.str('message') ?? 'herdr error', error.str('code') ?? '');
    }
    return json;
  }

  async stepSummaries(paneID: string, sessionId: string, groups: J[]): Promise<J | null> {
    const body = new Map<string, J>();
    body.set('pane_id', J.vStr(paneID));
    body.set('session_id', J.vStr(sessionId));
    body.set('generate', J.vBool(true));
    body.set('groups', J.vArr(groups));
    const response = await this.backend.post('/api/herdr/step-summaries', J.vObj(body));
    const json = response.json();
    if (json === null) {
      return null;
    }
    const error = json.get('error');
    if (error !== null && error.isObj()) {
      return null;
    }
    return json;
  }

  private wait(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(resolve, ms);
    });
  }
}

export enum HerdrChatKind {
  User = 0,
  Assistant = 1,
  Thinking = 2,
  Tool = 3,
  Notice = 4,
  Recap = 5,
  Teammate = 6
}

export class HerdrChatTool {
  id: string = '';
  name: string = '';
  summary: string | null = null;
  result: string | null = null;
  isError: boolean = false;
  done: boolean = false;
  /** The call's arguments as the transcript records them (trimmed), for
   *  the per-tool views: Edit's diff, Write's content, Bash's command. */
  input: J | null = null;
  /** Images the call's result carries (`result_images`, e.g. a screenshot
   *  a browser tool took): `/api/…` URLs or paths on the computer. */
  resultImages: string[] = [];

  static parse(json: J | null): HerdrChatTool | null {
    if (json === null || !json.isObj()) {
      return null;
    }
    const id = json.str('id');
    const name = json.str('name');
    if (id === null || id.length === 0 || name === null || name.length === 0) {
      return null;
    }
    const out = new HerdrChatTool();
    out.id = id;
    out.name = name;
    out.summary = json.str('summary');
    out.result = json.str('result');
    out.isError = json.bool('is_error') ?? false;
    out.done = json.bool('done') ?? false;
    out.input = json.get('input');
    const images = json.get('result_images');
    const list = images === null ? null : images.asArray();
    if (list !== null) {
      for (const img of list) {
        const url = img.str('url');
        if (url !== null && url.length > 0) {
          out.resultImages.push(url);
        }
      }
    }
    return out;
  }
}

export class HerdrChatItem {
  id: string = '';
  kind: HerdrChatKind = HerdrChatKind.Assistant;
  text: string | null = null;
  queued: boolean = false;
  time: number = 0;
  tool: HerdrChatTool | null = null;
  /** Images the item carries (`images`, the user's attachments). */
  images: string[] = [];
  /** `teammate`: who sent it. */
  from: string | null = null;
  /** `teammate`: the sender's one-line summary. */
  summary: string | null = null;
  /** `notice`: "input" for a slash command, "output" for what it printed. */
  command: string | null = null;
  /** `recap`: what the user first asked of the session. */
  ask: string | null = null;

  static parse(json: J): HerdrChatItem | null {
    const id = json.str('id');
    const kind = json.str('kind');
    if (id === null || id.length === 0 || kind === null) {
      return null;
    }
    const out = new HerdrChatItem();
    out.id = id;
    if (kind === 'user') {
      out.kind = HerdrChatKind.User;
    } else if (kind === 'assistant') {
      out.kind = HerdrChatKind.Assistant;
    } else if (kind === 'thinking') {
      out.kind = HerdrChatKind.Thinking;
    } else if (kind === 'tool') {
      out.kind = HerdrChatKind.Tool;
    } else if (kind === 'notice') {
      out.kind = HerdrChatKind.Notice;
    } else if (kind === 'recap') {
      out.kind = HerdrChatKind.Recap;
    } else if (kind === 'teammate') {
      out.kind = HerdrChatKind.Teammate;
    } else {
      return null;
    }
    out.text = json.str('text');
    out.queued = json.bool('queued') ?? false;
    out.time = parseIsoOr(json.str('time'));
    out.tool = HerdrChatTool.parse(json.get('tool'));
    const images = json.get('images');
    const list = images === null ? null : images.asArray();
    if (list !== null) {
      for (const img of list) {
        const url = img.str('url');
        if (url !== null && url.length > 0) {
          out.images.push(url);
        }
      }
    }
    out.from = json.str('from');
    out.summary = json.str('summary');
    out.command = json.str('command');
    out.ask = json.str('ask');
    return out;
  }
}

export class HerdrChatPage {
  items: HerdrChatItem[] = [];
  start: number = 0;
  end: number = 0;

  static parse(json: J | null): HerdrChatPage | null {
    if (json === null || !json.isObj()) {
      return null;
    }
    const start = json.num('start');
    const end = json.num('end');
    if (start === null || end === null) {
      return null;
    }
    const out = new HerdrChatPage();
    out.start = Math.trunc(start);
    out.end = Math.trunc(end);
    const items = json.arr('items');
    if (items !== null) {
      for (const item of items) {
        const value = HerdrChatItem.parse(item);
        if (value !== null) {
          out.items.push(value);
        }
      }
    }
    return out;
  }
}

/** A message sent in a herdr chat, as `/api/herdr/chat/turns` lists every
 *  one of the session for the rail: the id its chat item has and its text
 *  cut to 400 characters, as Android's HerdrChatTurn reads it. */
/** A step of the session's plan, as `/api/herdr/chat` and its WS frame
 *  list it (transcript.ts HerdrTodoItem). */
export class HerdrTodo {
  content: string = '';
  status: string = 'pending';
  activeForm: string | null = null;

  static parse(json: J | null): HerdrTodo | null {
    if (json === null || !json.isObj()) {
      return null;
    }
    const content = json.str('content');
    if (content === null || content.length === 0) {
      return null;
    }
    const out = new HerdrTodo();
    out.content = content;
    const status = json.str('status');
    out.status = status === 'in_progress' || status === 'completed' ? status : 'pending';
    out.activeForm = json.str('activeForm');
    return out;
  }

  static list(json: J | null): HerdrTodo[] {
    const out: HerdrTodo[] = [];
    const items = json === null ? null : json.asArray();
    if (items !== null) {
      for (const item of items) {
        const value = HerdrTodo.parse(item);
        if (value !== null) {
          out.push(value);
        }
      }
    }
    return out;
  }
}

/** What the session runs on, as the computer reads it from the transcript
 *  (`readAgentSettings`): the model, its effort, and the permission mode. */
export class HerdrPaneSettings {
  model: string | null = null;
  effort: string | null = null;
  modelProvider: string | null = null;
  permissionMode: string | null = null;
  contextTokens: number | null = null;

  static parse(json: J | null): HerdrPaneSettings | null {
    if (json === null || !json.isObj()) {
      return null;
    }
    const out = new HerdrPaneSettings();
    out.model = json.str('model');
    out.effort = json.str('effort');
    out.modelProvider = json.str('modelProvider');
    out.permissionMode = json.str('permissionMode');
    const tokens = json.num('contextTokens');
    out.contextTokens = tokens === null ? null : Math.trunc(tokens);
    return out;
  }
}

/** One rewind point: the user's message to go back before, and the modes
 *  the session supports there. */
export class HerdrRewindPoint {
  id: string = '';
  text: string = '';
  time: number = 0;
  code: boolean = false;
  modes: string[] = [];

  static parse(json: J): HerdrRewindPoint | null {
    const id = json.str('id');
    if (id === null || id.length === 0) {
      return null;
    }
    const out = new HerdrRewindPoint();
    out.id = id;
    out.text = json.str('text') ?? '';
    out.time = parseIsoOr(json.str('time'));
    out.code = json.bool('code') ?? false;
    const modes = json.arr('modes');
    if (modes !== null) {
      for (const mode of modes) {
        const text = mode.asString();
        if (text !== null) {
          out.modes.push(text);
        }
      }
    }
    return out;
  }
}

export class HerdrRewindInfo {
  supported: boolean = false;
  conversation: boolean = false;
  code: boolean = false;
  points: HerdrRewindPoint[] = [];

  static parse(json: J | null): HerdrRewindInfo {
    const out = new HerdrRewindInfo();
    if (json === null || !json.isObj()) {
      return out;
    }
    out.supported = json.bool('supported') ?? false;
    out.conversation = json.bool('conversation') ?? false;
    out.code = json.bool('code') ?? false;
    const points = json.arr('points');
    if (points !== null) {
      for (const point of points) {
        const value = HerdrRewindPoint.parse(point);
        if (value !== null) {
          out.points.push(value);
        }
      }
    }
    return out;
  }
}

export class HerdrChatTurn {
  id: string = '';
  text: string = '';

  static parse(json: J | null): HerdrChatTurn | null {
    if (json === null || !json.isObj()) {
      return null;
    }
    const id = json.str('id');
    if (id === null || id.length === 0) {
      return null;
    }
    const out = new HerdrChatTurn();
    out.id = id;
    out.text = json.str('text') ?? '';
    return out;
  }

  static list(json: J | null): HerdrChatTurn[] {
    const out: HerdrChatTurn[] = [];
    const items = json === null ? null : json.asArray();
    if (items !== null) {
      for (const item of items) {
        const value = HerdrChatTurn.parse(item);
        if (value !== null) {
          out.push(value);
        }
      }
    }
    return out;
  }
}

export class HerdrQueuedMessage {
  id: string = '';
  text: string = '';

  static parse(json: J): HerdrQueuedMessage | null {
    const id = json.str('id');
    const text = json.str('text');
    if (id === null || text === null) {
      return null;
    }
    const out = new HerdrQueuedMessage();
    out.id = id;
    out.text = text;
    return out;
  }

  static list(json: J | null): HerdrQueuedMessage[] {
    const out: HerdrQueuedMessage[] = [];
    const items = json === null ? null : json.asArray();
    if (items !== null) {
      for (const item of items) {
        const value = HerdrQueuedMessage.parse(item);
        if (value !== null) {
          out.push(value);
        }
      }
    }
    return out;
  }
}

export class AgentChatModel {
  paneID: string;
  backend: Backend;
  items: HerdrChatItem[] = [];
  queued: HerdrQueuedMessage[] = [];
  sending: HerdrChatItem[] = [];
  session: string | null = null;
  phase: string = 'loading';
  errorCode: string = '';
  errorText: string = '';
  generation: number = 0;
  appendTick: number = 0;
  busy: boolean = false;
  /** How many rows the loaded pages added above the first one. */
  olderCount: number = 0;
  loadingOlder: boolean = false;
  /** Every message the session sent, as `/api/herdr/chat/turns` lists
   *  them for the rail; null while unknown (an older computer, a dropped
   *  link), leaving the rail to the loaded messages. */
  turns: HerdrChatTurn[] | null = null;
  turnsKey: string = '';
  busyTurns: boolean = false;
  /** The session's latest plan, from the page and its WS frame. */
  todos: HerdrTodo[] = [];
  /** What the session runs on, from the page's `settings`. */
  settings: HerdrPaneSettings | null = null;
  settingsTick: number = 0;
  private start = 0;
  private end = 0;
  private mustReplace = true;
  private runID = 0;
  private channelAlive = false;
  private sentAs: Map<string, string> = new Map<string, string>();
  private stream: HerdrSocket | null = null;
  private agents: HerdrModel;

  constructor(paneID: string, agents: HerdrModel) {
    this.paneID = paneID;
    this.backend = agents.backend;
    this.agents = agents;
  }

  async run(notify: () => void): Promise<void> {
    const id = ++this.runID;
    while (id === this.runID) {
      const changed = await this.loadLatest(notify);
      if (id !== this.runID) {
        return;
      }
      if (changed) {
        this.mustReplace = true;
        notify();
        continue;
      }
      if (this.phase !== 'ready') {
        await this.wait(1500);
        continue;
      }
      notify();
      const replacement = await this.follow(notify, id);
      if (id !== this.runID) {
        return;
      }
      if (replacement) {
        this.mustReplace = true;
      } else {
        await this.wait(300);
      }
    }
  }

  startOver(): void {
    this.runID++;
    this.closeStream();
    this.mustReplace = true;
  }

  /** Whether pages older than the loaded window may exist: the window's
   *  first row sits at a transcript offset past the file's beginning. */
  hasOlder(): boolean {
    return this.start > 0;
  }

  /** Loads the page before the first row (`before=<start>`), each id once:
   *  a page can overlap what is already here. Returns how many rows it
   *  added. A pane that moved to another session keeps the old page out. */
  async loadEarlier(notify: () => void): Promise<number> {
    if (!this.hasOlder() || this.loadingOlder) {
      return 0;
    }
    this.loadingOlder = true;
    notify();
    const asked = this.generation;
    try {
      const response = await this.backend.get('/api/herdr/chat?pane=' +
        encodeQueryComponent(this.paneID) + '&limit=60&before=' + String(this.start));
      const json = response.json();
      const page = HerdrChatPage.parse(json === null ? null : json.get('page'));
      if (page === null || asked !== this.generation) {
        return 0;
      }
      const seen: Set<string> = new Set<string>(this.items.map((item: HerdrChatItem): string => item.id));
      const fresh: HerdrChatItem[] = [];
      for (const item of page.items) {
        if (!seen.has(item.id)) {
          seen.add(item.id);
          fresh.push(item);
        }
      }
      this.start = page.start;
      if (fresh.length === 0) {
        return 0;
      }
      const next: HerdrChatItem[] = [];
      for (const item of fresh) {
        next.push(item);
      }
      for (const item of this.items) {
        next.push(item);
      }
      this.items = next;
      this.olderCount += fresh.length;
      this.appendTick++;
      notify();
      return fresh.length;
    } catch (e) {
      return 0;
    } finally {
      this.loadingOlder = false;
      notify();
    }
  }

  /** Loads earlier pages (up to 400 items each, matching `/api/herdr/chat`)
   *  until `id` is loaded or history runs out, committing all fetched pages
   *  once so the list does not rebuild on every page. */
  async loadUntil(id: string, notify: () => void): Promise<boolean> {
    const here = (key: string): boolean => this.items.some((item: HerdrChatItem): boolean => item.id === key);
    if (here(id)) {
      return true;
    }
    if (!this.hasOlder() || this.loadingOlder) {
      return false;
    }
    this.loadingOlder = true;
    const asked = this.generation;
    let cursor = this.start;
    const seen: Set<string> = new Set<string>(this.items.map((item: HerdrChatItem): string => item.id));
    const chunks: HerdrChatItem[][] = [];
    let freshCount = 0;
    try {
      let pages = 0;
      let found = false;
      while (pages < 100 && cursor > 0 && !found) {
        pages++;
        const response = await this.backend.get('/api/herdr/chat?pane=' +
          encodeQueryComponent(this.paneID) + '&limit=400&before=' + String(cursor));
        const json = response.json();
        const page = HerdrChatPage.parse(json === null ? null : json.get('page'));
        if (page === null || asked !== this.generation) {
          break;
        }
        const fresh: HerdrChatItem[] = [];
        for (const item of page.items) {
          if (!seen.has(item.id)) {
            seen.add(item.id);
            fresh.push(item);
          }
          if (item.id === id) {
            found = true;
          }
        }
        if (fresh.length > 0) {
          chunks.push(fresh);
          freshCount += fresh.length;
        }
        const next = page.start;
        if (next >= cursor) {
          cursor = next;
          break;
        }
        cursor = next;
      }
      if (chunks.length === 0 || asked !== this.generation) {
        return here(id);
      }
      const next: HerdrChatItem[] = [];
      for (const chunk of chunks) {
        for (const item of chunk) {
          next.push(item);
        }
      }
      for (const item of this.items) {
        next.push(item);
      }
      this.items = next;
      this.start = cursor;
      this.olderCount += freshCount;
      this.appendTick++;
      notify();
      return here(id);
    } catch (e) {
      return here(id);
    } finally {
      this.loadingOlder = false;
      notify();
    }
  }

  /** Asks the computer for every message the session sent (`turns`). A
   *  computer that doesn't list them (an error, or no such route) leaves
   *  the rail to the loaded messages; a dropped link keeps what was known. */
  async loadTurns(notify: () => void): Promise<void> {
    if (this.busyTurns) {
      return;
    }
    this.busyTurns = true;
    const asked = this.session;
    try {
      const response = await this.backend.get('/api/herdr/chat/turns?pane=' +
        encodeQueryComponent(this.paneID));
      const json = response.json();
      const error = json === null ? null : json.get('error');
      if (error !== null && error.isObj()) {
        return;
      }
      const session = json === null ? null : json.str('session_id');
      if (asked !== null && session !== null && session.length > 0 && session !== asked) {
        return;
      }
      if (this.session !== asked) {
        return;
      }
      this.turns = HerdrChatTurn.list(json === null ? null : json.get('turns'));
      notify();
    } catch (e) {
    } finally {
      this.busyTurns = false;
    }
  }

  private closeStream(): void {
    const stream = this.stream;
    this.stream = null;
    this.channelAlive = false;
    if (stream !== null) {
      stream.stop();
    }
  }

  private chatPath(since: number | null, limit: number = 60): string {
    let path = '/api/herdr/chat?pane=' + encodeQueryComponent(this.paneID) + '&limit=' + String(limit);
    if (since !== null) {
      path += '&since=' + String(since);
    }
    return path;
  }

  private async loadLatest(notify: () => void): Promise<boolean> {
    const resume = !this.mustReplace && this.items.length > 0 && this.end > 0;
    try {
      const response = await this.backend.get(this.chatPath(resume ? this.end : null));
      const json = response.json();
      const error = json === null ? null : json.get('error');
      if (error !== null && error.isObj()) {
        const code = error.str('code') ?? 'read_failed';
        if (this.items.length > 0 && (code === 'read_failed' || code === 'pane_not_found')) {
          return false;
        }
        if (code === 'no_agent_session' || code === 'transcript_not_found') {
          // A pane whose agent hasn't begun: an empty chat, ready to send.
          // The first prompt starts the agent (agent.prompt).
          if (this.items.length === 0 && this.queued.length === 0) {
            this.phase = 'ready';
            this.errorCode = code;
            this.errorText = '';
            notify();
            return false;
          }
        }
        if (code !== 'read_failed') {
          this.clearChat();
        }
        this.phase = 'unavailable';
        this.errorCode = code;
        this.errorText = error.str('message') ?? 'No chat transcript for this pane';
        notify();
        return false;
      }
      const page = HerdrChatPage.parse(json === null ? null : json.get('page'));
      if (page === null) {
        if (this.items.length === 0) {
          this.phase = 'failed';
          this.errorCode = '';
          this.errorText = 'The computer answered with HTTP ' + String(response.status);
        }
        notify();
        return false;
      }
      const incomingSession = json === null ? null : json.str('session_id');
      const sessionChanged = incomingSession !== null && this.session !== null && this.session !== incomingSession;
      const shrank = this.end > 0 && page.end < this.end;
      if (resume && (this.mustReplace || sessionChanged || shrank || page.items.length > 200)) {
        this.mustReplace = true;
        return this.loadLatest(notify);
      }
      if (incomingSession !== null && incomingSession.length > 0) {
        this.session = incomingSession;
      }
      const replaced = this.mustReplace || this.items.length === 0 || shrank;
      if (replaced) {
        this.items = [];
        this.start = page.start;
        this.end = page.end;
        this.generation++;
        this.olderCount = 0;
        this.turns = null;
        this.turnsKey = '';
        this.todos = [];
        this.settings = null;
        this.mustReplace = false;
        this.mergeItems(page.items);
      } else {
        this.mergeItems(page.items);
        this.end = Math.max(this.end, page.end);
      }
      const queuedRaw = json === null ? null : json.get('queued');
      this.queued = HerdrQueuedMessage.list(queuedRaw);
      this.todos = HerdrTodo.list(json === null ? null : json.get('todos'));
      this.settings = HerdrPaneSettings.parse(json === null ? null : json.get('settings'));
      this.settingsTick++;
      this.pruneSending();
      this.phase = 'ready';
      this.errorCode = '';
      this.errorText = '';
      notify();
      return false;
    } catch (e) {
      if (this.items.length === 0) {
        this.phase = 'failed';
        this.errorCode = '';
        this.errorText = 'Couldn’t load the chat.';
      }
      notify();
      return false;
    }
  }

  private mergeItems(incoming: HerdrChatItem[]): void {
    for (const item of incoming) {
      const at = this.items.findIndex((existing: HerdrChatItem): boolean => existing.id === item.id);
      if (at >= 0) {
        this.items[at] = item;
      } else {
        this.items.push(item);
        if (item.kind === HerdrChatKind.User) {
          this.arrived(item);
        }
      }
    }
    this.appendTick++;
  }

  private clearChat(): void {
    this.items = [];
    this.queued = [];
    this.session = null;
    this.start = 0;
    this.end = 0;
    this.olderCount = 0;
    this.turns = null;
    this.turnsKey = '';
    this.todos = [];
    this.settings = null;
    this.generation++;
  }

  rowKey(id: string): string {
    return this.sentAs.get(id) ?? id;
  }

  private sendKey(text: string | null): string {
    if (text === null) {
      return '';
    }
    return text.trim().split(/\s+/).filter((part: string): boolean => part.length > 0).join(' ');
  }

  private arrived(item: HerdrChatItem): void {
    if (this.sending.length === 0) {
      return;
    }
    const words = this.sendKey(item.text);
    const at = this.sending.findIndex((sending: HerdrChatItem): boolean =>
      this.sendKey(sending.text) === words);
    if (at < 0) {
      return;
    }
    const key = this.sending[at].id;
    this.sentAs.set(item.id, key);
    this.sending = this.sending.filter((sending: HerdrChatItem): boolean => sending.id !== key);
  }

  private dropSending(id: string): void {
    this.sending = this.sending.filter((item: HerdrChatItem): boolean => item.id !== id);
  }

  private pruneSending(): void {
    const here = new Set<string>(this.items.map((item: HerdrChatItem): string => item.id));
    const kept = new Map<string, string>();
    this.sentAs.forEach((key: string, id: string) => {
      if (here.has(id)) {
        kept.set(id, key);
      }
    });
    this.sentAs = kept;
  }

  private async follow(notify: () => void, id: number): Promise<boolean> {
    this.closeStream();
    const path = '/ws/herdr/chat?pane=' + encodeQueryComponent(this.paneID) + '&from=' + String(this.end);
    const socket = new HerdrSocket(this.backend, (message: J): boolean => {
      return this.handleChatMessage(message, notify, id);
    }, path);
    this.stream = socket;
    socket.start();
    this.channelAlive = true;
    // A pane whose agent hasn't begun has no transcript yet: the chat WS
    // never connects. Give it a few seconds, then go back to reading so a
    // session that starts meanwhile is picked up.
    let waited = 0;
    while (id === this.runID && this.channelAlive) {
      if (socket.everConnected && !socket.connected) {
        this.channelAlive = false;
      }
      waited += 1000;
      if (!socket.everConnected && waited >= 5000) {
        this.channelAlive = false;
      }
      await this.wait(1000);
    }
    return this.mustReplace;
  }

  private handleChatMessage(message: J, notify: () => void, id: number): boolean {
    if (id !== this.runID) {
      return false;
    }
    const kind = message.str('type');
    if (kind === 'tick') {
      const end = message.num('end');
      if (end !== null && this.end > 0 && end < this.end) {
        this.mustReplace = true;
        this.channelAlive = false;
      }
      return true;
    }
    if (kind === 'items') {
      const items = message.arr('items');
      if (items !== null) {
        const fresh: HerdrChatItem[] = [];
        for (const item of items) {
          const value = HerdrChatItem.parse(item);
          if (value !== null) {
            fresh.push(value);
          }
        }
        this.mergeItems(fresh);
      }
      const end = message.num('end');
      if (end !== null) {
        this.end = Math.trunc(end);
      }
      this.pruneSending();
      notify();
      return true;
    }
    if (kind === 'queued') {
      this.queued = HerdrQueuedMessage.list(message.get('queued'));
      this.pruneSending();
      notify();
      return true;
    }
    if (kind === 'todos') {
      this.todos = HerdrTodo.list(message.get('todos'));
      notify();
      return true;
    }
    if (kind === 'session_changed') {
      this.mustReplace = true;
      this.channelAlive = false;
      return false;
    }
    return true;
  }

  async send(text: string, notify: () => void): Promise<boolean> {
    const trimmed = text.trim();
    if (trimmed.length === 0 || this.busy) {
      return false;
    }
    const optimistic = new HerdrChatItem();
    optimistic.id = 'sending-' + randomUuid();
    optimistic.kind = HerdrChatKind.User;
    optimistic.text = trimmed;
    this.sending.push(optimistic);
    this.busy = true;
    notify();
    try {
      await this.agents.prompt(this.paneID, trimmed);
      // Starting an agent from a cold pane can take a while; hold the
      // optimistic row until the transcript has it, or this long passes.
      setTimeout(() => {
        this.dropSending(optimistic.id);
        notify();
      }, 20000);
      return true;
    } catch (e) {
      this.sending = this.sending.filter((item: HerdrChatItem): boolean => item.id !== optimistic.id);
      return false;
    } finally {
      this.busy = false;
      notify();
    }
  }

  async stop(notify: () => void): Promise<boolean> {
    try {
      await this.agents.stopPane(this.paneID);
      return true;
    } catch (e) {
      return false;
    }
  }

  /** Whether going back before a message is supported here, and the modes
   *  each point offers (`/api/herdr/rewind/points`). */
  async rewindPoints(): Promise<HerdrRewindInfo> {
    const response = await this.backend.get('/api/herdr/rewind/points?pane=' +
      encodeQueryComponent(this.paneID));
    return HerdrRewindInfo.parse(response.json());
  }

  /** Rewinds the session to before one of the user's messages
   *  (`mode`: both, conversation, or code only). */
  async takeBack(messageId: string, mode: string): Promise<boolean> {
    const body = new Map<string, J>();
    body.set('pane_id', J.vStr(this.paneID));
    body.set('message_id', J.vStr(messageId));
    body.set('mode', J.vStr(mode));
    const response = await this.backend.post('/api/herdr/rewind', J.vObj(body));
    const json = response.json();
    return json !== null && json.get('error') === null;
  }

  /** The question waiting on the pane's screen, parsed off its text
   *  (`pane.read`), or null when none waits. */
  async readPrompt(): Promise<PendingPrompt | null> {
    const params = new Map<string, J>();
    params.set('pane_id', J.vStr(this.paneID));
    params.set('source', J.vStr('visible'));
    params.set('format', J.vStr('text'));
    const result = await this.agents.rpc('pane.read', J.vObj(params));
    const read = result.get('read');
    const text = read === null ? null : read.str('text');
    if (text === null || text.length === 0) {
      return null;
    }
    return parsePrompt(text);
  }

  /** Answers what waits on the screen: an option by its number (1-based),
   *  or the user's own words, submitted (`/api/herdr/answer`). Returns the
   *  question that waits now, if any. */
  async answer(option: number | null, text: string | null, submit: boolean): Promise<PendingPrompt | null> {
    const body = new Map<string, J>();
    body.set('pane', J.vStr(this.paneID));
    if (option !== null) {
      body.set('option', J.vNum(option));
    }
    if (text !== null) {
      body.set('text', J.vStr(text));
    }
    if (submit) {
      body.set('submit', J.vBool(true));
    }
    const response = await this.backend.post('/api/herdr/answer', J.vObj(body));
    const json = response.json();
    if (json === null) {
      return null;
    }
    // What waits now, if anything: a multiple-choice question stays until Submit.
    return this.readPrompt();
  }

  private wait(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(resolve, ms);
    });
  }
}
