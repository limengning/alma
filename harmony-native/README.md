# Alma for HarmonyOS NEXT (native)

An ArkTS / ArkUI native client for HarmonyOS NEXT phones and tablets, modeled
on `ios-native/`. It is a thin client: the device pairs with Alma on your
computer, and every thread, message, model and setting comes from that
computer. There is no local mode and no React/Web UI involved.

## Status

The project targets HarmonyOS NEXT API 12
(`compatibleSdkVersion: "5.0.0(12)"`, Stage model, strict ArkTS) and has no
third-party ohpm dependencies.

**Build and runtime verified:** built with the locally installed DevEco
Studio 26.0.1 toolchain (API 26 SDK, hvigor 6.26.22) without ArkTS compiler
errors. The debug build produced
`entry/build/default/outputs/default/entry-default-unsigned.hap` (~5.0 MB).
The HAP was installed and run on the local Mate 90 Pro emulator (API 26) via
`hdc install -r` against isolated Alma test servers (ports 23101/23102) with
a local mock OpenAI provider. Verified flows: direct HTTP/WS pairing (cold
deep link, `onNewWant` deep link, pasted link, invalid link notice), multiple
computers with independent device identities, thread list search / favorite /
rename / delete, streaming chat with Markdown and code blocks, auto-follow
while near the bottom, Stop, Queue / Steer / Send now / remove, reply, edit,
retry, response version paging, reactions, message delete, model and chat
options sheets, light/dark/system appearance including system bar colors,
offline failure banners with Retry / Edit / Discard, and recovery after the
backend comes back.

Ported iOS features verified on the emulator: full Markdown rendering
(headings, inline formatting, links/autolinks opening the in-app browser,
blockquotes, lists, syntax-highlighted fenced code with Copy, pipe tables with
wrapped/aligned cells, horizontal scrolling and an Expand bar, inline `data:`
and remote images), Mermaid diagram rendering for closed ```mermaid fences
(flowcharts with CJK labels and sequence diagrams rendered inline by bundled
`mermaid.min.js` in an ArkWeb page with measured height, Code/Diagram toggle,
Copy with Copied feedback, fallback to the code block when Mermaid cannot
parse the fence, light/dark diagram themes, and tap-to-open full-screen
viewer with a floating Close button or system Back), the full-screen table
viewer (sticky header, vertical and
horizontal scrolling, Copy Markdown / Copy TSV menu with Copied feedback,
close via × or system Back), the in-app browser (ArkWeb page loading with a
progress line, floating Close / Back / Forward / More controls, Reload / Copy
Link / Open in Browser menu, an error overlay with Retry and Open in Browser
after a main-frame failure, non-web schemes handed to the system while the
page stays put, close via × or system Back), remote image fetching through
the backend, the full-screen image
lightbox (pinch / double-tap zoom, pan, close), the composer attachment menu
(Photos, Take Photo, Choose File, Paste Image) with a document picker upload,
attachment chips, sending a message with a file, the file card opening the
system viewer, empty-clipboard and unavailable-camera alerts, local reply
notifications with plain-text previews and tap-to-thread routing, the
Settings notifications card, Asset Store Kit storage/retrieval of
per-Mac device identities, and voice messages: the microphone permission
prompt, tap-to-record composer strip with red dot, live waveform bars,
elapsed clock, Cancel and Send, a 120 s auto-stop limit, voice-only and
voice-plus-text sends, AAC `.m4a` upload through `POST /api/voice-notes`, the
optimistic voice capsule with "Sending…" / "Not delivered" and Retry /
Edit / Discard, outbox restore after app restart, a server voice capsule
rendered from `metadata.voice` (play/pause button, waveform bars, duration
clock), playback of a valid server clip with backend fetch and local cache,
pause, seek by tapping the waveform and completion, cancel/background/thread
switch cleanup of recordings, and silent recovery when a clip cannot be
played, and cross-restart thread caching and composer drafts: the per-Mac
thread list (`list.json` plus replayed `list-changes.jsonl` delta lines) and
conversations stored under `cache/threads/<pairing>`, cached thread list and
conversation visible after force-stop with the backend offline, ETag `304`
revalidation, a server `delta=1` difference applied and appended to
`list-changes.jsonl` without rewriting `list.json` (through a local
delta-returning proxy), delta replay on the next offline cold start, per-Mac
isolation when switching computers, per-thread composer drafts saved across
force-stop and restored on thread switch, the `Draft` thread-list indicator
(working state takes priority), clearing drafts on send / queue / voice send,
preserving a saved draft across edit cancel and edit send, and deleting a
thread's cached conversation and draft with it.

Voice-note transcription and read-aloud were verified on the emulator against
isolated backend servers and a local fixture proxy. After recording, the
composer shows `Transcribing…` with Cancel while `POST /api/speech/transcribe`
receives the M4A bytes (`content-type: audio/mp4`, `x-alma-audio-type:
audio/mp4`); the returned transcript becomes the message text for a voice-only
send or follows a typed draft after a space, the draft is cleared on send, and
the voice note uploads through `POST /api/voice-notes`. Cancel during
transcription restores the composer with the typed draft intact and removes
the pending recording; leaving the thread during transcription discards it
without sending; HTTP 400/502 transcription responses fall back to sending the
voice note without a transcript (keeping typed text, or sending an empty-text
voice message). Read-aloud was checked through the Settings Voice card
(`Read Alma's replies aloud`, `Read with the phone's voice`, footer `On, her
reply to each message you send, is read out. Her speaker reads any reply.`),
whose toggles persist in preferences. Per-message Read/Stop controls and
automatic reading after a completed turn fetched sentence chunks from
`POST /api/tts/generate` (lookahead 2) and played the returned WAV clips in
order; Stop halted the rest, and reading stopped when the app went to the
background, a recording started, or a voice capsule was tapped. When the Mac
voice failed, an English reply showed the `Couldn't Read Aloud` alert with
`Mac voice offline` plus `This phone has no text-to-speech voice for this
language to read it instead.`, while a Chinese reply fell back to
CoreSpeechKit
(`zh-CN` spoke `你好，这是中文回复。`). With phone-first enabled, a Chinese
reply was spoken by CoreSpeechKit with no `/api/tts/generate` request.
Auto-read ran once per completed reply for typed sends, voice sends, and the
first reply of a new draft chat after its server thread id was assigned.

