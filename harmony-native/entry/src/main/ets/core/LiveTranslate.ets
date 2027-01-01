import { J } from './Json';
import { Store } from './Store';
import { Backend } from './Backend';
import { AppModel } from './AppModel';

// Live translation of agent output, under each finished block of Alma Chat
// replies. The block cutting is a port of android chat/LiveTranslate.kt and
// electron/live-translate.ts and must cut the same text into the same
// blocks: the computer caches translations by block text, so a block the
// desktop already paid for is free here.

export class LiveBlock {
  /** The block's markdown, trimmed: what is sent and the cache key. */
  text: string;
  /** First and last line (0-based, inclusive). */
  start: number;
  end: number;
  /** Finished: something follows it, or the reply is. */
  done: boolean;
  /** Prose worth asking the server about; it tells the language. */
  translate: boolean;

  constructor(text: string, start: number, end: number, done: boolean, translate: boolean) {
    this.text = text;
    this.start = start;
    this.end = end;
    this.done = done;
    this.translate = translate;
  }
}

const KIND_PARA = 0;
const KIND_HEADING = 1;
const KIND_ITEM = 2;
const KIND_QUOTE = 3;
const KIND_SKIP = 4;

function kindOf(line: string): number {
  if (/^ {0,3}#{1,6}(\s|$)/.test(line)) {
    return KIND_HEADING;
  }
  if (/^ {0,3}([-*_])(\s*\1){2,}\s*$/.test(line) || /^\s*\|/.test(line) || /^\s*<\/?[A-Za-z][^>]*>\s*$/.test(line)) {
    return KIND_SKIP;
  }
  if (/^\s*([-*+]|\d{1,9}[.)])\s+\S/.test(line)) {
    return KIND_ITEM;
  }
  if (/^ {0,3}>/.test(line)) {
    return KIND_QUOTE;
  }
  return KIND_PARA;
}

class PendingCut {
  kind: number;
  start: number;
  end: number;

  constructor(kind: number, start: number, end: number) {
    this.kind = kind;
    this.start = start;
    this.end = end;
  }
}

export class LiveChunks {
  private static readonly fence: RegExp = /^ {0,3}(`{3,}|~{3,})/;

  /** Latin (with accents), CJK, kana, Hangul; the server tells which language. */
  static isLetter(c: number): boolean {
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) ||
      (c >= 0xc0 && c <= 0x24f && c !== 0xd7 && c !== 0xf7) ||
      (c >= 0x3040 && c <= 0x30ff) || (c >= 0x3400 && c <= 0x9fff) ||
      (c >= 0xac00 && c <= 0xd7af) || (c >= 0xf900 && c <= 0xfaff);
  }

  static worthTranslating(text: string): boolean {
    const lines = text.split('\n').filter((it: string): boolean => it.trim().length > 0);
    if (lines.length === 0) {
      return false;
    }
    const error = /^\s*(?:(?:error|fatal|panic|warning|exception)(?:\[[^\]]*\])?:|Traceback \(most recent call last\)|[A-Za-z_.]*(?:Error|Exception):|at\s+\S+\s+\(.*:\d+(?::\d+)?\)\s*$)/i;
    let allError = true;
    for (const it of lines) {
      if (!error.test(it)) {
        allError = false;
        break;
      }
    }
    if (allError) {
      return false;
    }
    let prose = text;
    prose = prose.replace(/`+[^`]*`+/g, ' ');
    prose = prose.replace(/\]\([^)]*\)/g, ']');
    prose = prose.replace(/https?:\/\/\S+/g, ' ');
    prose = prose.replace(/(?:^|\s)(?:~|\.{1,2})?\/[^\s]*/g, ' ');
    prose = prose.replace(/[A-Za-z0-9_.-]+\.[A-Za-z]{1,5}(?::\d+)?\b/g, ' ');
    let letters = 0;
    let i = 0;
    while (i < prose.length) {
      const c = prose.codePointAt(i) ?? 0;
      i += c > 0xffff ? 2 : 1;
      if (LiveChunks.isLetter(c)) {
        letters++;
      }
    }
    return letters >= 3;
  }

  /** Whether a block reads as written in another language than target. */
  static foreign(text: string, target: string, source: string): boolean {
    return LiveLangDetect.shouldTranslate(text, source, target);
  }

  static blocks(source: string, streaming: boolean): LiveBlock[] {
    const lines = source.split('\n');
    const out: LiveBlock[] = [];
    let cur: PendingCut | null = null;
    let fenceCh = ' ';
    let fenceLen = 0;
    let inFence = false;
    const close = (followed: boolean): void => {
      if (cur === null) {
        return;
      }
      const text = lines.slice(cur.start, cur.end + 1).join('\n').trim();
      if (text.length > 0 && cur.kind !== KIND_SKIP) {
        out.push(new LiveBlock(text, cur.start, cur.end, followed, LiveChunks.worthTranslating(text)));
      }
      cur = null;
    };
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      const m = LiveChunks.fence.exec(line);
      const mark = m !== null ? m[1] : null;
      if (inFence) {
        if (mark !== null && mark.charAt(0) === fenceCh && mark.length >= fenceLen && line.trim() === mark) {
          inFence = false;
        }
        continue;
      }
      if (mark !== null) {
        close(true);
        fenceCh = mark.charAt(0);
        fenceLen = mark.length;
        inFence = true;
        continue;
      }
      if (line.trim().length === 0) {
        close(true);
        continue;
      }
      const k = kindOf(line);
      if (cur !== null) {
        let joins = false;
        if (k === KIND_PARA) {
          joins = cur.kind !== KIND_HEADING && cur.kind !== KIND_SKIP;
        } else if (k === KIND_QUOTE) {
          joins = cur.kind === KIND_QUOTE;
        } else if (k === KIND_SKIP) {
          joins = cur.kind === KIND_SKIP;
        }
        if (joins) {
          cur.end = i;
          continue;
        }
        close(true);
      }
      cur = new PendingCut(k, i, i);
    }
    if (cur !== null) {
      const lastDone = !streaming || (cur.end < lines.length - 1 && cur.kind === KIND_HEADING);
      close(lastDone);
    }
    return out;
  }
}

