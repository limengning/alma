import { parseIsoOr } from '../Bytes';
import { Backend } from '../Backend';
import { Idempotency } from '../Backend';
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

export class HerdrApiError extends Error {
  code: string;

  constructor(message: string, code: string) {
    super(message);
    this.code = code;
  }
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
      this.notify();
      return true;
    }
    if (kind === 'herdr') {
      const online = message.bool('online') ?? true;
      this.online = online;
      this.offlineReason = online ? '' : (message.str('reason') ?? '');
      if (!online) {
        this.snapshot = new HerdrSnapshot();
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
        this.mustReplace = false;
        this.mergeItems(page.items);
      } else {
        this.mergeItems(page.items);
        this.end = Math.max(this.end, page.end);
      }
      const queuedRaw = json === null ? null : json.get('queued');
      this.queued = HerdrQueuedMessage.list(queuedRaw);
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
    while (id === this.runID && this.channelAlive) {
      if (socket.everConnected && !socket.connected) {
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
      setTimeout(() => {
        this.dropSending(optimistic.id);
        notify();
      }, 5000);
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

  private wait(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(resolve, ms);
    });
  }
}
