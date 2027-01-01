import { pushService } from '@kit.PushKit';
import { Store } from './Store';

/**
 * The Push Kit integration point. `pushService.getToken()` needs the app's
 * AGC configuration (an app id and signing for now.alma.harmony), so on
 * builds without it this stays a no-op. The desktop's push pipeline
 * (electron/mobile-push.ts) speaks APNs and FCM only and validates tokens
 * against those shapes, so delivering these tokens needs Huawei Push REST
 * support on the computer — a separate desktop change. Until then the
 * live path is the keep-alive continuous task plus local notifications.
 * The token is cached here so that work can pick it up.
 */
export class PushBridge {
  static readonly tokenKey: string = 'push.token';

  static cachedToken(): string {
    return Store.kv.get(PushBridge.tokenKey) ?? '';
  }

  static async refreshToken(): Promise<void> {
    try {
      const token = await pushService.getToken();
      if (token.length > 0) {
        Store.kv.set(PushBridge.tokenKey, token);
      }
    } catch (e) {
    }
  }
}