export class LiveMode {
  static readonly original: string = 'original';
  static readonly translation: string = 'translation';
  static readonly bilingual: string = 'bilingual';

  static of(raw: string | null): string {
    if (raw === LiveMode.translation || raw === LiveMode.bilingual || raw === LiveMode.original) {
      return raw;
    }
    return LiveMode.original;
  }

  static label(code: string): string {
    if (code === LiveMode.translation) {
      return 'Translation';
    }
    if (code === LiveMode.bilingual) {
      return 'Bilingual';
    }
    return 'Original';
  }
}

export class LiveLang {
  static readonly AUTO: string = 'auto';
  static readonly DEFAULT_TARGET: string = 'zh-Hans';

  code: string;
  name: string;

  constructor(code: string, name: string) {
    this.code = code;
    this.name = name;
  }
}

export class LiveLangs {
  static targets(): LiveLang[] {
    return [
      new LiveLang('zh-Hans', '简体中文'),
      new LiveLang('zh-Hant', '繁體中文'),
      new LiveLang('ja', '日本語'),
      new LiveLang('ko', '한국어'),
      new LiveLang('en', 'English'),
      new LiveLang('fr', 'Français'),
      new LiveLang('de', 'Deutsch'),
      new LiveLang('es', 'Español')
    ];
  }

  static sources(): LiveLang[] {
    const out: LiveLang[] = [new LiveLang(LiveLang.AUTO, 'Auto-detect')];
    out.push(new LiveLang('en', 'English'));
    out.push(new LiveLang('zh-Hans', '简体中文'));
    out.push(new LiveLang('zh-Hant', '繁體中文'));
    out.push(new LiveLang('ja', '日本語'));
    out.push(new LiveLang('ko', '한국어'));
    out.push(new LiveLang('es', 'Español'));
    out.push(new LiveLang('fr', 'Français'));
    out.push(new LiveLang('de', 'Deutsch'));
    return out;
  }

  /** The source is the target: nothing to translate, the feature is off. */
  static same(source: string, target: string): boolean {
    return source !== LiveLang.AUTO && source === target;
  }

  static label(code: string): string {
    const all = LiveLangs.sources().concat(LiveLangs.targets());
    for (const it of all) {
      if (it.code === code) {
        return it.name;
      }
    }
    return code;
  }
}

