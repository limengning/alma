import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { textToSpeech } from '@kit.CoreSpeechKit';
import { AlmaAPI } from './AlmaAPI';
import { errorMessage } from './Errors';
import { ChatMessage, MessageRole, PartKind } from './Models';
import { Store } from './Store';
import { VoiceNoteFiles } from './VoiceNotes';
import { VoiceNotePlayer } from './VoicePlayer';
import { VoiceRecorder } from './VoiceRecorder';

export class SpeechText {
  private static readonly fenceRe: RegExp = /```[\s\S]*?(```|$)/g;
  private static readonly imageRe: RegExp = /!\[[^\]]*\]\([^)]*\)/g;
  private static readonly linkRe: RegExp = /@?\[([^\]]*)\]\([^)]*\)/g;
  private static readonly urlRe: RegExp = /https?:\/\/[^\s)）]+/g;
  private static readonly htmlTagRe: RegExp = /<\/?[A-Za-z][^>\n]*>/g;
  private static readonly inlineCodeRe: RegExp = /`([^`\n]*)`/g;
  private static readonly tableRuleRe: RegExp = /^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\s*$/;
  private static readonly hrRe: RegExp = /^\s*([-*_]\s*){3,}$/;
  private static readonly headingRe: RegExp = /^\s{0,3}#{1,6}\s+/;
  private static readonly quoteRe: RegExp = /^\s*>\s?/;
  private static readonly bulletRe: RegExp = /^\s*([-*+]|\d+[.)])\s+(\[[ xX]\]\s+)?/;
  private static readonly emphRe: RegExp = /(\*\*|__|~~|\*)/g;
  private static readonly horizSpaceRe: RegExp = /[ \t]+/g;
  private static readonly contentRe: RegExp = /[\p{L}\p{N}]/u;
  private static readonly letterRe: RegExp = /\p{L}/u;

  static readonly maxHan: number = 30;
  static readonly maxLatin: number = 80;
  private static readonly enders: string = '。！？!?；;…';
  private static readonly closers: string = '”’」』）)"\'》】';
  private static readonly softBreaks: string = '，,、：: ';

  static spoken(markdown: string): string {
    let s = markdown;
    if (s.indexOf('```') >= 0) {
      s = s.replace(SpeechText.fenceRe, '\n');
    }
    if (s.indexOf('![') >= 0) {
      s = s.replace(SpeechText.imageRe, '');
    }
    if (s.indexOf('[') >= 0) {
      s = s.replace(SpeechText.linkRe, '$1');
    }
    if (s.indexOf('http') >= 0) {
      s = s.replace(SpeechText.urlRe, '');
    }
    if (s.indexOf('<') >= 0) {
      s = s.replace(SpeechText.htmlTagRe, '');
    }
    if (s.indexOf('`') >= 0) {
      s = s.replace(SpeechText.inlineCodeRe, '$1');
    }
    const lines: string[] = [];
    const rawLines = s.split('\n');
    for (const raw of rawLines) {
      if (SpeechText.tableRuleRe.test(raw) || SpeechText.hrRe.test(raw)) {
        continue;
      }
      let line = raw;
      if (line.indexOf('#') >= 0) {
        line = line.replace(SpeechText.headingRe, '');
      }
      if (line.indexOf('>') >= 0) {
        line = line.replace(SpeechText.quoteRe, '');
      }
      line = line.replace(SpeechText.bulletRe, '');
      if (line.indexOf('|') >= 0) {
        line = line.replace(/\|/g, ' ');
      }
      lines.push(line);
    }
    s = lines.join('\n');
    s = s.replace(SpeechText.emphRe, '');
    s = s.replace(SpeechText.horizSpaceRe, ' ');
    return s.trim();
  }

  static chunks(text: string): string[] {
    const out: string[] = [];
    for (const sentence of SpeechText.sentences(text)) {
      const max = SpeechText.isMostlyHan(sentence) ? SpeechText.maxHan : SpeechText.maxLatin;
      for (const piece of SpeechText.cut(sentence, max)) {
        const t = piece.trim();
        if (t.length === 0) {
          continue;
        }
        if (!SpeechText.hasContent(t)) {
          if (out.length > 0) {
            out[out.length - 1] = out[out.length - 1] + t;
          }
          continue;
        }
        out.push(t);
      }
    }
    return out;
  }

  static units(s: string): string[] {
    const out: string[] = [];
    let i = 0;
    while (i < s.length) {
      const c = s.charCodeAt(i);
      let n = 1;
      if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
        const d = s.charCodeAt(i + 1);
        if (d >= 0xDC00 && d <= 0xDFFF) {
          n = 2;
        }
      }
      out.push(s.substring(i, i + n));
      i += n;
    }
    return out;
  }

  static codePoint(unit: string): number {
    const c = unit.charCodeAt(0);
    if (c >= 0xD800 && c <= 0xDBFF && unit.length > 1) {
      const d = unit.charCodeAt(1);
      if (d >= 0xDC00 && d <= 0xDFFF) {
        return (c - 0xD800) * 1024 + (d - 0xDC00) + 0x10000;
      }
    }
    return c;
  }

  static sentences(text: string): string[] {
    const chars = SpeechText.units(text);
    const out: string[] = [];
    let current = '';
    let i = 0;
    while (i < chars.length) {
      const c = chars[i];
      if (c === '\n') {
        const t = current.trim();
        if (t.length > 0) {
          out.push(t);
        }
        current = '';
        i++;
        continue;
      }
      current += c;
      const next: string | null = i + 1 < chars.length ? chars[i + 1] : null;
      const ends = SpeechText.enders.indexOf(c) >= 0 ||
        (c === '.' && (next === null || next.trim().length === 0));
      i++;
      if (ends) {
        while (i < chars.length) {
          const follow = chars[i];
          if (SpeechText.enders.indexOf(follow) >= 0 || SpeechText.closers.indexOf(follow) >= 0 || follow === '.') {
            current += follow;
            i++;
          } else {
            break;
          }
        }
        const t = current.trim();
        if (t.length > 0) {
          out.push(t);
        }
        current = '';
      }
    }
    const tail = current.trim();
    if (tail.length > 0) {
      out.push(tail);
    }
    return out;
  }

  static cut(sentence: string, max: number): string[] {
    let rest = SpeechText.units(sentence);
    const out: string[] = [];
    while (rest.length > max) {
      let at = -1;
      const floor = Math.floor(max / 3);
      for (let j = max - 1; j >= floor; j--) {
        if (SpeechText.softBreaks.indexOf(rest[j]) >= 0) {
          at = j;
          break;
        }
      }
      const end = at >= 0 ? at + 1 : max;
      out.push(rest.slice(0, end).join(''));
      rest = rest.slice(end);
    }
    if (rest.length > 0) {
      out.push(rest.join(''));
    }
    return out;
  }

  static hasContent(s: string): boolean {
    return SpeechText.contentRe.test(s);
  }

  static isKana(cp: number): boolean {
    return cp >= 0x3040 && cp <= 0x30FF;
  }

  static isHan(cp: number): boolean {
    return (cp >= 0x4E00 && cp <= 0x9FFF) || (cp >= 0x3400 && cp <= 0x4DBF) || (cp >= 0x3040 && cp <= 0x30FF);
  }

  static isMostlyHan(s: string): boolean {
    let han = 0;
    let latin = 0;
    for (const u of SpeechText.units(s)) {
      const cp = SpeechText.codePoint(u);
      if (SpeechText.isHan(cp)) {
        han++;
      } else if (SpeechText.letterRe.test(u)) {
        latin++;
      }
    }
    return han * 5 >= latin && han > 0;
  }

  static language(s: string): string {
    let hasHan = false;
    let hasLetter = false;
    for (const u of SpeechText.units(s)) {
      const cp = SpeechText.codePoint(u);
      if (SpeechText.isKana(cp)) {
        return 'ja-JP';
      }
      if (SpeechText.isHan(cp)) {
        hasHan = true;
      } else if (SpeechText.letterRe.test(u)) {
        hasLetter = true;
      }
    }
    if (hasHan) {
      return 'zh-CN';
    }
    return hasLetter ? 'en-US' : 'zh-CN';
  }
}

