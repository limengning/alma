# HarmonyOS feature parity

This is the working boundary for `harmony-native`: port what the user can
use from `android-native`, without pretending that Android-specific OS
plumbing exists on HarmonyOS.

## Current parity wave

The first parity wave adds:

- Scheduled chat sends, including the composer strip, presets, date/time
  picker, send now, cancel, optimistic refresh, and rollback.
- Composer prompt optimization with cancel and one-step undo.
- Quick phrases with a persisted local list, hold-to-open picker, and
  send-immediately preference.
- User questions with multi-question forms, single/multi-select options,
  custom and secret answers, skip, and submit.
- Tool approvals with deny, allow in chat, allow once, and the
  auto-approve-all preference.
- Real-time `/ws/handoff/user-questions` and `/ws/handoff/tool-approvals`
  channels, each followed by a fresh REST refresh on reconnect.
- Friendly model names in the chat list and search by both display name
  and model ID.
- Agents/herdr P0–P2: live snapshot/delta sequencing, the Agents home with
  workspaces/tabs/status/search, pane chat with REST history and chat WS
  updates, prompt sending, queued-message count, stop, session reload, and
  a stable optimistic send key as the transcript replaces the pending row.
- Herdr pane chat older pages and the turn rail: "Load earlier messages"
  paging through `/api/herdr/chat?before=<start>` with the reading position
  held (ArkUI `maintainVisibleContentPosition`), jumps that load pages on
  the way (`loadUntil`), and the right-edge scrubber of `/api/herdr/chat/turns`
  — every message the session sent as a tick, the one being read lit, a
  page of ticks at rest on long chats, hold-and-drag with a message card,
  and release-to-jump, as on Android.
- The pane chat completed: the session's plan (`todos`, page and WS frame)
  as a collapsible card; the model, effort, and permission mode from the
  page's `settings` in its header; a question banner when the pane is
  blocked or a question tool waits, with the screen's numbered choices
  (a compact port of the desktop's `parsePrompt`) answered through
  `/api/herdr/answer`, free text, or skip; prompt take-back by long-pressing
  your own message (`/api/herdr/rewind/points` then `/api/herdr/rewind`,
  with the modes that point offers); find in the conversation with
  match stepping and earlier pages; and the agent's slash commands and
  skills off `/api/herdr/commands` as a "/" list over the composer.
- The pane's dock: the folder's files browsed one directory at a time
  (`/api/herdr/files`, text files through `/api/herdr/files/content`), and
  the pane's screen as text (`pane.read`).
- Agents home controls: a new agent chat launched on the computer
  (`/api/herdr/launch`, agent and workspace picked, first prompt, launch
  arguments, worktree, permission mode), a tab's menu (pin, mute,
  sleep/wake, restart, permission mode ask/auto, archive, group, later,
  rename workspace, merge PR), and the archive list opened again
  (`/api/herdr/archive`, `/api/herdr/archive/reopen`).
- The pane's schedules: a scheduled send (presets and a date/time picker,
  the pending strip with send-now and cancel) and scheduled resume
  (presets and cancel-resume) through the pane's menu.
- The pane's extras: the goal/loop chip (`/api/herdr/ongoing`), the recap
  card (`/api/herdr/recap`), suggested replies over the composer
  (`/api/herdr/replies`), subagent transcripts for Agent/Task tool calls
  (`/api/herdr/subagent`), and find highlights in the matched rows.
- Tool rendering by kind: Bash commands as a block, Edit and Write calls
  as a colored +/- diff, subagent links on Agent/Task calls — read from
  the transcript's trimmed tool input; other tools show their call fields
  (Read's file, Grep's pattern, WebFetch's url, TodoWrite's list).
- The dock matches Android's tabs: Files (browse, upload), Changes (files
  the agent wrote or edited in this chat, with per-file diffs), Git
  (status, stage, discard, commit, push, pull), Screen (the pane's
  terminal, readable and typable), and Outputs (files the agent produced,
  opened through `/api/herdr/files/content`). Tool runs fold into step
  groups with the computer's AI summaries (`/api/herdr/step-summaries`).
- The pane's fork: "Fork from here instead" on the take-back sheet
  (`/api/herdr/branch`), opening the pane the computer answers with.
- Composer slash commands in the personal chat too: the computer's skills,
  saved prompts and plugin commands as a "/" list; swipe-left on a
  message to reply; recently deleted with restore and delete-for-good.
- Tool results and messages carry their images: a tool call's
  `result_images` (a screenshot a browser tool took) under the tool card,
  the user's `images`, and the screenshots an assistant's words mention
  (absolute paths ending in an image extension), each opened in the
  lightbox; teammate items show "Message from @who" with the sender's
  summary, and notice items their slash command.