const ZH_PAIRS =
  '这這个個们們说說时時为為会會来來对對发發后後过過还還问問题題应應该該实實现現点點开開关關经經样樣么麼进進种種动動让讓没沒从從两兩话話认認东東长長车車门門马馬书書见見专專业業务務网網络絡页頁设設计計机機电電脑腦请請输輸选選择擇项項错錯误誤显顯执執码碼线線将將层層数數据據库庫测測试試档檔处處运運环環变變载載写寫读讀删刪复複制製盘盤储儲连連断斷缓緩图圖标標签簽帮幫难難简簡体體万萬与與产產级級节節结結构構组組里裡闪閃烁爍广廣爱愛无無听聽观觀华華国國学學气氣汉漢语語记記备備统統调調报報战戰钟鐘旧舊买買卖賣钱錢银銀闭閉间間闻聞际際视視览覽历歷压壓达達远遠适適递遞边邊链鏈键鍵锁鎖频頻颜顏风風飞飛验驗区區单單头頭导導尽盡属屬币幣师師带帶废廢张張归歸当當录錄态態总總扩擴扫掃护護换換损損权權杂雜条條极極检檢欢歡毕畢汇匯浏瀏灵靈热熱状狀独獨画畫监監础礎确確离離积積称稱稳穩类類紧緊红紅纪紀约約纯純纸紙练練细細终終绑綁给給绝絕继繼续續维維编編缩縮职職联聯胜勝艺藝获獲营營虑慮虽雖补補装裝规規觉覺订訂训訓议議讲講许許论論访訪证證评評识識词詞译譯详詳课課谁誰谈談谢謝负負质質购購费費资資转轉轮輪软軟轻輕较較辑輯违違释釋钮鈕销銷阅閱队隊阶階险險随隨隐隱静靜顶頂顺順须須预預领領馈饋驱驅';

const EN_STOPWORDS: Set<string> = new Set<string>('the a an and or of to in is are was were be it this that for with on as at by from not but if you we i can will so do does have has'.split(' '));
const ES_STOPWORDS: Set<string> = new Set<string>('el la los las y o de del que en es son un una por para con no se lo su al como más pero'.split(' '));
const FR_STOPWORDS: Set<string> = new Set<string>('le la les et ou de des du que en est sont un une pour avec ne pas se ce qui dans au aux sur mais'.split(' '));
const DE_STOPWORDS: Set<string> = new Set<string>('der die das und oder zu ist sind ein eine nicht mit von den dem des auf für auch sich es im aber wenn'.split(' '));

const RE_COMMAND =
  /^\$?\s*(?:sudo\s+)?(?:pnpm|npm|npx|yarn|bun|bunx|git|go|cargo|rustc|make|cd|ls|cat|rm|mv|cp|mkdir|curl|wget|python3?|pip3?|node|deno|brew|docker|kubectl|ssh|scp|xcodebuild|xcrun|swift|gradle|\.\/gradlew|\.\/\S+)\s/;
const RE_SENTENCE_END = /[.!?](?:\s|$)|[。！？]/;
const RE_ERROR_LINE =
  /^(?:[A-Z]\w*(?:Error|Exception)|Error|panic|fatal|FATAL|ERROR|WARN(?:ING)?|Traceback|E\d{3,}|npm ERR!)(?::|\s\(|\s*$)/;

function isLatinCode(c: number): boolean {
  return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) ||
    (c >= 0xc0 && c <= 0x24f && c !== 0xd7 && c !== 0xf7) ||
    (c >= 0x1e00 && c <= 0x1eff);
}

function isHanCode(c: number): boolean {
  return (c >= 0x3400 && c <= 0x9fff) || (c >= 0xf900 && c <= 0xfaff) || (c >= 0x20000 && c <= 0x2fa1f);
}

function isKanaCode(c: number): boolean {
  return (c >= 0x3040 && c <= 0x309f) || (c >= 0x30a0 && c <= 0x30ff) || (c >= 0x31f0 && c <= 0x31ff);
}

function isHangulCode(c: number): boolean {
  return (c >= 0xac00 && c <= 0xd7af) || (c >= 0x1100 && c <= 0x11ff) || (c >= 0x3130 && c <= 0x318f);
}

function isAsciiWordCode(c: number): boolean {
  return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c === 95;
}

/** Simplified / Traditional sets built from the pair table. */
class ZhScripts {
  static hans: Set<string> = new Set<string>();
  static hant: Set<string> = new Set<string>();

  static build(): void {
    let i = 0;
    while (i + 1 < ZH_PAIRS.length) {
      ZhScripts.hans.add(ZH_PAIRS.charAt(i));
      ZhScripts.hant.add(ZH_PAIRS.charAt(i + 1));
      i += 2;
    }
  }
}
ZhScripts.build();

