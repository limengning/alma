import { AppModel } from '../core/AppModel';
import { Attachments, PickResult } from '../core/Attachments';
import { BrowserLive } from '../core/BrowserLive';
import { ComposerDrafts } from '../core/ComposerDrafts';
import { errorMessage } from '../core/Errors';
import { PendingApproval, PendingQuestion, QuestionAnswer, QuestionOption, UserQuestion } from '../core/Handoff';
import { J } from '../core/Json';
import { LiveLang, LiveLangs, LiveMode, LiveTranslator } from '../core/LiveTranslate';
import { ChatMessage, MessageRole, ModelInfo, OutgoingFile, Part, ScheduledSend, VoiceNote, Workspace } from '../core/Models';
import { QuickPhrases } from '../core/QuickPhrases';
import { RefToken, allocateLabel, materializeReferences, pruneTokens, unmaterializeReferences } from '../core/RefTokens';
import { RowKeys } from '../core/ThreadLedger';
import { ComposerFile, QueuedSend, SlashItem, ThreadModel } from '../core/ThreadModel';
import { VoiceNoteFiles } from '../core/VoiceNotes';
import { VoiceOut } from '../core/VoiceOut';
import { VoiceNotePlayer } from '../core/VoicePlayer';
import { VoiceRecorder } from '../core/VoiceRecorder';
import { fileKind } from './FileCard';
import { BrowserPip } from './BrowserLiveView';
import { MessageRow, MessageRowState } from './MessageRow';
import { formatTokens, Palette, Theme } from './Theme';

function messageSignature(m: ChatMessage): string {
  let s = m.id + '|' + m.role + '|' + String(m.metadata.versionIndex ?? -1) + '|' +
    String(m.metadata.versionCount ?? -1) + '|' +
    String(m.metadata.reactions.length) + '|' + (m.isOptimistic() ? '1' : '0') + '|' +
    (m.metadata.isCompactionIndicator ? '1' : '0') + '|' +
    (m.metadata.isCompactionSummary ? '1' : '0') + '|' +
    (m.metadata.replyTo === null ? '' : m.metadata.replyTo.excerpt);
  for (const p of m.parts) {
    const len = p.text.length;
    const edge = len > 0 ? String(p.text.charCodeAt(0)) + ',' + String(p.text.charCodeAt(len - 1)) : '';
    s += '|' + p.kind + ':' + String(len) + ':' + edge + ':' + (p.state ?? '') + ':' +
      String(p.errorText === null ? -1 : p.errorText.length) + ':' + (p.output.isNull() ? 'o0' : 'o1') + ':' +
      (p.input.isNull() ? 'i0' : 'i1') + ':' +
      String((p.url ?? '').length) + ':' + (p.filename ?? '') + ':' + (p.mediaType ?? '');
    if (p.streamingOutput !== null) {
      s += ':' + String(p.streamingOutput.stdout.length) + ':' + String(p.streamingOutput.stderr.length);
    }
  }
  const voiceJson = m.metadata.raw.get('voice');
  s += '|v:' + (voiceJson === null ? '' : voiceJson.text());
  return s;
}

@Component
export struct ChatView {
  private app: AppModel = AppModel.shared();
  private listener: () => void = () => {};
  @State tick: number = 0;
  @State rows: MessageRowState[] = [];
  @State draft: string = '';
  @State attachments: ComposerFile[] = [];
  @State attachMenu: boolean = false;
  @State sheet: string = '';
  @State renameText: string = '';
  @State scheduleText: string = '';
  @State scheduleAt: number = 0;
  @State optimizing: boolean = false;
  @State optimizeUndoOriginal: string | null = null;
  @State optimizeUndoText: string | null = null;
  @State phraseText: string = '';
  @State questionRequestId: string = '';
  @State questionAnswers: QuestionAnswer[] = [];
  @State handoffBusy: boolean = false;
  @State clock: number = 0;
  @State voiceTick: number = 0;
  @State swipeOffset: number = 0;
  @State slashItems: SlashItem[] = [];
  @State pipArmed: boolean = false;
  @State pipDismissed: boolean = false;
  @State pipThread: string = '';
  @State liveVersion: number = 0;
  private slashFetched: boolean = false;
  private lastGenerating: boolean = false;
  private liveTr: LiveTranslator = LiveTranslator.shared();
  private liveListenerId: string = '';
  private liveListener: () => void = () => {};
  @State refResults: RefToken[] = [];
  @State refKinds: string[] = [];
  private refTokens: RefToken[] = [];
  private refKindsFetched: boolean = false;
  private refSearchSeq: number = 0;
  private refSearchTimer: number = -1;

  private model: ThreadModel | null = null;
  private rowCache: Map<string, MessageRowState> = new Map<string, MessageRowState>();
  private lastModel: ThreadModel | null = null;
  private lastRefillToken: number = -1;
  private lastEditId: string | null = null;
  private lastDraftKey: string | null = null;
  private initialScrolled: boolean = false;
  private followBottom: boolean = true;
  private followTimer: number = -1;
  private lastUsageAt: number = 0;
  private usageTag: string = '';
  private retryTimer: number = -1;
  private scroller: Scroller = new Scroller();
  private recListener: () => void = () => {};
  private lastRecErrorSerial: number = 0;
  private finishingVoice: boolean = false;
  private transcribingVoice: boolean = false;
  private pendingVoicePath: string = '';
  private voiceRun: number = 0;
  private voiceOutListener: () => void = () => {};
  private autoReadTimer: number = -1;
  private autoReadKey: string = '';
  private lastModelThreadId: string = '';
  private optimizeGeneration: number = 0;

  aboutToAppear(): void {
    this.listener = () => {
      this.tick = this.app.tick;
      this.sync();
      this.syncQuestionAnswers();
    };
    this.app.addListener('chat-view', this.listener);
    this.liveListenerId = 'chat-view-live';
    this.liveListener = () => {
      this.liveVersion++;
    };
    this.liveTr.addListener(this.liveListenerId, this.liveListener);
    this.liveTr.attach(this.app.backend);
    this.lastRecErrorSerial = this.rec().errorSerial;
    this.recListener = () => {
      this.onRecorderUpdate();
    };
    this.rec().addListener('chat-view-recorder', this.recListener);
    this.voiceOutListener = () => {
      this.checkVoiceFailure();
    };
    VoiceOut.shared().addListener('chat-view-voice', this.voiceOutListener);
    this.sync();
  }

  aboutToDisappear(): void {
    this.app.removeListener('chat-view');
    this.liveTr.removeListener(this.liveListenerId);
    BrowserLive.shared().release();
    this.rec().removeListener('chat-view-recorder');
    VoiceOut.shared().removeListener('chat-view-voice');
    ComposerDrafts.flush();
    this.voiceRun++;
    this.finishingVoice = false;
    this.cancelTranscription();
    this.stopAutoReadTimer();
    this.rec().cancel();
    this.player().stop();
    const m = this.model;
    if (m !== null) {
      VoiceOut.shared().leave(m.threadId);
    } else {
      VoiceOut.shared().stop();
    }
    this.stopRetryTimer();
    this.stopFollowTimer();
  }

  private rec(): VoiceRecorder {
    return VoiceRecorder.shared();
  }

  private player(): VoiceNotePlayer {
    return VoiceNotePlayer.shared();
  }

  private onRecorderUpdate(): void {
    this.voiceTick = this.voiceTick + 1;
    const r = this.rec();
    if (r.errorSerial !== this.lastRecErrorSerial) {
      this.lastRecErrorSerial = r.errorSerial;
      const message = r.lastError === null || r.lastError.length === 0 ? 'The recording stopped.' : r.lastError;
      this.alert('Voice message', message);
    }
    if (r.phase === 'recording' && r.elapsed() >= VoiceRecorder.maxDurationMs && !this.finishingVoice) {
      this.finishVoice(true);
    }
  }

  private checkVoiceFailure(): void {
    const why = VoiceOut.shared().failure;
    if (why === null || why.length === 0) {
      return;
    }
    VoiceOut.shared().dismissFailure();
    this.alert(VoiceOut.failureTitle, why);
  }

  private stopAutoReadTimer(): void {
    if (this.autoReadTimer >= 0) {
      clearTimeout(this.autoReadTimer);
      this.autoReadTimer = -1;
    }
    this.autoReadKey = '';
  }

  private cancelTranscription(): void {
    if (!this.transcribingVoice && this.pendingVoicePath.length === 0) {
      return;
    }
    this.voiceRun++;
    this.transcribingVoice = false;
    const path = this.pendingVoicePath;
    this.pendingVoicePath = '';
    VoiceNoteFiles.remove(path);
    this.voiceTick = this.voiceTick + 1;
  }

  private stopVoiceForSwitch(): void {
    this.voiceRun++;
    this.finishingVoice = false;
    this.cancelTranscription();
    this.rec().cancel();
    this.player().stop();
    this.stopAutoReadTimer();
    VoiceOut.shared().stop();
  }

  private p(): Palette {
    const dark = this.tick >= 0 ? this.app.darkTheme() : false;
    return Theme.palette(dark);
  }

  private foldingTools(): string {
    return this.tick >= 0 ? this.app.settings.toolCardDefaultExpand : 'auto';
  }

  private foldsThinking(): boolean {
    return this.tick >= 0 ? this.app.settings.autoCollapseReasoning : false;
  }

  private onSwipeStart(): void {
    this.swipeOffset = 0;
  }

  private onSwipeUpdate(event: GestureEvent): void {
    if (this.sheet.length > 0) {
      return;
    }
    const dx = event.offsetX > 0 ? event.offsetX : 0;
    this.swipeOffset = dx > 96 ? 96 : dx;
  }

  private onSwipeEnd(): void {
    const passed = this.swipeOffset >= 72;
    this.swipeOffset = 0;
    if (passed && this.sheet.length === 0) {
      const m = this.model;
      this.stopVoiceForSwitch();
      if (m !== null) {
        VoiceOut.shared().leave(m.threadId);
      }
      this.app.closeThread();
    }
  }

  private ticked(): boolean {
    return this.tick >= 0;
  }

  private m(): ThreadModel {
    if (!this.ticked()) {
      return this.model as ThreadModel;
    }
    return this.model as ThreadModel;
  }

  private hasModel(): boolean {
    return this.ticked() && this.model !== null;
  }

  private models(): ModelInfo[] {
    if (!this.ticked()) {
      return [];
    }
    return this.app.models;
  }

  private workspaces(): Workspace[] {
    if (!this.ticked()) {
      return [];
    }
    return this.app.workspaces;
  }

  private showOfflineBanner(): boolean {
    return this.ticked() && !this.app.status.isOnline() && this.app.status.kind !== 'unpaired';
  }

  private statusLabel(): string {
    return this.ticked() ? this.app.status.label() : '';
  }

  private generalNoticeText(): string {
    if (!this.ticked()) {
      return '';
    }
    const n = this.app.generalNotice;
    return n === null ? '' : n;
  }

  private draftKeyFor(m: ThreadModel | null): string | null {
    if (m === null) {
      return null;
    }
    return m.draftId === null || m.thread !== null ? m.threadId : null;
  }

  private persistDraft(m: ThreadModel | null): void {
    if (m === null || m.editing !== null) {
      return;
    }
    const key = this.draftKeyFor(m);
    if (key === null) {
      return;
    }
    // The draft in wire form: `@label` references materialized, so a
    // reload unmaterializes them into tokens again (ComposerDrafts).
    ComposerDrafts.save(key, this.materializeDraft(), m.mac);
  }

  private restoreDraft(m: ThreadModel | null): void {
    const key = this.draftKeyFor(m);
    if (m === null || key === null) {
      this.draft = '';
      this.attachments = [];
      return;
    }
    const saved = ComposerDrafts.load(key, m.mac);
    // A draft saved with references comes back as `@label` + its tokens.
    const pair = unmaterializeReferences(saved !== null ? saved : '');
    this.refTokens = pair[1];
    this.draft = pair[0];
    this.attachments = [];
    const shared = this.app.takePendingShare();
    if (shared !== null) {
      this.draft = shared;
    }
  }

