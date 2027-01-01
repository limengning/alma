import { AppModel } from '../core/AppModel';
import { Attachments } from '../core/Attachments';
import { AgentChatModel, HerdrChatKind } from '../core/herdr/HerdrModel';
import { J } from '../core/Json';
import { Palette, Theme } from './Theme';

class FileRow {
  name: string = '';
  path: string = '';
  dir: boolean = false;
  size: number = 0;
}

class GitRow {
  path: string = '';
  staged: boolean = false;
  letter: string = '';
}

class ChangeRow {
  path: string = '';
  added: number = 0;
  removed: number = 0;
  newFile: boolean = false;
  oldText: string = '';
  newText: string = '';
}

class SpanSpec {
  text: string = '';
  kind: string = 'plain';
}

/** The pane's dock: its folder's files, its git changes, and its screen. */
@Component
export struct AgentDockView {
  @Prop paneId: string = '';
  @Prop @Watch('onModeChanged') mode: string = 'files';
  private app: AppModel = AppModel.shared();
  @State tick: number = 0;
  // files
  @State dir: string = '';
  @State root: string = '';
  @State rows: FileRow[] = [];
  @State busy: boolean = false;
  @State note: string = '';
  @State fileOpen: string = '';
  @State fileContent: string = '';
  @State fileTruncated: boolean = false;
  @State fileBusy: boolean = false;
  // changes (git)
  @State wsId: string = '';
  @State git: J | null = null;
  @State gitRows: GitRow[] = [];
  @State diffOpen: string = '';
  @State diffStaged: boolean = false;
  @State diffText: string = '';
  @State diffBusy: boolean = false;
  @State diffIsChange: boolean = false;
  @State diffChange: ChangeRow | null = null;
  @State commitMsg: string = '';
  @State gitBusy: boolean = false;
  @State gitNote: string = '';
  @State changeRows: ChangeRow[] = [];
  // terminal
  @State screenText: string = '';
  @State screenBusy: boolean = false;
  @State termInput: string = '';

  aboutToAppear(): void {
    this.tick = this.app.tick;
    this.load();
  }

  onModeChanged(): void {
    this.load();
  }

  private chat(): AgentChatModel | null {
    return this.tick >= 0 ? this.app.agentChatModel(this.paneId) : null;
  }

  /** The files the agent wrote or edited in this chat, as the transcript's
   *  Write/Edit calls record them, with their +/- counts. */
  private loadChanges(): void {
    const chat = this.chat();
    const rows: ChangeRow[] = [];
    if (chat === null) {
      this.changeRows = rows;
      return;
    }
    const byPath: Map<string, ChangeRow> = new Map<string, ChangeRow>();
    for (const item of chat.items) {
      if (item.kind !== HerdrChatKind.Tool || item.tool === null || item.tool.input === null ||
        !item.tool.input!.isObj()) {
        continue;
      }
      if (item.tool.name !== 'Write' && item.tool.name !== 'Edit' && item.tool.name !== 'MultiEdit') {
        continue;
      }
      const input = item.tool.input as J;
      const path = input.str('file_path') ?? input.str('notebook_path') ?? '';
      if (path.length === 0) {
        continue;
      }
      let oldText = '';
      let newText = '';
      let newFile = false;
      const oldString = input.str('old_string');
      const newString = input.str('new_string');
      const content = input.str('content');
      if (oldString !== null || newString !== null) {
        oldText = oldString ?? '';
        newText = newString ?? '';
      } else if (content !== null) {
        newText = content;
        newFile = true;
      } else {
        continue;
      }
      const added = newText.length === 0 ? 0 : newText.split('\n').length;
      const removed = oldText.length === 0 ? 0 : oldText.split('\n').length;
      const known = byPath.get(path);
      if (known !== undefined) {
        known.added += added;
        known.removed += removed;
        known.oldText = oldText.length > 0 ? oldText : known.oldText;
        known.newText = newText.length > 0 ? newText : known.newText;
        known.newFile = known.newFile && oldText.length === 0;
      } else {
        const row = new ChangeRow();
        row.path = path;
        row.added = added;
        row.removed = removed;
        row.newFile = newFile;
        row.oldText = oldText;
        row.newText = newText;
        byPath.set(path, row);
        rows.push(row);
      }
    }
    this.changeRows = rows;
  }