export class LiveLangDetect {
  /** Blocks with nothing to translate: code, a command, a URL, an identifier, an error line. */
  static readonly NONE: string = 'none';

  /** The block with what is never translated taken out: code, URLs, paths, identifiers, markdown marks. */
  static proseOf(block: string): string {
    let s = block;
    s = s.replace(/```[\s\S]*?(?:```|$)/g, ' ');
    s = s.replace(/`[^`\n]*`?/g, ' ');
    s = s.replace(/<[^>\n]+>/g, ' ');
    s = s.replace(/\]\([^)\s]*\)/g, ' ');
    s = s.replace(/[a-z][a-z0-9+.-]*:\/\/\S+/gi, ' ');
    s = s.replace(/www\.\S+/gi, ' ');
    s = s.replace(/\S+@\S+\.\w+/g, ' ');
    s = s.replace(/(?:~|\.{1,2})?\/?(?:[\w.@-]+\/)+[\w.@-]*/g, ' ');
    s = s.replace(/[\w-]+\.(?:ts|tsx|js|mjs|jsx|go|swift|kt|kts|py|rs|json|ya?ml|toml|md|sh|css|html|sql|txt|log|lock|plist|xml|gradle)\b/gi, ' ');
    s = s.replace(/[A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)+(?:\(\))?/g, ' ');
    s = s.replace(/[A-Za-z_$][\w$]*\(\)/g, ' ');
    s = s.replace(/\w*_\w+\b/g, ' ');
    s = s.replace(/\b[a-z]+[A-Z][A-Za-z0-9]*\b/g, ' ');
    s = s.replace(/\b[A-Z][a-z0-9]+(?:[A-Z]+[a-z0-9]*)+\b/g, ' ');
    s = s.replace(/(?:^|\s)--?[\w-]+/g, ' ');
    s = s.replace(/\bv?\d+(?:\.\d+)+\b/g, ' ');
    s = s.replace(/^\s*(?:#{1,6}|>+|[-*+]|\d+[.)])\s+/gm, ' ');
    s = s.replace(/[*_~|]/g, ' ');
    return s;
  }

  /**
   * The language of one block, by counting characters per Unicode script:
   * "zh", "zh-Hans", "zh-Hant", "ja", "ko", "en", "es", "fr", "de", or
   * LiveLangDetect.NONE.
   */
  static detect(block: string): string {
    const text = block.trim();
    if (text.length === 0 || /^```/.test(text)) {
      return LiveLangDetect.NONE;
    }
    const firstLine = text.split('\n')[0].replace(/^\s*(?:[-*+]|\d+[.)])\s+/, '');
    if (!text.includes('\n') && ((RE_COMMAND.test(firstLine) && !RE_SENTENCE_END.test(firstLine)) || RE_ERROR_LINE.test(firstLine))) {
      return LiveLangDetect.NONE;
    }

    const prose = LiveLangDetect.proseOf(text);
    let han = 0;
    let kana = 0;
    let hangul = 0;
    let latin = 0;
    let hans = 0;
    let hant = 0;
    let i = 0;
    while (i < prose.length) {
      const c = prose.codePointAt(i) ?? 0;
      i += c > 0xffff ? 2 : 1;
      if (isHanCode(c)) {
        han++;
        const ch = String.fromCodePoint(c);
        if (ZhScripts.hans.has(ch)) {
          hans++;
        } else if (ZhScripts.hant.has(ch)) {
          hant++;
        }
      } else if (isKanaCode(c)) {
        if (c !== 0x30fc && c !== 0x30fb) {
          kana++;
        }
      } else if (isHangulCode(c)) {
        hangul++;
      } else if (isLatinCode(c)) {
        latin++;
      }
    }
    const cjk = han + kana + hangul;
    const words = LiveLangDetect.words(prose.toLowerCase());
    if (cjk === 0 && words.length === 0) {
      return LiveLangDetect.NONE;
    }

    // About three Latin letters weigh as one CJK character (an English word
    // is ~5 letters, a Chinese one 1–2 characters).
    if (cjk > 0 && cjk / (cjk + latin / 3) >= 0.5) {
      if (hangul >= cjk / 2) {
        return 'ko';
      }
      if (kana >= 2 && kana >= (han + kana) * 0.1) {
        return 'ja';
      }
      if (hans > hant) {
        return 'zh-Hans';
      }
      if (hant > hans) {
        return 'zh-Hant';
      }
      return kana > 0 ? 'ja' : 'zh';
    }
    let en = 0;
    let es = 0;
    let fr = 0;
    let de = 0;
    for (const w of words) {
      if (EN_STOPWORDS.has(w)) {
        en++;
      }
      if (ES_STOPWORDS.has(w)) {
        es++;
      }
      if (FR_STOPWORDS.has(w)) {
        fr++;
      }
      if (DE_STOPWORDS.has(w)) {
        de++;
      }
    }
    let best = 'en';
    let bestScore = en;
    if (es > bestScore) {
      best = 'es';
      bestScore = es;
    }
    if (fr > bestScore) {
      best = 'fr';
      bestScore = fr;
    }
    if (de > bestScore) {
      best = 'de';
      bestScore = de;
    }
    if (/[äöüßÄÖÜ]/.test(prose) && best !== 'de' && de >= bestScore - 1) {
      best = 'de';
    }
    return best;
  }

  /**
   * Runs of two or more Latin letters, and "i" or "a" standing alone.
   */
  private static words(s: string): string[] {
    const out: string[] = [];
    let i = 0;
    while (i < s.length) {
      let j = i;
      let n = 0;
      while (j < s.length) {
        const c = s.codePointAt(j) ?? 0;
        if (!isLatinCode(c)) {
          break;
        }
        j += c > 0xffff ? 2 : 1;
        n++;
      }
      if (n >= 2) {
        out.push(s.substring(i, j));
        i = j;
        continue;
      }
      const ch = s.charAt(i);
      const prev = i > 0 ? (s.codePointAt(i - 1) ?? 0) : 0;
      const next = i + 1 < s.length ? (s.codePointAt(i + 1) ?? 0) : 0;
      if ((ch === 'i' || ch === 'a') && (i === 0 || !isAsciiWordCode(prev)) && (i + 1 >= s.length || !isAsciiWordCode(next))) {
        out.push(ch);
      }
      i += 1;
    }
    return out;
  }

  /** [lang] is (in) the language [code]: plain "zh" is both Chinese scripts. */
  static langIs(lang: string, code: string): boolean {
    return lang === code || (lang === 'zh' && code.startsWith('zh'));
  }

  private static sameFamily(a: string, b: string): boolean {
    return a === b || (a.startsWith('zh') && b.startsWith('zh'));
  }

  /**
   * Whether a block is sent to the computer: never with nothing to
   * translate or source = target; with source "auto", a block not already
   * in the target; with a source, only a block in it.
   */
  static shouldTranslate(block: string, source: string, target: string): boolean {
    if (source !== LiveLang.AUTO && source === target) {
      return false;
    }
    const lang = LiveLangDetect.detect(block);
    if (lang === LiveLangDetect.NONE) {
      return false;
    }
    if (source === LiveLang.AUTO) {
      return !LiveLangDetect.sameFamily(lang === 'zh' ? 'zh-Hans' : lang, target);
    }
    return LiveLangDetect.langIs(lang, source) && lang !== target;
  }
}

