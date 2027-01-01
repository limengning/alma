import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { LocalNotify } from './LocalNotify';
import { Store } from './Store';

/**
 * System reminders are the HarmonyOS stand-in for the Android push channels
 * around scheduled sends and agent wake-ups: a calendar reminder fires at
 * the chosen time even when the app has since been killed, and its
 * notification opens Alma on the chat or the Agents home it belongs to.
 * The reminder ids live in the same preferences file the rest of the app
 * uses, so a cancel works across restarts.
 */
export class Reminders {
  private static threadKey(threadId: string): string {
    return 'reminder.thread.' + threadId;
  }

  private static paneKey(paneId: string): string {
    return 'reminder.pane.' + paneId;
  }

  private static reminderId(key: string): number {
    const raw = Store.kv.get(key);
    if (raw === null) {
      return 0;
    }
    const id = parseInt(raw, 10);
    return isNaN(id) ? 0 : id;
  }

  /** A reminder that the chat's scheduled send goes out at `atMs`. */
  static async scheduleThreadSend(threadId: string, title: string, text: string, atMs: number): Promise<void> {
    const body = text.trim();
    await Reminders.cancelThreadSend(threadId);
    if (body.length === 0 || atMs <= Date.now()) {
      return;
    }
    const label = 'Scheduled send · ' + (title.trim().length > 0 ? title.trim() : 'Alma');
    await Reminders.publish(label, body, atMs, Reminders.threadKey(threadId),
      LocalNotify.idFor('sched-' + threadId), threadId);
  }

  static async cancelThreadSend(threadId: string): Promise<void> {
    await Reminders.cancelKeyed(Reminders.threadKey(threadId));
  }

  /** A reminder that a pane's scheduled send goes out at `atMs`. */
  static async schedulePaneSend(paneId: string, title: string, text: string, atMs: number): Promise<void> {
    const body = text.trim();
    await Reminders.cancelPaneSend(paneId);
    if (body.length === 0 || atMs <= Date.now()) {
      return;
    }
    const label = 'Scheduled send · ' + (title.trim().length > 0 ? title.trim() : 'herdr');
    await Reminders.publish(label, body, atMs, Reminders.paneKey(paneId),
      LocalNotify.idFor('psched-' + paneId), '');
  }

  static async cancelPaneSend(paneId: string): Promise<void> {
    await Reminders.cancelKeyed(Reminders.paneKey(paneId));
  }

  /** A reminder that a pane's agent resumes at `atMs`. */
  static async schedulePaneWake(paneId: string, title: string, atMs: number): Promise<void> {
    await Reminders.cancelPaneWake(paneId);
    if (atMs <= Date.now()) {
      return;
    }
    const label = 'Agent wake-up · ' + (title.trim().length > 0 ? title.trim() : 'herdr');
    await Reminders.publish(label, 'The agent resumes at the time you chose.', atMs,
      Reminders.paneKey(paneId), LocalNotify.idFor('wake-' + paneId), '');
  }

  static async cancelPaneWake(paneId: string): Promise<void> {
    await Reminders.cancelKeyed(Reminders.paneKey(paneId));
  }

  private static async publish(label: string, body: string, atMs: number, key: string,
    notificationId: number, threadId: string): Promise<void> {
    if (!(await LocalNotify.enabled())) {
      return;
    }
    const ctx = Store.context;
    if (ctx === null) {
      return;
    }
    try {
      const at = new Date(atMs);
      const when: reminderAgentManager.LocalDateTime = {
        year: at.getFullYear(),
        month: at.getMonth() + 1,
        day: at.getDate(),
        hour: at.getHours(),
        minute: at.getMinutes()
      };
      const agent: reminderAgentManager.WantAgent = {
        pkgName: ctx.abilityInfo.bundleName,
        abilityName: 'EntryAbility'
      };
      if (threadId.length > 0) {
        agent.parameters = { 'threadId': threadId };
      } else {
        agent.parameters = { 'page': 'agents' };
      }
      const request: reminderAgentManager.ReminderRequestCalendar = {
        reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
        dateTime: when,
        title: label,
        content: body,
        notificationId: notificationId,
        wantAgent: agent
      };
      const id = await reminderAgentManager.publishReminder(request);
      Store.kv.set(key, String(id));
    } catch (e) {
    }
  }

  private static async cancelKeyed(key: string): Promise<void> {
    const id = Reminders.reminderId(key);
    if (id <= 0) {
      return;
    }
    Store.kv.del(key);
    try {
      await reminderAgentManager.cancelReminder(id);
    } catch (e) {
    }
  }
}