class VoiceWaiter {
  done: boolean = false;
  private resolveFn: (ok: boolean) => void;

  constructor(resolveFn: (ok: boolean) => void) {
    this.resolveFn = resolveFn;
  }

  finish(ok: boolean): void {
    if (this.done) {
      return;
    }
    this.done = true;
    this.resolveFn(ok);
  }
}

class VoiceTtsListener implements textToSpeech.SpeakListener {
  onCompleteCb: ((requestId: string, response: textToSpeech.CompleteResponse) => void) | null = null;
  onStopCb: ((requestId: string) => void) | null = null;
  onErrorCb: ((requestId: string) => void) | null = null;

  onStart(requestId: string, response: textToSpeech.StartResponse): void {
  }

  onComplete(requestId: string, response: textToSpeech.CompleteResponse): void {
    const cb = this.onCompleteCb;
    if (cb !== null) {
      cb(requestId, response);
    }
  }

  onStop(requestId: string, response: textToSpeech.StopResponse): void {
    const cb = this.onStopCb;
    if (cb !== null) {
      cb(requestId);
    }
  }

  onError(requestId: string, errorCode: number, errorMessage: string): void {
    const cb = this.onErrorCb;
    if (cb !== null) {
      cb(requestId);
    }
  }
}

class AwaitingReply {
  known: Set<string> = new Set<string>();
  since: number = 0;