The upstream mobile changes merged into this client add a redesigned thread
list: date section headers (Today, Yesterday, dated), a tail showing
Working…, a blue unread dot or the last-message time, an Archived chats view
with an `Archived (N)` footer, optimistic archive / unarchive with rollback,
Mark as Read, and undoable delete (4 s grace with a `Chat deleted` / `N chats
deleted` toast and Undo, settled before switching computers). New replies are
tracked per pairing from background generation ends and `thread_read`
events, cleared on open/foreground/Mark as Read, and synced with
`POST /api/threads/:id/read`. Reasoning and tool parts fold from server-backed
Chat settings (Tool calls Automatic / Expanded / Folded, Fold thinking
Off / On) with per-part tap overrides that last until the view is reopened,
and a chat closes when swiped right from the timeline.

Not verified: physical-device install (the HAP has no `signingConfigs`, so a
real phone needs signing in DevEco Studio), QR scanning with a real camera,
successful camera capture and gallery photo selection (the emulator has no
camera and an empty gallery; their error handling was verified), clipboard
image paste success (only the empty-clipboard path was exercised), remote
image disk-cache offline reuse and 500 MB eviction (implemented but not
exercised offline), the clipboard contents copied by the table/browser/Mermaid
controls (only the Copied feedback was verified, not pasting them back), the
pinch zoom of the full-screen Mermaid viewer (zoom is enabled; the emulator
UITest tooling has no pinch gesture), the
Open in Browser and `mailto:` handoff to another app, the Asset Store
unavailable/preferences-fallback path
(Asset Store worked on the emulator), the `403 device_revoked` flow, and the
encrypted E2E relay against a live relay server (the tunnel compiles and
shares the transport code, but no relay server was available during testing;
direct pairings are verified). The bundled backend answers `delta=1` with a
full list, so the delta response branch was verified with a local proxy that
returned a valid delta object; a backend that emits deltas was not available
during testing. The thread-cache pruning bounds (40 cached threads, 60
messages per conversation, 64 MB file cap) and reaction serialization in
cached conversations were exercised in code paths/review rather than
stress-tested. The new archive/unarchive, undo-delete, new-reply/read-sync and
folding-settings flows were compiled and the app was launched on the emulator
with the grouped thread list, the thread action sheet (Mark as Read /
Archive) and the Settings Chat card rendering, but their end-to-end server
round trips (including rollback, undo timing, read sync and settings
persistence) were not exercised because the isolated test backend stopped
during the smoke test. Voice capture on the emulator is limited by
its missing host microphone (`express_mic` fails to open a capture device),
so recordings there are silent 259-byte M4A files with no audio track; real
speech recognition with a configured cloud speech provider was therefore not
exercised (transcription used fixture responses matching the backend contract
with different delays and HTTP errors, and no real audio was transcribed).
Real-device microphone capture and audible playback have not been tested, nor
have the microphone permission denial path, the server `404` voice fallback
for older backends, attachment-plus-voice combined sends, or waiting out the
full 120 s auto-stop. For read-aloud, the Mac voice used fixture WAV clips
rather than a real Mac TTS voice; the emulator's en-US CoreSpeechKit engine
failed to create (`50008 Invalid relative path`), so the English phone-voice
fallback was not exercised (zh-CN was audible and verified). The 12 s/60 s
piece timeouts, 120 s Mac cooldown, and the silent/no-output, hidden-repeat
and compaction-summary auto-read filters were covered by code review rather
than end-to-end tests.

## Build and run

1. Install DevEco Studio 5.0 or newer with the HarmonyOS NEXT API 12 SDK.
2. Open the `harmony-native/` directory in DevEco Studio and let it sync
   (hvigor).