- The launch catalog: `/api/herdr/models` in the new-chat sheet — the
  models the picked agent starts on (Default plus the list, with the
  computer's problem text when its CLI cannot be asked), the thinking
  levels the model takes, and the flags they pass to `agent.start`.
- Workspace icons: the workspace's picture (`/api/herdr/workspace-icons`)
  beside its name, with set-from-photo-library and reset in the
  workspace's long-press menu (the desktop draws the small square PNG).
- Boards (`/api/boards`): the list with column counts and needs-you, a
  board with its columns as tabs, cards with live chat status and last
  reply, add/move/delete, run, send-to-chat, open the card's chat, and
  sync from agents (gather). A new board picks its name, agent and folder.
- Legion (`/api/legion`): the operations in progress (status, needs-you,
  members, open questions answered or skipped in place, pause/resume,
  open the commander's chat) and the squads (deploy a new operation from
  a task typed here), as on the phone in `AgentLegionView.kt`.
- The herdr scheduled-send sheet carries Android's presets: 30 minutes,
  1, 3 and 5 hours, beside the date/time pickers.
- Chat layer parity: live translation, image annotation and the browser
  picture-in-picture.
  - Live translation cuts a finished reply into the desktop's markdown
    blocks (a port of `LiveChunks`), skips blocks already in the target
    language with the same script-counting detector, batches the rest to
    `POST /api/translate/live` two at a time, and reads the languages from
    the same `liveTranslation` settings the computer keeps. Original,
    translation and bilingual modes, an on-demand translate button when
    off, and the language pickers in the chat options sheet.
  - Image annotation ("Annotate & Edit" in the image viewer): draw boxes,
    circles, arrows and free strokes, each numbered and labelled, flatten
    marks and numbers onto the picture at full resolution on an
    `OffscreenCanvas`, and send it with the machine-readable
    `alma-image-edit` card inside a system reminder, as the desktop
    annotator does.
  - Browser picture-in-picture: while the agent works in the computer's
    sidebar browser (`/ws/iab/<thread>`), a draggable thumbnail over the
    chat shows the pushed JPEG frames; tapping it opens the page full
    screen with tap and scroll sent back over the socket, an address bar
    to navigate, and the frame flow-controlled with `frame_ack`.

The API fields and endpoints mirror Android and `alma-server`:
`PUT/DELETE /api/threads/:id/scheduled-send`,
`POST /api/prompt/optimize`, the handoff REST/WS pair above, and
`PUT /api/settings` with `security.autoApproveToolRequests`.

HarmonyOS uses the same 1024×1024 shared brand icon as Android for both
the app icon and the startup icon.

## The platform layer: HarmonyOS-native equivalents

The Android OS integration points are not ported from Android; they exist
in HarmonyOS-native form:

- Keep-alive: a `backgroundTaskManager` continuous task (`TASK_KEEPING`,
  `ohos.permission.KEEP_BACKGROUND_RUNNING`) started once notifications
  are allowed, so the paired-computer connection — and its reply and
  herdr notifications — survives the app leaving the foreground. The
  system posts the task's own notification; tapping it returns to the
  app.
- Scheduled sends and agent wake-ups publish system calendar reminders
  (`reminderAgentManager`) that fire at the chosen time even when the app
  has since been killed, and their notifications open the chat or the
  Agents home they belong to. Cancelling a schedule cancels its reminder.
- Home-screen widget: the `AlmaCard` form (2×2) shows the herdr
  needs-you count — pushed from the app through `formProvider` whenever
  the snapshot changes — and an Open Alma button that routes into the
  Agents home.
- Share: incoming text shares land in a new chat's composer (the
  `ohos.want.action.sendData` share-target skill, parsed with Share
  Kit's `getSharedData`); outgoing text opens the system share panel
  (`ShareController`).
- Push: `pushService.getToken()` is fetched and cached when HMS Core
  allows it. Delivering those tokens needs Huawei Push REST support on
  the computer — `electron/mobile-push.ts` speaks APNs and FCM only and
  validates tokens against those shapes — a separate desktop change.
  Until then the live path is the keep-alive task plus local
  notifications.

Still Android-only: Xiaomi-specific focus behavior and APK update feeds.
Launcher shortcuts have no HarmonyOS equivalent; the home-screen card
and its router action cover them.

## Remaining user-visible gaps

Agents/herdr now has its first usable surface. It is not full parity yet.
Remaining phases are:

1. Dock: file uploads are single-shot small files. Boards' drag-to-move
   stays a menu for now, and board settings, attachments and issue sync
   remain desktop-only. Step summaries show only when the computer's
   tool model writes them.
2. Find has no in-text match marks beyond highlight; agy key-approval
   panels fall to the numbered-option path; the legion's hex battle map
   stays on the computer (the phone shows status and answers).
3. Organization: pins show no pin marker on rows yet; groups render as
   chips, not sections.
4. Chat: live translation, image annotation and PIP surfaces are done;
   find has no in-text match marks beyond highlight, agy key-approval
   panels fall to the numbered-option path, and results-in-tool-views
   (images inside tool output) remain.
5. Composer references (@-mentions) are done for picking and sending;
   kind filtering and pinned references remain.

## Validation limit

The local DevEco toolchain builds the debug HAP successfully. CI and
device builds remain the authoritative validation. The lightweight Vitest
parity fence checks the icon and the API/UI contracts added here; it does
not replace device behavior testing.
