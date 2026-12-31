import { AppModel } from '../core/AppModel';
import { J } from '../core/Json';
import { Palette, Theme } from './Theme';

class FileRow {
  name: string = '';
  path: string = '';
  dir: boolean = false;
  size: number = 0;
}

/** The pane's dock: its folder's files, and its screen as text. */
@Component
export struct AgentDockView {
  @Prop paneId: string = '';
  @Prop @Watch('onModeChanged') mode: string = 'files';
  private app: AppModel = AppModel.shared();
  @State tick: number = 0;
  @State dir: string = '';
  @State root: string = '';
  @State rows: FileRow[] = [];
  @State busy: boolean = false;
  @State note: string = '';
  @State fileOpen: string = '';
  @State fileContent: string = '';
  @State fileTruncated: boolean = false;
  @State fileBusy: boolean = false;
  @State screenText: string = '';
  @State screenBusy: boolean = false;

  aboutToAppear(): void {
    this.tick = this.app.tick;
    this.load();
  }

  onModeChanged(): void {
    this.load();
  }

  private p(): Palette {
    return Theme.palette(this.tick >= 0 && this.app.darkTheme());
  }

  private agents() {
    return this.tick >= 0 ? this.app.agents : null;
  }

  /** Opens a file path in the viewer, relative to the pane's folder. */
  private load(): void {
    if (this.mode === 'files') {
      this.loadFiles();
    } else {
      this.loadScreen();
    }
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

  build() {
    Column() {
      Row() {
        Text(this.mode === 'files' ? this.crumb() : 'Screen')
          .fontSize(12)
          .fontColor(this.p().mutedForeground)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.mode === 'files' && this.dir.length > 0) {
          Button('▲')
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
        Button(this.busy || this.screenBusy || this.fileBusy ? '…' : 'Reload')
          .fontSize(13)
          .fontColor(this.p().foreground)
          .backgroundColor(this.p().secondary)
          .height(26)
          .borderRadius(13)
          .padding({ left: 10, right: 10 })
          .enabled(!this.busy && !this.screenBusy)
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
      } else {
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
    }
    .width('100%')
    .height('100%')
  }
}