  constructor(known: Set<string>, since: number) {
    this.known = known;
    this.since = since;
  }
}

export class VoiceOut {
  static readonly autoReadKey: string = 'voiceOut.autoRead';
  static readonly phoneFirstKey: string = 'voiceOut.phoneFirst';
  static readonly noPhoneVoice: string = "This phone has no text-to-speech voice for this language to read it instead.";
  static readonly failureTitle: string = "Couldn't Read Aloud";
  static readonly replyWindowMs: number = 15 * 60 * 1000;
  private static readonly pieceTimeoutMs: number = 12000;
  private static readonly pieceTimeoutAloneMs: number = 60000;
  private static readonly macCooldownMs: number = 120000;
  private static readonly lookahead: number = 2;

  private static sharedInstance: VoiceOut | null = null;

  private listeners: Map<string, () => void> = new Map<string, () => void>();
  activeId: string = '';
  phase: string = 'idle';
  failure: string | null = null;

  private macQuietUntil: number = 0;
  private macError: string | null = null;
  private lastSource: AlmaAPI | null = null;
  private generation: number = 0;
  private running: boolean = false;
  private awaiting: Map<string, AwaitingReply> = new Map<string, AwaitingReply>();

  private engines: Map<string, textToSpeech.TextToSpeechEngine> = new Map<string, textToSpeech.TextToSpeechEngine>();
  private enginePending: Map<string, Promise<textToSpeech.TextToSpeechEngine | null>> = new Map<string, Promise<textToSpeech.TextToSpeechEngine | null>>();
  private ttsWaiter: VoiceWaiter | null = null;
  private ttsEngine: textToSpeech.TextToSpeechEngine | null = null;
  private ttsRequestSeq: number = 0;

  private clipWaiter: VoiceWaiter | null = null;
  private clipPlayer: media.AVPlayer | null = null;
  private clipFile: fileIo.File | null = null;
  private clipPath: string = '';

  private noOutputWords: string = '(?:no output|nothing to report|无输出|無輸出|没有输出|沒有輸出|无内容|出力なし)';
  private noOutputBare: RegExp = new RegExp('^[\\s"\'`*_“”「」『』]*' + this.noOutputWords + '[\\s"\'`*_“”「」『』。.]*$', 'i');
  private noOutputTail: RegExp = new RegExp('[(（]\\s*' + this.noOutputWords + '\\s*[)）][\\s"\'`*_“”「」『』。.]*$', 'i');
  private noOutputStray: RegExp = new RegExp('^[\\s"\'`*_“”「」『』]*[(（]\\s*' + this.noOutputWords + '[^()（）\\n]{0,16}[)）][\\s"\'`*_“”「」『』。.]*$', 'i');

  static shared(): VoiceOut {
    if (VoiceOut.sharedInstance === null) {
      VoiceOut.sharedInstance = new VoiceOut();
    }
    return VoiceOut.sharedInstance;
  }

  addListener(id: string, fn: () => void): void {
    this.listeners.set(id, fn);
  }

  removeListener(id: string): void {
    this.listeners.delete(id);
  }

  private notify(): void {
    this.listeners.forEach((fn: () => void) => {
      fn();
    });
  }

  get autoRead(): boolean {
    return Store.kv.get(VoiceOut.autoReadKey) === '1';
  }

  setAutoRead(on: boolean): void {
    Store.kv.set(VoiceOut.autoReadKey, on ? '1' : '0');
    this.notify();
  }

  get phoneFirst(): boolean {
    return Store.kv.get(VoiceOut.phoneFirstKey) === '1';
  }