/** The model the computer translates with (GET /api/translate/live/model). */
export class LiveModelInfo {
  model: string | null;
  from: string | null;

  constructor(model: string | null, from: string | null) {
    this.model = model;
    this.from = from;
  }

  /** The computer has nothing to translate with. */
  missing(): boolean {
    return this.model === null || this.model.length === 0;
  }
}

/** Puts translations into a reply's prose. */
export class LiveCompose {
  /** How long a reply's text stands still before its last block counts as done. */
  static readonly SETTLE_MS: number = 1200;

  /** The text with each translated block put where it stood. */
  static replacing(text: string, blocks: LiveBlock[], got: Map<string, string>): string {
    const lines = text.split('\n');
    for (let bi = blocks.length - 1; bi >= 0; bi--) {
      const b = blocks[bi];
      const t = got.get(b.text);
      if (t === undefined || b.end >= lines.length) {
        continue;
      }
      lines.splice(b.start, b.end - b.start + 1, t);
    }
    return lines.join('\n');
  }

  /** The translations alone, in order (list items stay one list). */
  static joined(blocks: LiveBlock[], got: Map<string, string>): string {
    let out = '';
    let prevItem = false;
    for (const b of blocks) {
      const t = got.get(b.text);
      if (t === undefined) {
        continue;
      }
      const first = b.text.charAt(0);
      const item = '-*+0123456789'.includes(first);
      if (out.length > 0) {
        out += item && prevItem ? '\n' : '\n\n';
      }
      out += t;
      prevItem = item;
    }
    return out;
  }
}

