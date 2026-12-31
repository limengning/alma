import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { expect, test } from "vitest";

const root = dirname(fileURLToPath(import.meta.url));
const source = (path: string): string => readFileSync(join(root, path), "utf8");

test("scheduled sends use the shared API contract", () => {
    const api = source("entry/src/main/ets/core/AlmaAPI.ets");
    const models = source("entry/src/main/ets/core/Models.ets");
    expect(api).toContain("'/api/threads/' + encodeQueryComponent(id) + '/scheduled-send'");
    expect(api).toContain("body.set('text', J.vStr(text))");
    expect(api).toContain("body.set('at', J.vNum(Math.floor(atMs)))");
    expect(models).toContain("value.set('text', J.vStr(send.text))");
    expect(models).toContain("value.set('at', J.vNum(send.at))");
    expect(models).toContain("value.set('createdAt', J.vNum(Date.now()))");
});

test("prompt optimization uses the shared API contract", () => {
    const api = source("entry/src/main/ets/core/AlmaAPI.ets");
    expect(api).toContain("'/api/prompt/optimize'");
    expect(api).toContain("body.set('mode', J.vStr('chat'))");
    expect(api).toContain("body.set('threadId', J.vStr(threadId))");
    expect(api).toContain("json.str('prompt')");
});

test("handoff uses the same REST and realtime channels as Android", () => {
    const api = source("entry/src/main/ets/core/AlmaAPI.ets");
    const app = source("entry/src/main/ets/core/AppModel.ets");
    const handoff = source("entry/src/main/ets/core/Handoff.ets");
    expect(api).toContain("'/api/handoff/user-questions'");
    expect(api).toContain("'/api/handoff/tool-approvals'");
    expect(api).toContain("response.set('action', J.vStr(action))");
    expect(app).toContain("new HandoffSocket(b, '/ws/handoff/user-questions')");
    expect(app).toContain("new HandoffSocket(b, '/ws/handoff/tool-approvals')");
    expect(api).toContain("security.set('autoApproveToolRequests', J.vBool(true))");
    expect(handoff).toContain("type === 'show'");
    expect(handoff).toContain("type === 'resolved'");
});

test("composer parity features remain wired", () => {
    const chat = source("entry/src/main/ets/ui/ChatView.ets");
    const settings = source("entry/src/main/ets/ui/SettingsView.ets");
    const phrases = source("entry/src/main/ets/core/QuickPhrases.ets");
    expect(chat).toContain("this.app.setScheduledSend(m.threadId");
    expect(chat).toContain("api.optimizePrompt(original, model, m.threadId)");
    expect(chat).toContain("LongPressGesture()");
    expect(chat).toContain("Button('Allow in Chat')");
    expect(settings).toContain("QuickPhrases.set");
    expect(phrases).toContain("'composer.quickPhrases'");
    expect(phrases).toContain("'composer.quickPhrases.sends'");
    expect(phrases).toContain("items.slice(0, QuickPhrases.limit)");
});

test("herdr uses Android's snapshot, delta and chat contracts", () => {
    const socket = source("entry/src/main/ets/core/herdr/HerdrModels.ets");
    const herdr = source("entry/src/main/ets/core/herdr/HerdrModel.ets");
    expect(socket).toContain("'/ws/herdr?delta=1'");
    expect(socket).toContain("'workspace_id'");
    expect(socket).toContain("'tab_id'");
    expect(socket).toContain("'pane_id'");
    expect(socket).toContain("'snapshot_delta'");
    expect(socket).toContain("sequence !== this.sequence + 1");
    expect(socket).toContain("HerdrSnapshotDelta.apply");
    expect(herdr).toContain("'/api/herdr/info'");
    expect(herdr).toContain("'/api/herdr/rpc'");
    expect(herdr).toContain("'/api/herdr/chat?pane='");
    expect(herdr).toContain("'/ws/herdr/chat?pane='");
    expect(herdr).toContain("params.set('target', J.vStr(paneID))");
    expect(herdr).toContain("params.set('keys', J.vArr(keys))");
    expect(herdr).toContain("rowKey(id: string)");
    expect(herdr).toContain("this.sentAs.set(item.id, key)");
});

test("Agents/herdr routes and back behavior stay wired", () => {
    const app = source("entry/src/main/ets/core/AppModel.ets");
    const index = source("entry/src/main/ets/pages/Index.ets");
    const threads = source("entry/src/main/ets/ui/ThreadsView.ets");
    expect(app).toContain("openAgents(): void");
    expect(app).toContain("openAgentPane(id: string): void");
    expect(app).toContain("new HerdrModel(b)");
    expect(index).toContain("return 'agent-pane'");
    expect(index).toContain("this.app.closeAgentPane()");
    expect(threads).toContain("this.app.openAgents()");
});

test("herdr pane chat pages older history and drives the turn rail", () => {
    const herdr = source("entry/src/main/ets/core/herdr/HerdrModel.ets");
    const pane = source("entry/src/main/ets/ui/AgentPaneView.ets");
    const rail = source("entry/src/main/ets/ui/TurnRail.ets");
    expect(herdr).toContain("'/api/herdr/chat/turns?pane='");
    expect(herdr).toContain("'&limit=60&before=' + String(this.start)");
    expect(herdr).toContain("'&limit=400&before=' + String(cursor)");
    expect(herdr).toContain("hasOlder(): boolean");
    expect(herdr).toContain("HerdrChatTurn.list");
    expect(pane).toContain("maintainVisibleContentPosition(true)");
    expect(pane).toContain("Load earlier messages");
    expect(pane).toContain("RailMark.forChat(chat.turns, read, sending, listed)");
    expect(pane).toContain("scroller.scrollToIndex(row");
    expect(rail).toContain("PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: 4 })");
    expect(rail).toContain("REST_TICKS = 21");
    expect(rail).toContain("fingers[0].localY");
});