3. Configure signing for a physical device: **File → Project Structure →
   Signing Configs** and enable automatic signing with your Huawei developer
   account, or add your own `signingConfigs` to `build-profile.json5`. The
   bundle id is `now.alma.harmony` (`AppScope/app.json5`) — change it if you
   need a different one. The local emulator accepted the unsigned debug HAP
   through `hdc install -r` without a signing config.
4. Select a HarmonyOS NEXT phone or emulator (API 12+) with developer mode /
   USB debugging enabled, and run the `entry` module. From the IDE use
   **Build → Build Hap(s)/APP(s)** to produce a `.hap`. From the command line
   (with the emulator running and connected through `hdc`):

   ```
   "C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe" list targets
   "C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe" -t 127.0.0.1:5555 install -r entry\build\default\outputs\default\entry-default-unsigned.hap
   "C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe" -t 127.0.0.1:5555 shell "aa start -a EntryAbility -b now.alma.harmony"
   ```

   When pairing directly to a backend on the development computer, reverse
   the port into the emulator first so the pairing target `http://127.0.0.1:<port>`
   reaches the host backend, for example
   `hdc -t 127.0.0.1:5555 rport tcp:23101 tcp:23101`.
5. For a CLI build, point `DEVECO_SDK_HOME` at the installed `sdk` folder and
   use the hvigor bundled with DevEco Studio (no project wrapper needed):

   ```
   set DEVECO_SDK_HOME=C:\Program Files\Huawei\DevEco Studio\sdk
   "C:\Program Files\Huawei\DevEco Studio\tools\ohpm\bin\ohpm.bat" install --all
   "C:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon
   ```

   The output is `entry/build/default/outputs/default/entry-default-unsigned.hap`
   until signing is configured. `oh_modules/`, `.hvigor/` and `build/` are
   generated and ignored by git.

   The `ohpm install` step is optional: the project has no third-party ohpm
   dependencies, and the build works without `oh_modules/`.

Deep links (`alma://connect?...`) are registered in
`entry/src/main/module.json5` (`ohos.want.action.viewData` +
`entity.system.browsable`, scheme `alma`, host `connect`). `EntryAbility`
forwards `want.uri` from both `onCreate` and `onNewWant` to
`AppModel.openLink`.

The Scan Kit QR scanner needs the `ohos.permission.CAMERA` runtime permission,
which is requested on first scan; if it is denied or Scan Kit is unavailable,
the pairing link can still be pasted manually. Voice messages need
`ohos.permission.MICROPHONE` (reason `microphone_reason`), requested at
runtime the first time the Mic button is tapped; if denied, an alert explains
that recording cannot start. Reply notifications are requested at runtime
through NotificationKit (`requestEnableNotification`), so no notification
permission is declared in the manifest. Photo, document and camera picking
use the system pickers, and Asset Store Kit needs no extra permission;
`module.json5` requests only `ohos.permission.INTERNET`,
`ohos.permission.CAMERA` and `ohos.permission.MICROPHONE`.

## Pairing and local development

On the computer, open Alma → **Settings → Remote Access** and show the pairing
QR code. On the phone, either scan it or paste the `alma://connect?...` link.

- `u` is the backend target. An `https://` relay target with `e2e=1` and `k`
  (pairing code) uses the encrypted relay tunnel. A plain `http://` target
  (for example `http://<Mac LAN IP>:23001`) uses the direct backend for local
  testing.
- Pairings are stored per Mac; each pairing gets its own device id
  (`x-alma-device` header), derived from the target and code so the same Mac
  reused across links keeps the same identity.
- Switching computers, forgetting a computer, and adding another computer all
  live in Settings / the Devices sheet.

### WebSocket origin on HarmonyOS

Alma's server origin guard rejects WebSockets whose `Origin` does not match
the address and port being served. HarmonyOS `@kit.NetworkKit` WebSocket
(Lws) otherwise sends a bare `Origin: http://127.0.0.1` without the port, and
setting an explicit `origin` header creates duplicate Origin headers instead
of replacing it (both are rejected with 403). `DirectSocket` and the relay
`WsConn` therefore set no custom `origin` header and pass
`supportOriginPort: true` in `WebSocketRequestOptions`, which makes Lws send
a single port-qualified Origin. The direct `/ws/threads` upgrade was verified
on the API 26 emulator; the relay handshake was only compiled.

For a local development backend, follow the `ios-native/README.md` recipe
(hidden dev instance with `ALMA_START_HIDDEN=1` and a mock provider) and pair
against the dev port (23001–23005).

## Layout