  private clearSavedDraft(m: ThreadModel | null, editing: boolean): void {
    if (editing) {
      return;
    }
    const key = this.draftKeyFor(m);
    if (m !== null && key !== null) {
      ComposerDrafts.clearThread(key, m.mac);
    }
  }

  /** The agent is in the computer's sidebar browser right now: arm the
   *  floating thumbnail (the Browser tools, or `alma iab` from the CLI;
   *  Chrome Relay `alma browser` is the user's own Chrome and never arms). */
  private agentInBrowser(m: ThreadModel): boolean {
    if (!m.isGenerating) {
      return false;
    }
    const msgs = m.messages;
    const last = msgs.length > 0 ? msgs[msgs.length - 1] : null;
    if (last === null || last.role !== MessageRole.ASSISTANT) {
      return false;
    }
    let tool: Part | null = null;
    for (const p of last.parts) {
      if (p.isTool()) {
        tool = p;
      }
    }
    if (tool === null) {
      return false;
    }
    const name = tool.toolName ?? '';
    if (name.startsWith('Browser')) {
      return name !== 'BrowserClose';
    }
    if (name === 'Bash' && !tool.input.isNull()) {
      const cmd = tool.input.str('command');
      if (cmd !== null) {
        return cmd.includes('alma iab ') && !cmd.includes('alma iab pip ');
      }
    }
    return false;
  }

  private syncPip(m: ThreadModel | null): void {
    if (m !== null) {
      if (m.isGenerating && !this.lastGenerating) {
        // The turn just started: the last turn's page is old news.
        this.pipArmed = false;
        this.pipDismissed = false;
      }
      if (!this.pipArmed && this.agentInBrowser(m)) {
        this.pipArmed = true;
        this.pipThread = m.threadId;
      }
    } else {
      this.pipArmed = false;
      this.pipThread = '';
    }
    this.lastGenerating = m !== null && m.isGenerating;
  }

  private sync(): void {
    const m = this.app.currentThreadModel();
    this.model = m;
    this.syncRetryTimer(m);
    this.syncPip(m);
    if (m !== null && !this.slashFetched) {
      this.slashFetched = true;
      m.slashItems().then((items: SlashItem[]) => {
        this.slashItems = items;
      }).catch((e: Error) => {
      });
    }
    if (m === null) {
      if (this.lastModel !== null) {
        const old = this.lastModel;
        this.stopVoiceForSwitch();
        VoiceOut.shared().leave(old.threadId);
      }
      this.rowCache.clear();
      this.lastModel = null;
      this.lastModelThreadId = '';
      this.lastDraftKey = null;
      if (this.rows.length > 0) {
        this.rows = [];
      }
      return;
    }
    if (m !== this.lastModel) {
      if (this.lastModel !== null) {
        const old = this.lastModel;
        this.stopVoiceForSwitch();
        VoiceOut.shared().leave(old.threadId);
      }
      this.rowCache.clear();
      this.rows = [];
      this.lastModel = m;
      this.lastModelThreadId = m.threadId;
      this.initialScrolled = false;
      this.followBottom = true;
      this.stopFollowTimer();
      this.draft = '';
      this.attachments = [];
      this.attachMenu = false;
      this.lastRefillToken = -1;
      this.lastEditId = null;
      this.lastDraftKey = null;
      this.sheet = '';
      this.lastUsageAt = 0;
      this.usageTag = '';
      this.restoreDraft(m);
    }
    if (m.threadId !== this.lastModelThreadId) {
      if (this.lastModelThreadId.length > 0) {
        VoiceOut.shared().renameThread(this.lastModelThreadId, m.threadId);
      }
      this.lastModelThreadId = m.threadId;
      this.stopAutoReadTimer();
    }
    const dark = this.app.darkTheme();
    const keyed = RowKeys.keyed(m.messages);
    const tag = m.draftId !== null ? m.draftId : m.threadId;
    const next: MessageRowState[] = [];
    const seen = new Set<string>();
    let contentChanged = false;
    for (let i = 0; i < keyed.length; i++) {
      const row = keyed[i];
      const k = tag + '|' + row.id;
      seen.add(k);
      const streaming = m.isGenerating && i === keyed.length - 1 && row.message.role !== MessageRole.USER;
      const sig = messageSignature(row.message) + (streaming ? '|s' : '|n');
      let st = this.rowCache.get(k);
      if (st === undefined) {
        st = new MessageRowState(k, row.message, dark);
        st.streaming = streaming;
        st.sig = sig;
        st.rev = this.app.tick;
        this.rowCache.set(k, st);
        contentChanged = true;
      } else {
        if (st.message !== row.message) {
          st.message = row.message;
        }
        if (st.dark !== dark) {
          st.dark = dark;
        }
        if (st.streaming !== streaming) {
          st.streaming = streaming;
        }
        if (st.sig !== sig) {
          st.sig = sig;
          st.rev = this.app.tick;
          contentChanged = true;
        }
      }
      next.push(st);
    }
    const drop: string[] = [];
    this.rowCache.forEach((_v: MessageRowState, key: string) => {
      if (!seen.has(key)) {
        drop.push(key);
      }
    });
    for (const key of drop) {
      this.rowCache.delete(key);
    }
    let rowsChanged = this.rows.length !== next.length;
    if (!rowsChanged) {
      for (let i = 0; i < next.length; i++) {
        if (this.rows[i] !== next[i]) {
          rowsChanged = true;
          break;
        }
      }
    }
    if (rowsChanged) {
      this.rows = next;
      contentChanged = true;
    }
    if (m.refill !== null && m.refill.token !== this.lastRefillToken) {
      this.lastRefillToken = m.refill.token;
      this.draft = m.refill.text;
      this.attachments = m.refill.files.slice();
      m.refill = null;
      this.persistDraft(m);
    }
    if (m.editing !== null) {
      if (m.editing.id !== this.lastEditId) {
        this.lastEditId = m.editing.id;
        this.draft = m.editing.text;
        this.attachments = [];
        if (this.rec().phase !== 'idle' || this.finishingVoice) {
          this.stopVoiceForSwitch();
        }
      }
    } else if (this.lastEditId !== null) {
      this.lastEditId = null;
      this.restoreDraft(m);
    }
    const draftKey = this.draftKeyFor(m);
    if (draftKey !== this.lastDraftKey) {
      this.lastDraftKey = draftKey;
      if (draftKey !== null) {
        this.persistDraft(m);
      }
    }
    if (!this.initialScrolled && next.length > 0) {
      this.initialScrolled = true;
      this.followBottom = true;
      setTimeout(() => {
        this.scrollLatest();
      }, 100);
    } else if (this.initialScrolled && contentChanged && this.followBottom) {
      this.scheduleFollow();
    }
    this.syncAutoRead(m);
    this.maybeFetchUsage(m);
  }

  private syncAutoRead(m: ThreadModel): void {
    if (m.isGenerating || !this.app.foreground || !VoiceOut.shared().isAwaitingReply(m.threadId)) {
      this.stopAutoReadTimer();
      return;
    }
    const lastId = m.messages.length > 0 ? m.messages[m.messages.length - 1].id : '';
    const key = m.threadId + '|' + lastId + '|' + String(m.turnEndTick);
    if (key === this.autoReadKey && this.autoReadTimer >= 0) {
      return;
    }
    if (this.autoReadTimer >= 0) {
      clearTimeout(this.autoReadTimer);
      this.autoReadTimer = -1;
    }
    this.autoReadKey = key;
    this.autoReadTimer = setTimeout(() => {
      this.autoReadTimer = -1;
      if (this.model !== m || !this.hasModel() || m.isGenerating || !this.app.foreground) {
        return;
      }
      if (!VoiceOut.shared().isAwaitingReply(m.threadId)) {
        return;
      }
      VoiceOut.shared().turnEnded(m.threadId, m.messages, this.app.apiNow());
    }, 400);
  }

  private scheduleFollow(): void {
    if (this.followTimer >= 0) {
      return;
    }
    this.followTimer = setTimeout(() => {
      this.followTimer = -1;
      this.scrollLatest();
    }, 40);
  }

  private stopFollowTimer(): void {
    if (this.followTimer >= 0) {
      clearTimeout(this.followTimer);
      this.followTimer = -1;
    }
  }

  private scrollLatest(): void {
    try {
      this.scroller.scrollEdge(Edge.Bottom);
    } catch (e) {
    }
  }

  private stopRetryTimer(): void {
    if (this.retryTimer >= 0) {
      clearInterval(this.retryTimer);
      this.retryTimer = -1;
    }
  }

  private syncRetryTimer(m: ThreadModel | null): void {
    const need = m !== null && m.retryStatus !== null;
    if (need && this.retryTimer < 0) {
      this.retryTimer = setInterval(() => {
        this.clock = Date.now();
      }, 1000);
    } else if (!need) {
      this.stopRetryTimer();
    }
  }

  private maybeFetchUsage(m: ThreadModel): void {
    if (!m.loaded || m.isGenerating || m.messages.length === 0 || m.contextUsage !== null) {
      return;
    }
    const now = Date.now();
    if (this.usageTag === m.threadId && now - this.lastUsageAt < 15000) {
      return;
    }
    let model = this.app.selectedModel;
    if (m.thread !== null && m.thread.model !== null && m.thread.model.length > 0) {
      model = m.thread.model;
    }
    if (model === null || model.length === 0) {
      return;
    }
    this.usageTag = m.threadId;
    this.lastUsageAt = now;
    m.fetchContextUsage(model).catch((e: Error) => {
    });
  }

  private title(): string {
    if (!this.ticked()) {
      return 'Chat';
    }
    const m = this.model;
    if (m === null) {
      return 'Chat';
    }
    if (m.thread !== null) {
      return m.thread.displayTitle();
    }
    return 'New Chat';
  }

  private headerSubtitle(): string {
    if (!this.ticked()) {
      return '';
    }
    const m = this.model;
    if (m === null) {
      return '';
    }
    if (m.isGenerating) {
      return 'Working…';
    }
    if (!this.app.status.isOnline()) {
      return this.app.status.label();
    }
    if (m.contextUsage !== null) {
      return 'Context ' + String(m.contextUsage.shown()) + '%';
    }
    return '';
  }

  private currentModelId(): string {
    if (!this.ticked()) {
      return '';
    }
    const m = this.model;
    if (m !== null && m.thread !== null && m.thread.model !== null && m.thread.model.length > 0) {
      return m.thread.model;
    }
    return this.app.selectedModel ?? '';
  }

  private infoFor(id: string): ModelInfo | null {
    if (!this.ticked()) {
      return null;
    }
    for (const info of this.app.models) {
      if (info.id() === id) {
        return info;
      }
    }
    return null;
  }

  private currentInfo(): ModelInfo | null {
    return this.infoFor(this.currentModelId());
  }

  private hasReasoning(): boolean {
    const info = this.currentInfo();
    return info !== null && info.reasoning;
  }

  private hasFast(): boolean {
    const info = this.currentInfo();
    return info !== null && info.fast;
  }

  private modelLabel(): string {
    const info = this.currentInfo();
    if (info !== null) {
      return info.name;
    }
    const id = this.currentModelId();
    if (id.length === 0) {
      return 'Model';
    }
    return id.includes(':') ? id.substring(id.indexOf(':') + 1) : id;
  }

  private modelChipLabel(): string {
    const label = this.modelLabel();
    return label.length > 18 ? label.substring(0, 17) + '…' : label;
  }

  private effortValue(): string {
    if (!this.ticked()) {
      return '';
    }
    const m = this.model;
    if (m !== null && m.thread !== null && m.thread.reasoningEffort !== null && m.thread.reasoningEffort.length > 0) {
      return m.thread.reasoningEffort;
    }
    return this.app.reasoningEffort ?? '';
  }

  private effortOptions(): string[] {
    const info = this.currentInfo();
    if (info !== null && info.reasoningLevels.length > 0) {
      return info.reasoningLevels;
    }
    return ['low', 'medium', 'high'];
  }

