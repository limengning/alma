import { fileIo } from '@kit.CoreFileKit';
import { utf8Decode, utf8Encode } from './Bytes';
import { J } from './Json';
import {
  ChatMessage,
  ChatThread,
  Part,
  PartKind,
  ThreadListing,
  Workspace
} from './Models';
import { Store } from './Store';

export class CachedConversation {
  thread: ChatThread;
  messages: ChatMessage[];

  constructor(thread: ChatThread, messages: ChatMessage[]) {
    this.thread = thread;
    this.messages = messages;
  }
}

export class CachedThreadList {
  threads: ChatThread[];
  workspaces: Workspace[];
  listing: ThreadListing | null;

  constructor(threads: ChatThread[], workspaces: Workspace[], listing: ThreadListing | null) {
    this.threads = threads;
    this.workspaces = workspaces;
    this.listing = listing;
  }
}

class LastListState {
  etag: string | null = null;
  workspacesKey: string = '';
  changes: number = 0;

  constructor(etag: string | null, workspacesKey: string, changes: number) {
    this.etag = etag;
    this.workspacesKey = workspacesKey;
    this.changes = changes;
  }
}

class CacheFile {
  path: string = '';
  used: number = 0;

  constructor(path: string, used: number) {
    this.path = path;
    this.used = used;
  }
}

export class ThreadCache {
  static readonly messageLimit: number = 60;
  static readonly threadLimit: number = 40;
  static readonly changesLimit: number = 48 * 1024;
  private static readonly hotLimit: number = 24;
  private static readonly maxFileBytes: number = 64 * 1024 * 1024;
  private static hot: Map<string, CachedConversation> = new Map<string, CachedConversation>();
  private static hotOrder: string[] = [];
  private static lastLists: Map<string, LastListState> = new Map<string, LastListState>();

  readonly dir: string;

  constructor(mac: string | null) {
    this.dir = ThreadCache.directoryFor(mac);
  }

  private static safe(value: string): string {
    let out = '';
    for (let i = 0; i < value.length; i++) {
      const c = value.charCodeAt(i);
      const keep = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c === 45;
      out += keep ? value.charAt(i) : '_';
    }
    return out.length > 0 ? out : '_';
  }

  private static directoryFor(mac: string | null): string {
    const base = Store.cacheDir();
    if (base.length === 0 || mac === null || mac.length === 0) {
      return '';
    }
    return base + '/threads/' + ThreadCache.safe(mac);
  }

  private ensureDir(): boolean {
    if (this.dir.length === 0) {
      return false;
    }
    try {
      if (fileIo.accessSync(this.dir)) {
        return true;
      }
      fileIo.mkdirSync(this.dir, true);
      return true;
    } catch (e) {
      return false;
    }
  }

  private listPath(): string {
    return this.dir + '/list.json';
  }

  private changesPath(): string {
    return this.dir + '/list-changes.jsonl';
  }

  private conversationPath(threadId: string): string {
    return this.dir + '/thread-' + ThreadCache.safe(threadId) + '.json';
  }

  private static usedMs(mtime: number): number {
    return mtime < 100000000000 ? mtime * 1000 : mtime;
  }

  private static removeFile(path: string): void {
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (e) {
    }
  }

  private static readText(path: string): string | null {
    try {
      if (!fileIo.accessSync(path)) {
        return null;
      }
      const stat = fileIo.statSync(path);
      if (!stat.isFile() || stat.size <= 0 || stat.size > ThreadCache.maxFileBytes) {
        return null;
      }
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      let text: string | null = null;
      try {
        const buf = new ArrayBuffer(stat.size);
        const n = fileIo.readSync(file.fd, buf);
        if (n > 0) {
          text = utf8Decode(new Uint8Array(buf, 0, n));
        }
      } finally {
        fileIo.closeSync(file);
      }
      return text;
    } catch (e) {
      return null;
    }
  }

