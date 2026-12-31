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

The largest remaining area is Agents/herdr. Implement it in phases:

1. Typed snapshot/delta protocol, REST calls, WebSocket lifecycle, cache
   and sequence validation.
2. Agents home: workspaces, tabs, panes, status, search, grouping, open
   pane routing, and back behavior.
3. Pane chat: snapshot render, chat WS deltas, prompt/queue/stop, session
   reload, and optimistic send identity.
4. Launch settings, permissions, goals, scheduled sends, and restart.
5. Dock surfaces: files, changes, Git, terminal, outputs, and simulator.
6. Organization: pins, groups, later, snooze, archives, boards, PRs, and
   fleet/legion surfaces.

Other Android-visible chat/thread surfaces still to compare and port
include skills and slash commands, plugin commands, composer references,
project/folder grouping, GTD states beyond archived, recently deleted
restore/purge, live translation, image annotation, and PIP-style
surfaces. Voice notes and transcription are already present.

## Validation limit

The local machine has no complete HarmonyOS/ArkTS compiler. CI and
device builds remain the authoritative validation. The lightweight
Vitest parity fence checks the icon and the API/UI contracts added here;
it does not replace an ArkTS build.
