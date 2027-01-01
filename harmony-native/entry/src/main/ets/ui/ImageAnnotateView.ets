import { image } from '@kit.ImageKit';
import { AppModel } from '../core/AppModel';
import { RemoteImages, RemoteLoadResult } from '../core/RemoteImages';
import { base64Encode } from '../core/Bytes';
import { J } from '../core/Json';
import { Palette, Theme } from './Theme';

// Mark up an image and hand it to the AI to edit: the phone's take on the
// desktop's Annotate & Edit (port of chat/ImageAnnotateView.kt). Draw on
// the spots to change (a box, a circle, an arrow or a free stroke); each
// mark gets a number and a note saying what to do there; an optional
// overall note covers the rest. Apply flattens the marks and numbers onto
// the image at full resolution and hands the picture back with the notes,
// so the model can match "②" to the spot.
//
// Coordinates are normalized to [0, 1] of the image, the way the desktop
// annotator keeps them, so the same marks draw crisply at the fitted size
// on screen and at the image's own size on export.

export class AnnotateMark {
  index: number = 0;
  colorHex: string = '#ef4444';
  label: string = '';

  constructor(index: number, colorHex: string, label: string) {
    this.index = index;
    this.colorHex = colorHex;
    this.label = label;
  }
}

export class AnnotateResult {
  /** The flattened image as a data: URL. */
  dataURL: string = '';
  mediaType: string = 'image/jpeg';
  marks: AnnotateMark[] = [];
  note: string = '';

  filename(): string {
    return this.mediaType === 'image/png' ? 'annotated-edit.png' : 'annotated-edit.jpg';
  }
}

export class AnnotateRegion {
  id: string = '';
  index: number = 0;
  /** box | circle | arrow | draw */
  tool: string = 'box';
  aX: number = 0;
  aY: number = 0;
  bX: number = 0;
  bY: number = 0;
  /** x,y pairs (normalized) for the draw tool. */
  points: number[] = [];
  colorHex: string = '#ef4444';
  label: string = '';

  constructor(id: string, index: number, tool: string, colorHex: string) {
    this.id = id;
    this.index = index;
    this.tool = tool;
    this.colorHex = colorHex;
  }
}

export class ImageAnnotation {
  /** The desktop's palette, in the same order. */
  static readonly colors: string[] = ['#ef4444', '#f59e0b', '#84cc16', '#06b6d4', '#d946ef', '#ffffff'];
  /** Longest side of the exported image, like the desktop's canvas cap. */
  static readonly maxExportSide: number = 2200;
  static readonly jpegQuality: number = 0.88;

  static boundsLeft(r: AnnotateRegion): number {
    if (r.tool === 'draw') {
      let l = 1;
      for (let i = 0; i + 1 < r.points.length; i += 2) {
        if (r.points[i] < l) {
          l = r.points[i];
        }
      }
      return r.points.length >= 2 ? l : 0;
    }
    return Math.min(r.aX, r.bX);
  }

  static boundsTop(r: AnnotateRegion): number {
    if (r.tool === 'draw') {
      let t = 1;
      for (let i = 1; i < r.points.length; i += 2) {
        if (r.points[i] < t) {
          t = r.points[i];
        }
      }
      return r.points.length >= 2 ? t : 0;
    }
    return Math.min(r.aY, r.bY);
  }

  static boundsRight(r: AnnotateRegion): number {
    if (r.tool === 'draw') {
      let ri = 0;
      for (let i = 0; i + 1 < r.points.length; i += 2) {
        if (r.points[i] > ri) {
          ri = r.points[i];
        }
      }
      return r.points.length >= 2 ? ri : 0;
    }
    return Math.max(r.aX, r.bX);
  }

  static boundsBottom(r: AnnotateRegion): number {
    if (r.tool === 'draw') {
      let b = 0;
      for (let i = 1; i < r.points.length; i += 2) {
        if (r.points[i] > b) {
          b = r.points[i];
        }
      }
      return r.points.length >= 2 ? b : 0;
    }
    return Math.max(r.aY, r.bY);
  }

