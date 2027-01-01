import { image } from '@kit.ImageKit';
import { AppModel } from './AppModel';
import { SocketChannel, SocketMessage } from './RelayTunnel';
import { J } from './Json';
import { base64UrlDecode } from './Bytes';

// The Mac's sidebar browser, live over a socket (port of
// artifacts/BrowserLiveModel.kt, the JPEG path): the computer pushes
// still frames of the page while the agent works in it, so the result is
// in front of the user without opening the workspace. The phone's answer
// travels the same wire: taps, scrolls, typing, navigating. No WebRTC
// here — the JPEG stills carry the page, as they do until the desktop's
// own video is up.

export class BrowserTabInfo {
  id: string = '';
  url: string = '';
  title: string = '';
  loading: boolean = false;

  static from(json: J): BrowserTabInfo | null {
    const id = json.str('id');
    if (id === null) {
      return null;
    }
    const t = new BrowserTabInfo();
    t.id = id;
    t.url = json.str('url') ?? '';
    t.title = json.str('title') ?? '';
    t.loading = json.bool('loading') === true;
    return t;
  }
}

export class BrowserLive {
  private static instance: BrowserLive | null = null;

  static shared(): BrowserLive {
    if (BrowserLive.instance === null) {
      BrowserLive.instance = new BrowserLive();
    }
    return BrowserLive.instance;
  }

  connected: boolean = false;
  /** The computer has a browser tab bound for this thread's workspace. */
  bound: boolean = false;
  url: string = '';
  title: string = '';
  loading: boolean = false;
  lastError: string = '';
  /** CSS-pixel size of the page viewport the frame covers. */
  frameW: number = 0;
  frameH: number = 0;
  frame: image.PixelMap | null = null;
  tabs: BrowserTabInfo[] = [];
  activeTabId: string = '';
  private app: AppModel = AppModel.shared();
  private listeners: Map<string, () => void> = new Map<string, () => void>();
  private runId: number = 0;
  private socket: SocketChannel | null = null;
  private threadId: string = '';
  private pendingBytes: Uint8Array | null = null;
  private decoding: boolean = false;
  private frameEpoch: number = 0;
  private lastSeq: number = 0;

  addListener(id: string, fn: () => void): void {
    this.listeners.set(id, fn);
  }

  removeListener(id: string): void {
    this.listeners.delete(id);
  }

  notify(): void {
    this.listeners.forEach((fn: () => void) => {
      fn();
    });
  }

  /** Views showing the page: open the socket for this thread. */
  retain(threadId: string): void {
    if (this.threadId === threadId && this.runId > 0) {
      return;
    }
    this.disconnect();
    this.threadId = threadId;
    this.reset();
    this.run(this.runId);
  }

  /** The view stopped showing the page. */
  release(): void {
    this.disconnect();
  }

  private reset(): void {
    this.connected = false;
    this.bound = false;
    this.url = '';
    this.title = '';
    this.loading = false;
    this.lastError = '';
    this.frameW = 0;
    this.frameH = 0;
    this.dropFrame();
    this.tabs = [];
    this.activeTabId = '';
  }

  private dropFrame(): void {
    const pm = this.frame;
    this.frame = null;
    if (pm !== null) {
      pm.release().catch((e: Error) => {
      });
    }
    this.pendingBytes = null;
  }

  disconnect(): void {
    this.runId++;
    const s = this.socket;
    this.socket = null;
    if (s !== null) {
      s.close().catch((e: Error) => {
      });
    }
    this.threadId = '';
  }

  private async run(id: number): Promise<void> {
    let delay = 1;
    while (this.runId === id) {
      const backend = this.app.backend;
      if (backend === null || this.threadId.length === 0) {
        return;
      }
      let openedAt = 0;
      try {
        const s = await backend.socket('/ws/iab/' + this.threadId);
        if (this.runId !== id) {
          try {
            await s.close();
          } catch (e) {
          }
          return;
        }
        this.socket = s;
        this.connected = true;
        this.lastError = '';
        this.notify();
        openedAt = Date.now();
        while (this.runId === id) {
          const m = await s.next();
          if (m.kind === SocketMessage.TEXT) {
            const json = J.parse(m.text);
            if (json !== null) {
              this.handle(json, s);
            }
          } else if (m.kind === SocketMessage.CLOSED) {
            break;
          }
        }
      } catch (e) {
        this.connected = false;
        this.bound = false;
        this.notify();
      }
      if (this.runId !== id) {
        return;
      }
      this.connected = false;
      this.notify();
      if (openedAt > 0 && Date.now() - openedAt >= 20000) {
        delay = 0;
      }
      if (delay > 0) {
        await BrowserLive.wait(delay * 1000);
      }
      delay = delay === 0 ? 1 : Math.min(delay * 2, 8);
    }
  }