  setPhoneFirst(on: boolean): void {
    Store.kv.set(VoiceOut.phoneFirstKey, on ? '1' : '0');
    if (on) {
      this.forgetMacFailure();
    }
    this.notify();
  }

  phaseOf(id: string): string {
    return this.activeId === id && id.length > 0 ? this.phase : 'idle';
  }

  dismissFailure(): void {
    if (this.failure === null) {
      return;
    }
    this.failure = null;
    this.notify();
  }

  forgetMacFailure(): void {
    this.macQuietUntil = 0;
  }

  toggle(id: string, text: string, source: AlmaAPI | null): void {
    if (this.activeId === id && id.length > 0) {
      this.stop();
      return;
    }
    this.speak(id, text, source);
  }

  speak(id: string, text: string, source: AlmaAPI | null): boolean {
    this.stop();
    VoiceNotePlayer.shared().stop();
    if (source !== null) {
      this.lastSource = source;
    }
    const pieces = SpeechText.chunks(SpeechText.spoken(text));
    if (pieces.length === 0 || VoiceRecorder.shared().phase !== 'idle') {
      return false;
    }
    this.failure = null;
    this.generation++;
    const mine = this.generation;
    this.running = true;
    this.activeId = id;
    this.phase = 'loading';
    this.notify();
    const mac = Date.now() < this.macQuietUntil ? null : source;
    this.run(pieces, mac, mine).catch((e: Error) => {
      if (mine !== this.generation) {
        return;
      }
      const msg = errorMessage(e);
      this.failure = msg.length > 0 ? msg : "The computer's voice didn't answer.";
      this.finishRun(mine, true);
    });
    return true;
  }

  stop(): void {
    if (this.activeId.length === 0 && !this.running) {
      return;
    }
    this.generation++;
    this.running = false;
    this.haltClip();
    this.haltTts();
    this.activeId = '';
    this.phase = 'idle';
    this.notify();
  }

  private finishRun(mine: number, notify: boolean): void {
    if (mine !== this.generation) {
      return;
    }
    this.running = false;
    this.activeId = '';
    this.phase = 'idle';
    if (notify) {
      this.notify();
    }
  }

  private async run(pieces: string[], macSource: AlmaAPI | null, mine: number): Promise<void> {
    try {
      const phone = await this.canSay(SpeechText.language(pieces.join(' ')));
      if (mine !== this.generation) {
        return;
      }
      let mac: AlmaAPI | null = phone && this.phoneFirst ? null :
        (macSource !== null ? macSource : (!phone ? this.lastSource : null));
      const timeout = phone ? VoiceOut.pieceTimeoutMs : VoiceOut.pieceTimeoutAloneMs;
      const fetches: Map<number, Promise<Uint8Array | null>> = new Map<number, Promise<Uint8Array | null>>();
      for (let i = 0; i < pieces.length; i++) {
        if (mac !== null) {
          const source = mac;
          const last = Math.min(i + VoiceOut.lookahead, pieces.length - 1);
          for (let j = i; j <= last; j++) {
            if (!fetches.has(j)) {
              const piece = pieces[j];
              fetches.set(j, this.fetchPiece(piece, source, timeout, mine));
            }
          }
        }
        let played = false;
        if (mac !== null) {
          const fetch = fetches.get(i);
          if (fetch !== undefined) {
            const audio = await fetch;
            if (mine !== this.generation) {
              return;
            }
            if (audio !== null && audio.length > 0) {
              this.setPhase('speaking');
              played = await this.playClip(audio, mine);
              if (mine !== this.generation) {
                return;
              }
            }
          }
          if (!played && !phone) {
            const why = this.macError !== null && this.macError.length > 0
              ? this.macError
              : "The computer's voice didn't answer.";
            this.failure = why + ' ' + VoiceOut.noPhoneVoice;
            this.notify();
            break;
          }
          if (!played) {
            mac = null;
            this.macQuietUntil = Date.now() + VoiceOut.macCooldownMs;
            fetches.clear();
          }
        }
        if (!played) {
          if (!phone) {
            this.failure = 'Not connected to the computer. ' + VoiceOut.noPhoneVoice;
            this.notify();
            break;
          }
          this.setPhase('speaking');
          await this.sayPiece(pieces[i], mine);
          if (mine !== this.generation) {
            return;
          }
        }
      }
      this.finishRun(mine, true);
    } catch (e) {
      if (mine !== this.generation) {
        return;
      }
      const msg = errorMessage(e);
      this.failure = msg.length > 0 ? msg : "The computer's voice didn't answer.";
      this.finishRun(mine, true);
    }
  }

