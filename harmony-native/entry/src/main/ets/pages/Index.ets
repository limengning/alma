import { AppModel } from '../core/AppModel';
import { AgentPaneView } from '../ui/AgentPaneView';
import { AgentsHomeView } from '../ui/AgentsHomeView';
import { BoardsView } from '../ui/BoardsView';
import { BrowserLiveView } from '../ui/BrowserLiveView';
import { ChatView } from '../ui/ChatView';
import { AnnotateResult, ImageAnnotateView, imageEditInstruction } from '../ui/ImageAnnotateView';
import { ImageViewer } from '../ui/ImageViewer';
import { InAppBrowser } from '../ui/InAppBrowser';
import { LegionHomeView } from '../ui/LegionView';
import { MermaidViewer } from '../ui/Mermaid';
import { OutgoingFile } from '../core/Models';
import { PairingView } from '../ui/PairingView';
import { SettingsView } from '../ui/SettingsView';
import { TableViewer } from '../ui/TableViewer';
import { Palette, Theme } from '../ui/Theme';
import { ThreadsView } from '../ui/ThreadsView';

@Entry
@Component
struct Index {
  private app: AppModel = AppModel.shared();
  private listener: () => void = () => {};
  @State tick: number = 0;

  aboutToAppear(): void {
    this.listener = () => {
      this.tick = this.app.tick;
    };
    this.app.addListener('index', this.listener);
  }

  aboutToDisappear(): void {
    this.app.removeListener('index');
  }

  private darkMode(): boolean {
    return this.tick >= 0 ? this.app.darkTheme() : false;
  }

  private p(): Palette {
    return Theme.palette(this.darkMode());
  }

  private viewName(): string {
    if (this.tick < 0) {
      return '';
    }
    if (this.app.pairing === null) {
      return 'pairing';
    }
    if (this.app.settingsOpen) {
      return 'settings';
    }
    if (this.app.agentPaneId !== null) {
      return 'agent-pane';
    }
    if (this.app.boardsOpen) {
      return 'boards';
    }
    if (this.app.legionOpen) {
      return 'legion';
    }
    if (this.app.agentsOpen) {
      return 'agents';
    }
    if (this.app.openThreadId !== null) {
      return 'chat';
    }
    return 'threads';
  }

  private lightboxUrl(): string {
    if (this.tick < 0) {
      return '';
    }
    return this.app.lightboxUrl ?? '';
  }

  private tableMarkdown(): string {
    if (this.tick < 0) {
      return '';
    }
    return this.app.tableMarkdown ?? '';
  }

  private browserUrl(): string {
    if (this.tick < 0) {
      return '';
    }
    return this.app.browserUrl ?? '';
  }

  private annotateUrl(): string {
    if (this.tick < 0) {
      return '';
    }
    return this.app.annotateUrl ?? '';
  }

  private browserLiveThread(): string {
    if (this.tick < 0) {
      return '';
    }
    return this.app.browserLiveThreadId ?? '';
  }

  private sendAnnotated(result: AnnotateResult): void {
    const m = this.app.currentThreadModel();
    this.app.closeAnnotate();
    if (m === null) {
      return;
    }
    const files: OutgoingFile[] = [new OutgoingFile(result.mediaType, result.dataURL, result.filename())];
    m.send(imageEditInstruction(result.marks, result.note), files).catch((e: Error) => {
    });
  }

  private mermaidCode(): string {
    if (this.tick < 0) {
      return '';
    }
    return this.app.mermaidCode ?? '';
  }

  onBackPress(): boolean {
    if (this.browserUrl().length > 0) {
      this.app.closeBrowser();
      return true;
    }
    if (this.annotateUrl().length > 0) {
      this.app.closeAnnotate();
      return true;
    }
    if (this.browserLiveThread().length > 0) {
      this.app.closeBrowserLive();
      return true;
    }
    if (this.tableMarkdown().length > 0) {
      this.app.closeTable();
      return true;
    }
    if (this.mermaidCode().length > 0) {
      this.app.closeMermaid();
      return true;
    }
    if (this.app.lightboxUrl !== null) {
      this.app.closeLightbox();
      return true;
    }
    if (this.tick < 0) {
      return false;
    }
    if (this.app.settingsOpen) {
      this.app.closeSettings();
      return true;
    }
    if (this.app.agentPaneId !== null) {
      this.app.closeAgentPane();
      return true;
    }
    if (this.app.agentsOpen) {
      this.app.closeAgents();
      return true;
    }
    if (this.app.boardsOpen) {
      this.app.closeBoards();
      return true;
    }
    if (this.app.legionOpen) {
      this.app.closeLegion();
      return true;
    }
    if (this.app.archivedOpen) {
      this.app.closeArchived();
      return true;
    }
    if (this.app.openThreadId !== null) {
      this.app.closeThread();
      return true;
    }
    return false;
  }

  build() {
    Stack() {
      if (this.viewName() === 'pairing') {
        PairingView()
      } else if (this.viewName() === 'agent-pane') {
        AgentPaneView({ paneId: this.app.agentPaneId ?? '' })
      } else if (this.viewName() === 'agents') {
        AgentsHomeView()
      } else if (this.viewName() === 'boards') {
        BoardsView()
      } else if (this.viewName() === 'legion') {
        LegionHomeView()
      } else if (this.viewName() === 'settings') {
        SettingsView()
      } else if (this.viewName() === 'chat') {
        ChatView()
      } else if (this.viewName() === 'threads') {
        ThreadsView()
      }
      if (this.lightboxUrl().length > 0) {
        ImageViewer({ url: this.lightboxUrl() })
          .zIndex(10)
      }
      if (this.tableMarkdown().length > 0) {
        TableViewer({ markdown: this.tableMarkdown(), dark: this.darkMode() })
          .zIndex(11)
      }
      if (this.browserUrl().length > 0) {
        InAppBrowser({ url: this.browserUrl(), dark: this.darkMode() })
          .zIndex(12)
      }
      if (this.mermaidCode().length > 0) {
        MermaidViewer({ code: this.mermaidCode(), dark: this.darkMode() })
          .zIndex(13)
      }
      if (this.annotateUrl().length > 0) {
        ImageAnnotateView({ url: this.annotateUrl(), onApplied: (r: AnnotateResult) => {
          this.sendAnnotated(r);
        } })
          .zIndex(14)
      }
      if (this.browserLiveThread().length > 0) {
        BrowserLiveView({ threadId: this.browserLiveThread(), onClosed: () => {
          this.app.closeBrowserLive();
        } })
          .zIndex(15)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.p().background)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }
}