```
harmony-native/
  AppScope/app.json5               bundle now.alma.harmony, version 0.4.0
  build-profile.json5              API 12 product, strict mode
  hvigor/hvigor-config.json5       hvigor config
  entry/build-profile.json5        entry module build config
  entry/src/main/module.json5      EntryAbility, permissions, deep-link skill
  entry/src/main/resources/        strings, colors, icons, main_pages, rawfile
  entry/src/main/resources/rawfile/mermaid/
                                   bundled mermaid.min.js and renderer page
  entry/src/main/ets/
    entryability/EntryAbility.ets  store init, deep links, theme sync, window
    pages/Index.ets                root state switch: pairing/settings/chat/threads
    core/
      Bytes.ets                    UTF-8, base64url, SHA-256, HMAC, HKDF
      Crypto.ets                   P-256 ECDH, HKDF session keys, AES-256-GCM stream
      InnerFrame.ets               E2E inner frame encode/decode (JSON + binary)
      RelayTunnel.ets              relay WebSocket, handshake, tunneled HTTP/WS
      Backend.ets                  DirectBackend, RelayBackend, HTTP/WS transport
      AlmaAPI.ets                  REST client (threads, messages, models, settings,
                                   speech transcription, Mac TTS)
      ThreadSocket.ets             /ws/threads WebSocket protocol
      Models.ets                   thread/message/part/model/workspace JSON models
      ThreadLedger.ets             desktop thread-state ledger + RowKeys.keyed
      DeltaAccumulator.ets         live delta accumulation and gap resync
      ActivityFolding.ets          tool/reasoning folding defaults and overrides
      ChatDays.ets                 thread-list day headers and list timestamps
      Support.ets                  outbox, retry status, stream/fetch pacers
      ThreadModel.ets              per-thread state machine (load, send, stream, queue)
      Pairing.ets                  pairing links, pairing store, device identity
      SecureStore.ets              Asset Store secrets with preferences fallback
      Attachments.ets              photo/file/camera/clipboard picking + image resize
      VoiceNotes.ets               voice recording/cache files, relocating, pruning
      VoiceRecorder.ets            AVRecorder m4a capture, live levels, 120 s limit
      VoicePlayer.ets              shared AVPlayer voice capsule playback/seek
      VoiceOut.ets                 read-aloud text cleanup, Mac TTS clips,
                                   CoreSpeechKit phone voice, auto-read coordination
      DiskCache.ets                500 MB LRU disk cache for remote file bytes
      RemoteImages.ets             backend/direct image fetch, decode, coalescing
      ThreadCache.ets              per-Mac thread-list/conversation disk cache
      ComposerDrafts.ets           per-Mac debounced composer draft store
      LocalNotify.ets              local reply notifications + tap routing
      Store.ets                    preferences-backed KV (non-secret app state)
      Json.ets                     custom JSON parser/writer
      Errors.ets                   relay/API error types
      AppModel.ets                 app session: pairings, backend, threads, models,
                                   notifications, lightbox, table viewer, Mermaid
                                   viewer, browser, foreground lifecycle
    ui/
      Theme.ets                    light/dark palette, spacing, time/token format
      MarkdownText.ets             full Markdown parser/renderer (code, tables, images)
      CodeBlock.ets                fenced code block header, highlighting, Copy
      Mermaid.ets                  ArkWeb Mermaid diagram block + full-screen viewer
      Highlighter.ets              syntax highlighting for fenced code languages
      RemoteImage.ets              async image component with retry + lightbox tap
      ImageViewer.ets              full-screen zoom/pan lightbox
      TableViewer.ets              full-screen Markdown table viewer with Copy menu
      InAppBrowser.ets             ArkWeb in-app browser with progress + controls
      FileCard.ets                 file attachment card, tap opens system viewer
      VoiceCapsule.ets             play/pause voice capsule, waveform bars, clock
      PairingView.ets              scan QR / paste link, camera permission
      ThreadsView.ets              grouped chat list, archived view, actions, Mac sheet
      ChatView.ets                 chat timeline, composer, attachments, recording,
                                   transcription state, auto-read scheduling
      MessageRow.ets               one message row + parts, voice capsule, actions,
                                   Read / Stop button
      SettingsView.ets             connection, appearance, notifications, Voice,
                                   computers
```

## Architecture

### Layers

`ui/` → `AppModel` (singleton session state + listeners) → `ThreadModel` (one
per open thread, implements `ThreadHost`) → `AlmaAPI` REST / `ThreadSocket`
`/ws/threads` → `Backend` (`DirectBackend` for HTTP/WS or `RelayBackend` over
`RelayTunnel`).

`EntryAbility` initializes `Store` (preferences) before `AppModel.shared()`,
forwards deep links, syncs the system dark/light mode, and calls
`AppModel.resume()` on foreground. Navigation is a single `Index` page that
switches between pairing, settings, chat and thread list based on `AppModel`
state; views subscribe to `AppModel.tick` in `aboutToAppear` / unsubscribe in
`aboutToDisappear`.

### E2E relay tunnel

For an E2E pairing link (`u` = relay URL, `e2e=1`, `k` = pairing code):

- The phone derives a routing token from the code (HKDF-SHA256) and opens the
  relay WebSocket with the `x-alma-device` device id.
- The tunnel performs the relay handshake (including pairing-replaced proof
  handling), then a P-256 ECDH key exchange with a transcript containing both
  public keys and nonces, hashed with SHA-256.
- HKDF-SHA256 derives `c2s` / `s2c` AES-256-GCM keys and initiator/responder
  confirmation keys; the pair of direction keys is bound to the pairing code
  as salt.