  private changeSpans(row: ChangeRow): SpanSpec[] {
    const out: SpanSpec[] = [];
    const push = (text: string, kind: string): void => {
      const lines = text.split('\n');
      const cap = Math.min(lines.length, 400);
      for (let i = 0; i < cap; i++) {
        const spec = new SpanSpec();
        spec.text = lines[i].length === 0 ? ' ' : lines[i];
        spec.kind = kind;
        out.push(spec);
      }
    };
    if (row.oldText.length > 0) {
      push(row.oldText, 'del');
    }
    if (row.newText.length > 0) {
      push(row.newText, 'add');
    }
    return out;
  }

  private p(): Palette {
    return Theme.palette(this.tick >= 0 && this.app.darkTheme());
  }

  private agents() {
    return this.tick >= 0 ? this.app.agents : null;
  }

  private load(): void {
    if (this.mode === 'files') {
      this.loadFiles();
    } else if (this.mode === 'changes') {
      this.loadGit();
    } else if (this.mode === 'changed-files') {
      this.loadChanges();
    } else if (this.mode === 'outputs') {
      this.loadChanges();
      this.ensureRoot();
    } else {
      this.loadScreen();
    }
  }

  /** The pane's folder root, fetched once for viewers that need it. */
  private ensureRoot(): void {
    if (this.root.length > 0) {
      return;
    }
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    agents.paneFiles(this.paneId, '').then((json) => {
      this.root = json === null ? '' : (json.str('root') ?? '');
    }).catch((e: Error) => {
    });
  }

  private loadFiles(): void {
    const agents = this.agents();
    if (agents === null || this.busy) {
      return;
    }
    this.busy = true;
    agents.paneFiles(this.paneId, this.dir).then((json) => {
      this.busy = false;
      const rows: FileRow[] = [];
      if (json !== null && json.isObj()) {
        this.root = json.str('root') ?? '';
        const files = json.arr('files');
        if (files !== null) {
          for (const item of files) {
            const row = new FileRow();
            row.name = item.str('name') ?? '';
            row.path = item.str('path') ?? '';
            row.dir = (item.str('type') ?? 'file') === 'directory';
            const size = item.num('size');
            row.size = size === null ? 0 : size;
            if (row.name.length > 0) {
              rows.push(row);
            }
          }
        }
      }
      rows.sort((left: FileRow, right: FileRow): number => {
        if (left.dir !== right.dir) {
          return left.dir ? -1 : 1;
        }
        return left.name.toLowerCase() < right.name.toLowerCase() ? -1 : 1;
      });
      this.rows = rows;
      this.note = rows.length === 0 ? 'Empty folder.' : '';
    }).catch((e: Error) => {
      this.busy = false;
      this.note = e.message;
    });
  }

  /** The git of the pane's folder: its workspace, then its status. */
  private loadGit(): void {
    const agents = this.agents();
    if (agents === null || this.gitBusy) {
      return;
    }
    this.gitBusy = true;
    this.gitNote = '';
    const ready = (id: string): void => {
      this.wsId = id;
      agents.gitStatus(id).then((status) => {
        this.gitBusy = false;
        this.git = status;
        this.rebuildGitRows();
      }).catch((e: Error) => {
        this.gitBusy = false;
        this.gitNote = e.message;
      });
    };
    const resolve = (): void => {
      agents.resolveWorkspace(this.root).then((row) => {
        if (row === null || !row.isObj()) {
          this.gitBusy = false;
          this.gitNote = 'This folder isn’t a workspace yet.';
          return;
        }
        const id = row.str('id') ?? '';
        if (id.length === 0) {
          this.gitBusy = false;
          this.gitNote = 'This folder isn’t a workspace yet.';
          return;
        }
        ready(id);
      }).catch((e: Error) => {
        this.gitBusy = false;
        this.gitNote = e.message;
      });
    };
    if (this.wsId.length > 0) {
      ready(this.wsId);
      return;
    }
    if (this.root.length === 0) {
      // Opened straight onto Changes: the folder root comes with the files.
      agents.paneFiles(this.paneId, '').then((json) => {
        this.root = json === null ? '' : (json.str('root') ?? '');
        if (this.root.length === 0) {
          this.gitBusy = false;
          this.gitNote = 'This pane has no folder.';
          return;
        }
        resolve();
      }).catch((e: Error) => {
        this.gitBusy = false;
        this.gitNote = e.message;
      });
      return;
    }
    resolve();
  }

