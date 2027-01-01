import { Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { formBindingData, FormExtensionAbility, formProvider } from '@kit.FormKit';
import formInfo from '@ohos.app.form.formInfo';
import { CardSync } from '../core/CardSync';
import { J } from '../core/Json';

const PREFS_NAME: string = 'alma';

function readIds(prefs: preferences.Preferences): string[] {
  const sentinel = '\u0000alma-none';
  const raw = prefs.getSync(CardSync.idsKey, sentinel);
  if (typeof raw !== 'string' || raw === sentinel || raw.length === 0) {
    return [];
  }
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

function writeIds(prefs: preferences.Preferences, ids: string[]): void {
  prefs.putSync(CardSync.idsKey, JSON.stringify(ids));
  prefs.flush().catch((e: Error) => {
  });
}

/**
 * The home-screen card's lifecycle. Adding a card records its id in the
 * same preferences file the app reads, so CardSync can push the herdr
 * needs-you count to every card on the desktop; removing one drops it.
 */
export default class EntryFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const id = EntryFormAbility.formId(want);
    if (id.length > 0) {
      try {
        const opts: preferences.Options = { name: PREFS_NAME };
        const prefs = preferences.getPreferencesSync(this.context, opts);
        const ids = readIds(prefs);
        if (!ids.includes(id)) {
          ids.push(id);
          writeIds(prefs, ids);
        }
      } catch (e) {
      }
    }
    const payload: Record<string, Object> = {
      'needs': CardSync.lastCount,
      'label': CardSync.lastLabel
    };
    return formBindingData.createFormBindingData(payload);
  }

  onUpdateForm(formId: string, wantParams?: Record<string, Object>): void {
    const payload: Record<string, Object> = {
      'needs': CardSync.lastCount,
      'label': CardSync.lastLabel
    };
    const data = formBindingData.createFormBindingData(payload);
    formProvider.updateForm(formId, data).catch((e: Error) => {
    });
  }

  onFormEvent(formId: string, message: string): void {
  }

  onRemoveForm(formId: string): void {
    if (formId.length === 0) {
      return;
    }
    try {
      const opts: preferences.Options = { name: PREFS_NAME };
      const prefs = preferences.getPreferencesSync(this.context, opts);
      writeIds(prefs, readIds(prefs).filter((x: string): boolean => x !== formId));
    } catch (e) {
    }
  }

  private static formId(want: Want): string {
    const params = want.parameters;
    if (params === undefined) {
      return '';
    }
    const raw = params[formInfo.FormParam.IDENTITY_KEY];
    return typeof raw === 'string' ? raw : '';
  }
}