- Each direction is an `AeadStream`: 12-byte nonce carrying a big-endian
  counter, AES-256-GCM with empty AAD, 16-byte tag; replay protection uses a
  1024-entry sliding window. Out-of-order frames are rejected on the ordered
  channel.
- Plaintext is an inner frame: JSON text frames, or binary frames with a
  5-byte header (`0` + big-endian header length) followed by a JSON header
  and raw payload (large bodies/WebSocket messages). Compressed (`z: 1`)
  frames are explicitly rejected in this version instead of being silently
  misread.
- `RelayBackend` multiplexes HTTP requests and WebSocket channels over the
  single encrypted tunnel; `AlmaAPI` and `ThreadSocket` are transport-agnostic.

### Thread state (P0 ledger rules)

The Swift/Kotlin/desktop ledger rules are ported into `ThreadLedger.ets`,
`DeltaAccumulator.ets` and `ThreadModel.ets`:

- Live WebSocket writes are tracked in the ledger; a REST snapshot fetched
  with ticket `requestedAt` may only remove messages whose last live write is
  provably older than the request. Everything else merges.
- Live deltas (text, reasoning, tool state/output, metadata, part
  add/update/done) accumulate into message copies; gaps trigger a targeted
  re-fetch/resync.
- Optimistic sends use `optimistic-...` ids, survive reconnects via the send
  outbox, settle against server snapshots (`optimisticId`), are auto-resent
  only within the safe settle policy, and otherwise surface "Not delivered"
  with Retry / Edit / Discard.
- UI row identity uses `RowKeys.keyed(messages)`: key is
  `metadata.optimisticId ?? id`, falling back to `id` then `id#index` on
  collisions. `ChatView` wraps rows in stable `MessageRowState` objects keyed
  by thread/draft tag + row id so an optimistic bubble keeps its UI identity
  when the server message replaces it.
- `MessageRow` subscribes through an observed `rev` counter and `ChatView`
  recomputes a lightweight message signature on each state tick, so in-place
  streaming mutations (parts/text/tool output), reaction changes and version
  metadata updates repaint without losing row state.
- Compaction summaries and system messages are hidden; compaction indicators
  render as a compact card, matching iOS. `sendKey`/ledger ordering and
  message version switching (`switchVersion`) match the desktop contract.

### Theme, Markdown and images

`Theme.palette(dark)` holds light/dark palettes; the appearance preference
(`system` / `light` / `dark`) is stored in preferences and `system` follows
`EntryAbility.onConfigurationUpdate` via `ConfigurationConstant.ColorMode`.
`EntryAbility` also sets the window's status/navigation bar background and
content colors from the effective theme (`setWindowSystemBarProperties`), and
the root `Index` stack expands its background into the bottom system area
(`expandSafeArea`), so dark mode has no white system bands.

