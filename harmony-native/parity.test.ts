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

test("legion shows the ops and squads the computer runs", () => {
    const herdr = source("entry/src/main/ets/core/herdr/HerdrModel.ets");
    const legion = source("entry/src/main/ets/ui/LegionView.ets");
    const index = source("entry/src/main/ets/pages/Index.ets");
    expect(herdr).toContain("'/api/legion/active'");
    expect(herdr).toContain("'/api/legion/squads'");
    expect(herdr).toContain("'/api/legion/deploy'");
    expect(herdr).toContain("'/api/legion/pause'");
    expect(herdr).toContain("'/api/legion/answer'");
    expect(legion).toContain("needs you · ");
    expect(legion).toContain("'herdr:'");
    expect(legion).toContain("'alma:'");
    expect(index).toContain("LegionHomeView()");
});

test("the chat composer picks references with @", () => {
    const api = source("entry/src/main/ets/core/AlmaAPI.ets");
    const refs = source("entry/src/main/ets/core/RefTokens.ets");
    const chat = source("entry/src/main/ets/ui/ChatView.ets");
    expect(api).toContain("'/api/refs/kinds'");
    expect(api).toContain("'/api/refs/search?q='");
    expect(refs).toContain("export function materializeReferences");
    expect(refs).toContain("export function unmaterializeReferences");
    expect(chat).toContain("this.materializeDraft()");
    expect(chat).toContain("unmaterializeReferences(saved !== null ? saved : '')");
    expect(chat).toContain("m.send(wire, files, 0, reply, null)");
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

test("herdr pane completes the chat: todos, settings, questions, take-back, find, dock", () => {
    const herdr = source("entry/src/main/ets/core/herdr/HerdrModel.ets");
    const prompt = source("entry/src/main/ets/core/herdr/Prompt.ets");
    const pane = source("entry/src/main/ets/ui/AgentPaneView.ets");
    const dock = source("entry/src/main/ets/ui/AgentDockView.ets");
    const home = source("entry/src/main/ets/ui/AgentsHomeView.ets");
    expect(herdr).toContain("HerdrTodo.list(json === null ? null : json.get('todos'))");
    expect(herdr).toContain("HerdrPaneSettings.parse(json === null ? null : json.get('settings'))");
    expect(herdr).toContain("'/api/herdr/rewind/points?pane='");
    expect(herdr).toContain("body.set('message_id', J.vStr(messageId))");
    expect(herdr).toContain("'/api/herdr/answer'");
    expect(herdr).toContain("'pane.read'");
    expect(herdr).toContain("'/api/herdr/files?pane='");
    expect(herdr).toContain("'/api/herdr/files/content?pane='");
    expect(herdr).toContain("'/api/herdr/launch'");
    expect(herdr).toContain("'/api/herdr/permission-mode'");
    expect(herdr).toContain("'/api/herdr/restart-agent'");
    expect(herdr).toContain("'/api/herdr/sleep'");
    expect(herdr).toContain("'/api/herdr/archive'");
    expect(herdr).toContain("'/api/herdr/scheduled-send'");
    expect(herdr).toContain("scheduleResume");
    expect(herdr).toContain("cancelResume");
    expect(herdr).toContain("'/api/workspaces/resolve-path'");
    expect(herdr).toContain("'/git/status'");
    expect(herdr).toContain("'/git/diff'");
    expect(herdr).toContain("'/git/' + route");
    expect(herdr).toContain("'/git/discard'");
    expect(herdr).toContain("'/git/commit'");
    expect(herdr).toContain("'/api/herdr/prs'");
    expect(herdr).toContain("'/api/herdr/pr/merge'");
    expect(herdr).toContain("'/api/herdr/ongoing?pane='");
    expect(herdr).toContain("'/api/herdr/recap?pane='");
    expect(herdr).toContain("'/api/herdr/replies'");
    expect(herdr).toContain("'/api/herdr/subagent?pane='");
    expect(herdr).toContain("'/api/herdr/put'");
    expect(herdr).toContain("'workspace.rename'");
    expect(herdr).toContain("'tab.rename'");
    expect(herdr).toContain("setGroups");
    expect(herdr).toContain("setLater");
    expect(prompt).toContain("export function parsePrompt(screen: string): PendingPrompt | null");
    expect(prompt).toContain("trustChoice");
    expect(pane).toContain("chat.readPrompt()");
    expect(pane).toContain("The agent needs your input");
    expect(pane).toContain("takeBack(id, mode)");
    expect(pane).toContain("runFind()");
    expect(pane).toContain("AgentDockView({ paneId: this.paneId");
    expect(pane).toContain("'/'");
    expect(pane).toContain("saveSched()");
    expect(pane).toContain("scheduleResume");
    expect(pane).toContain("fetchReplies()");
    expect(pane).toContain("fetchRecap()");
    expect(pane).toContain("fetchGoal()");
    expect(pane).toContain("openSubagent");
    expect(pane).toContain("this.dockMode = 'changes'");
    expect(dock).toContain("agents.paneFiles(this.paneId, this.dir)");
    expect(dock).toContain("agents.gitStatus");
    expect(dock).toContain("agents.gitDiff");
    expect(dock).toContain("agents.gitCommit");
    expect(dock).toContain("pane.send_text");
    expect(dock).toContain("pane.send_keys");
    expect(home).toContain("agents.launch(J.vObj(body))");
    expect(home).toContain("agents.setPermissionMode(paneId, mode)");
    expect(home).toContain("agents.archivePane(paneId)");
    expect(home).toContain("agents.setPins([tabId], pinned)");
    expect(home).toContain("setGroups");
    expect(home).toContain("setLater");
    expect(home).toContain("mergePr");
    expect(home).toContain("renameWorkspace");
    expect(home).toContain("'worktree'");
    expect(home).toContain("'permission_mode'");
});

test("tools, messages and the media they carry render their images", () => {
    const herdr = source("entry/src/main/ets/core/herdr/HerdrModel.ets");
    const media = source("entry/src/main/ets/core/herdr/Media.ets");
    const pane = source("entry/src/main/ets/ui/AgentPaneView.ets");
    expect(herdr).toContain("out.resultImages.push(url)");
    expect(herdr).toContain("out.images.push(url)");
    expect(media).toContain("'/api/herdr/file?path='");
    expect(media).toContain("png|jpe?g|gif|webp|heic");
    expect(pane).toContain("this.toolImages(item.tool)");
    expect(pane).toContain("this.itemImages(item)");
    expect(pane).toContain("herdrImagePaths(item.text ?? '')");
    expect(pane).toContain("Message from @");
});

test("the launch sheet picks from the computer's model catalog", () => {
    const herdr = source("entry/src/main/ets/core/herdr/HerdrModel.ets");
    const home = source("entry/src/main/ets/ui/AgentsHomeView.ets");
    expect(herdr).toContain("'/api/herdr/models?agent='");
    expect(home).toContain("launchModels(this.launchAgent, cwd)");
    expect(home).toContain("flag.replace('{model}', m)");
    expect(home).toContain("flag.replace('{effort}', e)");
    expect(home).toContain("Button('Default')");
});

test("workspace icons load and set through the shared route", () => {
    const herdr = source("entry/src/main/ets/core/herdr/HerdrModel.ets");
    const home = source("entry/src/main/ets/ui/AgentsHomeView.ets");
    expect(herdr).toContain("'/api/herdr/workspace-icons'");
    expect(home).toContain("agents.setWorkspaceIcon(workspaceId, file.dataURL)");
    expect(home).toContain("agents.setWorkspaceIcon(workspaceId, null)");
    expect(home).toContain("this.iconOf(workspace.id)");
});

test("boards run on the shared /api/boards routes", () => {
    const herdr = source("entry/src/main/ets/core/herdr/HerdrModel.ets");
    const boards = source("entry/src/main/ets/ui/BoardsView.ets");
    const index = source("entry/src/main/ets/pages/Index.ets");
    expect(herdr).toContain("'/api/boards'");
    expect(herdr).toContain("'/api/boards/cards/'");
    expect(herdr).toContain("'/run'");
    expect(herdr).toContain("'/send'");
    expect(herdr).toContain("'/gather'");
    expect(boards).toContain("this.cardsIn(this.column)");
    expect(boards).toContain("'needsYou'");
    expect(boards).toContain("this.app.openAgentPane(paneId)");
    expect(index).toContain("BoardsView()");
});

test("the platform layer uses HarmonyOS-native equivalents", () => {
    const keep = source("entry/src/main/ets/core/KeepAlive.ets");
    const reminders = source("entry/src/main/ets/core/Reminders.ets");
    const card = source("entry/src/main/ets/widget/pages/AlmaCard.ets");
    const form = source("entry/src/main/resources/base/profile/form_config.json");
    const share = source("entry/src/main/ets/core/ShareIO.ets");
    const push = source("entry/src/main/ets/core/PushBridge.ets");
    const module = source("entry/src/main/module.json5");
    const app = source("entry/src/main/ets/core/AppModel.ets");
    const herdr = source("entry/src/main/ets/core/herdr/HerdrModel.ets");
    const pane = source("entry/src/main/ets/ui/AgentPaneView.ets");
    const ability = source("entry/src/main/ets/entryability/EntryAbility.ets");
    expect(keep).toContain("startBackgroundRunning");
    expect(keep).toContain("TASK_KEEPING");
    expect(app).toContain("KeepAlive.ensure()");
    expect(reminders).toContain("REMINDER_TYPE_CALENDAR");
    expect(reminders).toContain("publishReminder");
    expect(reminders).toContain("cancelReminder");
    expect(app).toContain("Reminders.scheduleThreadSend");
    expect(app).toContain("Reminders.cancelThreadSend");
    expect(pane).toContain("Reminders.schedulePaneSend");
    expect(pane).toContain("Reminders.schedulePaneWake");
    expect(pane).toContain("Reminders.cancelPaneWake");
    expect(herdr).toContain("CardSync.updateNeeds");
    expect(card).toContain("postCardAction");
    expect(card).toContain("@LocalStorageProp('needs')");
    expect(form).toContain('"name": "AlmaCard"');
    expect(form).toContain('"uiSyntax": "arkts"');
    expect(module).toContain("ohos.permission.KEEP_BACKGROUND_RUNNING");
    expect(module).toContain("EntryFormAbility");
    expect(module).toContain("ohos.want.action.sendData");
    expect(share).toContain("ShareController");
    expect(share).toContain("getSharedData");
    expect(app).toContain("openSharedText");
    expect(ability).toContain("ShareIO.textFromWant");
    expect(push).toContain("pushService.getToken()");
});