  private setPhase(next: string): void {
    if (this.phase !== next) {
      this.phase = next;
      this.notify();
    }
  }

  private fetchPiece(text: string, source: AlmaAPI, timeout: number, mine: number): Promise<Uint8Array | null> {
    this.lastSource = source;
    return new Promise<Uint8Array | null>((resolve: (value: Uint8Array | null) => void) => {
      let finished = false;
      const timer = setTimeout(() => {
        if (finished) {
          return;
        }
        finished = true;
        if (mine === this.generation) {
          this.macError = "The computer's voice took too long.";
        }
        resolve(null);
      }, timeout);
      source.ttsGenerate(text).then((data: Uint8Array) => {
        if (finished) {
          return;
        }
        finished = true;
        clearTimeout(timer);
        if (mine === this.generation) {
          this.macError = null;
        }
        resolve(data);
      }).catch((e: Error) => {
        if (finished) {
          return;
        }
        finished = true;
        clearTimeout(timer);
        if (mine === this.generation) {
          const msg = errorMessage(e);
          this.macError = msg.length > 0 ? msg : "The computer's voice didn't answer.";
        }
        resolve(null);
      });
    });
  }

  private async ensureEngine(language: string): Promise<textToSpeech.TextToSpeechEngine | null> {
    if (language !== 'zh-CN' && language !== 'en-US') {
      return null;
    }
    const existing = this.engines.get(language);
    if (existing !== undefined) {
      return existing;
    }
    const pending = this.enginePending.get(language);
    if (pending !== undefined) {
      return await pending;
    }
    const params: textToSpeech.CreateEngineParams = {
      language: language,
      person: language === 'zh-CN' ? 13 : 8,
      online: 1
    };
    const p = textToSpeech.createEngine(params).then((engine: textToSpeech.TextToSpeechEngine) => {
      this.enginePending.delete(language);
      this.engines.set(language, engine);
      return engine as textToSpeech.TextToSpeechEngine | null;
    }).catch((e: Error) => {
      this.enginePending.delete(language);
      return null as textToSpeech.TextToSpeechEngine | null;
    });
    this.enginePending.set(language, p);
    return await p;
  }

  private async canSay(language: string): Promise<boolean> {
    const engine = await this.ensureEngine(language);
    return engine !== null;
  }

  private finishTts(waiter: VoiceWaiter, ok: boolean): void {
    if (this.ttsWaiter !== waiter) {
      return;
    }
    this.ttsWaiter = null;
    this.ttsEngine = null;
    waiter.finish(ok);
  }

  private haltTts(): void {
    const waiter = this.ttsWaiter;
    const engine = this.ttsEngine;
    this.ttsWaiter = null;
    this.ttsEngine = null;
    if (engine !== null) {
      try {
        engine.stop();
      } catch (e) {
      }
    }
    if (waiter !== null) {
      waiter.finish(false);
    }
  }

  private async sayPiece(text: string, mine: number): Promise<boolean> {
    const language = SpeechText.language(text);
    const engine = await this.ensureEngine(language);
    if (engine === null || mine !== this.generation) {
      return false;
    }
    return new Promise<boolean>((resolve: (value: boolean) => void) => {
      const waiter = new VoiceWaiter(resolve);
      this.ttsRequestSeq++;
      const requestId = 'alma' + String(this.ttsRequestSeq) + 'read';
      const listener = new VoiceTtsListener();
      listener.onCompleteCb = (id: string, response: textToSpeech.CompleteResponse) => {
        if (id === requestId && response !== null && response.type === 1) {
          this.finishTts(waiter, true);
        }
      };
      listener.onStopCb = (id: string) => {
        if (id === requestId) {
          this.finishTts(waiter, true);
        }
      };
      listener.onErrorCb = (id: string) => {
        if (id === requestId) {
          this.finishTts(waiter, false);
        }
      };
      this.ttsWaiter = waiter;
      this.ttsEngine = engine;
      try {
        engine.setListener(listener);
        const params: textToSpeech.SpeakParams = { requestId: requestId };
        engine.speak(text, params);
      } catch (e) {
        this.finishTts(waiter, false);
      }
    });
  }

