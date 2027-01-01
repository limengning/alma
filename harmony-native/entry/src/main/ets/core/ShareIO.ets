import { Want } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { Store } from './Store';

/**
 * The Share Kit bridge — the HarmonyOS stand-in for Android's share-target
 * registration. Outgoing: the system share panel carries text to other
 * apps. Incoming: a share-target want (declared in module.json5 with the
 * `ohos.want.action.sendData` action) is parsed into plain text, which the
 * app drops into a new chat's composer.
 */
export class ShareIO {
  static readonly shareAction: string = 'ohos.want.action.sendData';

  /** Opens the system share panel with plain text. */
  static async shareText(text: string, title: string): Promise<void> {
    const ctx = Store.context;
    const body = text.trim();
    if (ctx === null || body.length === 0) {
      return;
    }
    try {
      const record: systemShare.SharedRecord = {
        utd: 'general.text',
        content: body,
        title: title.trim().length > 0 ? title.trim() : 'Alma'
      };
      const data = new systemShare.SharedData(record);
      const controller = new systemShare.ShareController(data);
      const options: systemShare.ShareControllerOptions = {
        selectionMode: systemShare.SelectionMode.SINGLE,
        previewMode: systemShare.SharePreviewMode.DEFAULT
      };
      await controller.show(ctx, options);
    } catch (e) {
    }
  }

  /** Pulls the first text record out of a share-target want. */
  static async textFromWant(want: Want): Promise<string> {
    if (want.action !== ShareIO.shareAction) {
      return '';
    }
    try {
      const data = await systemShare.getSharedData(want);
      for (const record of data.getRecords()) {
        const content = record.content;
        if (content !== undefined && content.trim().length > 0) {
          return content;
        }
      }
    } catch (e) {
    }
    return '';
  }
}