`MarkdownText.ets` is a custom parser/renderer covering ATX headings,
horizontal rules, blockquotes, bullet/numbered lists, fenced code blocks
(```/~~~) with language labels and a Copy button (rendered by
`CodeBlock.ets`), and pipe tables. Closed ```mermaid fences render through
`Mermaid.ets` instead: an inline, non-interactive ArkWeb `Web` component loads
the bundled `rawfile/mermaid/index.html` with `mermaid.min.js`, receiving its
JSON config through the URL fragment and reporting measured size or parse
errors back over `console` markers. Blocks cache measured heights and
parse-failed keys, show a spinner while rendering, fall back to the normal code
block when Mermaid rejects the fence, and keep unclosed (streaming) fences as
code until the closing marker arrives. The header offers Code / Diagram and
Copy (Copied feedback); tapping the diagram opens `MermaidViewer` full screen
with a floating Close button or system Back. Fenced code is syntax
highlighted by `Highlighter.ets` for common C-like, scripting, shell, SQL,
JSON/YAML/XML/HTML/CSS, diff and Markdown languages. Tables
support escaped pipes and alignment; cells wrap to computed column widths and
the table scrolls horizontally when wider than the bubble. Each inline table
carries a header bar with its `columns × rows` dimensions (header included)
and an **Expand** button that opens `TableViewer.ets` full screen: sticky
header row, vertically scrolling body, synchronized horizontal scrolling,
alternating row backgrounds, and a **Copy** menu with Copy Markdown and Copy
TSV (inline formatting stripped, tabs/newlines sanitized) plus close via × or
system Back. Inline spans cover bold, italic, strikethrough, inline code,
links, autolinks and bare URLs; `http`/`https` links open in the in-app
browser overlay (`InAppBrowser.ets`) and `mailto` links go through the system
(`ctx.openLink`); if the browser overlay cannot open the link, `http`/`https`
fall back to `ctx.openLink`.

`InAppBrowser.ets` hosts an ArkWeb `Web` component with JavaScript and DOM
storage enabled, a 2 px loading progress line, and floating circular controls
at the bottom: Close, Back / Forward when history allows, and a More menu
with Reload, Copy Link and Open in Browser. Main-frame load errors show a
"Couldn't load this page" overlay with the error string, Retry and Open in
Browser. Requests for non-web schemes (`mailto:`, `tel:`, custom schemes) are
intercepted with `onLoadIntercept` and handed to `ctx.openLink`; the page
stays where it was. Close via × or system Back dismisses the overlay. All
overlays sit above the chat in `Index.ets` (lightbox 10, table 11, browser 12,
Mermaid 13) and system Back closes browser, then table, then Mermaid, then
lightbox.

Markdown images and image attachments render through `RemoteImage`, which
decodes `data:` URLs locally or loads bytes through `AlmaAPI.imageBytes`
(backend/localhost image routes go through the 500 MB `DiskCache` LRU under
`cache/RemoteFiles`, keyed by scope, path and version; external URLs are
fetched directly), coalesces in-flight loads, and retries transient failures.
Tapping a rendered image opens the full-screen `ImageViewer`: pinch zoom
(1×–4×), double-tap 2.5× toggle, pan with clamping, Retry on failure, and
close via × or system Back. Non-image file parts render as a `FileCard`;
tapping fetches or decodes the bytes, writes a sanitized copy under
`files/opened/`, and launches the system viewer through
`ohos.want.action.viewData` with read URI permission.

### Attachments, secure storage and notifications

`Attachments.ets` backs the composer attachment menu: Photos
(`PhotoViewPicker`, up to 4 per pick), Take Photo (`CameraPicker`), Choose
File (`DocumentViewPicker`, up to 8) and Paste Image (system pasteboard).
Raster images are converted to JPEG at max 1600 px / quality 85, files are
capped at 20 MB, and up to 8 attachments can be queued. Sending or queueing
attachments requires a vision-capable model. Attachments travel as base64
data URLs in the outgoing message and stay attached to pending/queued/refill
state in memory; they are not persisted in the outbox across app restarts.

`VoiceRecorder.ets` is a singleton around `AVRecorder` (AAC in `.m4a`, mono
24 kHz, 32 kbps) with runtime microphone permission, a 50 ms ticker reading
`getAudioCapturerMaxAmplitude()` into normalized levels, and its own 120 s
limit timer. `VoiceNotes.ets` manages `files/voice-notes/rec-<uuid>.m4a`
recordings (relocating `file://` URLs by basename after container moves and
pruning old recordings) and `cache/VoiceNotes/clip-<hash>.<ext>` cached
server clips, seeded after upload so the echoed message needs no fetch.
`VoicePlayer.ets` is a single shared `AVPlayer` (`STREAM_USAGE_VOICE_MESSAGE`)
that resolves a local recording, a cached clip or bytes fetched through the
backend, guards stale async callbacks with generation counters, and exposes
phase/elapsed/progress to `VoiceCapsule`. The capsule only re-renders when
its clip becomes active or stops, not on every recorder tick; individual
waveform bar cells handle seek taps. `ThreadModel.send` uploads a local
recording through `AlmaAPI.uploadVoiceNote` (`POST /api/voice-notes`,
`content-type`, `x-alma-filename`) before generating, with short retries on
tunnel drops, and persists the voice note in the outbox for Retry and
restore; `MessageRow` renders `VoiceCapsule` above text parts for messages
whose `metadata.voice` parses as a `VoiceNote`.

Voice-note transcription runs after `VoiceRecorder` finishes a recording and
before the message is sent. `ChatView.finishVoice` reads the M4A file, calls
`AlmaAPI.transcribeSpeech` (`POST /api/speech/transcribe`, JSON response
`{text, language}`, max 25 MB, headers `content-type` and
`x-alma-audio-type`), and keeps a `transcribingVoice` state that swaps the
composer for a spinner, `Transcribing…` text and a Cancel button. The
transcript is trimmed and merged as `typed + ' ' + transcript` (or just one
of them when either is empty); transcription failures are swallowed so the
voice note still sends with whatever was typed. A `voiceRun` counter guards
stale completions: Cancel, model changes, thread switches, swipe-back and
disappearance invalidate the in-flight request and remove the pending
recording. Sending records the expect-reply marker through
`VoiceOut.expectReply` before `ThreadModel.send` so auto-read works even for
a new draft thread whose server id is adopted later
(`VoiceOut.renameThread` migrates the marker).

`VoiceOut.ets` implements read-aloud. `SpeechText` strips fenced code, images,
links, URLs, HTML, Markdown markers and table rules, then splits the result
into sentences and chunks capped at 30 Han / 80 Latin characters. The
singleton `VoiceOut` streams chunks from the paired computer through
`POST /api/tts/generate` (`{text}` JSON to WAV) with a lookahead of two
requests, plays each WAV clip through `AVPlayer` using temporary
`cache/VoiceNotes/voice-out-<uuid>.wav` files removed after playback, and
falls back to the phone's CoreSpeechKit `textToSpeech` voice when the Mac
fails or times out (12 s per piece when the phone can speak, 60 s when it is
the only voice, 120 s Mac cooldown after a fallback). `ensureEngine` creates
`zh-CN` (person 13) and `en-US` (person 8) engines online; unsupported
languages or engine creation failures count as "no phone voice" and compose
the `Couldn't Read Aloud` alert with `This phone has no text-to-speech voice
for this language to read it instead.`. Settings keys `voiceOut.autoRead` and
`voiceOut.phoneFirst` back the Voice card (phone-first skips Mac TTS when the
phone has a voice for the reply language). `expectReply`/`turnEnded` track
which assistant messages existed before a send, ignore compaction summaries,
hidden `personalDuplicateOf` repeats and `(no output)`-style sentinels, read
only new assistant replies within a 15-minute window and once per turn, and
`ChatView` schedules `turnEnded` 400 ms after generation finishes only while
the app is foregrounded. Recording, voice-capsule playback and backgrounding
each call `VoiceOut.stop()`, and `leave`/thread switch clears the pending
expectation and stops playback.

`SecureStore` stores connect codes and per-Mac device identities in Asset
Store Kit (alias `alma.<key>`, `DEVICE_FIRST_UNLOCKED`, overwrite on
add/update); non-secret app state remains in the `alma` preferences file. If
Asset Store is unavailable it falls back to preferences, and migrates a
matching legacy preference value into Asset Store when available.

`LocalNotify` creates a social-communication slot and publishes BASIC_TEXT
reply or failure notifications when a generation ends while that thread is
not foreground, using a Markdown-stripped preview (up to 170 characters). The
notification's WantAgent reopens the app with `threadId`; opening the thread
cancels the notification, and a new generation for the same thread replaces
it. Notification permission is requested once after the first online
bootstrap and can be managed from Settings. Notifications are local to the
running app process: if HarmonyOS kills the app, no reply notification is
delivered (remote push through a relay or Mac is not implemented).

## Supported features

- Pairing: QR scan (Scan Kit, camera permission), paste `alma://connect?...`,
  deep-link handling on cold start and while running, pairing error notices.
- Multiple computers: saved pairings, active computer switching, add computer
  (QR or link), forget computer with confirmation, per-Mac device identity.
- Connection state: connecting/online/offline/not-paired status, retry button,
  foreground resume/reconnect, device-revoked detection, bootstrap retries.
- Thread list: server-side list with ETag/304 and `delta=1` refresh, cached
  cold-start list with offline reading, day headers (Today / Yesterday /
  dated), tail state (Working… / unread dot / time), search by title/model,
  favorites star and toggle, rename, Mark as Read, Archive / Unarchive with an
  `Archived (N)` view, delete with a 4 s undo toast settled before switching
  computers, working and `Draft` indicators, new chat, load/empty/offline
  states.
- New replies: per-pairing persisted unread tracking from background
  generation ends, cleared by opening the thread, foregrounding or Mark as
  Read, and synced through `POST /api/threads/:id/read` and monotonic
  `thread_read` updates.
- Chat: streaming assistant text and reasoning, folding of reasoning and tool
  cards driven by Chat settings (Tool calls Automatic / Expanded / Folded,
  Fold thinking Off / On) with per-part tap overrides, tool cards (name,
  running/done/failed, completion result, streaming stdout/stderr,
  input/output expansion), Markdown rendering
  (headings, inline styles, links in the in-app browser, quotes, lists,
  highlighted code blocks with Copy, Mermaid fences rendered as inline
  diagrams with Code/Diagram toggle and Copy plus a full-screen viewer,
  pipe tables with cell layout, horizontal
  scrolling and full-screen Expand viewer with Copy Markdown / Copy TSV,
  inline `data:`/remote images), file cards that open in the system viewer,
  in-app browser overlay with progress line, Back / Forward, Reload, Copy
  Link, Open in Browser, error overlay with Retry, and external-scheme
  handoff), message
  reactions (display + quick picker), response version paging, copy,
  reply/reply banner, edit user message, retry message/last response, delete
  message, per-message timestamps/actions, optimistic "Sending…" / "Not
  delivered" states.
