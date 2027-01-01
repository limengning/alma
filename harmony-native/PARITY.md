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

The API fields and endpoints mirror Android and `alma-server`:
`PUT/DELETE /api/threads/:id/scheduled-send`,
`POST /api/prompt/optimize`, the handoff REST/WS pair above, and
`PUT /api/settings` with `security.autoApproveToolRequests`.

HarmonyOS uses the same 1024×1024 shared brand icon as Android for both
the app icon and the startup icon.

## Explicitly out of scope for now

These are Android OS integration points, not portable client features:

- Firebase Cloud Messaging and Android push channels.
- Android foreground-service reply keep-alive and its boot/restart
  machinery.
- Home-screen widgets.
- Launcher shortcuts.
- Android share-target registration.
- Xiaomi-specific focus behavior.
- APK update feeds.

HarmonyOS-specific equivalents need their own product/design pass. They
are not counted as missing parity in the current wave.

## Remaining user-visible gaps

Agents/herdr now has its first usable surface. It is not full parity yet.
Remaining phases are:

1. Dock: file uploads are single-shot small files; tool views beyond the
   per-tool blocks (images in results, per-tool cards) still to port;
   todos stay read-only. Boards, fleet/legion surfaces, launch catalog
   model picking, workspace icons, and herdr scheduled-send presets synced
   with the desktop remain. Step summaries show only when the computer's
   tool model writes them.
2. Find has no in-text match marks beyond highlight; agy key-approval
   panels fall to the numbered-option path.
3. Organization: pins show no pin marker on rows yet; groups render as
   chips, not sections.
4. Chat: live translation, image annotation and PIP surfaces remain.
5. Composer references (@-mentions) remain.

## Validation limit

The local DevEco toolchain builds the debug HAP successfully. CI and
device builds remain the authoritative validation. The lightweight Vitest
parity fence checks the icon and the API/UI contracts added here; it does
not replace device behavior testing.
