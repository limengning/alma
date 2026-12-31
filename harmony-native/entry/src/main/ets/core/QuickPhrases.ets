import { Store } from './Store';

export class QuickPhrases {
  static readonly key: string = 'composer.quickPhrases';
  static readonly sendsKey: string = 'composer.quickPhrases.sends';
  static readonly limit: number = 8;
  private static readonly defaults: string[] = [
    'Continue',
    'OK, go ahead',
    'Commit and push',
    'Explain that again, simpler',
    'Stop, don’t change anything yet',
    'Thanks!'
  ];

  static phrases(): string[] {
    const raw = Store.kv.get(QuickPhrases.key);
    return raw === null ? QuickPhrases.defaults.slice() : QuickPhrases.decode(raw);
  }

  static set(items: string[]): void {
    Store.kv.set(QuickPhrases.key, QuickPhrases.encode(items.slice(0, QuickPhrases.limit)));
  }

  static sends(): boolean {
    return Store.kv.get(QuickPhrases.sendsKey) === '1';
  }

  static setSends(on: boolean): void {
    Store.kv.set(QuickPhrases.sendsKey, on ? '1' : '0');
  }

  static decode(raw: string): string[] {
    return raw.split('\n').map((s: string): string => s.trim()).filter((s: string): boolean => s.length > 0);
  }

  static encode(items: string[]): string {
    return items
      .map((s: string): string => s.replace(/\s*\n\s*/g, ' ').trim())
      .filter((s: string): boolean => s.length > 0)
      .join('\n');
  }
}