- Composer: multiline text, send, stop, steer while generating, queue
  messages (Send now / remove), retry-with-countdown status, editing banner,
  reply banner, unsent Retry/Edit/Discard actions, stopped-steer notice,
  compaction running/result/error notice, attachment menu (Photos, Take
  Photo, Choose File, Paste Image) with preview chips, remove buttons, image
  downscaling/JPEG conversion, 20 MB per-file and 8-attachment limits,
  vision-model gating, per-thread drafts persisted across restarts and
  cleared on normal/queue/voice send (edit text is never saved, cancelling
  or sending an edit restores the saved draft), and a Mic button that records
  a voice message while
  the composer shows the recording strip (live level bars, elapsed clock,
  Cancel, Send), a starting/finishing spinner, or `Transcribing…` with Cancel
  while a recorded voice note is being transcribed.
- Voice messages: tap-to-record standalone voice notes (AAC `.m4a`, mono
  24 kHz, 32 kbps, up to 120 s) with live peak levels sampled every 50 ms and
  reduced to at most 64 waveform points, minimum 200 ms length, recording
  canceled on background, thread switch or Back with its file removed; voice
  bubbles carry an optimistic capsule with a play button, waveform and
  duration clock; sending uploads the clip through `POST /api/voice-notes`
  and sends `metadata.voice = {url, mediaType, durationMs, waveform}` (an
  optional typed draft or queued attachments can accompany the voice);
  failed uploads keep the recording for Retry / Edit / Discard and survive
  app restart via the outbox; incoming or echoed server clips play through
  the backend path proxy (or a local file) with fetch, local caching under
  `cache/VoiceNotes`, pause/resume, seek by tapping the waveform, a single
  active clip at a time, and silent reset when a clip cannot be played.
  Older backends without `/api/voice-notes` fall back to a text message when
  words/files were typed, or show "This computer doesn't support voice
  messages." for voice-only sends.