  private effortLabel(): string {
    const v = this.effortValue();
    if (v.length > 0) {
      return v;
    }
    const opts = this.effortOptions();
    return opts.length > 0 ? opts[0] : 'medium';
  }

  private speedValue(): string {
    if (!this.ticked()) {
      return 'standard';
    }
    const m = this.model;
    if (m !== null && m.thread !== null && m.thread.fastMode !== null) {
      if (!m.thread.fastMode) {
        return 'standard';
      }
      return m.thread.ultrafast ? 'ultrafast' : 'fast';
    }
    return this.app.composerSpeed();
  }

  private speedOptions(): string[] {
    const out: string[] = ['standard', 'fast'];
    const info = this.currentInfo();
    if (info !== null && info.ultrafast) {
      out.push('ultrafast');
    }
    return out;
  }

  private speedLabel(): string {
    const v = this.speedValue();
    if (v === 'ultrafast') {
      return 'Ultrafast';
    }
    if (v === 'fast') {
      return 'Fast';
    }
    return 'Standard';
  }

  private projectLabel(): string {
    if (!this.ticked()) {
      return 'No project';
    }
    const m = this.model;
    if (m !== null) {
      const wid = m.workspaceId();
      if (wid !== null) {
        for (const w of this.app.workspaces) {
          if (w.id === wid) {
            return w.displayName();
          }
        }
      }
    }
    return 'No project';
  }

  private replyBanner(): string {
    if (!this.ticked()) {
      return '';
    }
    const m = this.model;
    if (m === null || m.replying === null) {
      return '';
    }
    const who = m.replying.role === MessageRole.USER ? 'You' : 'Alma';
    return 'Replying to ' + who + ': ' + m.replying.excerpt;
  }

  private retryLabel(): string {
    if (!this.ticked()) {
      return '';
    }
    const m = this.model;
    if (m === null || m.retryStatus === null) {
      return '';
    }
    const now = this.clock > 0 ? this.clock : Date.now();
    return m.retryStatus.formattedLabel(now);
  }

  private compactionLabel(): string {
    if (!this.ticked()) {
      return '';
    }
    const m = this.model;
    if (m === null) {
      return '';
    }
    if (m.compaction === 'running') {
      return 'Compacting context…';
    }
    if (m.compaction === 'done') {
      return m.compactionSavedTokens > 0
        ? 'Context compacted · saved ' + formatTokens(m.compactionSavedTokens) + ' tokens'
        : 'Context compacted';
    }
    if (m.compaction === 'nothing') {
      return 'Nothing to compact yet';
    }
    if (m.compaction === 'failed') {
      return m.compactionError !== null ? m.compactionError : 'Couldn’t compact context';
    }
    return '';
  }

  private contextLine(): string {
    if (!this.ticked()) {
      return '';
    }
    const m = this.model;
    if (m === null || m.contextUsage === null) {
      return '';
    }
    const u = m.contextUsage;
    let line = String(u.shown()) + '% used';
    if (u.contextWindow > 0) {
      line += ' · ' + formatTokens(u.totalTokens) + ' / ' + formatTokens(u.contextWindow) + ' tokens';
    }
    return line;
  }

  private openSheet(name: string): void {
    if (name === 'options') {
      const m = this.model;
      if (m !== null && m.thread !== null) {
        const t = m.thread.displayTitle();
        this.renameText = t === 'New Chat' ? '' : t;
      } else {
        this.renameText = '';
      }
    }
    if (name === 'schedule') {
      const current = this.currentSchedule();
      this.scheduleText = current !== null ? current.text : 'Continue';
      this.scheduleAt = current !== null ? current.at : Date.now() + 3600000;
    }
    this.sheet = name;
  }

  private currentSchedule(): ScheduledSend | null {
    const m = this.model;
    if (m === null || m.thread === null || this.tick < 0) {
      return null;
    }
    return m.thread.scheduledSend();
  }

  private schedulePreset(minutes: number): void {
    this.scheduleAt = Date.now() + minutes * 60000;
  }

