import { J } from './Json';
import { MacScope } from './Support';
import { Store } from './Store';

export class ComposerDrafts {
  private static readonly base: string = 'composer.drafts';
  private static readonly debounceMs: number = 350;
  private static dicts: Map<string, Map<string, string>> = new Map<string, Map<string, string>>();
  private static dirty: Set<string> = new Set<string>();
  private static timer: number = -1;
  private static generation: number = 0;

  private static readDict(key: string): Map<string, string> {
    const out = new Map<string, string>();
    const raw = Store.kv.get(key);
    if (raw === null) {
      return out;
    }
    const json = J.parse(raw);
    if (json === null || !json.isObj()) {
      return out;
    }
    json.o.forEach((v: J, threadId: string) => {
      const text = v.asString();
      if (text !== null) {
        out.set(threadId, text);
      }
    });
    return out;
  }

  private static dictFor(key: string): Map<string, string> {
    let dict = ComposerDrafts.dicts.get(key);
    if (dict === undefined) {
      dict = ComposerDrafts.readDict(key);
      ComposerDrafts.dicts.set(key, dict);
    }
    return dict;
  }

  static load(threadId: string, mac: string | null): string | null {
    const key = MacScope.key(ComposerDrafts.base, mac);
    const value = ComposerDrafts.dictFor(key).get(threadId);
    return value === undefined ? null : value;
  }

  static hasDraft(threadId: string, mac: string | null): boolean {
    const raw = ComposerDrafts.load(threadId, mac);
    return raw !== null && raw.trim().length > 0;
  }

  static draftThreadIds(mac: string | null): Set<string> {
    const key = MacScope.key(ComposerDrafts.base, mac);
    const out = new Set<string>();
    ComposerDrafts.dictFor(key).forEach((text: string, threadId: string) => {
      if (text.trim().length > 0) {
        out.add(threadId);
      }
    });
    return out;
  }

  static save(threadId: string, text: string, mac: string | null): void {
    const key = MacScope.key(ComposerDrafts.base, mac);
    const dict = ComposerDrafts.dictFor(key);
    const trimmed = text.trim();
    if (trimmed.length === 0) {
      if (!dict.has(threadId)) {
        return;
      }
      dict.delete(threadId);
    } else {
      const old = dict.get(threadId);
      if (old !== undefined && old === text) {
        return;
      }
      dict.set(threadId, text);
    }
    ComposerDrafts.dirty.add(key);
    ComposerDrafts.generation++;
    ComposerDrafts.schedule();
  }

  static clearThread(threadId: string, mac: string | null): void {
    ComposerDrafts.save(threadId, '', mac);
    ComposerDrafts.flush();
  }

  static clearMac(mac: string | null): void {
    const key = MacScope.key(ComposerDrafts.base, mac);
    ComposerDrafts.dicts.delete(key);
    ComposerDrafts.dirty.delete(key);
    Store.kv.del(key);
  }

  private static schedule(): void {
    if (ComposerDrafts.timer >= 0) {
      clearTimeout(ComposerDrafts.timer);
    }
    const gen = ComposerDrafts.generation;
    ComposerDrafts.timer = setTimeout(() => {
      ComposerDrafts.timer = -1;
      if (ComposerDrafts.generation === gen) {
        ComposerDrafts.flush();
      }
    }, ComposerDrafts.debounceMs);
  }

  static flush(): void {
    if (ComposerDrafts.timer >= 0) {
      clearTimeout(ComposerDrafts.timer);
      ComposerDrafts.timer = -1;
    }
    ComposerDrafts.generation++;
    if (ComposerDrafts.dirty.size === 0) {
      return;
    }
    const keys: string[] = [];
    ComposerDrafts.dirty.forEach((key: string) => {
      keys.push(key);
    });
    ComposerDrafts.dirty.clear();
    for (const key of keys) {
      const dict = ComposerDrafts.dicts.get(key);
      if (dict === undefined) {
        continue;
      }
      if (dict.size === 0) {
        Store.kv.del(key);
      } else {
        const map = new Map<string, J>();
        dict.forEach((text: string, threadId: string) => {
          map.set(threadId, J.vStr(text));
        });
        Store.kv.set(key, J.vObj(map).text());
      }
    }
  }
}
