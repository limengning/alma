import { Backend } from './Backend';
import { J } from './Json';
import { SocketChannel, SocketMessage } from './RelayTunnel';

export class QuestionOption {
  label: string = '';
  description: string | null = null;

  constructor(label: string, description: string | null) {
    this.label = label;
    this.description = description;
  }
}

export class UserQuestion {
  id: number = 0;
  header: string = '';
  question: string = '';
  multiSelect: boolean = false;
  allowCustomAnswer: boolean = true;
  isSecret: boolean = false;
  options: QuestionOption[] = [];

  static parse(json: J, id: number): UserQuestion | null {
    if (!json.isObj()) {
      return null;
    }
    const q = new UserQuestion();
    q.id = id;
    q.header = json.str('header') ?? '';
    q.question = json.str('question') ?? '';
    q.multiSelect = json.bool('multiSelect') ?? false;
    q.allowCustomAnswer = json.bool('allowCustomAnswer') ?? true;
    q.isSecret = json.bool('isSecret') ?? false;
    const options = json.arr('options');
    if (options !== null) {
      for (const item of options) {
        const label = item.str('label');
        if (label !== null && label.length > 0) {
          q.options.push(new QuestionOption(label, item.str('description')));
        }
      }
    }
    return q;
  }
}

export class QuestionAnswer {
  selected: string[] = [];
  custom: string = '';

  answered(): boolean {
    return this.selected.length > 0 || this.custom.trim().length > 0;
  }

  json(): J {
    const map = new Map<string, J>();
    const selected: J[] = [];
    for (const s of this.selected) {
      selected.push(J.vStr(s));
    }
    map.set('selected', J.vArr(selected));
    if (this.custom.trim().length > 0) {
      map.set('custom', J.vStr(this.custom.trim()));
    }
    return J.vObj(map);
  }
}

export class PendingQuestion {
  requestId: string = '';
  threadId: string | null = null;
  toolCallId: string | null = null;
  source: string = '';
  questions: UserQuestion[] = [];

  static parse(json: J): PendingQuestion | null {
    if (!json.isObj()) {
      return null;
    }
    const id = json.str('requestId');
    if (id === null || id.length === 0) {
      return null;
    }
    const q = new PendingQuestion();
    q.requestId = id;
    q.threadId = json.str('threadId');
    const meta = json.get('metadata');
    q.toolCallId = meta === null ? null : meta.str('toolCallId');
    q.source = json.str('source') ?? '';
    const rawQuestions = json.arr('questions');
    if (rawQuestions !== null) {
      for (let i = 0; i < rawQuestions.length; i++) {
        const item = UserQuestion.parse(rawQuestions[i], i);
        if (item !== null) {
          q.questions.push(item);
        }
      }
    }
    return q;
  }
}

export class PendingApproval {
  requestId: string = '';
  threadId: string | null = null;
  toolCallId: string | null = null;
  title: string = '';
  command: string | null = null;
  description: string | null = null;
  danger: boolean = false;
  message: string | null = null;

  asked(): string | null {
    if (this.command !== null && this.command.length > 0) {
      return this.command;
    }
    if (this.message !== null && this.message.length > 0 && this.description === null) {
      return this.message;
    }
    return null;
  }

  static parse(json: J): PendingApproval | null {
    if (!json.isObj()) {
      return null;
    }
    const id = json.str('requestId');
    if (id === null || id.length === 0) {
      return null;
    }
    const a = new PendingApproval();
    a.requestId = id;
    a.threadId = json.str('threadId');
    const meta = json.get('metadata');
    a.toolCallId = meta === null ? null : meta.str('toolCallId');
    a.title = json.str('title') ?? '';
    a.command = meta === null ? null : meta.str('command');
    a.description = meta === null ? null : meta.str('description');
    a.danger = json.str('type') === 'danger';
    a.message = json.str('message');
    return a;
  }
}

export type HandoffListener = (kind: string, request: J | null, requestId: string) => void;

export class HandoffSocket {
  private backend: Backend;
  private path: string;
  private socket: SocketChannel | null = null;
  private listener: HandoffListener | null = null;
  private runId: number = 0;
  private running: boolean = false;
  private stopped: boolean = true;

  constructor(backend: Backend, path: string) {
    this.backend = backend;
    this.path = path;
  }

  setListener(listener: HandoffListener): void {
    this.listener = listener;
  }

  start(): void {
    if (this.running) {
      return;
    }
    this.running = true;
    this.stopped = false;
    const id = ++this.runId;
    this.run(id).catch((e: Error) => {
    });
  }

  stop(): void {
    const socket = this.socket;
    this.stopped = true;
    this.running = false;
    this.runId++;
    this.socket = null;
    if (socket !== null) {
      socket.close().catch((e: Error) => {
      });
    }
  }

  redialNow(): void {
    const socket = this.socket;
    if (socket !== null) {
      socket.close().catch((e: Error) => {
      });
    }
  }

  private emit(kind: string, request: J | null = null, requestId: string = ''): void {
    const listener = this.listener;
    if (listener !== null) {
      listener(kind, request, requestId);
    }
  }

  private async run(id: number): Promise<void> {
    let delay = 0;
    while (!this.stopped && id === this.runId) {
      try {
        const channel = await this.backend.socket(this.path);
        if (this.stopped || id !== this.runId) {
          await channel.close().catch((e: Error) => {
          });
          break;
        }
        this.socket = channel;
        this.emit('connected');
        let healthy = false;
        while (!this.stopped && id === this.runId) {
          const message = await channel.next();
          if (message.kind === SocketMessage.TEXT) {
            const json = J.parse(message.text);
            if (json === null) {
              continue;
            }
            const type = json.str('type') ?? '';
            if (type === 'show') {
              this.emit('show', json.get('request'));
            } else if (type === 'resolved') {
              const decision = json.get('decision');
              const requestId = decision === null ? '' : (decision.str('requestId') ?? '');
              if (requestId.length > 0) {
                this.emit('resolved', null, requestId);
              }
            }
          } else if (message.kind === SocketMessage.CLOSED) {
            break;
          }
          healthy = true;
        }
        if (this.socket === channel) {
          this.socket = null;
        }
        await channel.close().catch((e: Error) => {
        });
        delay = healthy || delay === 0 ? 1 : Math.min(delay * 2, 8);
      } catch (e) {
        this.socket = null;
        delay = delay === 0 ? 1 : Math.min(delay * 2, 8);
      }
      if (this.stopped || id !== this.runId) {
        break;
      }
      await this.wait(delay * 1000);
    }
    if (id === this.runId) {
      this.running = false;
    }
  }

  private wait(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(resolve, ms);
    });
  }
}
