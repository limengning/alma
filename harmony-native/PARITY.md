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

1. Persistent herdr snapshots, older chat pages, the turn rail, full tool
   rendering, todos, settings/model/effort display, approvals/questions in
   the pane, and prompt take-back.
2. Launch settings, permissions, goals, scheduled sends, and restart.
3. Dock surfaces: files, changes, Git, terminal, outputs, and simulator.
4. Organization: pins, groups, later, snooze, archives, boards, PRs, and
   fleet/legion surfaces.

Other Android-visible chat/thread surfaces still to compare and port
include skills and slash commands, plugin commands, composer references,
project/folder grouping, GTD states beyond archived, recently deleted
restore/purge, live translation, image annotation, and PIP-style
surfaces. Voice notes and transcription are already present.

## Validation limit

The local DevEco toolchain builds the debug HAP successfully. CI and
device builds remain the authoritative validation. The lightweight Vitest
parity fence checks the icon and the API/UI contracts added here; it does
not replace device behavior testing.