  private static writeText(path: string, text: string): boolean {
    const tmp = path + '.tmp';
    try {
      const data = utf8Encode(text);
      const copy = new ArrayBuffer(data.length);
      new Uint8Array(copy).set(data);
      const file = fileIo.openSync(tmp, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      let ok = false;
      try {
        const n = fileIo.writeSync(file.fd, copy);
        ok = n === data.length;
      } finally {
        fileIo.closeSync(file);
      }
      if (!ok) {
        ThreadCache.removeFile(tmp);
        return false;
      }
      fileIo.renameSync(tmp, path);
      return true;
    } catch (e) {
      ThreadCache.removeFile(tmp);
      return false;
    }
  }

  private static objectMap(raw: J): Map<string, J> {
    const map = new Map<string, J>();
    if (raw.isObj()) {
      raw.o.forEach((v: J, k: string) => {
        map.set(k, v);
      });
    }
    return map;
  }

  private static strOrNull(value: string | null): J {
    return value === null ? J.vNull() : J.vStr(value);
  }

  private static threadJSON(t: ChatThread): J {
    const map = ThreadCache.objectMap(t.raw);
    map.set('id', J.vStr(t.id));
    map.set('title', J.vStr(t.title));
    map.set('model', ThreadCache.strOrNull(t.model));
    map.set('reasoningEffort', ThreadCache.strOrNull(t.reasoningEffort));
    map.set('fastMode', t.fastMode === null ? J.vNull() : J.vBool(t.fastMode));
    map.set('isFavorited', J.vBool(t.isFavorited));
    map.set('workspaceId', ThreadCache.strOrNull(t.workspaceId));
    map.set('isGenerating', J.vBool(false));
    return J.vObj(map);
  }

  private static workspaceJSON(w: Workspace): J {
    const map = new Map<string, J>();
    map.set('id', J.vStr(w.id));
    map.set('name', J.vStr(w.name));
    map.set('path', J.vStr(w.path));
    map.set('isTemporary', J.vBool(w.isTemporary));
    map.set('isSession', J.vBool(w.isSession));
    map.set('isWorktree', J.vBool(w.isWorktree));
    map.set('parentWorkspaceId', ThreadCache.strOrNull(w.parentWorkspaceId));
    map.set('threadCount', J.vNum(w.threadCount));
    if (w.folders.length > 0) {
      const folders: J[] = [];
      for (const f of w.folders) {
        folders.push(J.vStr(f));
      }
      map.set('additionalPaths', J.vArr(folders));
    }
    if (w.remoteHostId !== null) {
      map.set('remoteHostId', J.vStr(w.remoteHostId));
    }
    return J.vObj(map);
  }

  private static partJSON(p: Part): J {
    const map = ThreadCache.objectMap(p.raw);
    if (!map.has('type')) {
      if (p.kind === PartKind.TEXT) {
        map.set('type', J.vStr('text'));
      } else if (p.kind === PartKind.REASONING) {
        map.set('type', J.vStr('reasoning'));
      } else if (p.kind === PartKind.FILE) {
        map.set('type', J.vStr('file'));
      } else if (p.kind === PartKind.STEP_START) {
        map.set('type', J.vStr('step-start'));
      } else if (p.kind === PartKind.TOOL) {
        map.set('type', J.vStr('dynamic-tool'));
        if (p.toolName !== null) {
          map.set('toolName', J.vStr(p.toolName));
        }
      } else if (p.otherType.length > 0) {
        map.set('type', J.vStr(p.otherType));
      }
    }
    if (p.kind === PartKind.TEXT || p.kind === PartKind.REASONING) {
      map.set('text', J.vStr(p.text));
    }
    if (p.kind === PartKind.TOOL) {
      if (!p.input.isNull()) {
        map.set('input', p.input);
      }
      if (!p.output.isNull()) {
        map.set('output', p.output);
      }
      if (p.errorText !== null) {
        map.set('errorText', J.vStr(p.errorText));
      }
      if (p.streamingOutput !== null) {
        const so = new Map<string, J>();
        so.set('stdout', J.vStr(p.streamingOutput.stdout));
        so.set('stderr', J.vStr(p.streamingOutput.stderr));
        map.set('streamingOutput', J.vObj(so));
      }
    }
    if (p.state !== null) {
      map.set('state', J.vStr(p.state === 'streaming' ? 'done' : p.state));
    }
    if (p.reasoningDuration !== null) {
      map.set('reasoningDurationMs', J.vNum(p.reasoningDuration * 1000));
    }
    return J.vObj(map);
  }

  private static messageJSON(m: ChatMessage): J {
    const meta = ThreadCache.objectMap(m.metadata.raw);
    if (m.metadata.slotId !== null) {
      meta.set('slotId', J.vStr(m.metadata.slotId));
    }
    if (m.metadata.reactions.length > 0 || meta.has('reactions')) {
      const reactions: J[] = [];
      for (const r of m.metadata.reactions) {
        reactions.push(r.json());
      }
      meta.set('reactions', J.vArr(reactions));
    }
    const body = new Map<string, J>();
    body.set('role', J.vStr(m.role));
    const parts: J[] = [];
    for (const p of m.parts) {
      parts.push(ThreadCache.partJSON(p));
    }
    body.set('parts', J.vArr(parts));
    const out = new Map<string, J>();
    out.set('id', J.vStr(m.id));
    out.set('threadId', J.vStr(m.threadId));
    out.set('createdAt', J.vStr(new Date(m.createdAt).toISOString()));
    out.set('message', J.vObj(body));
    out.set('metadata', J.vObj(meta));
    return J.vObj(out);
  }

  private static listJSON(listing: ThreadListing, workspaces: Workspace[]): J {
    const threads: J[] = [];
    const generating: J[] = [];
    for (const t of listing.threads) {
      threads.push(ThreadCache.threadJSON(t));
      if (t.isGenerating) {
        generating.push(J.vStr(t.id));
      }
    }
    const ws: J[] = [];
    for (const w of workspaces) {
      ws.push(ThreadCache.workspaceJSON(w));
    }
    const map = new Map<string, J>();
    map.set('etag', ThreadCache.strOrNull(listing.etag));
    map.set('threads', J.vArr(threads));
    map.set('workspaces', J.vArr(ws));
    map.set('generating', J.vArr(generating));
    return J.vObj(map);
  }

  private static workspacesKey(workspaces: Workspace[]): string {
    const arr: J[] = [];
    for (const w of workspaces) {
      arr.push(ThreadCache.workspaceJSON(w));
    }
    return J.vArr(arr).text();
  }

  private static changeLine(listing: ThreadListing): string {
    const map = new Map<string, J>();
    map.set('etag', ThreadCache.strOrNull(listing.etag));
    if (listing.change !== null) {
      map.set('change', listing.change);
    }
    return J.vObj(map).text() + '\n';
  }

  private static appendChange(path: string, line: string, expectedSize: number): boolean {
    let existing = '';
    if (expectedSize > 0) {
      const text = ThreadCache.readText(path);
      if (text === null) {
        return false;
      }
      if (utf8Encode(text).length !== expectedSize) {
        return false;
      }
      existing = text;
    }
    return ThreadCache.writeText(path, existing + line);
  }

  private static remember(path: string, conversation: CachedConversation): void {
    const at = ThreadCache.hotOrder.indexOf(path);
    if (at >= 0) {
      ThreadCache.hotOrder.splice(at, 1);
    }
    ThreadCache.hotOrder.push(path);
    ThreadCache.hot.set(path, conversation);
    while (ThreadCache.hotOrder.length > ThreadCache.hotLimit) {
      const old = ThreadCache.hotOrder.shift();
      if (old !== undefined) {
        ThreadCache.hot.delete(old);
      }
    }
  }

  private static forgetHot(path: string): void {
    ThreadCache.hot.delete(path);
    const at = ThreadCache.hotOrder.indexOf(path);
    if (at >= 0) {
      ThreadCache.hotOrder.splice(at, 1);
    }
  }

  list(): CachedThreadList | null {
    if (this.dir.length === 0) {
      return null;
    }
    const text = ThreadCache.readText(this.listPath());
    if (text === null) {
      return null;
    }
    const json = J.parse(text);
    if (json === null || !json.isObj()) {
      return null;
    }
    const threads: ChatThread[] = [];
    const rows = json.arr('threads') ?? [];
    for (const row of rows) {
      const t = ChatThread.parse(row);
      if (t !== null) {
        t.isGenerating = false;
        threads.push(t);
      }
    }
    if (threads.length === 0) {
      return null;
    }
    const workspaces: Workspace[] = [];
    const wsRows = json.arr('workspaces') ?? [];
    for (const row of wsRows) {
      const w = Workspace.parse(row);
      if (w !== null) {
        workspaces.push(w);
      }
    }
    const etag = json.str('etag');
    if (etag === null) {
      return new CachedThreadList(threads, workspaces, null);
    }
    const generating = new Set<string>();
    const genRows = json.arr('generating') ?? [];
    for (const g of genRows) {
      const id = g.asString();
      if (id !== null) {
        generating.add(id);
      }
    }
    const listingThreads: ChatThread[] = [];
    for (const t of threads) {
      if (generating.has(t.id)) {
        const c = t.clone();
        c.isGenerating = true;
        listingThreads.push(c);
      } else {
        listingThreads.push(t);
      }
    }
    let listing = new ThreadListing(etag, listingThreads, null);
    const changesText = ThreadCache.readText(this.changesPath());
    let consumed = 0;
    let allConsumed = true;
    if (changesText !== null) {
      let start = 0;
      while (start < changesText.length) {
        const nl = changesText.indexOf('\n', start);
        if (nl < 0) {
          allConsumed = false;
          break;
        }
        const line = changesText.substring(start, nl);
        start = nl + 1;
        if (line.length === 0) {
          allConsumed = false;
          break;
        }
        const entry = J.parse(line);
        if (entry === null || !entry.isObj()) {
          allConsumed = false;
          break;
        }
        const nextEtag = entry.str('etag');
        const change = entry.get('change');
        if (nextEtag === null || change === null) {
          allConsumed = false;
          break;
        }
        const next = listing.withDelta(change, nextEtag);
        if (next === null) {
          allConsumed = false;
          break;
        }
        listing = next;
        consumed += utf8Encode(line + '\n').length;
      }
    }
    if (allConsumed) {
      ThreadCache.lastLists.set(
        this.dir,
        new LastListState(listing.etag, ThreadCache.workspacesKey(workspaces), consumed)
      );
    }
    const display: ChatThread[] = [];
    for (const t of listing.threads) {
      if (t.isGenerating) {
        const c = t.clone();
        c.isGenerating = false;
        display.push(c);
      } else {
        display.push(t);
      }
    }
    return new CachedThreadList(display, workspaces, listing);
  }

  save(listing: ThreadListing, workspaces: Workspace[]): void {
    if (this.dir.length === 0 || !this.ensureDir()) {
      return;
    }
    const listPath = this.listPath();
    const changesPath = this.changesPath();
    const workspacesKey = ThreadCache.workspacesKey(workspaces);
    let exists = false;
    try {
      exists = fileIo.accessSync(listPath);
    } catch (e) {
      exists = false;
    }
    const last = ThreadCache.lastLists.get(this.dir);
    if (exists && last !== undefined && listing.etag !== null &&
      last.etag === listing.etag && last.workspacesKey === workspacesKey) {
      return;
    }
    if (exists && last !== undefined && last.workspacesKey === workspacesKey &&
      listing.etag !== null && last.etag !== null && listing.change !== null &&
      listing.change.str('base') === last.etag) {
      const line = ThreadCache.changeLine(listing);
      const added = utf8Encode(line).length;
      if (last.changes + added <= ThreadCache.changesLimit &&
        ThreadCache.appendChange(changesPath, line, last.changes)) {
        last.etag = listing.etag;
        last.changes += added;
        return;
      }
    }
    ThreadCache.removeFile(changesPath);
    const text = ThreadCache.listJSON(listing, workspaces).text();
    if (ThreadCache.writeText(listPath, text)) {
      ThreadCache.lastLists.set(this.dir, new LastListState(listing.etag, workspacesKey, 0));
    } else {
      ThreadCache.lastLists.delete(this.dir);
    }
  }

  conversation(threadId: string): CachedConversation | null {
    if (this.dir.length === 0) {
      return null;
    }
    const path = this.conversationPath(threadId);
    const hot = ThreadCache.hot.get(path);
    if (hot !== undefined) {
      return hot;
    }
    const text = ThreadCache.readText(path);
    if (text === null) {
      return null;
    }
    const json = J.parse(text);
    if (json === null || !json.isObj()) {
      return null;
    }
    const tj = json.get('thread');
    if (tj === null) {
      return null;
    }
    const thread = ChatThread.parse(tj);
    if (thread === null) {
      return null;
    }
    const messages: ChatMessage[] = [];
    const rows = json.arr('messages') ?? [];
    for (const row of rows) {
      const m = ChatMessage.parse(row);
      if (m !== null) {
        messages.push(m);
      }
    }
    const conversation = new CachedConversation(thread, messages);
    ThreadCache.remember(path, conversation);
    return conversation;
  }

  saveConversation(thread: ChatThread, messages: ChatMessage[]): void {
    if (this.dir.length === 0 || !this.ensureDir()) {
      return;
    }
    const kept: ChatMessage[] = [];
    for (const m of messages) {
      if (!m.isOptimistic()) {
        kept.push(m);
      }
    }
    const tail = kept.length > ThreadCache.messageLimit ? kept.slice(kept.length - ThreadCache.messageLimit) : kept;
    const messageRows: J[] = [];
    for (const m of tail) {
      messageRows.push(ThreadCache.messageJSON(m));
    }
    const threadJson = ThreadCache.threadJSON(thread);
    const map = new Map<string, J>();
    map.set('thread', threadJson);
    map.set('messages', J.vArr(messageRows));
    const path = this.conversationPath(thread.id);
    if (!ThreadCache.writeText(path, J.vObj(map).text())) {
      return;
    }
    const savedThread = ChatThread.parse(threadJson);
    const savedMessages: ChatMessage[] = [];
    for (const row of messageRows) {
      const m = ChatMessage.parse(row);
      if (m !== null) {
        savedMessages.push(m);
      }
    }
    if (savedThread !== null) {
      ThreadCache.remember(path, new CachedConversation(savedThread, savedMessages));
    } else {
      ThreadCache.forgetHot(path);
    }
    this.prune();
  }

  remove(threadId: string): void {
    if (this.dir.length === 0) {
      return;
    }
    const path = this.conversationPath(threadId);
    ThreadCache.removeFile(path);
    ThreadCache.forgetHot(path);
  }

  private prune(): void {
    if (this.dir.length === 0) {
      return;
    }
    let names: string[] = [];
    try {
      names = fileIo.listFileSync(this.dir);
    } catch (e) {
      return;
    }
    const files: CacheFile[] = [];
    for (const name of names) {
      if (!name.startsWith('thread-') || !name.endsWith('.json')) {
        continue;
      }
      const path = this.dir + '/' + name;
      try {
        const st = fileIo.statSync(path);
        if (st.isFile()) {
          files.push(new CacheFile(path, ThreadCache.usedMs(st.mtime)));
        }
      } catch (e) {
      }
    }
    if (files.length <= ThreadCache.threadLimit) {
      return;
    }
    files.sort((a: CacheFile, b: CacheFile): number => a.used - b.used);
    const removeCount = files.length - ThreadCache.threadLimit;
    for (let i = 0; i < removeCount; i++) {
      ThreadCache.removeFile(files[i].path);
      ThreadCache.forgetHot(files[i].path);
    }
  }

  static clearMac(mac: string | null): void {
    const dir = ThreadCache.directoryFor(mac);
    if (dir.length === 0) {
      return;
    }
    ThreadCache.lastLists.delete(dir);
    try {
      const names = fileIo.listFileSync(dir);
      for (const name of names) {
        const path = dir + '/' + name;
        ThreadCache.removeFile(path);
        ThreadCache.forgetHot(path);
      }
    } catch (e) {
    }
  }
}