class Batch {
  texts: string[];
  id: number;
  startedAt: number;
  source: string;
  target: string;

  constructor(texts: string[], id: number, startedAt: number, source: string, target: string) {
    this.texts = texts;
    this.id = id;
    this.startedAt = startedAt;
    this.source = source;
    this.target = target;
  }
}

/**
 * Queues the blocks on screen, sends them to the computer in small batches
 * (two at a time), and keeps what comes back for the session. Blocks gone
 * from the screen leave the queue, and a batch nobody waits for any more is
 * cancelled. Failures leave the original showing, silently.
 */
export class LiveTranslator {
  static readonly MODE_KEY: string = 'liveTranslation.mode';
  static readonly EMPHASIS_KEY: string = 'liveTranslation.emphasis';
  static readonly SOURCE_KEY: string = 'liveTranslation.source';
  static readonly TARGET_KEY: string = 'liveTranslation.target';
  private static readonly MAX_BATCH: number = 12;
  private static readonly MAX_CHARS: number = 4000;
  private static readonly MAX_IN_FLIGHT: number = 2;
  private static readonly RETRY_MS: number = 120000;
  private static readonly TIMEOUT_MS: number = 30000;

  private static instance: LiveTranslator | null = null;

  static shared(): LiveTranslator {
    if (LiveTranslator.instance === null) {
      LiveTranslator.instance = new LiveTranslator();
    }
    return LiveTranslator.instance;
  }

  mode: string = LiveMode.of(Store.kv.get(LiveTranslator.MODE_KEY));

  /**
   * Bilingual: the translation is the text to read and the original the
   * faded one, instead of the other way round.
   */
  translationFirst: boolean = Store.kv.get(LiveTranslator.EMPHASIS_KEY) === 'translation';

  /** The languages, the computer's (kept here too for when it is away). */
  source: string = Store.kv.get(LiveTranslator.SOURCE_KEY) ?? LiveLang.AUTO;
  target: string = Store.kv.get(LiveTranslator.TARGET_KEY) ?? LiveLang.DEFAULT_TARGET;

  /** The model the computer translates with; null until it says. */
  model: LiveModelInfo | null = null;

  /** This computer's Alma has no live translation (404). */
  unsupported: boolean = false;

  /** Translations got this session, by block text. */
  got: Map<string, string> = new Map<string, string>();
  /** Blocks that need no translating (already the target language). */
  private skip: Set<string> = new Set<string>();
  /** Blocks asked for with nothing back yet. */
  private asking: Set<string> = new Set<string>();
  /** Blocks the reader asked for with the button under them. */
  asked: Map<string, boolean> = new Map<string, boolean>();
  private failedAt: Map<string, number> = new Map<string, number>();

  private listeners: Map<string, () => void> = new Map<string, () => void>();
  private backend: Backend | null = null;
  private interest: Map<string, number> = new Map<string, number>();
  private queue: string[] = [];
  private pending: Set<string> = new Set<string>();
  private batches: Map<number, Batch> = new Map<number, Batch>();
  private nextBatch: number = 0;
  private flushTimer: number = -1;

  same(): boolean {
    return LiveLangs.same(this.source, this.target);
  }

  /** Translating at all: a mode on, and two different languages. */
  active(): boolean {
    return LiveTranslator.active(this.mode, this.source, this.target);
  }

  static active(mode: string, source: string, target: string): boolean {
    return mode !== LiveMode.original && !LiveLangs.same(source, target);
  }

  addListener(id: string, fn: () => void): void {
    this.listeners.set(id, fn);
  }

  removeListener(id: string): void {
    this.listeners.delete(id);
  }

  notify(): void {
    this.listeners.forEach((fn: () => void) => {
      fn();
    });
  }

  isSkipped(text: string): boolean {
    return this.skip.has(text);
  }

  isTranslating(text: string): boolean {
    return this.asking.has(text) && !this.got.has(text) && !this.skip.has(text);
  }

  /** The button under a block: translate these, or put the translation away. */
  ask(texts: string[]): void {
    for (const t of texts) {
      this.asked.set(t, true);
      this.failedAt.delete(t);
    }
    this.notify();
  }

  unask(texts: string[]): void {
    for (const t of texts) {
      this.asked.delete(t);
    }
    this.notify();
  }

