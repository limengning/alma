import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { expect, test } from "vitest";

const root = dirname(fileURLToPath(import.meta.url));
const source = (path: string): string => readFileSync(join(root, path), "utf8");

test("live translation uses the shared API contract", () => {
    const live = source("entry/src/main/ets/core/LiveTranslate.ets");
    const chat = source("entry/src/main/ets/ui/ChatView.ets");
    const row = source("entry/src/main/ets/ui/MessageRow.ets");
    // Blocks are cut with the desktop's rules and sent in small batches.
    expect(live).toContain("'/api/translate/live'");
    expect(live).toContain("body.set('segments', J.vArr(segs))");
    expect(live).toContain("body.set('source', J.vStr(src))");
    expect(live).toContain("body.set('target', J.vStr(dst))");
    expect(live).toContain("'/api/translate/live/model'");
    expect(live).toContain("j.arr('translations')");
    expect(live).toContain("j.arr('skipped')");
    // The languages live in the same settings key the computer writes.
    expect(live).toContain("body.set('liveTranslation', J.vObj(lt))");
    expect(live).toContain("'/api/settings'");
    // The prose wrapper only renders assistant replies in the main chat.
    expect(row).toContain("LiveProse({");
    expect(row).toContain("@Prop liveChat: boolean = false");
    expect(chat).toContain("liveChat: true");
    expect(chat).toContain("openSheet('live')");
    expect(chat).toContain("LiveMode.original");
    expect(chat).toContain("LiveMode.bilingual");
    // The zh-Hans default target matches Android and the desktop.
    expect(live).toContain("DEFAULT_TARGET: string = 'zh-Hans'");
});

test("image annotation sends the flattened picture with the edit card", () => {
    const annotate = source("entry/src/main/ets/ui/ImageAnnotateView.ets");
    const index = source("entry/src/main/ets/pages/Index.ets");
    const viewer = source("entry/src/main/ets/ui/ImageViewer.ets");
    // The message carries the machine-readable card inside a system reminder.
    expect(annotate).toContain("'alma-image-edit:'");
    expect(annotate).toContain("<system-reminder>");
    expect(annotate).toContain("image.createImagePacker()");
    expect(annotate).toContain("new OffscreenCanvas(w, h)");
    // Marks are normalized to [0, 1] like the desktop annotator keeps them.
    expect(annotate).toContain("Math.min(1, Math.max(0, px / Math.max(this.canvasW, 1)))");
    expect(index).toContain("ImageAnnotateView({ url: this.annotateUrl()");
    expect(viewer).toContain("openAnnotate(this.url)");
});

test("the browser picture-in-picture speaks the computer's IAB socket", () => {
    const live = source("entry/src/main/ets/core/BrowserLive.ets");
    const pip = source("entry/src/main/ets/ui/BrowserLiveView.ets");
    const chat = source("entry/src/main/ets/ui/ChatView.ets");
    expect(live).toContain("'/ws/iab/' + this.threadId");
    expect(live).toContain("'frame_ack'");
    expect(live).toContain("image.createImageSource(copy)");
    // The agent being in the browser arms the thumbnail; Chrome Relay never does.
    expect(chat).toContain("name !== 'BrowserClose'");
    expect(chat).toContain("cmd.includes('alma iab ') && !cmd.includes('alma iab pip ')");
    expect(chat).toContain("BrowserPip({");
    expect(pip).toContain("this.live.tap(x, y)");
    expect(pip).toContain("this.live.scroll(");
    expect(pip).toContain("this.live.navigate(this.address)");
});