  private static wait(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(resolve, ms);
    });
  }

  private handle(json: J, s: SocketChannel): void {
    const type = json.str('type') ?? '';
    if (type === 'status') {
      const wasBound = this.bound;
      this.bound = json.bool('bound') === true;
      this.url = json.str('url') ?? this.url;
      this.title = json.str('title') ?? this.title;
      this.loading = json.bool('loading') === true;
      this.lastError = json.str('error') ?? '';
      if (!this.bound) {
        this.frameEpoch++;
        this.dropFrame();
        this.frameW = 0;
        this.frameH = 0;
      } else if (!wasBound) {
        this.frameEpoch++;
        this.dropFrame();
      }
      this.notify();
    } else if (type === 'page') {
      this.url = json.str('url') ?? this.url;
      this.title = json.str('title') ?? this.title;
      this.loading = json.bool('loading') === true;
      this.notify();
    } else if (type === 'frame') {
      const b64 = json.str('data');
      if (b64 === null) {
        return;
      }
      const seq = json.num('seq') ?? 0;
      if (seq > 0 && seq > this.lastSeq) {
        this.lastSeq = seq;
        const ack = new Map<string, J>();
        ack.set('type', J.vStr('frame_ack'));
        ack.set('seq', J.vNum(seq));
        s.send(J.vObj(ack).text()).catch((e: Error) => {
        });
      }
      const bytes = base64UrlDecode(b64);
      if (bytes === null || this.runId === 0) {
        return;
      }
      if (!this.bound) {
        this.bound = true;
      }
      // Keep only the newest frame; decoding one at a time.
      this.pendingBytes = bytes;
      this.decodePending();
    } else if (type === 'viewport') {
      const w = json.num('width') ?? 0;
      const h = json.num('height') ?? 0;
      if (w > 0 && h > 0 && (w !== this.frameW || h !== this.frameH)) {
        this.frameW = w;
        this.frameH = h;
        this.notify();
      }
    } else if (type === 'tabs') {
      const arr = json.arr('tabs');
      const out: BrowserTabInfo[] = [];
      if (arr !== null) {
        for (const it of arr) {
          const t = BrowserTabInfo.from(it);
          if (t !== null) {
            out.push(t);
          }
        }
      }
      this.tabs = out;
      const previous = this.activeTabId;
      this.activeTabId = json.str('activeId') ?? '';
      const t = this.activeTab();
      if (this.activeTabId !== previous && t !== null) {
        this.url = t.url;
        this.title = t.title;
        this.loading = t.loading;
      }
      this.notify();
    } else if (type === 'error') {
      this.lastError = json.str('message') ?? '';
      this.notify();
    }
  }

  private async decodePending(): Promise<void> {
    if (this.decoding) {
      return;
    }
    this.decoding = true;
    try {
      while (this.pendingBytes !== null && this.runId > 0) {
        const bytes = this.pendingBytes;
        this.pendingBytes = null;
        const epoch = this.frameEpoch;
        let src: image.ImageSource | null = null;
        try {
          const copy = new ArrayBuffer(bytes.byteLength);
          new Uint8Array(copy).set(bytes);
          src = image.createImageSource(copy);
          const pm = await src.createPixelMap();
          if (this.runId > 0 && epoch === this.frameEpoch) {
            const old = this.frame;
            this.frame = pm;
            if (old !== null) {
              old.release().catch((e: Error) => {
              });
            }
            this.notify();
          } else {
            pm.release().catch((e: Error) => {
            });
          }
        } catch (e) {
        } finally {
          if (src !== null) {
            await src.release().catch((e: Error) => {
            });
          }
        }
      }
    } finally {
      this.decoding = false;
    }
  }

  activeTab(): BrowserTabInfo | null {
    for (const t of this.tabs) {
      if (t.id === this.activeTabId) {
        return t;
      }
    }
    return null;
  }

  private send(json: Map<string, J>): void {
    const s = this.socket;
    if (s === null) {
      return;
    }
    s.send(J.vObj(json).text()).catch((e: Error) => {
    });
  }

  navigate(address: string): void {
    const a = address.trim();
    if (a.length === 0) {
      return;
    }
    this.lastError = '';
    this.loading = true;
    const m = new Map<string, J>();
    m.set('type', J.vStr('navigate'));
    m.set('url', J.vStr(a));
    this.send(m);
    this.notify();
  }

  tap(x: number, y: number): void {
    const m = new Map<string, J>();
    m.set('type', J.vStr('tap'));
    m.set('x', J.vNum(Math.round(x)));
    m.set('y', J.vNum(Math.round(y)));
    this.send(m);
  }

  doubleTap(x: number, y: number): void {
    const m = new Map<string, J>();
    m.set('type', J.vStr('double_tap'));
    m.set('x', J.vNum(Math.round(x)));
    m.set('y', J.vNum(Math.round(y)));
    this.send(m);
  }

  /** A finger dragging the page by (dx, dy) CSS px scrolls it the other way. */
  scroll(x: number, y: number, dx: number, dy: number): void {
    const m = new Map<string, J>();
    m.set('type', J.vStr('scroll'));
    m.set('x', J.vNum(Math.round(x)));
    m.set('y', J.vNum(Math.round(y)));
    m.set('dx', J.vNum(Math.round(dx)));
    m.set('dy', J.vNum(Math.round(dy)));
    this.send(m);
  }

  type(text: string): void {
    if (text.length === 0) {
      return;
    }
    const m = new Map<string, J>();
    m.set('type', J.vStr('text'));
    m.set('text', J.vStr(text));
    this.send(m);
  }

  key(name: string): void {
    const m = new Map<string, J>();
    m.set('type', J.vStr('key'));
    m.set('key', J.vStr(name));
    this.send(m);
  }
}
