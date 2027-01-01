import { formBindingData, formProvider } from '@kit.FormKit';
import { J } from './Json';
import { Store } from './Store';

/**
 * Keeps the home-screen card current. The EntryFormAbility registers its
 * form ids under 'form.ids' in the shared preferences; the app rewrites
 * every card with the herdr snapshot's needs-you count whenever it moves.
 */
export class CardSync {
  static readonly idsKey: string = 'form.ids';

  /** The last label and count, so a freshly added card starts correct. */
  static lastCount: number = 0;
  static lastLabel: string = 'All caught up';

  private static lastPushed: number = -1;

  static needsLabel(needs: number): string {
    if (needs <= 0) {
      return 'All caught up';
    }
    return needs === 1 ? '1 chat needs you' : String(needs) + ' chats need you';
  }

  /** Rewrites every home-screen card with the latest needs-you count. */
  static async updateNeeds(needs: number): Promise<void> {
    const count = Math.max(0, needs);
    CardSync.lastCount = count;
    CardSync.lastLabel = CardSync.needsLabel(count);
    if (count === CardSync.lastPushed) {
      return;
    }
    CardSync.lastPushed = count;
    const raw = Store.kv.get(CardSync.idsKey);
    if (raw === null || raw.length === 0) {
      return;
    }
    for (const id of CardSync.parseIds(raw)) {
      try {
        const payload: Record<string, Object> = { 'needs': count, 'label': CardSync.lastLabel };
        await formProvider.updateForm(id, formBindingData.createFormBindingData(payload));
      } catch (e) {
      }
    }
  }

  private static parseIds(raw: string): string[] {
    const parsed = J.parse(raw);
    if (parsed === null || !parsed.isArr()) {
      return [];
    }
    const ids: string[] = [];
    const items = parsed.asArray();
    if (items !== null) {
      for (const item of items) {
        const id = item.asString();
        if (id !== null && id.length > 0) {
          ids.push(id);
        }
      }
    }
    return ids;
  }
}