  private finishClip(waiter: VoiceWaiter, ok: boolean): void {
    if (this.clipWaiter !== waiter) {
      return;
    }
    const p = this.clipPlayer;
    const f = this.clipFile;
    const path = this.clipPath;
    this.clipWaiter = null;
    this.clipPlayer = null;
    this.clipFile = null;
    this.clipPath = '';
    waiter.finish(ok);
    if (p !== null || f !== null || path.length > 0) {
      this.releaseClip(p, f, path).catch((e: Error) => {
      });
    }
  }

  private haltClip(): void {
    const waiter = this.clipWaiter;
    if (waiter !== null) {
      this.finishClip(waiter, false);
    }
  }

  private async releaseClip(p: media.AVPlayer | null, f: fileIo.File | null, path: string): Promise<void> {
    if (p !== null) {
      try {
        await p.release();
      } catch (e) {
      }
    }
    if (f !== null) {
      try {
        fileIo.closeSync(f);
      } catch (e) {
      }
    }
    VoiceNoteFiles.remove(path);
  }

  private playClip(audio: Uint8Array, mine: number): Promise<boolean> {
    return new Promise<boolean>((resolve: (value: boolean) => void) => {
      if (mine !== this.generation) {
        resolve(false);
        return;
      }
      const path = VoiceNoteFiles.temporaryVoiceOutPath();
      if (path.length === 0 || !VoiceNoteFiles.writeAtomic(path, audio)) {
        resolve(false);
        return;
      }
      const waiter = new VoiceWaiter(resolve);
      this.clipWaiter = waiter;
      this.clipPath = path;
      this.openClip(mine, waiter, path).catch((e: Error) => {
        if (this.clipWaiter === waiter) {
          this.finishClip(waiter, false);
        } else {
          VoiceNoteFiles.remove(path);
        }
      });
    });
  }

  private async openClip(mine: number, waiter: VoiceWaiter, path: string): Promise<void> {
    let file: fileIo.File | null = null;
    let player: media.AVPlayer | null = null;
    let owned = false;
    try {
      const size = VoiceNoteFiles.size(path);
      if (size <= 0) {
        throw new Error('Empty clip');
      }
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      player = await media.createAVPlayer();
      if (player === null) {
        throw new Error('Player unavailable');
      }
      if (mine !== this.generation || this.clipWaiter !== waiter) {
        await this.releaseClip(player, file, path);
        waiter.finish(false);
        return;
      }
      const activePlayer: media.AVPlayer = player;
      const activeFile: fileIo.File = file;
      this.clipPlayer = activePlayer;
      this.clipFile = activeFile;
      owned = true;
      activePlayer.on('stateChange', (state: media.AVPlayerState) => {
        this.onClipState(mine, waiter, activePlayer, state);
      });
      activePlayer.on('endOfStream', () => {
        this.finishClip(waiter, true);
      });
      activePlayer.on('error', (err: BusinessError) => {
        this.finishClip(waiter, false);
      });
      const src: media.AVFileDescriptor = { fd: activeFile.fd, offset: 0, length: size };
      activePlayer.fdSrc = src;
    } catch (e) {
      if (owned) {
        this.finishClip(waiter, false);
      } else {
        if (file !== null) {
          try {
            fileIo.closeSync(file);
          } catch (err) {
          }
        }
        if (player !== null) {
          try {
            await player.release();
          } catch (err) {
          }
        }
        if (this.clipWaiter === waiter) {
          this.clipWaiter = null;
          this.clipPlayer = null;
          this.clipFile = null;
          this.clipPath = '';
          VoiceNoteFiles.remove(path);
          waiter.finish(false);
        }
      }
    }
  }

  private onClipState(mine: number, waiter: VoiceWaiter, p: media.AVPlayer, state: media.AVPlayerState): void {
    if (mine !== this.generation || this.clipWaiter !== waiter || this.clipPlayer !== p) {
      return;
    }
    if (state === 'initialized') {
      const info: audio.AudioRendererInfo = {
        usage: audio.StreamUsage.STREAM_USAGE_VOICE_ASSISTANT,
        rendererFlags: 0
      };
      p.audioRendererInfo = info;
      p.prepare().catch((e: Error) => {
        this.finishClip(waiter, false);
      });
    } else if (state === 'prepared') {
      p.play().catch((e: Error) => {
        this.finishClip(waiter, false);
      });
    } else if (state === 'completed') {
      this.finishClip(waiter, true);
    } else if (state === 'error') {
      this.finishClip(waiter, false);
    }
  }