  private branchLine(): string {
    if (this.git === null || !this.git.isObj()) {
      return '—';
    }
    const branch = this.git!.str('upstream') ?? this.git!.str('branch') ?? '—';
    const ahead = this.git!.num('ahead') ?? 0;
    const behind = this.git!.num('behind') ?? 0;
    let out = branch;
    if (ahead > 0) {
      out += ' ↑' + String(ahead);
    }
    if (behind > 0) {
      out += ' ↓' + String(behind);
    }
    return out;
  }

  private gitAhead(): number {
    return this.git !== null && this.git.isObj() ? (this.git.num('ahead') ?? 0) : 0;
  }

  private gitBehind(): number {
    return this.git !== null && this.git.isObj() ? (this.git.num('behind') ?? 0) : 0;
  }

  private rebuildGitRows(): void {
    const rows: GitRow[] = [];
    if (this.git === null || !this.git.isObj()) {
      this.gitRows = rows;
      return;
    }
    const groups: [string, boolean][] = [['staged', true], ['unstaged', false], ['conflicted', false]];
    for (const group of groups) {
      const list = this.git === null ? null : this.git!.arr(group[0]);
      if (list === null) {
        continue;
      }
      for (const item of list) {
        const row = new GitRow();
        row.path = item.str('path') ?? '';
        row.staged = group[1];
        const status = item.str('status') ?? 'modified';
        row.letter = status === 'added' ? 'A' : status === 'deleted' ? 'D' : status === 'renamed' ? 'R' :
          status === 'copied' ? 'C' : status === 'untracked' ? 'U' : 'M';
        if (row.path.length > 0) {
          rows.push(row);
        }
      }
    }
    this.gitRows = rows;
  }

  private gitList(name: string): J[] {
    if (this.git === null || !this.git.isObj()) {
      return [];
    }
    const list = this.git!.arr(name);
    return list === null ? [] : list;
  }

  private gitFileStaged(path: string): boolean {
    const staged = this.gitList('staged');
    for (const item of staged) {
      if ((item.str('path') ?? '') === path) {
        return true;
      }
    }
    return false;
  }

  private openDiff(row: GitRow): void {
    const agents = this.agents();
    if (agents === null || this.wsId.length === 0 || this.diffBusy) {
      return;
    }
    this.diffBusy = true;
    this.diffStaged = row.staged;
    agents.gitDiff(this.wsId, row.path, row.staged).then((text: string) => {
      this.diffBusy = false;
      this.diffOpen = row.path;
      this.diffText = text;
    }).catch((e: Error) => {
      this.diffBusy = false;
    });
  }

  private setStaged(paths: string[], staged: boolean): void {
    const agents = this.agents();
    if (agents === null || this.wsId.length === 0 || this.gitBusy) {
      return;
    }
    this.gitBusy = true;
    agents.gitStage(this.wsId, paths, staged).then(() => {
      this.gitBusy = false;
      this.loadGit();
    }).catch((e: Error) => {
      this.gitBusy = false;
      this.gitNote = e.message;
    });
  }

  private stageAll(staged: boolean): void {
    const agents = this.agents();
    if (agents === null || this.wsId.length === 0 || this.gitBusy) {
      return;
    }
    this.gitBusy = true;
    agents.gitStageAll(this.wsId, staged).then(() => {
      this.gitBusy = false;
      this.loadGit();
    }).catch((e: Error) => {
      this.gitBusy = false;
      this.gitNote = e.message;
    });
  }

  private commit(): void {
    const agents = this.agents();
    const message = this.commitMsg.trim();
    if (agents === null || this.wsId.length === 0 || message.length === 0 || this.gitBusy) {
      return;
    }
    this.gitBusy = true;
    this.gitNote = '';
    agents.gitCommit(this.wsId, message).then(() => {
      this.gitBusy = false;
      this.commitMsg = '';
      this.loadGit();
    }).catch((e: Error) => {
      this.gitBusy = false;
      this.gitNote = e.message;
    });
  }

