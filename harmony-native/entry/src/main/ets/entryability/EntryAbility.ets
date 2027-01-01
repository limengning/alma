import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { AppModel } from '../core/AppModel';
import { ComposerDrafts } from '../core/ComposerDrafts';
import { KeepAlive } from '../core/KeepAlive';
import { PushBridge } from '../core/PushBridge';
import { ShareIO } from '../core/ShareIO';
import { Store } from '../core/Store';

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;
  private themeListener: () => void = () => {};

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    Store.init(this.context);
    PushBridge.refreshToken().catch((e: Error) => {
    });
    this.syncSystemTheme();
    this.handleWant(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.handleWant(want);
  }

  private handleWant(want: Want): void {
    const params = want.parameters;
    if (params !== undefined) {
      const threadId = params['threadId'];
      if (typeof threadId === 'string' && threadId.length > 0) {
        AppModel.shared().openThreadFromNotification(threadId);
      }
      const page = params['page'];
      if (typeof page === 'string' && page === 'agents') {
        AppModel.shared().openAgents();
      }
    }
    const uri = want.uri;
    if (uri !== undefined && uri.length > 0) {
      AppModel.shared().openLink(uri);
    }
    ShareIO.textFromWant(want).then((text: string) => {
      if (text.length > 0) {
        AppModel.shared().openSharedText(text);
      }
    }).catch((e: Error) => {
    });
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    this.syncSystemTheme();
  }

  private syncSystemTheme(): void {
    const dark = this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    AppModel.shared().setSystemDark(dark);
  }

  onForeground(): void {
    AppModel.shared().setForeground(true);
    AppModel.shared().resume();
    KeepAlive.ensure().catch((e: Error) => {
    });
  }

  onBackground(): void {
    AppModel.shared().setForeground(false);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      this.mainWindow = windowStage.getMainWindowSync();
    } catch (e) {
      this.mainWindow = null;
    }
    this.themeListener = () => {
      this.applySystemBars();
    };
    AppModel.shared().addListener('entry-ability', this.themeListener);
    this.applySystemBars();
    windowStage.loadContent('pages/Index');
  }

  onWindowStageDestroy(): void {
    AppModel.shared().removeListener('entry-ability');
    this.mainWindow = null;
  }

  onDestroy(): void {
    ComposerDrafts.flush();
    AppModel.shared().setForeground(false);
    AppModel.shared().removeListener('entry-ability');
    KeepAlive.stop().catch((e: Error) => {
    });
  }

  private applySystemBars(): void {
    const win = this.mainWindow;
    if (win === null) {
      return;
    }
    const dark = AppModel.shared().darkTheme();
    const background = dark ? '#1a1a1e' : '#ffffff';
    const content = dark ? '#ededf1' : '#1c1c21';
    try {
      win.setWindowSystemBarProperties({
        statusBarColor: background,
        navigationBarColor: background,
        statusBarContentColor: content,
        navigationBarContentColor: content
      }).catch((e: Error) => {
      });
    } catch (e) {
    }
  }
}