- Voice transcription: recorded voice notes are sent to
  `POST /api/speech/transcribe` with the clip's media type before upload; the
  transcript is appended to any typed draft and becomes the message text,
  Cancel/thread-switch/model-switch discards the pending recording and
  request, and transcription errors still send the voice note.
- Read-aloud: per-message Read / Stop action and automatic reading of each
  new reply after a sent message when enabled; Settings Voice card with
  persisted `Read Alma's replies aloud` and `Read with the phone's voice`
  toggles; Mac TTS through `POST /api/tts/generate` with sentence chunks,
  lookahead, WAV clip playback and temporary-file cleanup; CoreSpeechKit
  phone fallback and phone-first mode for `zh-CN` / `en-US`; `Couldn't Read
  Aloud` alert when neither voice can read a reply; silent/no-output and
  hidden-repeat filtering; stops when the app backgrounds, a recording
  starts, a voice capsule plays, the thread changes, or Stop is tapped.
- Images: backend-proxied remote image loading with a 500 MB LRU disk cache,
  external URL loading, inline image decoding, retry on transient failures,
  and a full-screen lightbox with pinch/double-tap zoom, pan and retry.
- Model controls: model picker, reasoning effort picker, response speed
  picker (standard/fast/ultrafast where supported), workspace/project picker,
  context usage fetch + percentage/tokens, compact context action.
- Thread actions in chat: rename, retry last response, delete chat.
- Settings: connection summary and reconnect, appearance system/light/dark,
  Chat card (Tool calls Automatic / Expanded / Folded, Fold thinking
  Off / On, save failure notice), Voice card (Read Alma's replies aloud,
  Read with the phone's voice, both persisted), notifications
  permission/status/settings
  card, computers list with active/switch/forget, add computer (QR/paste),
  version and E2E note, general/pairing notice dismissal.
- Notifications: one-time runtime permission prompt, local reply/failure
  notifications while the app process is alive and the thread is not
  foreground, plain-text preview, tap-to-open-thread routing, cancellation
  on open/new generation, and notification settings shortcut.
- Secure storage: Asset Store Kit for connect codes and per-Mac device
  identities, legacy preference migration, and preferences fallback when
  Asset Store is unavailable.
- Navigation: pairing → thread list → chat; settings; swipe right in a chat
  to close it; hardware/system theme changes; app state kept in `AppModel`
  across views; lightbox, full-screen table viewer, in-app browser and Mermaid
  viewer close on system Back (browser → table → Mermaid → lightbox overlay
  order).

## Not ported from ios-native yet

This is a first-pass core client; these iOS features/optimizations are
intentionally skipped and can be added later:

- Agents / herdr coding-agent screens, prompts, file browser, workspace
  artifacts, remote terminal, and desktop/screen streaming (WebRTC / remote
  desktop); saved prompts (`/` menu, `{{blank}}`), GIF playback, full-screen
  long-code viewer/virtualization, tree workspace layouts, bots/rooms/leads,
  and upstream non-English localization (strings are English-only).
- Speech features beyond voice messages, voice-note transcription and
  read-aloud: keyboard dictation / live speech recognition and dictation UI.
- Image annotation/editing before sending, link preview cards, and video/file
  download UI beyond the open-in-system-viewer card.
- Remote push notifications when the app process is killed (the Mac/relay
  push path and APNs-equivalent service), widgets, Live Activities-style
  ongoing notifications, share sheet/import/export, live translation,
  bots/rooms/personal agents, GTD/projects parity beyond the workspace picker,
  audio/haptics polish.
- Transport extras: E2E gzip frames, iOS link probes/tailnet/RTC upgrades,
  automatic LAN-vs-relay route selection (direct `http://` pairing links do
  work), background socket pause/resume timers, and cross-restart persistence
  of outbox attachments (remote image bytes do have a disk cache; the thread
  list, conversations and composer drafts are cached per Mac).
- Full parity of iOS Markdown link cards and some advanced Markdown extras;
  chat auto-follows streaming output while the user stays near the bottom and
  pauses when scrolled away.
- Verification gaps: E2E relay end-to-end against a live relay, real-camera
  QR scanning and camera capture, gallery/clipboard image success paths,
  physical-device signing/install, `403 device_revoked` handling, Asset Store
  fallback, large-attachment/upload paths, real-device microphone capture
  with audible voice playback (and the microphone permission denial, voice
  `404` fallback and 120 s auto-stop paths), transcription through a real
  cloud speech provider, a real Mac TTS voice, and the English phone-voice
  fallback were not exercised on the emulator.