  /** Where the number sits: the first point of a stroke, the tail of an
   *  arrow, the top-left corner of a box or circle. */
  static badgeAnchorX(r: AnnotateRegion): number {
    if (r.tool === 'draw') {
      return r.points.length >= 2 ? r.points[0] : 0;
    }
    if (r.tool === 'arrow') {
      return r.aX;
    }
    return ImageAnnotation.boundsLeft(r);
  }

  static badgeAnchorY(r: AnnotateRegion): number {
    if (r.tool === 'draw') {
      return r.points.length >= 2 ? r.points[1] : 0;
    }
    if (r.tool === 'arrow') {
      return r.aY;
    }
    return ImageAnnotation.boundsTop(r);
  }

  static tiny(r: AnnotateRegion): boolean {
    const w = ImageAnnotation.boundsRight(r) - ImageAnnotation.boundsLeft(r);
    const h = ImageAnnotation.boundsBottom(r) - ImageAnnotation.boundsTop(r);
    if (r.tool === 'draw') {
      return r.points.length < 4 || (w < 0.01 && h < 0.01);
    }
    return w < 0.01 && h < 0.01;
  }

  static contains(r: AnnotateRegion, x: number, y: number, pad: number): boolean {
    return x >= ImageAnnotation.boundsLeft(r) - pad && x <= ImageAnnotation.boundsRight(r) + pad &&
      y >= ImageAnnotation.boundsTop(r) - pad && y <= ImageAnnotation.boundsBottom(r) + pad;
  }

  static lineWidth(w: number, h: number): number {
    return Math.max(2, Math.round(Math.min(w, h) * 0.006));
  }

  static badgeRadius(w: number, h: number): number {
    return Math.max(10, Math.round(Math.min(w, h) * 0.022));
  }
}

@Component
export struct ImageAnnotateView {
  @Prop url: string = '';
  onApplied: (result: AnnotateResult) => void = (_r: AnnotateResult) => {};
  onClosed: () => void = () => {};

  @State dark: boolean = true;
  @State pm: image.PixelMap | null = null;
  @State imgW: number = 0;
  @State imgH: number = 0;
  @State loading: boolean = true;
  @State failed: boolean = false;
  @State tool: string = 'box';
  @State colorHex: string = ImageAnnotation.colors[0];
  @State hasRegions: boolean = false;
  @State undoDepth: number = 0;
  @State redoDepth: number = 0;
  @State editingId: string = '';
  @State editingIndex: number = 0;
  @State labelDraft: string = '';
  @State note: string = '';
  @State applying: boolean = false;
  @State failure: string = '';
  @State stageW: number = 0;
  @State stageH: number = 0;
  @State canvasW: number = 0;
  @State canvasH: number = 0;
  private app: AppModel = AppModel.shared();
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private regions: AnnotateRegion[] = [];
  private undone: AnnotateRegion[] = [];
  private draft: AnnotateRegion | null = null;
  private drawing: boolean = false;
  private touchDownX: number = -1;
  private touchDownY: number = -1;
  private moved: boolean = false;
  private generation: number = 0;
  private loadedUrl: string = '';

  aboutToAppear(): void {
    this.startLoad();
  }

  aboutToDisappear(): void {
    this.generation++;
    const p = this.pm;
    this.pm = null;
    if (p !== null) {
      p.release().catch((e: Error) => {
      });
    }
  }

  private p(): Palette {
    return Theme.palette(this.dark);
  }

  private startLoad(): void {
    this.generation++;
    this.loadedUrl = this.url;
    this.loading = true;
    this.failed = false;
    const gen = this.generation;
    RemoteImages.loadAny(this.app.api, this.url, ImageAnnotation.maxExportSide).then((r: RemoteLoadResult) => {
      if (gen !== this.generation) {
        return;
      }
      if (r.kind === 'loaded') {
        this.pm = r.pixelMap;
        this.imgW = r.width;
        this.imgH = r.height;
        this.loading = false;
        this.fitCanvas();
      } else {
        this.loading = false;
        this.failed = true;
      }
    }).catch((e: Error) => {
      if (gen === this.generation) {
        this.loading = false;
        this.failed = true;
      }
    });
  }