  private isNoOutputSentinel(text: string): boolean {
    const t = text.trim();
    if (t.length === 0) {
      return false;
    }
    return this.isWholeNoOutputSentinel(t) || this.noOutputTail.test(t);
  }

  private isWholeNoOutputSentinel(text: string): boolean {
    const t = text.trim();
    if (t.length === 0) {
      return false;
    }
    return this.noOutputBare.test(t) || this.noOutputStray.test(t);
  }

  private isSilentReply(m: ChatMessage): boolean {
    if (m.role !== MessageRole.ASSISTANT || m.parts.length === 0) {
      return false;
    }
    const personal = m.metadata.raw.get('personal') !== null;
    if (personal) {
      let allText = true;
      for (const p of m.parts) {
        if (p.kind !== PartKind.TEXT) {
          allText = false;
          break;
        }
      }
      if (allText) {
        const texts: string[] = [];
        for (const p of m.parts) {
          texts.push(p.text);
        }
        if (this.isNoOutputSentinel(texts.join('\n'))) {
          return true;
        }
      }
    }
    for (const p of m.parts) {
      if (p.kind !== PartKind.TEXT && p.kind !== PartKind.STEP_START && p.kind !== PartKind.REASONING) {
        return false;
      }
    }
    const ends = m.metadata.raw.get('endResources');
    if (ends !== null) {
      const arr = ends.asArray();
      if (arr !== null && arr.length > 0) {
        return false;
      }
    }
    const texts: string[] = [];
    for (const p of m.parts) {
      if (p.kind === PartKind.TEXT) {
        texts.push(p.text);
      }
    }
    const text = texts.join('\n').trim();
    if (text.length === 0) {
      return false;
    }
    return this.isWholeNoOutputSentinel(text);
  }

  private isHiddenRepeat(m: ChatMessage): boolean {
    if (m.role !== MessageRole.ASSISTANT) {
      return false;
    }
    const dup = m.metadata.raw.str('personalDuplicateOf');
    return dup !== null && dup.length > 0;
  }

  replies(messages: ChatMessage[], known: Set<string>): ChatMessage[] {
    const out: ChatMessage[] = [];
    for (const m of messages) {
      if (m.role !== MessageRole.ASSISTANT || known.has(m.id) || m.isOptimistic()) {
        continue;
      }
      if (this.isSilentReply(m) || this.isHiddenRepeat(m) || m.metadata.isCompactionSummary) {
        continue;
      }
      if (!SpeechText.hasContent(m.plainText())) {
        continue;
      }
      out.push(m);
    }
    return out;
  }

  expectReply(thread: string, messages: ChatMessage[]): void {
    const known = new Set<string>();
    for (const m of messages) {
      if (m.role === MessageRole.ASSISTANT) {
        known.add(m.id);
      }
    }
    this.awaiting.set(thread, new AwaitingReply(known, Date.now()));
  }

  forgetReply(thread: string): void {
    this.awaiting.delete(thread);
  }

  renameThread(from: string, to: string): void {
    if (from.length === 0 || to.length === 0 || from === to) {
      return;
    }
    const wait = this.awaiting.get(from);
    if (wait !== undefined) {
      this.awaiting.delete(from);
      this.awaiting.set(to, wait);
    }
  }

  isAwaitingReply(thread: string): boolean {
    return this.awaiting.has(thread);
  }

  turnEnded(thread: string, messages: ChatMessage[], source: AlmaAPI | null): string | null {
    const wait = this.awaiting.get(thread);
    if (wait === undefined) {
      return null;
    }
    if (Date.now() - wait.since >= VoiceOut.replyWindowMs) {
      this.awaiting.delete(thread);
      return null;
    }
    const replies = this.replies(messages, wait.known);
    if (replies.length === 0) {
      return null;
    }
    const last = replies[replies.length - 1];
    this.awaiting.delete(thread);
    if (!this.autoRead) {
      return null;
    }
    const texts: string[] = [];
    for (const m of replies) {
      texts.push(m.plainText());
    }
    const id = last.id;
    return this.speak(id, texts.join('\n'), source) ? id : null;
  }

  leave(thread: string): void {
    this.awaiting.delete(thread);
    this.stop();
  }
}