  choose(m: string): void {
    if (m === this.mode) {
      return;
    }
    this.mode = m;
    Store.kv.set(LiveTranslator.MODE_KEY, m);
    if (m === LiveMode.original) {
      this.dropAll();
    }
    this.notify();
  }

  emphasize(translation: boolean): void {
    this.translationFirst = translation;
    Store.kv.set(LiveTranslator.EMPHASIS_KEY, translation ? 'translation' : 'original');
    this.notify();
  }

  /** Settings: the languages, here and on the computer. */
  setLanguages(source: string, target: string): void {
    this.adopt(source, target);
    const b = this.backend;
    if (b === null) {
      return;
    }
    const lt = new Map<string, J>();
    lt.set('source', J.vStr(source));
    lt.set('target', J.vStr(target));
    const body = new Map<string, J>();
    body.set('liveTranslation', J.vObj(lt));
    b.put('/api/settings', J.vObj(body)).catch((e: Error) => {
    });
  }

  private adopt(newSource: string, newTarget: string): void {
    const s = newSource.length > 0 ? newSource : this.source;
    const t = newTarget.length > 0 ? newTarget : this.target;
    if (s === this.source && t === this.target) {
      return;
    }
    this.source = s;
    this.target = t;
    Store.kv.set(LiveTranslator.SOURCE_KEY, s);
    Store.kv.set(LiveTranslator.TARGET_KEY, t);
    // Every translation was into the old target: start over.
    this.dropAll();
    this.notify();
  }

  /** The backend is up: read the computer's languages and its model. */
  attach(backend: Backend | null): void {
    this.dropAll();
    this.backend = backend;
    this.unsupported = false;
    this.model = null;
    if (backend === null) {
      this.notify();
      return;
    }
    this.refreshModel();
    this.refreshLanguages();
  }

  /** Asks the computer which model it translates with. */
  refreshModel(): void {
    const b = this.backend;
    if (b === null) {
      return;
    }
    b.get('/api/translate/live/model').then((r) => {
      if (this.backend !== b || !r.isOK()) {
        return;
      }
      const j = r.json();
      if (j === null) {
        return;
      }
      const model = j.str('model');
      const from = j.str('from');
      this.model = new LiveModelInfo(model, from);
      this.notify();
    }).catch((e: Error) => {
    });
  }

  private refreshLanguages(): void {
    const b = this.backend;
    if (b === null) {
      return;
    }
    b.get('/api/settings').then((r) => {
      if (this.backend !== b || !r.isOK()) {
        return;
      }
      const j = r.json();
      const lt = j !== null ? j.get('liveTranslation') : null;
      if (lt === null) {
        return;
      }
      const s = lt.str('source');
      const t = lt.str('target');
      const s2 = s !== null && s.length > 0 ? s : this.source;
      const t2 = t !== null && t.length > 0 ? t : this.target;
      if (s2 !== this.source || t2 !== this.target) {
        this.source = s2;
        this.target = t2;
        Store.kv.set(LiveTranslator.SOURCE_KEY, s2);
        Store.kv.set(LiveTranslator.TARGET_KEY, t2);
        this.dropAll();
        this.notify();
      }
    }).catch((e: Error) => {
    });
  }

  private take(texts: string[], translations: (string | null)[], skipped: boolean[]): number {
    let failed = 0;
    for (let i = 0; i < texts.length; i++) {
      const t = texts[i];
      this.asking.delete(t);
      const tr = i < translations.length ? translations[i] : null;
      const sk = i < skipped.length ? skipped[i] : false;
      if (sk) {
        this.skip.add(t);
      } else if (tr !== null && tr.length > 0) {
        this.got.set(t, tr);
      } else {
        this.failedAt.set(t, Date.now());
        failed++;
      }
    }
    return failed;
  }

  private needsAsking(t: string): boolean {
    if (this.got.has(t) || this.skip.has(t) || this.pending.has(t) || this.queue.includes(t)) {
      return false;
    }
    const failed = this.failedAt.get(t);
    if (failed === undefined) {
      return true;
    }
    return Date.now() - failed >= LiveTranslator.RETRY_MS;
  }