  private gitSync(push: boolean): void {
    const agents = this.agents();
    if (agents === null || this.wsId.length === 0 || this.gitBusy) {
      return;
    }
    this.gitBusy = true;
    this.gitNote = '';
    const run = push ? agents.gitPush(this.wsId) : agents.gitPull(this.wsId);
    run.then(() => {
      this.gitBusy = false;
      this.loadGit();
    }).catch((e: Error) => {
      this.gitBusy = false;
      this.gitNote = e.message;
    });
  }

  private discardDiff(): void {
    const agents = this.agents();
    if (agents === null || this.wsId.length === 0 || this.diffStaged || this.gitBusy) {
      return;
    }
    this.gitBusy = true;
    agents.gitDiscard(this.wsId, [this.diffOpen]).then(() => {
      this.gitBusy = false;
      this.diffOpen = '';
      this.diffText = '';
      this.loadGit();
    }).catch((e: Error) => {
      this.gitBusy = false;
    });
  }

  private upload(): void {
    if (this.fileBusy) {
      return;
    }
    this.fileBusy = true;
    this.note = '';
    Attachments.pickFiles().then((result) => {
      const agents = this.agents();
      const file = result.files.length > 0 ? result.files[0] : null;
      if (file === null) {
        this.fileBusy = false;
        const err = result.error;
        if (err !== null && err.length > 0) {
          this.note = err;
        }
        return;
      }
      if (agents === null) {
        this.fileBusy = false;
        return;
      }
      const comma = file.dataURL.indexOf(',');
      const b64 = comma >= 0 ? file.dataURL.substring(comma + 1) : '';
      agents.panePut(this.paneId, file.filename, b64).then(() => {
        this.fileBusy = false;
        this.loadFiles();
      }).catch((e: Error) => {
        this.fileBusy = false;
        this.note = e.message;
      });
    }).catch((e: Error) => {
      this.fileBusy = false;
      this.note = e.message;
    });
  }

  private loadScreen(): void {
    const agents = this.agents();
    if (agents === null || this.screenBusy) {
      return;
    }
    this.screenBusy = true;
    const params = new Map<string, J>();
    params.set('pane_id', J.vStr(this.paneId));
    params.set('source', J.vStr('visible'));
    params.set('format', J.vStr('text'));
    agents.rpc('pane.read', J.vObj(params)).then((result) => {
      const read = result.get('read');
      const text = read === null ? null : read.str('text');
      this.screenText = text ?? '';
      this.screenBusy = false;
    }).catch((e: Error) => {
      this.screenText = '';
      this.screenBusy = false;
    });
  }

  private sendTermText(text: string): void {
    const agents = this.agents();
    if (agents === null || text.length === 0) {
      return;
    }
    const params = new Map<string, J>();
    params.set('pane_id', J.vStr(this.paneId));
    params.set('text', J.vStr(text));
    agents.rpc('pane.send_text', J.vObj(params), true).then(() => {
      this.termInput = '';
      setTimeout(() => this.loadScreen(), 700);
    }).catch((e: Error) => {
    });
  }

  private sendTermKeys(keys: string[]): void {
    const agents = this.agents();
    if (agents === null) {
      return;
    }
    const list: J[] = [];
    for (const key of keys) {
      list.push(J.vStr(key));
    }
    const params = new Map<string, J>();
    params.set('pane_id', J.vStr(this.paneId));
    params.set('keys', J.vArr(list));
    agents.rpc('pane.send_keys', J.vObj(params), true).then(() => {
      setTimeout(() => this.loadScreen(), 700);
    }).catch((e: Error) => {
    });
  }

  /** Opens one of the agent's outputs: its content through the file
   *  viewer, resolving absolute paths against the pane's folder. */
  private openOutput(row: ChangeRow): void {
    const agents = this.agents();
    if (agents === null || this.fileBusy) {
      return;
    }
    let path = row.path.replace(/\\/g, '/');
    const root = this.root.replace(/\\/g, '/');
    if (root.length > 0 && path.toLowerCase().startsWith(root.toLowerCase() + '/')) {
      path = path.substring(root.length + 1);
    }
    this.fileBusy = true;
    agents.paneFileContent(this.paneId, path).then((json) => {
      this.fileBusy = false;
      if (json !== null && json.isObj()) {
        this.fileOpen = row.path;
        this.fileContent = json.str('content') ?? '';
        this.fileTruncated = json.bool('truncated') ?? false;
      }
    }).catch((e: Error) => {
      this.fileBusy = false;
      this.note = e.message;
    });
  }

