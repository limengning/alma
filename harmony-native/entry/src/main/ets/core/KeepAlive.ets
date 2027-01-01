import { Want, WantAgent, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { LocalNotify } from './LocalNotify';
import { Store } from './Store';

/**
 * The HarmonyOS stand-in for Android's foreground-service keep-alive: a
 * continuous task of the TASK_KEEPING kind that lets the paired-computer
 * connection — and so the reply and herdr notifications — survive the app
 * leaving the foreground. The system posts the task's own notification,
 * tapping it returns to the app.
 */
export class KeepAlive {
  private static running: boolean = false;

  static isRunning(): boolean {
    return KeepAlive.running;
  }

  /** Starts the continuous task once notifications are allowed. */
  static async ensure(): Promise<void> {
    if (KeepAlive.running) {
      return;
    }
    const ctx = Store.context;
    if (ctx === null) {
      return;
    }
    if (!(await LocalNotify.enabled())) {
      return;
    }
    try {
      const want: Want = {
        bundleName: ctx.abilityInfo.bundleName,
        abilityName: 'EntryAbility'
      };
      const info: wantAgent.WantAgentInfo = {
        wants: [want],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(ctx, backgroundTaskManager.BackgroundMode.TASK_KEEPING, agent);
      KeepAlive.running = true;
    } catch (e) {
    }
  }

  /** Ends the continuous task (the app is going away for good). */
  static async stop(): Promise<void> {
    if (!KeepAlive.running) {
      return;
    }
    KeepAlive.running = false;
    const ctx = Store.context;
    if (ctx === null) {
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(ctx);
    } catch (e) {
    }
  }
}