  /** The view showing [texts] is on screen. */
  want(texts: string[]): void {
    const activeAll = this.active();
    if (this.backend === null || this.unsupported || texts.length === 0) {
      return;
    }
    let queued = false;
    for (const t of texts) {
      if (!activeAll && !this.asked.has(t)) {
        continue;
      }
      this.interest.set(t, (this.interest.get(t) ?? 0) + 1);
      if (this.got.has(t)) {
        continue;
      }
      // Already in the target (or nothing to translate): skip it here
      // before it is ever asked for or shimmers.
      if (!this.skip.has(t) && !LiveLangDetect.shouldTranslate(t, this.source, this.target)) {
        this.skip.add(t);
        continue;
      }
      if (this.needsAsking(t)) {
        this.queue.push(t);
        this.asking.add(t);
        queued = true;
      }
    }
    if (queued) {
      this.scheduleFlush();
      this.notify();
    }
  }

  /** The view showing [texts] is gone. */
  release(texts: string[]): void {
    for (const t of texts) {
      const n = (this.interest.get(t) ?? 0) - 1;
      if (n > 0) {
        this.interest.set(t, n);
      } else {
        this.interest.delete(t);
      }
    }
    this.queue = this.queue.filter((it: string): boolean => (this.interest.get(it) ?? 0) > 0);
    for (const t of Array.from(this.asking.keys())) {
      if (!this.queue.includes(t) && !this.pending.has(t)) {
        this.asking.delete(t);
      }
    }
  }

  private dropAll(): void {
    if (this.flushTimer >= 0) {
      clearTimeout(this.flushTimer);
      this.flushTimer = -1;
    }
    this.batches.clear();
    this.queue = [];
    this.pending.clear();
    this.asking.clear();
  }

  private scheduleFlush(): void {
    if (this.flushTimer >= 0 || this.queue.length === 0) {
      return;
    }
    this.flushTimer = setTimeout(() => {
      this.flushTimer = -1;
      this.flush();
    }, 250);
  }

  private flush(): void {
    while (this.batches.size < LiveTranslator.MAX_IN_FLIGHT && this.queue.length > 0) {
      const batch: string[] = [];
      let chars = 0;
      while (this.queue.length > 0 && batch.length < LiveTranslator.MAX_BATCH &&
        (batch.length === 0 || chars + this.queue[0].length <= LiveTranslator.MAX_CHARS)) {
        const t = this.queue.shift() ?? '';
        chars += t.length;
        batch.push(t);
      }
      this.send(batch);
    }
  }

  private send(texts: string[]): void {
    const b = this.backend;
    if (b === null) {
      return;
    }
    for (const t of texts) {
      this.pending.add(t);
    }
    const id = this.nextBatch++;
    const src = this.source;
    const dst = this.target;
    const segs: J[] = [];
    for (const t of texts) {
      segs.push(J.vStr(t));
    }
    const body = new Map<string, J>();
    body.set('segments', J.vArr(segs));
    body.set('source', J.vStr(src));
    body.set('target', J.vStr(dst));
    const batch = new Batch(texts, id, Date.now(), src, dst);
    this.batches.set(id, batch);
    b.post('/api/translate/live', J.vObj(body)).then((r) => {
      if (this.batches.delete(id)) {
        for (const t of texts) {
          this.pending.delete(t);
          this.asking.delete(t);
        }
        // The languages changed while it was out: it was for the old ones.
        if (this.backend !== b || this.source !== src || this.target !== dst) {
          return;
        }
        if (r.status === 404) {
          this.unsupported = true;
          this.notify();
          return;
        }
        if (r.isOK()) {
          const j = r.json();
          const list = j !== null ? j.arr('translations') : null;
          const skippedArr = j !== null ? j.arr('skipped') : null;
          const trs: (string | null)[] = [];
          for (let i = 0; i < texts.length; i++) {
            const it = list !== null && i < list.length ? list[i].asString() : null;
            trs.push(it);
          }
          const sks: boolean[] = [];
          for (let i = 0; i < texts.length; i++) {
            const it = skippedArr !== null && i < skippedArr.length ? skippedArr[i].asBool() : false;
            sks.push(it === true);
          }
          this.take(texts, trs, sks);
          this.notify();
        } else {
          for (const t of texts) {
            this.failedAt.set(t, Date.now());
          }
        }
        this.flush();
      }
    }).catch((e: Error) => {
      if (this.batches.delete(id)) {
        for (const t of texts) {
          this.pending.delete(t);
          this.asking.delete(t);
          this.failedAt.set(t, Date.now());
        }
        this.flush();
      }
    });
  }
}

/** Hand LiveTranslator the computer when it connects or changes. */
export function attachLiveTranslator(): void {
  LiveTranslator.shared().attach(AppModel.shared().backend);
}