  private open(row: FileRow): void {
    if (row.dir) {
      this.dir = row.path;
      this.loadFiles();
      return;
    }
    const agents = this.agents();
    if (agents === null || this.fileBusy) {
      return;
    }
    this.fileBusy = true;
    agents.paneFileContent(this.paneId, row.path).then((json) => {
      this.fileBusy = false;
      if (json !== null && json.isObj()) {
        this.fileOpen = row.path;
        this.fileContent = json.str('content') ?? '';
        this.fileTruncated = json.bool('truncated') ?? false;
      }
    }).catch((e: Error) => {
      this.fileBusy = false;
    });
  }

  private up(): void {
    if (this.dir.length === 0) {
      return;
    }
    const at = this.dir.lastIndexOf('/');
    this.dir = at <= 0 ? '' : this.dir.substring(0, at);
    this.loadFiles();
  }

  private crumb(): string {
    const root = this.root;
    if (root.length === 0) {
      return this.dir.length === 0 ? '/' : this.dir;
    }
    const base = root.substring(root.lastIndexOf('/') + 1);
    return this.dir.length === 0 ? base : base + '/' + this.dir;
  }

  /** A diff's lines, each marked for its color: adds green, removals red. */
  private diffSpans(): SpanSpec[] {
    if (this.diffIsChange && this.diffChange !== null) {
      return this.changeSpans(this.diffChange);
    }
    const out: SpanSpec[] = [];
    const lines = this.diffText.split('\n');
    const cap = Math.min(lines.length, 400);
    for (let i = 0; i < cap; i++) {
      const line = lines[i];
      const spec = new SpanSpec();
      spec.text = line.length === 0 ? ' ' : line;
      if (line.startsWith('+++') || line.startsWith('---') || line.startsWith('@@')) {
        spec.kind = 'meta';
      } else if (line.startsWith('+')) {
        spec.kind = 'add';
      } else if (line.startsWith('-')) {
        spec.kind = 'del';
      }
      out.push(spec);
    }
    if (lines.length > cap) {
      const more = new SpanSpec();
      more.text = '… ' + String(lines.length - cap) + ' more lines';
      more.kind = 'meta';
      out.push(more);
    }
    return out;
  }

  private spanColor(kind: string): string {
    const p = this.p();
    if (kind === 'add') {
      return p.statusDone;
    }
    if (kind === 'del') {
      return p.destructive;
    }
    if (kind === 'meta') {
      return p.mutedForeground;
    }
    return p.foreground;
  }

  private gitLetterColor(letter: string): string {
    const p = this.p();
    if (letter === 'A' || letter === 'U') {
      return p.statusDone;
    }
    if (letter === 'D') {
      return p.destructive;
    }
    return p.statusWaiting;
  }