  private fitCanvas(): void {
    if (this.imgW <= 0 || this.imgH <= 0 || this.stageW <= 0 || this.stageH <= 0) {
      return;
    }
    const ratio = Math.min(this.stageW / this.imgW, this.stageH / this.imgH);
    this.canvasW = Math.max(1, Math.floor(this.imgW * ratio));
    this.canvasH = Math.max(1, Math.floor(this.imgH * ratio));
    setTimeout(() => {
      this.redraw();
    }, 30);
  }

  // MARK: gestures (Touch events on the canvas overlay)

  private normalized(px: number, py: number): number[] {
    const x = Math.min(1, Math.max(0, px / Math.max(this.canvasW, 1)));
    const y = Math.min(1, Math.max(0, py / Math.max(this.canvasH, 1)));
    return [x, y];
  }

  private handleTouch(event: TouchEvent): void {
    if (this.applying) {
      return;
    }
    if (event.touches.length > 1) {
      // A second finger lands: drop the stroke, draw nothing.
      if (this.draft !== null) {
        this.draft = null;
        this.redraw();
      }
      this.drawing = false;
      return;
    }
    const t = event.touches[0];
    if (event.type === TouchType.Down && this.editingId.length > 0) {
      this.commitField();
      return;
    }
    if (event.type === TouchType.Down) {
      this.touchDownX = t.x;
      this.touchDownY = t.y;
      this.moved = false;
      this.drawing = true;
      const n = this.normalized(t.x, t.y);
      this.draft = new AnnotateRegion('draft', this.regions.length + 1, this.tool, this.colorHex);
      if (this.tool === 'draw') {
        this.draft.points.push(n[0], n[1]);
      } else {
        this.draft.aX = n[0];
        this.draft.aY = n[1];
        this.draft.bX = n[0];
        this.draft.bY = n[1];
      }
      this.redraw();
    } else if (event.type === TouchType.Move && this.drawing && this.draft !== null) {
      const dx = t.x - this.touchDownX;
      const dy = t.y - this.touchDownY;
      if (Math.abs(dx) > 3 || Math.abs(dy) > 3) {
        this.moved = true;
      }
      const n = this.normalized(t.x, t.y);
      if (this.draft.tool === 'draw') {
        this.draft.points.push(n[0], n[1]);
      } else {
        this.draft.bX = n[0];
        this.draft.bY = n[1];
      }
      this.redraw();
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (this.drawing && this.draft !== null) {
        this.finishDraft(t.x, t.y);
      }
      this.drawing = false;
    }
  }

  private finishDraft(px: number, py: number): void {
    const d = this.draft;
    this.draft = null;
    if (d === null) {
      return;
    }
    if (!this.moved && d.tool !== 'draw') {
      // A tap on an existing mark opens its note field.
      const n = this.normalized(px, py);
      const hit = this.hitRegion(n[0], n[1]);
      if (hit !== null) {
        this.beginEditing(hit);
        return;
      }
    }
    if (ImageAnnotation.tiny(d)) {
      this.redraw();
      return;
    }
    d.id = 'r' + String(Date.now()) + '-' + String(this.regions.length);
    this.regions.push(d);
    this.undone = [];
    this.hasRegions = true;
    this.undoDepth = this.regions.length;
    this.redoDepth = 0;
    this.beginEditing(d);
  }

  private hitRegion(x: number, y: number): AnnotateRegion | null {
    const pad = 0.02;
    for (let i = this.regions.length - 1; i >= 0; i--) {
      const r = this.regions[i];
      if (ImageAnnotation.contains(r, x, y, pad)) {
        return r;
      }
    }
    return null;
  }

  private beginEditing(r: AnnotateRegion): void {
    this.editingId = r.id;
    this.editingIndex = r.index;
    this.labelDraft = r.label;
  }

  private commitField(): void {
    if (this.editingId.length === 0) {
      return;
    }
    for (const r of this.regions) {
      if (r.id === this.editingId) {
        r.label = this.labelDraft.trim();
        break;
      }
    }
    this.editingId = '';
    this.editingIndex = 0;
    this.labelDraft = '';
  }

