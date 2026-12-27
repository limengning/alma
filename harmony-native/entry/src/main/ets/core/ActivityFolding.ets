import { AppSettings } from './AlmaAPI';

export class ActivityFolding {
  static readonly auto: string = 'auto';
  static readonly always: string = 'always';
  static readonly never: string = 'never';

  static normalizeTools(value: string | null): string {
    if (value === ActivityFolding.always || value === ActivityFolding.never) {
      return value;
    }
    return ActivityFolding.auto;
  }

  static opens(thinkingOnly: boolean, live: boolean, tools: string, foldsThinking: boolean): boolean {
    if (thinkingOnly || tools === ActivityFolding.auto) {
      return live && !foldsThinking;
    }
    return tools === ActivityFolding.always;
  }
}

export class FoldChange {
  tools: string | null = null;
  foldsThinking: boolean | null = null;

  constructor(tools: string | null, foldsThinking: boolean | null) {
    this.tools = tools;
    this.foldsThinking = foldsThinking;
  }

  sameKey(other: FoldChange): boolean {
    return (this.tools !== null) === (other.tools !== null);
  }

  apply(settings: AppSettings): AppSettings {
    const next = settings.clone();
    if (this.tools !== null) {
      next.toolCardDefaultExpand = ActivityFolding.normalizeTools(this.tools);
    }
    if (this.foldsThinking !== null) {
      next.autoCollapseReasoning = this.foldsThinking;
    }
    return next;
  }

  undo(settings: AppSettings, saved: AppSettings): AppSettings {
    const next = settings.clone();
    if (this.tools !== null) {
      next.toolCardDefaultExpand = saved.toolCardDefaultExpand;
    } else if (this.foldsThinking !== null) {
      next.autoCollapseReasoning = saved.autoCollapseReasoning;
    }
    return next;
  }
}