  build() {
    Column() {
      Row() {
        Text(this.mode === 'files' ? this.crumb() :
          this.mode === 'changes' ? (this.git === null ? 'Changes' :
            (this.git!.str('branch') ?? 'Changes')) :
          this.mode === 'changed-files' ? 'Changes' : 'Screen')
          .fontSize(12)
          .fontColor(this.p().mutedForeground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.mode === 'files' && this.dir.length > 0) {
          Button('↑')
            .fontSize(13)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(26)
            .borderRadius(13)
            .padding({ left: 10, right: 10 })
            .margin({ right: 6 })
            .onClick(() => {
              this.up();
            })
        }
        if (this.mode === 'files') {
          Button('Upload')
            .fontSize(11)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(26)
            .borderRadius(13)
            .padding({ left: 8, right: 8 })
            .margin({ right: 6 })
            .enabled(!this.fileBusy)
            .onClick(() => {
              this.upload();
            })
        }
        if (this.mode === 'changes' && this.gitRows.length > 0) {
          Button(this.gitBusy ? '…' : 'Stage all')
            .fontSize(11)
            .fontColor(this.p().foreground)
            .backgroundColor(this.p().secondary)
            .height(26)
            .borderRadius(13)
            .padding({ left: 8, right: 8 })
            .margin({ right: 6 })
            .enabled(!this.gitBusy)
            .onClick(() => {
              this.stageAll(true);
            })
        }
        Button(this.busy || this.screenBusy || this.fileBusy || this.gitBusy ? '…' : 'Reload')
          .fontSize(11)
          .fontColor(this.p().foreground)
          .backgroundColor(this.p().secondary)
          .height(26)
          .borderRadius(13)
          .padding({ left: 8, right: 8 })
          .enabled(!this.busy && !this.screenBusy && !this.gitBusy)
          .onClick(() => {
            this.load();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 16, right: 16, top: 4, bottom: 4 })

      if (this.mode === 'files') {
        Scroll() {
          Column() {
            if (this.note.length > 0) {
              Text(this.note)
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .width('100%')
                .padding(12)
            }
            ForEach(this.rows, (row: FileRow) => {
              Row() {
                Text(row.dir ? '▸' : '·')
                  .fontSize(13)
                  .fontColor(row.dir ? this.p().statusWaiting : this.p().mutedForeground)
                  .width(22)
                Text(row.name)
                  .fontSize(13)
                  .fontColor(this.p().foreground)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                if (!row.dir && row.size > 0) {
                  Text(String(row.size))
                    .fontSize(11)
                    .fontColor(this.p().mutedForeground)
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .borderRadius(10)
              .margin({ bottom: 2 })
              .backgroundColor(this.p().card)
              .onClick(() => {
                this.open(row);
              })
            }, (row: FileRow) => row.path + ':' + String(row.size))
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 16 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
      } else if (this.mode === 'changed-files') {
        Scroll() {
          Column() {
            if (this.changeRows.length === 0) {
              Text('Files the agent writes or edits in this chat will show up here.')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .width('100%')
                .padding(16)
            }
            ForEach(this.changeRows, (row: ChangeRow) => {
              Row() {
                Text(row.path)
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                if (row.added > 0) {
                  Text('+' + String(row.added))
                    .fontSize(11)
                    .fontColor(this.p().statusDone)
                    .margin({ left: 6 })
                }
                if (row.removed > 0) {
                  Text('−' + String(row.removed))
                    .fontSize(11)
                    .fontColor(this.p().destructive)
                    .margin({ left: 4 })
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 9, bottom: 9 })
              .backgroundColor(this.p().card)
              .borderRadius(10)
              .margin({ bottom: 2, left: 12, right: 12 })
              .onClick(() => {
                this.diffOpen = row.path;
                this.diffIsChange = true;
                this.diffChange = row;
                this.diffText = '';
              })
            }, (row: ChangeRow) => row.path + ':' + String(row.added) + ':' + String(row.removed))
          }
          .width('100%')
          .padding({ top: 4, bottom: 16 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
      } else if (this.mode === 'outputs') {
        Scroll() {
          Column() {
            if (this.changeRows.length === 0) {
              Text('Files the agent produces will show up here.')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .width('100%')
                .padding(16)
            }
            ForEach(this.changeRows, (row: ChangeRow) => {
              Row() {
                Text(row.path)
                  .fontSize(12)
                  .fontColor(this.p().foreground)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text('View')
                  .fontSize(11)
                  .fontColor(this.p().primary)
                  .padding({ left: 8, right: 8 })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 9, bottom: 9 })
              .backgroundColor(this.p().card)
              .borderRadius(10)
              .margin({ bottom: 2, left: 12, right: 12 })
              .onClick(() => {
                this.openOutput(row);
              })
            }, (row: ChangeRow) => row.path + ':out:' + String(row.added))
          }
          .width('100%')
          .padding({ top: 4, bottom: 16 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
      } else if (this.mode === 'changes') {
        Column() {
          if (this.gitAhead() > 0) {
            Row() {
              Text(String(this.gitAhead()) + ' ahead of ' + (this.git === null ? 'the remote' : (this.git!.str('upstream') ?? 'the remote')))
                .fontSize(12)
                .fontColor(this.p().statusWaiting)
                .layoutWeight(1)
              Button('Push')
                .fontSize(11)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .height(26)
                .borderRadius(13)
                .padding({ left: 10, right: 10 })
                .enabled(!this.gitBusy)
                .onClick(() => {
                  this.gitSync(true);
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 4 })
          }
          if (this.gitBehind() > 0) {
            Row() {
              Text(String(this.gitBehind()) + ' behind — pull to update')
                .fontSize(12)
                .fontColor(this.p().statusWaiting)
                .layoutWeight(1)
              Button('Pull')
                .fontSize(11)
                .fontColor(this.p().foreground)
                .backgroundColor(this.p().secondary)
                .height(26)
                .borderRadius(13)
                .padding({ left: 10, right: 10 })
                .enabled(!this.gitBusy)
                .onClick(() => {
                  this.gitSync(false);
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 4 })
          }
          Scroll() {
          Column() {
            if (this.gitNote.length > 0) {
              Text(this.gitNote)
                .fontSize(12)
                .fontColor(this.p().destructive)
                .width('100%')
                .padding(12)
            }
            if (this.git !== null && this.git!.isObj()) {
              Row() {
                Text(this.branchLine())
                  .fontSize(12)
                  .fontColor(this.p().mutedForeground)
                if ((this.git!.num('behind') ?? 0) > 0) {
                  Text('↓' + String(this.git!.num('behind') ?? 0))
                    .fontSize(12)
                    .fontColor(this.p().mutedForeground)
                    .margin({ left: 6 })
                }
                Column()
                  .layoutWeight(1)
                if (this.gitRows.length > 0) {
                  Button('Unstage all')
                    .fontSize(11)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .height(24)
                    .borderRadius(12)
                    .padding({ left: 8, right: 8 })
                    .onClick(() => {
                      this.stageAll(false);
                    })
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, bottom: 6 })
              ForEach(this.gitRows, (row: GitRow) => {
                Row() {
                  Text(row.letter)
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.gitLetterColor(row.letter))
                    .width(22)
                  Text(row.path)
                    .fontSize(12)
                    .fontColor(this.p().foreground)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  Button(row.staged ? '−' : '+')
                    .fontSize(14)
                    .fontColor(this.p().foreground)
                    .backgroundColor(this.p().secondary)
                    .width(28)
                    .height(26)
                    .borderRadius(13)
                    .onClick(() => {
                      this.setStaged([row.path], !row.staged);
                    })
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 7, bottom: 7 })
                .backgroundColor(this.p().card)
                .borderRadius(8)
                .margin({ bottom: 2, left: 12, right: 12 })
                .onClick(() => {
                  this.openDiff(row);
                })
              }, (row: GitRow) => (row.staged ? 's:' : 'u:') + row.path + ':' + row.letter)
              if (this.gitRows.length > 0) {
                Row({ space: 8 }) {
                  TextInput({ text: this.commitMsg, placeholder: 'Commit message…' })
                    .layoutWeight(1)
                    .height(36)
                    .fontSize(13)
                    .fontColor(this.p().foreground)
                    .placeholderColor(this.p().mutedForeground)
                    .backgroundColor(this.p().composer)
                    .borderRadius(10)
                    .onChange((value: string) => {
                      this.commitMsg = value;
                    })
                  Button(this.gitBusy ? '…' : 'Commit')
                    .fontSize(12)
                    .fontColor(this.commitMsg.trim().length > 0 && !this.gitBusy ?
                      this.p().primaryForeground : this.p().mutedForeground)
                    .backgroundColor(this.commitMsg.trim().length > 0 && !this.gitBusy ?
                      this.p().primary : this.p().secondary)
                    .height(36)
                    .borderRadius(10)
                    .padding({ left: 12, right: 12 })
                    .enabled(this.commitMsg.trim().length > 0 && !this.gitBusy)
                    .onClick(() => {
                      this.commit();
                    })
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 6, bottom: 16 })
              }
            } else if (this.gitNote.length === 0) {
              Text(this.gitBusy ? 'Reading the folder’s git…' : 'No changes here.')
                .fontSize(12)
                .fontColor(this.p().mutedForeground)
                .width('100%')
                .padding(16)
            }
          }
          .width('100%')
          .padding({ top: 4, bottom: 16 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        }
        .width('100%')
        .layoutWeight(1)
      } else {
        Column() {
          Scroll() {
            Text(this.screenText.length > 0 ? this.screenText :
              (this.screenBusy ? 'Reading the screen…' : 'The screen shows nothing yet.'))
              .fontSize(11)
              .fontColor(this.p().foreground)
              .width('100%')
              .padding(16)
              .textAlign(TextAlign.Start)
          }
          .layoutWeight(1)
          .scrollBar(BarState.Auto)
          .align(Alignment.Top)

          Row({ space: 6 }) {
            Button('Esc')
              .fontSize(11)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(28)
              .padding({ left: 8, right: 8 })
              .onClick(() => {
                this.sendTermKeys(['esc']);
              })
            Button('^C')
              .fontSize(11)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(28)
              .padding({ left: 8, right: 8 })
              .onClick(() => {
                this.sendTermKeys(['ctrl+c']);
              })
            Button('↑')
              .fontSize(11)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(28)
              .padding({ left: 8, right: 8 })
              .onClick(() => {
                this.sendTermKeys(['up']);
              })
            Button('Enter')
              .fontSize(11)
              .fontColor(this.p().foreground)
              .backgroundColor(this.p().secondary)
              .height(28)
              .padding({ left: 8, right: 8 })
              .onClick(() => {
                this.sendTermKeys(['enter']);
              })
            TextInput({ text: this.termInput, placeholder: 'Type on the screen…' })
              .layoutWeight(1)
              .height(32)
              .fontSize(12)
              .fontColor(this.p().foreground)
              .placeholderColor(this.p().mutedForeground)
              .backgroundColor(this.p().composer)
              .borderRadius(10)
              .onChange((value: string) => {
                this.termInput = value;
              })
              .onSubmit(() => {
                this.sendTermText(this.termInput);
              })
            Button(this.screenBusy ? '…' : 'Send')
              .fontSize(11)
              .fontColor(this.termInput.trim().length > 0 ? this.p().primaryForeground : this.p().mutedForeground)
              .backgroundColor(this.termInput.trim().length > 0 ? this.p().primary : this.p().secondary)
              .height(32)
              .padding({ left: 10, right: 10 })
              .enabled(this.termInput.trim().length > 0)
              .onClick(() => {
                this.sendTermText(this.termInput);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: 12, right: 12, bottom: 8 })
        }
        .width('100%')
        .layoutWeight(1)
      }

      // The file viewer, over the list.
      if (this.fileOpen.length > 0) {
        Column() {
          Row() {
            Text(this.fileOpen)
              .fontSize(12)
              .fontColor(this.p().foreground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text('×')
              .fontSize(14)
              .fontColor(this.p().mutedForeground)
              .padding(6)
              .onClick(() => {
                this.fileOpen = '';
                this.fileContent = '';
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: 16, right: 8, top: 10, bottom: 6 })
          if (this.fileTruncated) {
            Text('Only the start of the file is shown.')
              .fontSize(11)
              .fontColor(this.p().mutedForeground)
              .width('100%')
              .padding({ left: 16, bottom: 4 })
          }
          Scroll() {
            Text(this.fileContent)
              .fontSize(11)
              .fontColor(this.p().foreground)
              .width('100%')
              .padding(16)
              .textAlign(TextAlign.Start)
          }
          .layoutWeight(1)
          .scrollBar(BarState.Auto)
          .align(Alignment.Top)
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.p().background)
      }

      // The diff viewer, over everything.
      if (this.diffOpen.length > 0) {
        Column() {
          Row() {
            Text((this.diffStaged ? 'staged · ' : '') + this.diffOpen)
              .fontSize(12)
              .fontColor(this.p().foreground)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (!this.diffStaged && !this.diffIsChange) {
              Text('Discard')
                .fontSize(11)
                .fontColor(this.p().destructive)
                .padding({ left: 6, right: 6 })
                .onClick(() => {
                  this.discardDiff();
                })
            }
            Text('×')
              .fontSize(14)
              .fontColor(this.p().mutedForeground)
              .padding(6)
              .onClick(() => {
                this.diffOpen = '';
                this.diffText = '';
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: 16, right: 8, top: 10, bottom: 6 })
          Scroll() {
            Text() {
              ForEach(this.diffSpans(), (spec: SpanSpec) => {
                Span(spec.text + '\n')
                  .fontColor(this.spanColor(spec.kind))
              }, (spec: SpanSpec) => spec.kind + ':' + spec.text)
            }
              .fontSize(11)
              .width('100%')
              .padding(16)
              .textAlign(TextAlign.Start)
          }
          .layoutWeight(1)
          .scrollBar(BarState.Auto)
          .align(Alignment.Top)
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.p().background)
      }
    }
    .width('100%')
    .height('100%')
  }
}