  private undo(): void {
    if (this.regions.length === 0) {
      return;
    }
    const last = this.regions.pop();
    if (last !== undefined) {
      this.undone.push(last);
    }
    this.undoDepth = this.regions.length;
    this.redoDepth = this.undone.length;
    this.hasRegions = this.regions.length > 0;
    this.redraw();
  }

  private redo(): void {
    if (this.undone.length === 0) {
      return;
    }
    const next = this.undone.pop();
    if (next !== undefined) {
      next.index = this.regions.length + 1;
      this.regions.push(next);
    }
    this.undoDepth = this.regions.length;
    this.redoDepth = this.undone.length;
    this.hasRegions = true;
    this.redraw();
  }

  private cancel(): void {
    this.commitField();
    this.onClosed();
  }

  // MARK: canvas painting (screen)

  private redraw(): void {
    const ctx = this.ctx;
    if (this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    for (const r of this.regions) {
      this.drawMark(ctx, r, r.index, r.colorHex, this.canvasW, this.canvasH);
    }
    if (this.draft !== null) {
      this.drawMark(ctx, this.draft, this.regions.length + 1, this.draft.colorHex, this.canvasW, this.canvasH);
    }
  }

  private drawMark(ctx: CanvasRenderer, r: AnnotateRegion, index: number, colorHex: string,
    w: number, h: number): void {
    ctx.save();
    ctx.lineWidth = ImageAnnotation.lineWidth(w, h);
    ctx.strokeStyle = colorHex;
    ctx.fillStyle = colorHex;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    const sx = w;
    const sy = h;
    if (r.tool === 'draw') {
      ctx.beginPath();
      for (let i = 0; i + 1 < r.points.length; i += 2) {
        const x = r.points[i] * sx;
        const y = r.points[i + 1] * sy;
        if (i === 0) {
          ctx.moveTo(x, y);
        } else {
          ctx.lineTo(x, y);
        }
      }
      ctx.stroke();
    } else if (r.tool === 'box') {
      ctx.beginPath();
      ctx.rect(ImageAnnotation.boundsLeft(r) * sx, ImageAnnotation.boundsTop(r) * sy,
        (ImageAnnotation.boundsRight(r) - ImageAnnotation.boundsLeft(r)) * sx,
        (ImageAnnotation.boundsBottom(r) - ImageAnnotation.boundsTop(r)) * sy);
      ctx.stroke();
    } else if (r.tool === 'circle') {
      ctx.beginPath();
      ctx.ellipse((ImageAnnotation.boundsLeft(r) + ImageAnnotation.boundsRight(r)) / 2 * sx,
        (ImageAnnotation.boundsTop(r) + ImageAnnotation.boundsBottom(r)) / 2 * sy,
        Math.max(1, (ImageAnnotation.boundsRight(r) - ImageAnnotation.boundsLeft(r)) / 2 * sx),
        Math.max(1, (ImageAnnotation.boundsBottom(r) - ImageAnnotation.boundsTop(r)) / 2 * sy),
        0, 0, Math.PI * 2);
      ctx.stroke();
    } else if (r.tool === 'arrow') {
      const ax = r.aX * sx;
      const ay = r.aY * sy;
      const bx = r.bX * sx;
      const by = r.bY * sy;
      ctx.beginPath();
      ctx.moveTo(ax, ay);
      ctx.lineTo(bx, by);
      ctx.stroke();
      const angle = Math.atan2(by - ay, bx - ax);
      const head = Math.max(ctx.lineWidth * 3.5, 10);
      ctx.beginPath();
      ctx.moveTo(bx, by);
      ctx.lineTo(bx - head * Math.cos(angle - Math.PI / 6), by - head * Math.sin(angle - Math.PI / 6));
      ctx.lineTo(bx - head * Math.cos(angle + Math.PI / 6), by - head * Math.sin(angle + Math.PI / 6));
      ctx.closePath();
      ctx.fill();
    }
    // The numbered badge.
    const radius = ImageAnnotation.badgeRadius(w, h);
    let bx = ImageAnnotation.badgeAnchorX(r) * sx;
    let by = ImageAnnotation.badgeAnchorY(r) * sy;
    bx = Math.min(Math.max(bx, radius), w - radius);
    by = Math.min(Math.max(by, radius), h - radius);
    ctx.beginPath();
    ctx.arc(bx, by, radius, 0, Math.PI * 2);
    ctx.fill();
    ctx.lineWidth = Math.max(2, radius * 0.12);
    ctx.strokeStyle = 'rgba(0,0,0,0.35)';
    ctx.beginPath();
    ctx.arc(bx, by, radius, 0, Math.PI * 2);
    ctx.stroke();
    ctx.fillStyle = isLightHex(colorHex) ? 'rgba(18,18,18,0.94)' : '#ffffff';
    ctx.font = 'bold ' + String(Math.round(radius * 1.25)) + 'px sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(String(index), bx, by + radius * 0.05);
    ctx.restore();
  }

  // MARK: export (flatten at the image's own size)

  private async hasTransparency(px: image.PixelMap): Promise<boolean> {
    try {
      const side = 64;
      const off = new OffscreenCanvas(side, side);
      const c = off.getContext('2d');
      c.clearRect(0, 0, side, side);
      c.drawImage(px, 0, 0, side, side);
      const small = c.getPixelMap(0, 0, side, side);
      const buf = new ArrayBuffer(side * side * 4);
      await small.readPixelsToBuffer(buf);
      const px8 = new Uint8Array(buf);
      for (let i = 3; i < px8.length; i += 4) {
        if (px8[i] < 250) {
          return true;
        }
      }
    } catch (e) {
    }
    return false;
  }

  private async flatten(regions: AnnotateRegion[]): Promise<AnnotateResult | null> {
    const px = this.pm;
    if (px === null || this.imgW <= 0 || this.imgH <= 0) {
      return null;
    }
    const k = Math.min(1, ImageAnnotation.maxExportSide / Math.max(this.imgW, this.imgH));
    const w = Math.max(1, Math.round(this.imgW * k));
    const h = Math.max(1, Math.round(this.imgH * k));
    const transparent = await this.hasTransparency(px);
    const off = new OffscreenCanvas(w, h);
    const ctx = off.getContext('2d');
    if (!transparent) {
      ctx.fillStyle = '#ffffff';
      ctx.fillRect(0, 0, w, h);
    }
    ctx.drawImage(px, 0, 0, w, h);
    for (const r of regions) {
      this.drawMark(ctx, r, r.index, r.colorHex, w, h);
    }
    const out = ctx.getPixelMap(0, 0, w, h);
    const packer = image.createImagePacker();
    const opts: image.PackingOption = transparent
      ? { format: 'image/png', quality: 100 }
      : { format: 'image/jpeg', quality: Math.round(ImageAnnotation.jpegQuality * 100) };
    return packer.packToData(out, opts).then((buf: ArrayBuffer): AnnotateResult => {
      const bytes = new Uint8Array(buf);
      const result = new AnnotateResult();
      result.dataURL = 'data:' + (transparent ? 'image/png' : 'image/jpeg') + ';base64,' + base64Encode(bytes);
      result.mediaType = transparent ? 'image/png' : 'image/jpeg';
      for (const r of regions) {
        const label = r.label.trim();
        if (label.length > 0) {
          result.marks.push(new AnnotateMark(r.index, r.colorHex, label));
        }
      }
      result.note = this.note.trim();
      return result;
    });
  }

  private apply(): void {
    if (!this.canApply() || this.applying) {
      return;
    }
    this.commitField();
    this.applying = true;
    this.failure = '';
    const snapshot = this.regions.slice();
    const labelled = snapshot.filter((r: AnnotateRegion): boolean => r.label.trim().length > 0);
    const flat = this.flatten(labelled);
    if (flat === null) {
      this.applying = false;
      this.failure = 'The image couldn’t be rendered.';
      return;
    }
    flat.then((result: AnnotateResult | null) => {
      if (result === null) {
        this.applying = false;
        this.failure = 'The image couldn’t be rendered.';
        return;
      }
      this.applying = false;
      this.onApplied(result);
    }).catch((e: Error) => {
      this.applying = false;
      this.failure = e.message;
    });
  }

  private canApply(): boolean {
    return this.hasRegions && !this.loading && !this.failed;
  }

  build() {
    Column() {
      // Top bar
      Row({ space: 10 }) {
        Button('×')
          .fontSize(20)
          .fontColor('#ffffff')
          .backgroundColor('#333333')
          .width(38)
          .height(38)
          .borderRadius(19)
          .padding(0)
          .onClick(() => {
            this.cancel();
          })
        Blank()
        Button('Undo')
          .fontSize(13)
          .fontColor(this.undoDepth > 0 ? '#ffffff' : '#777777')
          .backgroundColor('#333333')
          .height(38)
          .padding({ left: 12, right: 12 })
          .enabled(this.undoDepth > 0)
          .onClick(() => {
            this.undo();
          })
        Button('Redo')
          .fontSize(13)
          .fontColor(this.redoDepth > 0 ? '#ffffff' : '#777777')
          .backgroundColor('#333333')
          .height(38)
          .padding({ left: 12, right: 12 })
          .enabled(this.redoDepth > 0)
          .onClick(() => {
            this.redo();
          })
        Button(this.applying ? 'Sending' : 'Apply')
          .fontSize(13)
          .fontColor('#ffffff')
          .backgroundColor(this.canApply() && !this.applying ? this.p().primary : '#555555')
          .height(38)
          .padding({ left: 14, right: 14 })
          .enabled(this.canApply() && !this.applying)
          .onClick(() => {
            this.apply();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 16, right: 16, top: 12, bottom: 8 })

      // Stage
      Stack() {
        if (this.failed) {
          Column({ space: 10 }) {
            Text('Couldn’t load this image')
              .fontSize(14)
              .fontColor('#bbbbbb')
            Button('Retry')
              .fontSize(13)
              .fontColor('#ffffff')
              .backgroundColor('#333333')
              .onClick(() => {
                this.startLoad();
              })
          }
        } else if (this.loading) {
          LoadingProgress()
            .width(36)
            .height(36)
            .color('#ffffff')
        } else {
          Image(this.pm)
            .width(this.canvasW)
            .height(this.canvasH)
            .objectFit(ImageFit.Fill)
            .borderRadius(10)
          Canvas(this.ctx)
            .width(this.canvasW)
            .height(this.canvasH)
            .onTouch((event: TouchEvent) => {
              this.handleTouch(event);
            })
          if (!this.hasRegions && this.draft === null) {
            Text('Draw on the spots to change')
              .fontSize(13)
              .fontColor('#eeeeee')
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .backgroundColor('#aa000000')
              .borderRadius(16)
              .alignSelf(ItemAlign.Center)
          }
        }
      }
      .width('100%')
      .layoutWeight(1)
      .alignContent(Alignment.Center)
      .onAreaChange((_old: Area, neu: Area) => {
        const w = Number(neu.width);
        const h = Number(neu.height);
        if (w > 0 && h > 0 && (w !== this.stageW + 24 || h !== this.stageH + 16)) {
          this.stageW = Math.floor(w - 24);
          this.stageH = Math.floor(h - 16);
          this.fitCanvas();
        }
      })

      // Bottom bar
      Column({ space: 8 }) {
        if (this.editingId.length > 0) {
          Row({ space: 8 }) {
            Text('Spot ' + String(this.editingIndex))
              .fontSize(13)
              .fontColor('#bbbbbb')
            TextInput({ text: this.labelDraft, placeholder: 'What should change here?' })
              .layoutWeight(1)
              .fontSize(14)
              .height(38)
              .backgroundColor('#222222')
              .fontColor('#ffffff')
              .onChange((v: string) => {
                this.labelDraft = v;
              })
              .onSubmit(() => {
                this.commitField();
              })
            Button('Done')
              .fontSize(13)
              .fontColor('#ffffff')
              .backgroundColor('#333333')
              .height(38)
              .onClick(() => {
                this.commitField();
              })
          }
          .width('100%')
        } else {
          Row({ space: 8 }) {
            this.toolChip('box', 'Box')
            this.toolChip('circle', 'Circle')
            this.toolChip('arrow', 'Arrow')
            this.toolChip('draw', 'Draw')
            Blank()
            ForEach(ImageAnnotation.colors, (c: string, i: number) => {
              Column()
                .width(22)
                .height(22)
                .borderRadius(11)
                .backgroundColor(c)
                .border({ width: 2, color: c === this.colorHex ? '#ffffff' : Color.Transparent })
                .onClick(() => {
                  this.colorHex = c;
                })
            }, (c: string, i: number) => i + ':' + c)
          }
          .width('100%')
          TextInput({ text: this.note, placeholder: 'Note for the whole image (optional)' })
            .fontSize(14)
            .height(38)
            .backgroundColor('#222222')
            .fontColor('#ffffff')
            .onChange((v: string) => {
              this.note = v;
            })
        }
        if (this.failure.length > 0) {
          Text(this.failure)
            .fontSize(12)
            .fontColor('#ff6b6b')
            .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 14 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }

  @Builder
  private toolChip(kind: string, label: string) {
    Button(label)
      .fontSize(13)
      .fontColor(this.tool === kind ? '#ffffff' : '#bbbbbb')
      .backgroundColor(this.tool === kind ? this.p().primary : '#333333')
      .height(34)
      .padding({ left: 12, right: 12 })
      .onClick(() => {
        this.tool = kind;
      })
  }
}

/** Whether a hex colour reads light (dark text goes on its badge). */
function isLightHex(hex: string): boolean {
  let h = hex;
  if (h.startsWith('#')) {
    h = h.substring(1);
  }
  if (h.length === 3) {
    h = h.charAt(0) + h.charAt(0) + h.charAt(1) + h.charAt(1) + h.charAt(2) + h.charAt(2);
  }
  if (h.length < 6) {
    return false;
  }
  const r = parseInt(h.substring(0, 2), 16);
  const g = parseInt(h.substring(2, 4), 16);
  const b = parseInt(h.substring(4, 6), 16);
  if (Number.isNaN(r) || Number.isNaN(g) || Number.isNaN(b)) {
    return false;
  }
  return 0.2126 * r + 0.7152 * g + 0.0722 * b > 160;
}

const CIRCLED: string = '①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳';

/** The marks and note as words for the message that carries the flattened
 *  picture (port of ImageEditInstruction.build): the visible header with
 *  every numbered mark, plus a machine-readable card the agent's image
 *  editing reads. */
export function imageEditInstruction(marks: AnnotateMark[], note: string): string {
  const directive = '请直接编辑下面这张已标注的图片（务必用图像编辑能力在原图上修改，不要重新生成一张新图）。';
  const visibleHeader = '🖌️ 请按下面的标注修改这张图片（序号对应图上的区域）：';
  const overallLabel = '整体说明：';
  const lines: string[] = [];
  for (const m of marks) {
    const badge = m.index >= 1 && m.index <= 20 ? CIRCLED.charAt(m.index - 1) : m.index + '.';
    lines.push(badge + ' ' + m.label);
  }
  const visible: string[] = [];
  if (lines.length > 0) {
    // Two trailing spaces keep each mark on its own line without a list.
    visible.push('**' + visibleHeader + '**\n\n' + lines.join('  \n'));
  }
  if (note.length > 0) {
    visible.push(overallLabel + note);
  }
  const card: Map<string, J> = new Map<string, J>();
  const arr: J[] = [];
  for (const m of marks) {
    const it = new Map<string, J>();
    it.set('i', J.vNum(m.index));
    it.set('c', J.vStr(m.colorHex));
    it.set('l', J.vStr(m.label));
    arr.push(J.vObj(it));
  }
  card.set('r', J.vArr(arr));
  if (note.length > 0) {
    card.set('n', J.vStr(note));
  }
  const cardData = J.vObj(card).text();
  const reminder: string[] = ['alma-image-edit:' + cardData, directive];
  return visible.join('\n\n') + '\n\n<system-reminder>\n' + reminder.join('\n') + '\n</system-reminder>';
}