  private pickScheduleTime(): void {
    const selected = new Date(this.scheduleAt > 0 ? this.scheduleAt : Date.now() + 3600000);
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
            this.scheduleAt = next.getTime();
          }
        });
      }
    });
  }

  private saveSchedule(): void {
    const m = this.model;
    const text = this.scheduleText.trim();
    if (m === null || text.length === 0 || this.scheduleAt <= Date.now() ||
      this.scheduleAt > Date.now() + 30 * 86400000) {
      return;
    }
    this.sheet = '';
    this.app.setScheduledSend(m.threadId, text, this.scheduleAt).catch((e: Error) => {
      this.alert('Schedule failed', errorMessage(e));
    });
  }

  private sendScheduleNow(send: ScheduledSend): void {
    const m = this.model;
    if (m === null) {
      return;
    }
    this.app.setScheduledSend(m.threadId, send.text, Date.now()).catch((e: Error) => {
      this.alert('Send failed', errorMessage(e));
    });
  }

  private cancelSchedule(): void {
    const m = this.model;
    if (m === null) {
      return;
    }
    this.app.setScheduledSend(m.threadId, null).catch((e: Error) => {
      this.alert('Cancel failed', errorMessage(e));
    });
  }

  private sheetTitle(): string {
    if (this.sheet === 'model') {
      return 'Model';
    }
    if (this.sheet === 'effort') {
      return 'Reasoning effort';
    }
    if (this.sheet === 'speed') {
      return 'Response speed';
    }
    if (this.sheet === 'project') {
      return 'Project';
    }
    if (this.sheet === 'schedule') {
      return 'Schedule a send';
    }
    if (this.sheet === 'quick') {
      return 'Quick phrases';
    }
    if (this.sheet === 'live') {
      return 'Live translation';
    }
    return 'Chat options';
  }

  private liveModelLine(): string {
    if (this.liveTr.unsupported) {
      return 'This computer’s Alma has no live translation.';
    }
    const m = this.liveTr.model;
    if (m === null) {
      return 'Translations are made by the computer’s translation model.';
    }
    if (m.missing()) {
      return 'The computer has no translation model set yet (Settings → Chat → Live translation there).';
    }
    return 'Translated by ' + (m.model ?? 'the computer') + '.';
  }

  private pickLiveMode(m: string): void {
    this.liveTr.choose(m);
    this.liveVersion++;
  }

  private pickLiveSource(code: string): void {
    this.liveTr.setLanguages(code, this.liveTr.target);
    this.liveVersion++;
  }

  private pickLiveTarget(code: string): void {
    this.liveTr.setLanguages(this.liveTr.source, code);
    this.liveVersion++;
  }

  @Builder
  private liveChip(label: string, on: boolean, pick: () => void) {
    Button(label)
      .fontSize(13)
      .fontColor(on ? this.p().primaryForeground : this.p().foreground)
      .backgroundColor(on ? this.p().primary : this.p().card)
      .height(32)
      .borderRadius(16)
      .padding({ left: 12, right: 12 })
      .margin({ right: 6, top: 4 })
      .onClick(() => {
        pick();
      })
  }

  @Builder
  private liveSheetBody() {
    Text(this.liveModelLine())
      .fontSize(12)
      .fontColor(this.p().mutedForeground)
      .width('100%')
      .padding({ left: 4, bottom: 4 })
    Text('Mode')
      .fontSize(13)
      .fontColor(this.p().mutedForeground)
      .width('100%')
      .padding({ left: 4 })
    Row({ space: 6 }) {
      this.liveChip('Original', this.liveTr.mode === LiveMode.original, (): void => {
        this.pickLiveMode(LiveMode.original);
      })
      this.liveChip('Translation', this.liveTr.mode === LiveMode.translation, (): void => {
        this.pickLiveMode(LiveMode.translation);
      })
      this.liveChip('Bilingual', this.liveTr.mode === LiveMode.bilingual, (): void => {
        this.pickLiveMode(LiveMode.bilingual);
      })
    }
    .width('100%')
    .padding({ left: 4, bottom: 4 })
    Text('Read the replies in')
      .fontSize(13)
      .fontColor(this.p().mutedForeground)
      .width('100%')
      .padding({ left: 4 })
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(LiveLangs.targets(), (l: LiveLang) => {
        this.liveChip(l.name, this.liveTr.target === l.code, (): void => {
          this.pickLiveTarget(l.code);
        })
      }, (l: LiveLang) => 't' + l.code + '|' + (this.liveTr.target === l.code ? '1' : '0'))
    }
    .width('100%')
    Text('Assume the agent writes in')
      .fontSize(13)
      .fontColor(this.p().mutedForeground)
      .width('100%')
      .padding({ left: 4, top: 4 })
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(LiveLangs.sources(), (l: LiveLang) => {
        this.liveChip(l.name, this.liveTr.source === l.code, (): void => {
          this.pickLiveSource(l.code);
        })
      }, (l: LiveLang) => 's' + l.code + '|' + (this.liveTr.source === l.code ? '1' : '0'))
    }
    .width('100%')
    .padding({ bottom: 4 })
  }

  private pickModel(id: string): void {
    const m = this.model;
    if (m === null) {
      return;
    }
    if (m.draftId !== null && m.thread === null) {
      this.app.setSelectedModel(id);
    } else {
      this.app.setThreadModel(m.threadId, id).catch((e: Error) => {
      });
    }
    this.sheet = '';
  }

  private pickEffort(effort: string): void {
    const m = this.model;
    if (m === null) {
      return;
    }
    if (m.draftId !== null && m.thread === null) {
      this.app.setReasoningEffort(effort);
    } else {
      this.app.setThreadEffort(m.threadId, effort).catch((e: Error) => {
      });
    }
    this.sheet = '';
  }

  private pickSpeed(speed: string): void {
    const m = this.model;
    if (m === null) {
      return;
    }
    if (m.draftId !== null && m.thread === null) {
      this.app.setComposerSpeed(speed);
    } else {
      this.app.setThreadSpeed(m.threadId, speed).catch((e: Error) => {
      });
    }
    this.sheet = '';
  }

  private pickProject(workspaceId: string | null): void {
    const m = this.model;
    if (m === null) {
      return;
    }
    this.app.setThreadProject(m.threadId, workspaceId).catch((e: Error) => {
    });
    this.sheet = '';
  }

  private saveRename(): void {
    const m = this.model;
    const title = this.renameText.trim();
    if (m !== null && m.thread !== null && title.length > 0) {
      this.app.renameThread(m.threadId, title).catch((e: Error) => {
      });
    }
    this.sheet = '';
  }

  private compactChat(): void {
    const m = this.model;
    this.sheet = '';
    if (m !== null) {
      m.compact().catch((e: Error) => {
      });
    }
  }

  private confirmDeleteChat(): void {
    const m = this.model;
    if (m === null) {
      return;
    }
    const id = m.threadId;
    this.sheet = '';
    AlertDialog.show({
      title: 'Delete chat?',
      message: 'This deletes the chat on your computer too.',
      primaryButton: {
        value: 'Cancel',
        action: () => {
        }
      },
      secondaryButton: {
        value: 'Delete',
        fontColor: this.p().destructive,
        action: () => {
          this.app.deleteThread(id).catch((e: Error) => {
          });
        }
      }
    });
  }

  private supportsAttachments(): boolean {
    const info = this.currentInfo();
    return info !== null && info.vision;
  }

  private alert(title: string, message: string): void {
    AlertDialog.show({
      title: title,
      message: message,
      confirm: {
        value: 'OK',
        action: () => {
        }
      }
    });
  }

  private attachBlocked(): boolean {
    if (this.supportsAttachments()) {
      return false;
    }
    this.attachMenu = false;
    this.alert('Vision not available', 'This model can’t read images or files. Pick a vision model first.');
    return true;
  }

  private appendPicked(res: PickResult): void {
    const next: ComposerFile[] = this.attachments.slice();
    let truncated = false;
    for (const f of res.files) {
      if (next.length >= Attachments.maxPicks) {
        truncated = true;
        break;
      }
      next.push(f);
    }
    if (next.length !== this.attachments.length) {
      this.attachments = next;
    }
    if (res.error !== null && res.error.length > 0) {
      this.alert('Couldn’t add attachment', res.error);
    } else if (truncated) {
      this.alert('Attachment limit', 'You can attach up to ' + String(Attachments.maxPicks) + ' files at a time.');
    }
  }

  private async addPhotos(): Promise<void> {
    this.attachMenu = false;
    if (this.attachBlocked()) {
      return;
    }
    const res = await Attachments.pickPhotos(this.attachments.length + 1);
    this.appendPicked(res);
  }

  private async takePhoto(): Promise<void> {
    this.attachMenu = false;
    if (this.attachBlocked()) {
      return;
    }
    const res = await Attachments.takePhoto(this.attachments.length + 1);
    this.appendPicked(res);
  }

  private async chooseFiles(): Promise<void> {
    this.attachMenu = false;
    if (this.attachBlocked()) {
      return;
    }
    const res = await Attachments.pickFiles();
    this.appendPicked(res);
  }

  private async pasteImage(): Promise<void> {
    this.attachMenu = false;
    if (this.attachBlocked()) {
      return;
    }
    const res = await Attachments.pasteImage(this.attachments.length + 1);
    this.appendPicked(res);
  }

  private removeAttachment(index: number): void {
    const next: ComposerFile[] = [];
    for (let i = 0; i < this.attachments.length; i++) {
      if (i !== index) {
        next.push(this.attachments[i]);
      }
    }
    this.attachments = next;
  }

  private isImageFile(f: ComposerFile): boolean {
    return f.mediaType.startsWith('image/') && f.mediaType !== 'image/svg+xml';
  }

  private attachmentLabel(f: ComposerFile): string {
    return f.filename.length > 0 ? f.filename : 'Attachment';
  }

  private attachmentKindLabel(f: ComposerFile): string {
    return fileKind(f.filename, f.mediaType, '');
  }

  private submit(queue: boolean): void {
    const m = this.model;
    if (m === null) {
      return;
    }
    const text = this.draft.trim();
    if (text.length === 0 && this.attachments.length === 0) {
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    if (this.attachments.length > 0 && !this.supportsAttachments()) {
      this.alert('Vision not available', 'This model can’t read images or files. Pick a vision model first.');
      return;
    }
    const files: OutgoingFile[] = [];
    for (const f of this.attachments) {
      files.push(new OutgoingFile(f.mediaType, f.dataURL, f.filename));
    }
    const wasEditing = m.editing !== null;
    const wire = this.materializeDraft().trim();
    if (queue) {
      if (m.isGenerating) {
        m.enqueue(wire, files);
        this.draft = '';
        this.attachments = [];
        this.attachMenu = false;
        this.sheet = '';
        this.clearSavedDraft(m, wasEditing);
      }
      return;
    }
    const reply = m.takeReply();
    this.draft = '';
    this.refTokens = [];
    this.refResults = [];
    this.attachments = [];
    this.attachMenu = false;
    this.followBottom = true;
    this.clearSavedDraft(m, wasEditing);
    VoiceOut.shared().expectReply(m.threadId, m.messages);
    m.send(wire, files, 0, reply, null).catch((e: Error) => {
    });
    setTimeout(() => {
      this.scrollLatest();
    }, 80);
  }

  /** The "/" entries for what is typed: skills, prompts and plugin
   *  commands by their name's first letters. */
  private slashMatches(): SlashItem[] {
    const draft = this.draft;
    if (draft.length < 2 || draft.charAt(0) !== '/') {
      return [];
    }
    const at = draft.indexOf(' ');
    if (at >= 0) {
      return [];
    }
    const q = draft.substring(1).toLowerCase();
    return this.slashItems.filter((item: SlashItem): boolean =>
      item.name.toLowerCase().startsWith(q)).slice(0, 8);
  }

  private insertSlash(item: SlashItem): void {
    this.draft = item.insert;
    this.persistDraft(this.model);
  }

  /** The `@query` run the draft's end (the caret) sits in, or null: the
   *  last `@` that begins a word, no newline, no double space, and not
   *  a picked label's (ComposerTrigger.detect + openAt). */
  private atQuery(): string | null {
    const text = this.draft;
    const at = text.lastIndexOf('@');
    if (at < 0) {
      return null;
    }
    if (at !== 0 && !this.isDraftWhitespace(text.charAt(at - 1))) {
      return null;
    }
    const run = text.substring(at + 1);
    if (run.length > 60) {
      return null;
    }
    for (let i = 0; i < run.length; i++) {
      const c = run.charAt(i);
      if (c === '\n' || c === '\r') {
        return null;
      }
    }
    if (run.indexOf('  ') >= 0) {
      return null;
    }
    for (const token of this.refTokens) {
      if (run === token.label || run.startsWith(token.label + ' ')) {
        return null;
      }
    }
    return run;
  }

  /** Whether the draft's end (the caret) sits in an `@query` run. */
  private inAtRun(): boolean {
    return this.atQuery() !== null;
  }

  private isDraftWhitespace(c: string): boolean {
    return c === ' ' || c === '\t' || c === '\n' || c === '\r';
  }

  /** The reference kinds once connected, then what the query matches. */
  private fetchRefKinds(): void {
    if (this.refKindsFetched) {
      return;
    }
    this.refKindsFetched = true;
    const api = this.app.apiNow();
    if (api === null) {
      return;
    }
    api.referenceKinds().then((kinds: J[]) => {
      const out: string[] = [];
      for (const k of kinds) {
        const id = k.str('kind');
        const avail = k.bool('available');
        if (id !== null && avail !== false) {
          out.push(id);
        }
      }
      this.refKinds = out;
    }).catch((e: Error) => {
    });
  }

  private searchReferences(q: string): void {
    const seq = ++this.refSearchSeq;
    const api = this.app.apiNow();
    if (api === null) {
      return;
    }
    api.referenceSearch(q, []).then((results: J[]) => {
      if (seq !== this.refSearchSeq) {
        return;
      }
      const out: RefToken[] = [];
      for (const r of results.slice(0, 12)) {
        const uri = r.str('uri');
        const title = r.str('title');
        if (uri === null || title === null) {
          continue;
        }
        const row = new RefToken();
        row.label = allocateLabel(title, uri, this.refTokens);
        row.uri = uri;
        row.kind = r.str('kind') ?? 'file';
        out.push(row);
      }
      this.refResults = out;
    }).catch((e: Error) => {
    });
  }

  /** Searches what is typed after the `@`, debounced a little. */
  private refSearchChanged(): void {
    this.fetchRefKinds();
    const q = this.atQuery();
    if (this.refSearchTimer >= 0) {
      clearTimeout(this.refSearchTimer);
      this.refSearchTimer = -1;
    }
    if (q === null) {
      this.refResults = [];
      return;
    }
    this.refSearchTimer = setTimeout((): void => {
      this.refSearchTimer = -1;
      this.searchReferences(q);
    }, 150);
  }

  /** A pick: `@label` goes where the run was, a space after it. */
  private insertReference(token: RefToken): void {
    const q = this.atQuery();
    const text = this.draft;
    const at = q !== null && q.length > 0 ? text.lastIndexOf('@' + q) : text.lastIndexOf('@');
    const head = at >= 0 ? text.substring(0, at) + '@' + token.label + ' ' : text;
    this.refTokens = pruneTokens(this.refTokens.concat([token]), head);
    this.draft = head;
    this.refResults = [];
    this.persistDraft(this.model);
  }

  /** The draft as the wire sees it: `@[label](alma://…)` for every
   *  label still in it. */
  private materializeDraft(): string {
    return materializeReferences(this.draft, this.refTokens);
  }

  private quickPhrases(): string[] {    return this.tick >= 0 ? QuickPhrases.phrases().slice(0, QuickPhrases.limit) : [];
  }

  private pickQuickPhrase(value: string): void {
    this.sheet = '';
    if (!QuickPhrases.sends()) {
      this.draft = value;
      const m = this.model;
      if (m !== null) {
        this.persistDraft(m);
      }
      return;
    }
    this.draft = value;
    this.submit(false);
  }

  private syncOptimizeDraft(value: string): void {
    if (this.optimizeUndoText !== null && value !== this.optimizeUndoText) {
      this.optimizeUndoOriginal = null;
      this.optimizeUndoText = null;
    }
  }

  private toggleOptimize(): void {
    if (this.optimizing) {
      this.optimizeGeneration++;
      this.optimizing = false;
      return;
    }
    const m = this.model;
    const original = this.draft.trim();
    if (m === null || original.length === 0) {
      return;
    }
    const generation = ++this.optimizeGeneration;
    const model = m.thread !== null && m.thread.model !== null ? m.thread.model : this.app.selectedModel;
    this.optimizing = true;
    const api = this.app.api;
    if (api === null) {
      this.optimizing = false;
      this.alert('Optimize failed', 'Not connected');
      return;
    }
    api.optimizePrompt(original, model, m.threadId).then((optimized: string) => {
      if (generation !== this.optimizeGeneration || this.draft.trim() !== original) {
        return;
      }
      this.optimizing = false;
      this.optimizeUndoOriginal = original;
      this.optimizeUndoText = optimized;
      this.draft = optimized;
      this.persistDraft(m);
    }).catch((e: Error) => {
      if (generation !== this.optimizeGeneration) {
        return;
      }
      this.optimizing = false;
      this.alert('Optimize failed', errorMessage(e));
    });
  }

  private undoOptimize(): void {
    if (this.optimizeUndoOriginal !== null) {
      this.draft = this.optimizeUndoOriginal;
      const m = this.model;
      if (m !== null) {
        this.persistDraft(m);
      }
    }
    this.optimizeUndoOriginal = null;
    this.optimizeUndoText = null;
  }

  private pendingQuestion(): PendingQuestion | null {
    const m = this.model;
    if (m === null || this.tick < 0) {
      return null;
    }
    for (const q of this.app.pendingQuestions) {
      if (q.threadId === null || q.threadId === m.threadId) {
        return q;
      }
    }
    return null;
  }

  private pendingApproval(): PendingApproval | null {
    const m = this.model;
    if (m === null || this.tick < 0) {
      return null;
    }
    for (const a of this.app.pendingApprovals) {
      if (a.threadId === null || a.threadId === m.threadId) {
        return a;
      }
    }
    return null;
  }

  private syncQuestionAnswers(): void {
    const q = this.pendingQuestion();
    const id = q === null ? '' : q.requestId;
    if (id !== this.questionRequestId) {
      this.questionRequestId = id;
      this.questionAnswers = q === null ? [] : q.questions.map((_item: UserQuestion): QuestionAnswer => new QuestionAnswer());
    }
  }

  private questionAnswerAt(index: number): QuestionAnswer {
    return index >= 0 && index < this.questionAnswers.length ? this.questionAnswers[index] : new QuestionAnswer();
  }

  private setQuestionAnswer(index: number, answer: QuestionAnswer): void {
    if (index < 0 || index >= this.questionAnswers.length) {
      return;
    }
    const next = this.questionAnswers.slice();
    next[index] = answer;
    this.questionAnswers = next;
  }

  private toggleQuestionOption(questionIndex: number, label: string, multi: boolean): void {
    const answer = new QuestionAnswer();
    const old = this.questionAnswerAt(questionIndex);
    answer.custom = multi ? old.custom : '';
    answer.selected = old.selected.slice();
    const at = answer.selected.indexOf(label);
    if (at >= 0) {
      answer.selected.splice(at, 1);
    } else {
      if (multi) {
        answer.selected.push(label);
      } else {
        answer.selected = [label];
      }
    }
    this.setQuestionAnswer(questionIndex, answer);
  }

  private setQuestionCustom(questionIndex: number, value: string, clearPick: boolean): void {
    const answer = new QuestionAnswer();
    const old = this.questionAnswerAt(questionIndex);
    answer.custom = value;
    answer.selected = clearPick && value.length > 0 ? [] : old.selected.slice();
    this.setQuestionAnswer(questionIndex, answer);
  }

  private questionComplete(q: PendingQuestion): boolean {
    return this.questionAnswers.length === q.questions.length &&
      this.questionAnswers.every((answer: QuestionAnswer): boolean => answer.answered());
  }

  private submitQuestion(q: PendingQuestion, answers: QuestionAnswer[] | null): void {
    if (this.handoffBusy) {
      return;
    }
    this.handoffBusy = true;
    this.app.answerQuestion(q.requestId, answers === null ? 'skip' : 'submit', answers)
      .then((ok: boolean) => {
        this.handoffBusy = false;
        if (!ok) {
          this.alert('Question failed', 'The computer no longer has this question.');
        }
      })
      .catch((e: Error) => {
        this.handoffBusy = false;
        this.alert('Question failed', errorMessage(e));
      });
  }

  private answerApproval(a: PendingApproval, action: string): void {
    if (this.handoffBusy) {
      return;
    }
    this.handoffBusy = true;
    this.app.answerApproval(a.requestId, action)
      .then((ok: boolean) => {
        this.handoffBusy = false;
        if (!ok) {
          this.alert('Approval failed', 'The request is no longer pending.');
        }
      })
      .catch((e: Error) => {
        this.handoffBusy = false;
        this.alert('Approval failed', errorMessage(e));
      });
  }

  private recPhase(): string {
    return this.voiceTick >= 0 ? this.rec().phase : 'idle';
  }

  private recordingVisible(): boolean {
    if (this.finishingVoice || this.transcribingVoice) {
      return true;
    }
    return this.recPhase() !== 'idle';
  }

  private recElapsedSeconds(): number {
    return this.voiceTick >= 0 ? this.rec().elapsed() / 1000 : 0;
  }

  private recBars(): number[] {
    return this.voiceTick >= 0 ? this.rec().recentBars(20) : [];
  }

  private recBarHeight(value: number): number {
    const clean = Number.isFinite(value) ? Math.min(1, Math.max(0, value)) : 0;
    return Math.max(3, clean * 22);
  }

  private canRecord(): boolean {
    if (!this.hasModel() || this.finishingVoice || this.transcribingVoice) {
      return false;
    }
    const m = this.model;
    if (m === null) {
      return false;
    }
    return m.loaded && m.editing === null && !m.isGenerating && this.recPhase() === 'idle';
  }

  private startRecording(): void {
    if (!this.canRecord()) {
      return;
    }
    if (this.attachments.length > 0 && !this.supportsAttachments()) {
      this.alert('Vision not available', 'This model can’t read images or files. Pick a vision model first.');
      return;
    }
    this.attachMenu = false;
    this.sheet = '';
    VoiceOut.shared().stop();
    this.player().stop();
    this.rec().start().then((_started: boolean) => {
    }).catch((e: Error) => {
    });
  }

  private discardNote(note: VoiceNote | null): void {
    if (note === null) {
      return;
    }
    const path = note.localFile();
    if (path !== null) {
      VoiceNoteFiles.remove(path);
    }
  }

  private async finishVoice(auto: boolean): Promise<void> {
    if (this.finishingVoice || this.transcribingVoice) {
      return;
    }
    const r = this.rec();
    if (r.phase !== 'recording') {
      return;
    }
    if (!auto && r.elapsed() < 200) {
      r.cancel();
      this.alert('Too short', 'Record a little longer to send a voice message.');
      return;
    }
    this.finishingVoice = true;
    const run = ++this.voiceRun;
    const target = this.model;
    let note: VoiceNote | null = null;
    try {
      note = await r.finish();
    } catch (e) {
      note = null;
    }
    if (run !== this.voiceRun) {
      this.discardNote(note);
      return;
    }
    this.finishingVoice = false;
    this.voiceTick = this.voiceTick + 1;
    if (note === null) {
      return;
    }
    const m = this.model;
    const path = note.localFile();
    if (m === null || target === null || m !== target || !this.hasModel()) {
      this.discardNote(note);
      return;
    }
    if (this.attachments.length > 0 && !this.supportsAttachments()) {
      this.discardNote(note);
      this.alert('Vision not available', 'This model can’t read images or files. Pick a vision model first.');
      return;
    }
    const typed = this.draft.trim();
    let transcript = '';
    if (path !== null && path.length > 0) {
      const data = VoiceNoteFiles.read(path);
      const api = this.app.apiNow();
      if (data !== null && data.length > 0 && api !== null) {
        this.transcribingVoice = true;
        this.pendingVoicePath = path;
        this.voiceTick = this.voiceTick + 1;
        try {
          const result = await api.transcribeSpeech(data, note.mediaType);
          if (run === this.voiceRun) {
            transcript = result.text.trim();
          }
        } catch (e) {
          transcript = '';
        }
        if (run !== this.voiceRun) {
          return;
        }
        this.transcribingVoice = false;
        this.pendingVoicePath = '';
        this.voiceTick = this.voiceTick + 1;
      }
    }
    const current = this.model;
    if (current === null || current !== target || current !== m || !this.hasModel()) {
      this.discardNote(note);
      return;
    }
    if (this.attachments.length > 0 && !this.supportsAttachments()) {
      this.discardNote(note);
      this.alert('Vision not available', 'This model can’t read images or files. Pick a vision model first.');
      return;
    }
    const text = typed.length === 0 ? transcript : (transcript.length === 0 ? typed : typed + ' ' + transcript);
    const files: OutgoingFile[] = [];
    for (const f of this.attachments) {
      files.push(new OutgoingFile(f.mediaType, f.dataURL, f.filename));
    }
    const reply = m.takeReply();
    this.draft = '';
    this.attachments = [];
    this.attachMenu = false;
    this.followBottom = true;
    this.clearSavedDraft(m, false);
    VoiceOut.shared().expectReply(m.threadId, m.messages);
    m.send(text, files, 0, reply, note).catch((e: Error) => {
    });
    setTimeout(() => {
      this.scrollLatest();
    }, 80);
  }

  private cancelRecording(): void {
    if (this.transcribingVoice) {
      this.cancelTranscription();
      return;
    }
    if (this.finishingVoice || this.rec().phase === 'finishing') {
      return;
    }
    this.voiceRun++;
    this.rec().cancel();
  }

  private stopGeneration(): void {
    const m = this.model;
    if (m === null) {
      return;
    }
    m.stop().catch((e: Error) => {
    });
  }

  private retryLast(): void {
    const m = this.model;
    if (m === null) {
      return;
    }
    m.retryLast().catch((e: Error) => {
    });
  }

  private canSend(): boolean {
    return this.draft.trim().length > 0 || (this.attachments.length > 0 && this.supportsAttachments());
  }

  private modelSelected(id: string): boolean {
    return this.currentModelId() === id;
  }

  private effortSelected(effort: string): boolean {
    return this.effortValue() === effort;
  }

  private speedSelected(speed: string): boolean {
    return this.speedValue() === speed;
  }

  private projectSelected(id: string | null): boolean {
    if (!this.ticked()) {
      return false;
    }
    const m = this.model;
    const wid = m === null ? null : m.workspaceId();
    return wid === id;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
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
              const m = this.model;
              this.stopVoiceForSwitch();
              if (m !== null) {
                VoiceOut.shared().leave(m.threadId);
              }
              this.app.closeThread();
            })
          Column() {
            Text(this.title())
              .fontSize(17)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().foreground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            if (this.headerSubtitle().length > 0) {
              Text(this.headerSubtitle())
                .fontSize(11)
                .fontColor(this.hasModel() && this.m().isGenerating ? this.p().statusWaiting : this.p().mutedForeground)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .margin({ top: 1 })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .padding({ left: 2, right: 8 })
          .onClick(() => {
            this.openSheet('options');
          })
          if (this.hasModel() && this.m().loaded) {
            Button(this.modelChipLabel())
              .fontSize(12)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .borderRadius(14)
              .height(32)
              .padding({ left: 10, right: 10 })
              .onClick(() => {
                this.openSheet('model');
              })
          }
          Button('⋯')
            .fontSize(18)
            .fontColor(this.p().foreground)
            .backgroundColor(Color.Transparent)
            .width(34)
            .height(38)
            .padding(0)
            .margin({ left: 2 })
            .onClick(() => {
              this.openSheet('options');
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 8, right: 8, top: 10, bottom: 8 })

        if (this.showOfflineBanner()) {
          Row() {
            Text(this.statusLabel())
              .fontSize(12)
              .fontColor(this.p().foreground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Button('Retry')
              .fontSize(12)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(28)
              .borderRadius(12)
              .onClick(() => {
                this.app.retryConnection();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 12, top: 8, bottom: 8 })
          .backgroundColor(this.p().card)
          .border({ width: { top: 1, bottom: 1 }, color: this.p().border })
        }

        if (this.generalNoticeText().length > 0) {
          Row() {
            Text(this.generalNoticeText())
              .fontSize(12)
              .fontColor(this.p().destructive)
              .layoutWeight(1)
            Button('Dismiss')
              .fontSize(12)
              .fontColor(this.p().mutedForeground)
              .backgroundColor(Color.Transparent)
              .height(28)
              .onClick(() => {
                this.app.dismissGeneralNotice();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 12, top: 8, bottom: 8 })
          .backgroundColor(this.p().card)
        }

        if (!this.hasModel()) {
          Column() {
            LoadingProgress()
              .width(28)
              .height(28)
              .color(this.p().mutedForeground)
            Text('Opening chat…')
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .margin({ top: 8 })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (!this.m().loaded && this.m().loadError === null && this.rows.length === 0) {
          Column() {
            LoadingProgress()
              .width(28)
              .height(28)
              .color(this.p().mutedForeground)
            Text('Loading messages…')
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .margin({ top: 8 })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (!this.m().loaded && this.m().loadError !== null && this.rows.length === 0) {
          Column() {
            Text('Couldn’t load this chat')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().foreground)
            Text(this.m().loadError ?? '')
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .textAlign(TextAlign.Center)
              .margin({ top: 6 })
            Button('Try again')
              .fontSize(14)
              .fontColor(this.p().primaryForeground)
              .backgroundColor(this.p().primary)
              .height(40)
              .borderRadius(14)
              .margin({ top: 14 })
              .onClick(() => {
                this.m().load();
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 24, right: 24 })
        } else if (this.rows.length === 0) {
          Column() {
            Text('Say something to Alma')
              .fontSize(17)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().foreground)
            Text('Messages stay end-to-end encrypted on their way to your computer.')
              .fontSize(13)
              .lineHeight(19)
              .fontColor(this.p().mutedForeground)
              .textAlign(TextAlign.Center)
              .margin({ top: 8 })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 32, right: 32 })
        } else {
          List({ space: 0, scroller: this.scroller }) {
            if (this.m().earlierCount > 0) {
              ListItem() {
                Row() {
                  Button(this.m().loadingEarlier ? 'Loading…' : 'Load earlier messages')
                    .fontSize(12)
                    .fontColor(this.p().foreground2)
                    .backgroundColor(this.p().secondary)
                    .height(32)
                    .borderRadius(14)
                    .enabled(!this.m().loadingEarlier)
                    .onClick(() => {
                      this.m().loadEarlier().catch((e: Error) => {
                      });
                    })
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .padding({ top: 8, bottom: 4 })
              }
            }
            ForEach(this.rows, (row: MessageRowState) => {
              ListItem() {
                MessageRow({
                  state: row,
                  model: this.model,
                  foldingTools: this.foldingTools(),
                  foldsThinking: this.foldsThinking(),
                  liveChat: true
                })
              }
              .gesture(PanGesture({ fingers: 1, direction: PanDirection.Left, distance: 60 })
                .onActionEnd(() => {
                  const m = this.model;
                  if (m === null || row.message.isOptimistic()) {
                    return;
                  }
                  m.beginReply(row.message, row.message.plainText());
                }))
            }, (row: MessageRowState) => row.key)
            if (this.m().compaction === 'running') {
              ListItem() {
                Row() {
                  LoadingProgress()
                    .width(16)
                    .height(16)
                    .color(this.p().mutedForeground)
                  Text('Compacting context…')
                    .fontSize(12)
                    .fontColor(this.p().mutedForeground)
                    .margin({ left: 8 })
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .padding({ top: 8, bottom: 8 })
              }
            }
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .onScrollStop(() => {
            this.followBottom = this.scroller.isAtEnd();
          })
        }

        Column({ space: 6 }) {
          if (this.hasModel() && this.m().lastError !== null) {
            Column() {
              Text(this.m().lastError ?? '')
                .fontSize(12)
                .fontColor(this.p().destructive)
                .width('100%')
              Row({ space: 6 }) {
                if (this.m().hasUnsent()) {
                  Button('Retry')
                    .fontSize(12)
                    .fontColor(this.p().primaryForeground)
                    .backgroundColor(this.p().primary)
                    .height(30)
                    .borderRadius(12)
                    .onClick(() => {
                      this.retryLast();
                    })
                  Button('Edit')
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(30)
                    .borderRadius(12)
                    .onClick(() => {
                      this.m().editUnsent();
                    })
                  Button('Discard')
                    .fontSize(12)
                    .fontColor(this.p().destructive)
                    .backgroundColor(this.p().secondary)
                    .height(30)
                    .borderRadius(12)
                    .onClick(() => {
                      this.m().discardUnsent();
                    })
                } else {
                  Button('Retry')
                    .fontSize(12)
                    .fontColor(this.p().primaryForeground)
                    .backgroundColor(this.p().primary)
                    .height(30)
                    .borderRadius(12)
                    .onClick(() => {
                      this.retryLast();
                    })
                }
              }
              .width('100%')
              .margin({ top: 6 })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 8, bottom: 8 })
            .backgroundColor(this.p().card)
            .border({ width: { top: 1 }, color: this.p().border })
          }

          if (this.hasModel() && this.m().retryStatus !== null) {
            Text(this.retryLabel())
              .fontSize(12)
              .fontColor(this.p().statusWaiting)
              .width('100%')
              .padding({ left: 16, right: 16, top: 6, bottom: 2 })
          }

          if (this.hasModel() && this.m().stoppedUnprocessedSteerCount > 0) {
            Row() {
              Text('A steering message wasn’t processed.')
                .fontSize(12)
                .fontColor(this.p().foreground2)
                .layoutWeight(1)
              Button('Dismiss')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .backgroundColor(Color.Transparent)
                .height(28)
                .onClick(() => {
                  this.m().dismissStoppedSteerNotice();
                })
            }
            .width('100%')
            .padding({ left: 16, right: 12, top: 4, bottom: 4 })
          }

          if (this.hasModel() && this.m().compaction.length > 0 && this.m().compaction !== 'running') {
            Text(this.compactionLabel())
              .fontSize(12)
              .fontColor(this.m().compaction === 'failed' ? this.p().destructive : this.p().statusDone)
              .width('100%')
              .padding({ left: 16, right: 16, top: 4, bottom: 2 })
          }

          if (this.hasModel() && this.m().editing !== null) {
            Row() {
              Text('Editing message')
                .fontSize(12)
                .fontColor(this.p().foreground2)
                .layoutWeight(1)
              Button('Cancel')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .backgroundColor(Color.Transparent)
                .height(28)
                .onClick(() => {
                  this.m().cancelEdit();
                })
            }
            .width('100%')
            .padding({ left: 16, right: 12, top: 2, bottom: 2 })
          }

          if (this.hasModel() && this.m().replying !== null) {
            Row() {
              Text(this.replyBanner())
                .fontSize(12)
                .fontColor(this.p().foreground2)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Button('Cancel')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .backgroundColor(Color.Transparent)
                .height(28)
                .onClick(() => {
                  this.m().cancelReply();
                })
            }
            .width('100%')
            .padding({ left: 16, right: 12, top: 2, bottom: 2 })
          }

          if (this.hasModel() && this.m().queued.length > 0) {
            Column({ space: 4 }) {
              ForEach(this.m().queued, (q: QueuedSend) => {
                Row() {
                  Column({ space: 1 }) {
                    Text(q.text.length > 0 ? q.text : 'Attachment')
                      .fontSize(12)
                      .fontColor(this.p().foreground2)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    if (q.files.length > 0) {
                      Text(String(q.files.length) + (q.files.length === 1 ? ' file' : ' files') + ' attached')
                        .fontSize(10)
                        .fontColor(this.p().mutedForeground)
                        .maxLines(1)
                        .width('100%')
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Button('Send now')
                    .fontSize(11)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(26)
                    .borderRadius(12)
                    .onClick(() => {
                      this.m().sendQueued(q.id).catch((e: Error) => {
                      });
                    })
                  Button('×')
                    .fontSize(13)
                    .fontColor(this.p().mutedForeground)
                    .backgroundColor(Color.Transparent)
                    .height(26)
                    .width(28)
                    .onClick(() => {
                      this.m().unqueue(q.id);
                    })
                }
                .width('100%')
              }, (q: QueuedSend) => q.id + '|' + q.text + '|' + String(q.files.length))
            }
            .width('100%')
            .padding({ left: 16, right: 12, top: 2, bottom: 2 })
          }

          if (this.hasModel() && this.m().loaded) {
            Scroll() {
              Row({ space: 6 }) {
                Button(this.modelChipLabel())
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().secondary)
                  .height(28)
                  .borderRadius(14)
                  .padding({ left: 10, right: 10 })
                  .onClick(() => {
                    this.openSheet('model');
                  })
                if (this.hasReasoning()) {
                  Button('Effort: ' + this.effortLabel())
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(28)
                    .borderRadius(14)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.openSheet('effort');
                    })
                }
                if (this.hasFast()) {
                  Button(this.speedLabel())
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(28)
                    .borderRadius(14)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.openSheet('speed');
                    })
                }
                if (this.workspaces().length > 0 || this.m().workspaceId() !== null) {
                  Button('Project: ' + this.projectLabel())
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(28)
                    .borderRadius(14)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.openSheet('project');
                    })
                }
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
            .padding({ left: 12, right: 12 })
          }

          if (this.currentSchedule() !== null) {
            Row({ space: 8 }) {
              Text('Sends “' + (this.currentSchedule() as ScheduledSend).text.replace(/\s+/g, ' ') +
                '” at ' + (this.currentSchedule() as ScheduledSend).when())
                .fontSize(12)
                .fontColor(this.p().foreground)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Button('Now')
                .fontSize(12)
                .fontColor(this.p().primaryForeground)
                .backgroundColor(this.p().primary)
                .height(28)
                .borderRadius(14)
                .padding({ left: 8, right: 8 })
                .onClick(() => {
                  this.sendScheduleNow(this.currentSchedule() as ScheduledSend);
                })
              Button('×')
                .fontSize(13)
                .fontColor(this.p().mutedForeground)
                .backgroundColor(Color.Transparent)
                .height(28)
                .width(28)
                .padding(0)
                .onClick(() => {
                  this.cancelSchedule();
                })
            }
            .width('100%')
            .padding({ left: 18, right: 12, top: 4, bottom: 4 })
            .backgroundColor(this.p().card)
            .border({ width: 1, color: this.p().border })
            .borderRadius(18)
            .margin({ left: 12, right: 12, bottom: 2 })
          }

          Column({ space: 6 }) {
            if (this.pendingQuestion() !== null) {
              Column({ space: 10 }) {
                ForEach((this.pendingQuestion() as PendingQuestion).questions, (question: UserQuestion, index: number) => {
                  Column({ space: 6 }) {
                    if (question.header.length > 0) {
                      Text(question.header.toUpperCase())
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(this.p().primary)
                    }
                    Text(question.question)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.p().foreground)
                      .width('100%')
                    ForEach(question.options, (option: QuestionOption) => {
                      Row({ space: 8 }) {
                        Text(this.questionAnswerAt(index).selected.indexOf(option.label) >= 0 ? '●' : '○')
                          .fontSize(14)
                          .fontColor(this.questionAnswerAt(index).selected.indexOf(option.label) >= 0
                            ? this.p().primary
                            : this.p().mutedForeground)
                        Column({ space: 2 }) {
                          Text(option.label)
                            .fontSize(13)
                            .fontColor(this.p().foreground)
                          if (option.description !== null) {
                            Text(option.description as string)
                              .fontSize(11)
                              .fontColor(this.p().mutedForeground)
                          }
                        }
                        .alignItems(HorizontalAlign.Start)
                        .layoutWeight(1)
                      }
                      .width('100%')
                      .padding({ left: 10, right: 10, top: 7, bottom: 7 })
                      .backgroundColor(this.questionAnswerAt(index).selected.indexOf(option.label) >= 0
                        ? this.p().secondary
                        : this.p().card)
                      .borderRadius(10)
                      .onClick(() => {
                        this.toggleQuestionOption(index, option.label, question.multiSelect);
                      })
                    }, (option: QuestionOption) => question.id + ':' + option.label + ':' +
                      (this.questionAnswerAt(index).selected.indexOf(option.label) >= 0 ? '1' : '0'))
                    if (question.allowCustomAnswer) {
                      TextInput({ text: this.questionAnswerAt(index).custom, placeholder: 'Something else…' })
                        .width('100%')
                        .height(38)
                        .fontSize(13)
                        .fontColor(this.p().foreground)
                        .placeholderColor(this.p().mutedForeground)
                        .backgroundColor(this.p().card)
                        .borderRadius(10)
                        .type(question.isSecret ? InputType.Password : InputType.Normal)
                        .onChange((value: string) => {
                          this.setQuestionCustom(index, value, !question.multiSelect);
                        })
                    }
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                }, (question: UserQuestion) => (this.pendingQuestion() as PendingQuestion).requestId + ':' +
                  question.id + ':' + JSON.stringify(this.questionAnswerAt(question.id)))
                Row() {
                  Button('Skip')
                    .fontSize(13)
                    .fontColor(this.p().mutedForeground)
                    .backgroundColor(Color.Transparent)
                    .height(32)
                    .enabled(!this.handoffBusy)
                    .onClick(() => {
                      this.submitQuestion(this.pendingQuestion() as PendingQuestion, null);
                    })
                  Button('Submit')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.questionComplete(this.pendingQuestion() as PendingQuestion)
                      ? this.p().primaryForeground
                      : this.p().mutedForeground)
                    .backgroundColor(this.questionComplete(this.pendingQuestion() as PendingQuestion)
                      ? this.p().primary
                      : this.p().secondary)
                    .height(32)
                    .borderRadius(16)
                    .padding({ left: 14, right: 14 })
                    .enabled(this.questionComplete(this.pendingQuestion() as PendingQuestion) && !this.handoffBusy)
                    .onClick(() => {
                      this.submitQuestion(this.pendingQuestion() as PendingQuestion, this.questionAnswers.slice());
                    })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.p().card)
              .border({ width: 1, color: this.p().primary })
              .borderRadius(16)
            }

            if (this.pendingApproval() !== null) {
              Column({ space: 8 }) {
                Text((this.pendingApproval() as PendingApproval).title.length > 0
                  ? (this.pendingApproval() as PendingApproval).title
                  : 'Allow tool?')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor((this.pendingApproval() as PendingApproval).danger
                    ? this.p().destructive
                    : this.p().foreground)
                if ((this.pendingApproval() as PendingApproval).asked() !== null) {
                  Text((this.pendingApproval() as PendingApproval).asked() as string)
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .width('100%')
                    .padding(8)
                    .backgroundColor(this.p().secondary)
                    .borderRadius(10)
                }
                if ((this.pendingApproval() as PendingApproval).description !== null) {
                  Text((this.pendingApproval() as PendingApproval).description as string)
                    .fontSize(11)
                    .fontColor(this.p().mutedForeground)
                    .width('100%')
                }
                Row({ space: 6 }) {
                  Button('Deny')
                    .layoutWeight(1)
                    .height(34)
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .borderRadius(17)
                    .enabled(!this.handoffBusy)
                    .onClick(() => {
                      this.answerApproval(this.pendingApproval() as PendingApproval, 'deny');
                    })
                Button('Allow in Chat')
                    .layoutWeight(1)
                    .height(34)
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .borderRadius(17)
                    .enabled(!this.handoffBusy)
                    .onClick(() => {
                      this.answerApproval(this.pendingApproval() as PendingApproval, 'allow_always');
                    })
                  Button('Allow')
                    .layoutWeight(1)
                    .height(34)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.p().primaryForeground)
                    .backgroundColor(this.p().primary)
                    .borderRadius(17)
                    .enabled(!this.handoffBusy)
                    .onClick(() => {
                      this.answerApproval(this.pendingApproval() as PendingApproval, 'allow_once');
                    })
                }
                .width('100%')
                Text('Run every tool without asking from now on')
                  .fontSize(11)
                  .fontColor(this.p().mutedForeground)
                  .width('100%')
                  .textAlign(TextAlign.End)
                  .onClick(() => {
                    this.app.approveAllTools().catch((e: Error) => {
                    });
                  })
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.p().card)
              .border({ width: 1, color: this.p().border })
              .borderRadius(16)
            }

            if (this.draft.trim().length > 0 && !this.recordingVisible()) {
              Row({ space: 6 }) {
                Button(this.optimizing ? 'Cancel' : 'Optimize')
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .backgroundColor(this.p().secondary)
                  .height(28)
                  .borderRadius(14)
                  .padding({ left: 8, right: 8 })
                  .onClick(() => {
                    this.toggleOptimize();
                  })
                if (this.optimizeUndoOriginal !== null) {
                  Button('Undo')
                    .fontSize(12)
                    .fontColor(this.p().primaryForeground)
                    .backgroundColor(this.p().primary)
                    .height(28)
                    .borderRadius(14)
                    .padding({ left: 8, right: 8 })
                    .onClick(() => {
                      this.undoOptimize();
                    })
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, bottom: 2 })
            }
            if (this.attachments.length > 0) {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.attachments, (f: ComposerFile, index: number) => {
                    Row({ space: 6 }) {
                      if (this.isImageFile(f)) {
                        Image(f.dataURL)
                          .width(42)
                          .height(42)
                          .objectFit(ImageFit.Cover)
                          .borderRadius(8)
                      } else {
                        Stack() {
                          Text(this.attachmentKindLabel(f))
                            .fontSize(this.attachmentKindLabel(f).length > 4 ? 8 : 10)
                            .fontWeight(FontWeight.Bold)
                            .fontColor(this.p().primaryForeground)
                            .maxLines(1)
                        }
                        .width(42)
                        .height(42)
                        .backgroundColor(this.p().primary)
                        .borderRadius(8)
                      }
                      Column({ space: 2 }) {
                        Text(this.attachmentLabel(f))
                          .fontSize(11)
                          .fontColor(this.p().foreground)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width(104)
                        Text(this.attachmentKindLabel(f))
                          .fontSize(9)
                          .fontColor(this.p().mutedForeground)
                          .maxLines(1)
                          .width(104)
                      }
                      .alignItems(HorizontalAlign.Start)
                      Button('×')
                        .fontSize(14)
                        .fontColor(this.p().mutedForeground)
                        .backgroundColor(Color.Transparent)
                        .width(22)
                        .height(26)
                        .padding(0)
                        .onClick(() => {
                          this.removeAttachment(index);
                        })
                    }
                    .padding({ left: 6, right: 2, top: 5, bottom: 5 })
                    .backgroundColor(this.p().card)
                    .border({ width: 1, color: this.p().border })
                    .borderRadius(12)
                    .alignItems(VerticalAlign.Center)
                  }, (f: ComposerFile, index: number) => String(index) + '|' + f.filename + '|' + String(f.dataURL.length))
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
              .padding({ left: 4, right: 4 })
            }
            if (this.attachMenu) {
              Scroll() {
                Row({ space: 6 }) {
                  Button('Photos')
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(30)
                    .borderRadius(15)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.addPhotos();
                    })
                  Button('Take Photo')
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(30)
                    .borderRadius(15)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.takePhoto();
                    })
                  Button('Choose File')
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(30)
                    .borderRadius(15)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.chooseFiles();
                    })
                  Button('Paste Image')
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(30)
                    .borderRadius(15)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.pasteImage();
                    })
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
              .padding({ left: 4, right: 4 })
            }
            if (this.recordingVisible()) {
              if (this.transcribingVoice) {
                Row({ space: 8 }) {
                  LoadingProgress()
                    .width(16)
                    .height(16)
                    .color(this.p().mutedForeground)
                  Text('Transcribing…')
                    .fontSize(13)
                    .fontColor(this.p().mutedForeground)
                    .layoutWeight(1)
                    .maxLines(1)
                  Button('Cancel')
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(32)
                    .borderRadius(16)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.cancelRecording();
                    })
                }
                .width('100%')
                .height(40)
                .alignItems(VerticalAlign.Center)
              } else if (this.recPhase() === 'requesting' || this.recPhase() === 'starting') {
                Row({ space: 8 }) {
                  LoadingProgress()
                    .width(16)
                    .height(16)
                    .color(this.p().mutedForeground)
                  Text('Starting…')
                    .fontSize(13)
                    .fontColor(this.p().mutedForeground)
                    .layoutWeight(1)
                    .maxLines(1)
                  Button('Cancel')
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(32)
                    .borderRadius(16)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.cancelRecording();
                    })
                }
                .width('100%')
                .height(40)
                .alignItems(VerticalAlign.Center)
              } else if (this.recPhase() === 'finishing' || this.finishingVoice) {
                Row({ space: 8 }) {
                  LoadingProgress()
                    .width(16)
                    .height(16)
                    .color(this.p().mutedForeground)
                  Text('Finishing…')
                    .fontSize(13)
                    .fontColor(this.p().mutedForeground)
                    .layoutWeight(1)
                    .maxLines(1)
                }
                .width('100%')
                .height(40)
                .alignItems(VerticalAlign.Center)
              } else {
                Row({ space: 6 }) {
                  Column()
                    .width(8)
                    .height(8)
                    .borderRadius(4)
                    .backgroundColor(this.p().destructive)
                  Row({ space: 2 }) {
                    ForEach(this.recBars(), (v: number, i: number) => {
                      Column()
                        .width(2.5)
                        .height(this.recBarHeight(v))
                        .borderRadius(1.25)
                        .backgroundColor(this.p().destructive)
                    }, (v: number, i: number) => String(i) + ':' + String(v))
                  }
                  .width(88)
                  .height(22)
                  .alignItems(VerticalAlign.Center)
                  Text(VoiceNote.clock(this.recElapsedSeconds()))
                    .fontSize(13)
                    .fontColor(this.p().foreground)
                    .layoutWeight(1)
                    .maxLines(1)
                  Button('Cancel')
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(32)
                    .borderRadius(16)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.cancelRecording();
                    })
                  Button('Send')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.p().primaryForeground)
                    .backgroundColor(this.p().primary)
                    .height(32)
                    .borderRadius(16)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.finishVoice(false);
                    })
                }
                .width('100%')
                .height(40)
                .alignItems(VerticalAlign.Center)
              }
            } else {
              if (this.inAtRun() && this.refResults.length > 0) {
                Column() {
                  ForEach(this.refResults, (token: RefToken) => {
                    Row() {
                      Text('@' + token.label)
                        .fontSize(13)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.p().foreground)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(token.kind)
                        .fontSize(10)
                        .fontColor(this.p().mutedForeground)
                        .backgroundColor(this.p().secondary)
                        .borderRadius(8)
                        .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                        .margin({ left: 8 })
                    }
                    .width('100%')
                    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                    .onClick(() => {
                      this.insertReference(token);
                    })
                  }, (token: RefToken) => token.uri + ':' + token.label)
                }
                .width('100%')
                .backgroundColor(this.p().popover)
                .borderRadius(12)
                .border({ width: 0.5, color: this.p().border })
                .margin({ bottom: 4 })
              }
              if (this.slashMatches().length > 0) {
                Column() {
                  ForEach(this.slashMatches(), (item: SlashItem) => {
                    Row() {
                      Text(item.name)
                        .fontSize(13)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.p().foreground)
                      Text(item.description)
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
                      this.insertSlash(item);
                    })
                  }, (item: SlashItem) => item.name + ':' + item.insert.length)
                }
                .width('100%')
                .backgroundColor(this.p().popover)
                .borderRadius(12)
                .border({ width: 0.5, color: this.p().border })
                .margin({ bottom: 4 })
              }
              Row() {
                Button('+')
                  .fontSize(20)
                  .fontColor(this.p().foreground)
                  .backgroundColor(Color.Transparent)
                  .width(32)
                  .height(36)
                  .padding(0)
                  .enabled(this.hasModel() && this.m().loaded)
                  .onClick(() => {
                    if (this.attachBlocked()) {
                      return;
                    }
                    this.attachMenu = !this.attachMenu;
                  })
                TextArea({ text: this.draft, placeholder: 'Message Alma…' })
                  .layoutWeight(1)
                  .fontSize(15)
                  .fontColor(this.p().foreground)
                  .placeholderColor(this.p().mutedForeground)
                  .backgroundColor(Color.Transparent)
                  .borderRadius(18)
                  .padding({ left: 4, right: 8, top: 9, bottom: 9 })
                  .constraintSize({ minHeight: 40, maxHeight: 120 })
                  .onChange((value: string) => {
                    this.draft = value;
                    this.syncOptimizeDraft(value);
                    this.refSearchChanged();
                    this.persistDraft(this.model);
                  })
                if (this.canRecord()) {
                  Button('Mic')
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(36)
                    .borderRadius(18)
                    .padding({ left: 10, right: 10 })
                    .margin({ left: 4 })
                    .onClick(() => {
                      this.startRecording();
                    })
                }
                if (this.hasModel() && this.m().isGenerating) {
                  Button('Stop')
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(36)
                    .borderRadius(18)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      this.stopGeneration();
                    })
                  if (this.canSend()) {
                    Button('Queue')
                      .fontSize(12)
                      .fontColor(this.p().foreground)
                      .backgroundColor(this.p().secondary)
                      .height(36)
                      .borderRadius(18)
                      .padding({ left: 10, right: 10 })
                      .margin({ left: 4 })
                      .onClick(() => {
                        this.submit(true);
                      })
                    Button('Steer')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.p().primaryForeground)
                      .backgroundColor(this.p().primary)
                      .height(36)
                      .borderRadius(18)
                      .padding({ left: 10, right: 10 })
                      .margin({ left: 4 })
                      .onClick(() => {
                        this.submit(false);
                      })
                  }
                } else {
                  Button('Send')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.canSend() ? this.p().primaryForeground : this.p().mutedForeground)
                    .backgroundColor(this.canSend() ? this.p().primary : this.p().secondary)
                    .height(36)
                    .borderRadius(18)
                    .padding({ left: 12, right: 12 })
                    .enabled(this.canSend())
                    .onClick(() => {
                      this.submit(false);
                    })
                    .gesture(
                      LongPressGesture()
                        .onAction(() => {
                          if (this.quickPhrases().length > 0) {
                            this.sheet = 'quick';
                          }
                        })
                    )
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Bottom)
            }
          }
          .width('100%')
          .padding({ left: 6, right: 6, top: 6, bottom: 6 })
          .backgroundColor(this.p().composer)
          .borderRadius(Theme.composerRadius)
          .margin({ left: 12, right: 12, bottom: 10 })
        }
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.p().background)
      .translate({ x: this.swipeOffset })

      if (this.pipArmed && !this.pipDismissed && this.pipThread.length > 0) {
        BrowserPip({
          threadId: this.pipThread,
          onOpen: () => {
            this.app.openBrowserLive(this.pipThread);
          },
          onClose: () => {
            this.pipDismissed = true;
          }
        })
      }

      if (this.sheet.length > 0) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(this.p().overlay)
          .onClick(() => {
            this.sheet = '';
          })
        Column() {
          Row() {
            Text(this.sheetTitle())
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().foreground)
              .layoutWeight(1)
            Button('Close')
              .fontSize(13)
              .fontColor(this.p().mutedForeground)
              .backgroundColor(Color.Transparent)
              .height(30)
              .onClick(() => {
                this.sheet = '';
              })
          }
          .width('100%')
          .margin({ bottom: 10 })

          Scroll() {
            Column({ space: 6 }) {
              if (this.sheet === 'model') {
                if (this.models().length === 0) {
                  Text('No models are available from this computer yet.')
                    .fontSize(13)
                    .fontColor(this.p().mutedForeground)
                    .width('100%')
                    .padding(12)
                }
                ForEach(this.models(), (info: ModelInfo) => {
                  Row() {
                    Column() {
                      Text(info.name)
                        .fontSize(15)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.p().foreground)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                      Text(info.providerName + (info.reasoning ? ' · reasoning' : '') + (info.fast ? ' · fast' : '') + (info.vision ? ' · vision' : ''))
                        .fontSize(11)
                        .fontColor(this.p().mutedForeground)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                        .margin({ top: 2 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    if (this.modelSelected(info.id())) {
                      Text('✓')
                        .fontSize(15)
                        .fontColor(this.p().statusDone)
                        .margin({ left: 8 })
                    }
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 9, bottom: 9 })
                  .backgroundColor(this.modelSelected(info.id()) ? this.p().secondary : this.p().card)
                  .borderRadius(12)
                  .onClick(() => {
                    this.pickModel(info.id());
                  })
                }, (info: ModelInfo) => info.id() + '|' + info.name + '|' + (this.modelSelected(info.id()) ? '1' : '0'))
              } else if (this.sheet === 'effort') {
                ForEach(this.effortOptions(), (effort: string) => {
                  Row() {
                    Text(effort)
                      .fontSize(15)
                      .fontColor(this.p().foreground)
                      .layoutWeight(1)
                    if (this.effortSelected(effort)) {
                      Text('✓')
                        .fontSize(15)
                        .fontColor(this.p().statusDone)
                    }
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 11, bottom: 11 })
                  .backgroundColor(this.effortSelected(effort) ? this.p().secondary : this.p().card)
                  .borderRadius(12)
                  .onClick(() => {
                    this.pickEffort(effort);
                  })
                }, (effort: string) => effort + '|' + (this.effortSelected(effort) ? '1' : '0'))
              } else if (this.sheet === 'speed') {
                ForEach(this.speedOptions(), (speed: string) => {
                  Row() {
                    Text(speed)
                      .fontSize(15)
                      .fontColor(this.p().foreground)
                      .layoutWeight(1)
                    if (this.speedSelected(speed)) {
                      Text('✓')
                        .fontSize(15)
                        .fontColor(this.p().statusDone)
                    }
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 11, bottom: 11 })
                  .backgroundColor(this.speedSelected(speed) ? this.p().secondary : this.p().card)
                  .borderRadius(12)
                  .onClick(() => {
                    this.pickSpeed(speed);
                  })
                }, (speed: string) => speed + '|' + (this.speedSelected(speed) ? '1' : '0'))
              } else if (this.sheet === 'project') {
                Row() {
                  Text('No project')
                    .fontSize(15)
                    .fontColor(this.p().foreground)
                    .layoutWeight(1)
                  if (this.projectSelected(null)) {
                    Text('✓')
                      .fontSize(15)
                      .fontColor(this.p().statusDone)
                  }
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 11, bottom: 11 })
                .backgroundColor(this.projectSelected(null) ? this.p().secondary : this.p().card)
                .borderRadius(12)
                .onClick(() => {
                  this.pickProject(null);
                })
                ForEach(this.workspaces(), (w: Workspace) => {
                  Row() {
                    Column() {
                      Text(w.displayName())
                        .fontSize(15)
                        .fontColor(this.p().foreground)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                      if (w.path.length > 0) {
                        Text(w.path)
                          .fontSize(11)
                          .fontColor(this.p().mutedForeground)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .width('100%')
                          .margin({ top: 2 })
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    if (this.projectSelected(w.id)) {
                      Text('✓')
                        .fontSize(15)
                        .fontColor(this.p().statusDone)
                        .margin({ left: 8 })
                    }
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 9, bottom: 9 })
                  .backgroundColor(this.projectSelected(w.id) ? this.p().secondary : this.p().card)
                  .borderRadius(12)
                  .onClick(() => {
                    this.pickProject(w.id);
                  })
                }, (w: Workspace) => w.id + '|' + w.name + '|' + (this.projectSelected(w.id) ? '1' : '0'))
              } else if (this.sheet === 'quick') {
                ForEach(this.quickPhrases(), (phrase: string) => {
                  Button(phrase)
                    .width('100%')
                    .height(40)
                    .fontSize(14)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().card)
                    .borderRadius(12)
                    .padding({ left: 12, right: 12 })
                    .onClick(() => {
                      this.pickQuickPhrase(phrase);
                    })
                }, (phrase: string) => phrase)
                Row() {
                  Text('Send immediately on pick')
                    .fontSize(13)
                    .fontColor(this.p().foreground)
                    .layoutWeight(1)
                  Button(QuickPhrases.sends() ? 'On' : 'Off')
                    .fontSize(12)
                    .fontColor(QuickPhrases.sends() ? this.p().primaryForeground : this.p().foreground)
                    .backgroundColor(QuickPhrases.sends() ? this.p().primary : this.p().secondary)
                    .height(30)
                    .borderRadius(15)
                    .padding({ left: 10, right: 10 })
                    .onClick(() => {
                      QuickPhrases.setSends(!QuickPhrases.sends());
                      this.tick++;
                    })
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              } else if (this.sheet === 'live') {
                this.liveSheetBody()
              } else if (this.sheet === 'schedule') {
                TextArea({ text: this.scheduleText, placeholder: 'Message' })
                  .width('100%')
                  .fontSize(14)
                  .fontColor(this.p().foreground)
                  .placeholderColor(this.p().mutedForeground)
                  .backgroundColor(this.p().card)
                  .borderRadius(12)
                  .border({ width: 1, color: this.p().input })
                  .maxLength(4000)
                  .constraintSize({ minHeight: 78, maxHeight: 140 })
                  .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                  .onChange((value: string) => {
                    this.scheduleText = value;
                  })
                Row()
                  .width('100%')
                  .height(44)
                  .borderRadius(12)
                  .backgroundColor(this.p().card)
                  .padding({ left: 12, right: 12 })
                  .onClick(() => {
                    this.pickScheduleTime();
                  }) {
                  Text('Time')
                    .fontSize(14)
                    .fontColor(this.p().foreground)
                    .layoutWeight(1)
                  Text(ScheduledSend.whenText(this.scheduleAt))
                    .fontSize(13)
                    .fontColor(this.p().primary)
                }
                Row({ space: 6 }) {
                  ForEach([30, 60, 180, 300], (minutes: number) => {
                    Button(minutes < 60 ? minutes + ' min' : (minutes / 60) + ' hour' + (minutes >= 120 ? 's' : ''))
                      .fontSize(12)
                      .fontColor(this.p().foreground)
                      .backgroundColor(this.p().secondary)
                      .height(30)
                      .borderRadius(15)
                      .padding({ left: 8, right: 8 })
                      .onClick(() => {
                        this.schedulePreset(minutes);
                      })
                  }, (minutes: number) => String(minutes) + '|' + String(this.scheduleAt))
                }
                .width('100%')
                Button('Schedule')
                  .width('100%')
                  .height(42)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.scheduleText.trim().length > 0 && this.scheduleAt > Date.now()
                    ? this.p().primaryForeground
                    : this.p().mutedForeground)
                  .backgroundColor(this.scheduleText.trim().length > 0 && this.scheduleAt > Date.now()
                    ? this.p().primary
                    : this.p().secondary)
                  .borderRadius(12)
                  .enabled(this.scheduleText.trim().length > 0 && this.scheduleAt > Date.now())
                  .onClick(() => {
                    this.saveSchedule();
                  })
                if (this.currentSchedule() !== null) {
                  Button('Cancel scheduled send')
                    .width('100%')
                    .height(42)
                    .fontSize(14)
                    .fontColor(this.p().destructive)
                    .backgroundColor(this.p().secondary)
                    .borderRadius(12)
                    .margin({ top: 6 })
                    .onClick(() => {
                      this.sheet = '';
                      this.cancelSchedule();
                    })
                }
              } else {
                if (this.hasModel() && this.m().contextUsage !== null) {
                  Column() {
                    Text('Context window')
                      .fontSize(12)
                      .fontColor(this.p().mutedForeground)
                      .width('100%')
                    Text(this.contextLine())
                      .fontSize(14)
                      .fontColor(this.p().foreground)
                      .width('100%')
                      .margin({ top: 3 })
                  }
                  .width('100%')
                  .padding(12)
                  .backgroundColor(this.p().card)
                  .borderRadius(12)
                  .alignItems(HorizontalAlign.Start)
                }
                if (this.hasModel()) {
                  Button(this.m().compaction === 'running' ? 'Compacting…' : 'Compact context')
                    .width('100%')
                    .height(42)
                    .fontSize(14)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .borderRadius(12)
                    .enabled(this.m().compaction !== 'running' && this.m().messages.length > 1 && this.m().thread !== null)
                    .onClick(() => {
                      this.compactChat();
                    })
                  if (this.m().thread !== null) {
                    Text('Chat title')
                      .fontSize(12)
                      .fontColor(this.p().mutedForeground)
                      .width('100%')
                      .margin({ top: 6 })
                    TextInput({ text: this.renameText, placeholder: 'Chat title' })
                      .width('100%')
                      .height(42)
                      .fontSize(14)
                      .fontColor(this.p().foreground)
                      .placeholderColor(this.p().mutedForeground)
                      .backgroundColor(this.p().card)
                      .borderRadius(12)
                      .border({ width: 1, color: this.p().input })
                      .onChange((value: string) => {
                        this.renameText = value;
                      })
                    Button('Save title')
                      .width('100%')
                      .height(40)
                      .fontSize(14)
                      .fontColor(this.p().primaryForeground)
                      .backgroundColor(this.p().primary)
                      .borderRadius(12)
                      .margin({ top: 4 })
                      .enabled(this.renameText.trim().length > 0)
                      .onClick(() => {
                        this.saveRename();
                      })
                  }
                  Button('Retry last response')
                    .width('100%')
                    .height(42)
                    .fontSize(14)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .borderRadius(12)
                    .margin({ top: 6 })
                    .enabled(!this.m().isGenerating)
                    .onClick(() => {
                      this.sheet = '';
                      this.retryLast();
                    })
                  Button('Schedule a send…')
                    .width('100%')
                    .height(42)
                    .fontSize(14)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .borderRadius(12)
                    .margin({ top: 6 })
                    .onClick(() => {
                      this.openSheet('schedule');
                    })
                  Button('Live translation…')
                    .width('100%')
                    .height(42)
                    .fontSize(14)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .borderRadius(12)
                    .margin({ top: 6 })
                    .onClick(() => {
                      this.openSheet('live');
                    })
                  Button('Delete chat')
                    .width('100%')
                    .height(42)
                    .fontSize(14)
                    .fontColor(this.p().destructive)
                    .backgroundColor(this.p().secondary)
                    .borderRadius(12)
                    .margin({ top: 6 })
                    .onClick(() => {
                      this.confirmDeleteChat();
                    })
                }
              }
            }
            .width('100%')
          }
          .width('100%')
          .scrollBar(BarState.Off)
          .constraintSize({ maxHeight: 480 })
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 18, bottom: 24 })
        .backgroundColor(this.p().popover)
        .borderRadius({ topLeft: 22, topRight: 22 })
        .border({ width: { top: 1 }, color: this.p().border })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.p().background)
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.Right, distance: 12 })
        .onActionStart(() => {
          this.onSwipeStart();
        })
        .onActionUpdate((event: GestureEvent) => {
          this.onSwipeUpdate(event);
        })
        .onActionEnd(() => {
          this.onSwipeEnd();
        })
        .onActionCancel(() => {
          this.swipeOffset = 0;
        })
    )
  }
}
