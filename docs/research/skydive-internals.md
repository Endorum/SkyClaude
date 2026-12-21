# Skydive internals — static inspection findings

Target: `~/.codex/skydive/Skydive.app`, version 26.1217.1002610 (build 1002610, `SkydiveCommitSHA` 312d59d8…), inspected 2026-12-21.
Method: read-only. `strings`, `otool -L/-tv`, `nm -u`, `plutil`, `assetutil`, `codesign -d`, `defaults read`, and `sqlite3` on a **copy** of the task database. Nothing was launched, patched or sent over the network.

Evidence labels used below:

- **[BIN]** literal string in the main executable (`__cstring`, or a ≤15-byte Swift inline string recovered from `mov/movk` immediates in the disassembly).
- **[META]** Swift reflection metadata (type, field and enum-case names). Names are exact; what they do is inferred.
- **[CFG]** server-delivered config cached locally in `defaults read com.openai.sky.dive` → `com.Statsig.InternalStore.localStorageKeyV2` (JSON, 36 KB). This holds the **system-prompt template**.
- **[DB]** the local SQLite store.
- **[INFERRED]** my interpretation.

The app has no `.lproj`/`.strings` files. All UI text is English and compiled into the binary.

Scratch dumps (session-scoped, will be cleaned up): `/private/tmp/claude-501/s/068263234485/scratchpad/re/` — `main.txt` (strings), `app.txt` (app string region), `small.txt` (inline strings), `sysprompt.txt` and `tcprompt.txt` (the two cached prompt templates, full text), `db/` (database copy).

**Biggest single finding:** the model-facing command grammar is not something we have to guess. The client fills a prompt template that is cached in plain JSON in the user's preferences (`skydive-system-prompt`, 22 KB; `skydive-transceiver-prompt`, 8.5 KB). Section 1 and 2 quote its command tables.

---

## 1. Action command language

### 1.1 Two layers

There are two representations of the same commands **[INFERRED from BIN + META + CFG]**:

1. **Line DSL** — what the model writes. The prompt says: "In final, write only commands, one per line, in the order to perform them." **[CFG]**
2. **`skydive_v1` JSON events** on the WebRTC data channel. The server parses the model's token stream and forwards structured `computer.commands` batches. The client also still contains a local line parser (settings key `commandSyntax`, template slot `{{streaming_parser}}`, error "Invalid line break in a Skydive command.") for the non-v1 "Transceiver"/legacy engine path.

A clone only needs layer 1 plus its own executor.

### 1.2 Line DSL — syntax rules **[CFG, verbatim]**

- "Uppercase names stand for parameters. Brackets mark optional parts and are not literal."
- "Newlines separate commands. Spaces and tabs are only for arguments. The final ending also terminates the last line."
- `KEY` "is a keyboard name from the list below. Use named keys for shortcuts and text for literal characters."
- `CHAR` "is a keyboard character such as $ or é. It must be reachable on the local keyboard with a single key and optional Shift or Option."
- `BUTTON` "is left, right, or middle. Key names left and right mean arrow keys, not mouse buttons."
- `X,Y` "are finite numbers, top-left origin. On each axis an unsigned value is an absolute picture-pixel coordinate and must be inside the picture. A leading + or - moves the pointer by that many desktop points, independent of picture scale. Both axes may be mixed. Use +0 to leave an axis in place."
- `DY,DX` "are signed integer pixels. Positive DY scrolls up; positive DX scrolls right. DX defaults to 0."
- `MS` "is a finite nonnegative number of milliseconds. It defaults to 32."
- `TIMESTAMP` "is a finite, nonnegative monotonic reference timestamp in seconds, on the same time base as the supplied monotonic time and recent-command timestamps."
- `TEXT` "is the rest of the line."

Note the no-space forms: `move512,+20`, `scroll-120`, `sleep12.5`. The binary's own error messages confirm them: "Use moveX,Y with two finite coordinates.", "Use scrollDY or scrollDY,DX with integer pixels.", "Use sleep or sleepMILLISECONDS." **[BIN]**

### 1.3 Input verbs **[CFG, verbatim table]**

| Form | Effect | Example |
| --- | --- | --- |
| `angle DEG` | Rotate the computer pointer clockwise, −360 to 360; 0 resets it. | `angle 45` |
| `moveX,Y` | Move the pointer. Moves with a held mouse button are drags. | `move512,+20` |
| `click[ BUTTON]` | Click at the pointer, then let go of that button. Defaults to left. | `click right` |
| `drag BUTTON` | Hold this mouse button at the pointer until release. | `drag left` |
| `scrollDY[,DX]` | Scroll at the pointer. | `scroll-120` |
| `KEY` | Tap this keyboard key. Write its name alone on a line. | `enter` |
| `press CHAR` | Tap a character such as a symbol or accented letter. | `press $` |
| `text TEXT` | Type the rest of the line literally, without quotes or escapes. The first space after text is the separator; all other spaces are typed. No keys may be held; release first. | `text Hello, world!` |
| `hold KEY` / `hold CHAR` | Hold this key until release. | `hold shift` |
| `release` | Let go of all keys, modifiers, and mouse buttons. No arguments. | `release` |
| `sleep[MS]` | Delay for a duration. | `sleep12.5` |
| `wait TIMESTAMP` | Delay until this absolute time. Does nothing if it has passed. | `wait 123.456789` |
| `stop` | Let go of all holds and finish. Must be the last command. | `stop` |
| `confirm MILLISECONDS X,Y : ACTION` | Start a timed user review before a consequential action (see §4.4). | `confirm 5000 640,410 : send email` |
| `confirm cancel` | Dismiss a pending review. | |
| *symbolic hotkey name* | A macOS system shortcut, written alone on a line (§1.5). | `spotlight` |

Additional verbs with evidence only in the binary:

- `move X,Y [SPEED]` — optional per-move speed. "Use move X,Y [SPEED]. Omit SPEED to use the current preset." / "Move speed must be finite and at least 1 desktop point per second." **[BIN]**
- `inspect` — "inspect takes no arguments."; server event `computer.inspect.started`; errors `inspection_pending`, `inspection_timeout`. Requests a high-detail look **[INFERRED]** (`InspectionLayout` type exists).
- `hangup` — ends the session ("Stopped by hangup").
- `clear` — "clear takes no arguments." Removes all overlay marks (§2).
- `hotkey` — JSON command type and "Unsupported Skydive hotkey."; in the line DSL this is the bare `KEY` / symbolic name **[INFERRED]**.
- Task verbs (§6.4): `request`, `title`, `activate`, `pause`, `deactivate`, `dismiss`, `finish`, `peek`, `note`, `memorize`.

There is **no dedicated double-click or key-combo verb**. A combo is `hold cmd` → `c` → `release`. A straight drag is `drag left` → one timed `move` → `release`: "For a straight drag, hold the mouse button, send one timed move to the destination such as `move X,Y <speed>`, then release. Skydive interpolates the path. Use waypoints for curved drags." **[BIN]**

Correction to the community notes: `mouse_button_hold`, `mouse_button_release`, `key_hold`, `key_release`, `mouse_relative`, `mouse_scroll` are **RemoteScreen** wire event names (they sit next to "This keyboard or mouse event is unsupported by the remote."), not model verbs **[INFERRED from string adjacency]**.

### 1.4 Key names **[BIN table]**

`command`/`cmd`, `shift`, `option`, `ctrl`/`control`, `right_shift`, `right_option`, `right_ctrl`/`right_control`, `right_cmd`/`right_command`, `enter`/`return`, `backspace`, `delete`, `escape`, `space`, `home`, `pageup`, `pagedown`, `left`, `right`, `down`, `grave`, `minus`, `equal`, `left_bracket`, `right_bracket`, `backslash`, `semicolon`, `apostrophe`, `comma`, `period`, `slash`. (`up`, `end`, `tab`, function keys and letters/digits are almost certainly present but are too short to show up in my dump — **[INFERRED]**; the prompt uses `tab` and `enter` in examples.) The real list is injected at `{{keyboard_names}}`.

### 1.5 Symbolic hotkeys **[BIN names, CFG rules]**

`spotlight`, `spotlight_window`, `next_input_source`, `previous_input_source`, `toggle_voice_over`, `focus_status_items`, `toggle_dock_autohide`, `character_viewer`, `application_windows`, `screenshot`, `screenshot_to_clipboard`, `screenshot_region`, `screenshot_region_to_clipboard`, `focus_application_window`, `decrease_contrast`, `increase_contrast`, `toggle_zoom_smoothing`, `focus_next_control`, `toggle_full_keyboard_access`, `focus_floating_window`, `focus_next_window`, `focus_menu_bar`, `focus_dock`, `focus_toolbar`, `toggle_zoom`, `zoom_in`, `zoom_out`, `invert_screen`, `mission_control`, `show_desktop`, `look_up_word`, `space_left`, `space_right`, `help`.

Rules: "These names are standalone commands. Do not use them with press or combine them with modifiers. Use release first if any keys, modifiers, or mouse buttons are held." The client reads the user's actual binding (`kHISymbolicHotKeyCode/Modifiers/Enabled`); if unbound the command fails ("Assign this symbolic hotkey in System Settings › Keyboard › Keyboard Shortcuts."). Feature is switchable: "Symbolic hotkeys are disabled. Enable them in Skydive Settings for the local Mac."

### 1.6 Coordinate space

- Absolute coordinates are **pixels of the picture the model was sent** (the encoded video frame), top-left origin. "Coordinates are pixels in the image." **[BIN]**
- Relative (`+`/`-`) offsets are **desktop points**, independent of picture scale. **[CFG]**
- The client tells the model the scale: "Use picture coordinates. 100 picture pixels span <n> …" and "Drawing sizes use picture pixels, the same units as click coordinates." **[BIN]**
- Multi-display: the picture is a composite (large active view + thumbnails). Coordinates on a thumbnail mean "peek at that display" (§5.3).
- Validation errors: "Absolute mouse coordinates must be within the picture. Use + or - in move for relative offsets.", "Mouse move is too large. Use smaller steps.", "Mouse move must end within a display.", "The pointer is outside the active display. Use an absolute move on the main view first."

### 1.7 Timing and pacing

- Cursor speed presets: `deliberate`, `balanced`, `fast` **[META enum, BIN]**. Prompt fragment built by the client: "The Cursor speed preset at session start is <preset>. … Balanced and deliberate use <n> desktop points per second. Ordinary moves on a local capture target use logarithmic timing calibrated to those rates at 600 points. Fast moves immediately." and "Ordinary pointer moves at rates above <n> points per second move immediately." The numeric rates are interpolated at runtime; I could not recover them statically.
- `sleep` default 32 ms. A "Collapse sleep" setting and a `{{sleep_timing}}` slot exist; `sleepCredit` field suggests sleeps are credited against time already spent **[INFERRED]**.
- Text typing: "Delay after each text key-down and key-up event. The default is 0.25 ms, matching Sky. Set 0 for no typing delay." (`skydive.textEventMilliseconds`). A gate `skydive-instant-typing` is on for this account.
- `pressMilliseconds` field exists for key-tap hold time **[META]**.
- Prompt guidance: "Avoid long `wait` commands. Return an empty reply to see the next frame. Don't use sleep unless you have an extremely specific relative timing need." and "If you provide an input you expect to majorly change the UI state … don't buffer inputs across the gap. Wait until you see the new UI state before sending the next stage of inputs." **[CFG]**

### 1.8 Held state and failure semantics **[CFG]**

- "Holds survive replies, empty finals, pictures, moves, scrolls, sleep, and wait."
- "Held modifiers combine and apply to key and mouse commands. Finish shortcuts and drags with release unless the hold is needed in the next reply."
- "Do not tap a held key or click a held button; release first." (client error: "<key> is already held. Use release before tapping it.")
- "If a command fails, all holds are cleared and later lines are skipped. The next picture includes the problem. Earlier commands may have taken effect."
- "You should consider a command to be in flight until it shows up in recent commands."
- `text` refuses to run with holds: "Use release before text when any keys or modifiers are held." **[BIN]**

### 1.9 Feedback to the model (the "observation")

Each picture is accompanied by a text block built from this template **[BIN]**:

```
Date: {date}
Time: {time}
Monotonic time: {monotonic_s}
Frame time: {frame_time}
Round-trip time: {rtt_s}
Held modifiers: {modifiers}
Confirmed commands:
{recent_commands}
```

Plus, when relevant, client-authored sentences such as:

- "NACK user-input scope=<K> since=<S> latest=<L>" (§4.3)
- "Blocked or interrupted by user input." / "Rest of reply skipped. Held: <…>" / "The rest of the affected reply was skipped. All held keys, modifiers, and mouse buttons were released."
- "Earlier commands may already have taken effect. Use this picture to decide what to do next. Do not repeat those actions blindly."
- "Could not execute <cmd>" / "Could not perform <cmd>" / "Skipped command without a current display picture." / "Skipped Skydive command: stale input context."
- "The pointer changed displays. Wait for a fresh picture."
- "Annotation changed. Check a fresh picture before clicking."
- "Sending command feedback with the next picture." (log line)

History item kinds confirm the loop: `user_text`, `assistant_text`, `reasoning`, `command`, `command_result`, `observation`, `image_header`, `system_prompt` **[BIN, DB]**.

### 1.10 Data-channel event types (complete list found)

Literal `type` strings **[BIN]**:

| Event | Direction (inferred) | Notes |
| --- | --- | --- |
| `session.created` | S→C | Must match the WebRTC answer. Fields `session.history`, `session.state_snapshot`. |
| `input.text.append` | C→S | Typed request. 1–8192 UTF-8 bytes. Has `submission_id`, `state_revision`. |
| `computer.commands` | S→C | `batch_seq`, `updates[]`. |
| `computer.command.results` | C→S | Per `command_id`: `outcome`, `explanation`, `error{code,message}`, timings. |
| `computer.input.nack` | C→S | User-input interruption. |
| `computer.label.updated` | C→S | `label_id`; user moved/closed an overlay label **[INFERRED]**. |
| `computer.safety.started` / `computer.safety.finished` | S→C | `check_id`; outcome `allowed` / `blocked` / `cancelled` / `unavailable`. |
| `computer.inspect.started` | S→C | |
| `confirm`, `confirm.cancel` | command types | Review flow. |
| `canvas.list`, `annotations.clear` | C→S | Overlay state reports. |
| `task.activate`, `task.dismiss`, `task.finish` | both **[INFERRED]** | Also `task.res…` (truncated inline string, probably `task.resume`). |
| `tool.result.submit` | C→S | `call_id`. Tools must be declared ("Tool not declared by Skydive."). |
| `telemetry.report` | C→S | `capture_to_ready_ms`, `ready_to_start_ms`, `execution_ms`, `offer_to_data_channel_open_ms`, … |
| `memory.history.request` / `memory.history.page` | S→C / C→S | Paged local history. |
| `memory.attachment.request` / `.chunk` / `.unavailable` | S→C / C→S | Sealed blobs (image/jpeg, audio/wav). |
| `memory.updated` | S→C | Task/file/history upserts (chunked). |
| `client.error` | C→S | |
| `{"type":"audio_clear"}` | C→S | Flush model audio (barge-in). |

`computer.commands` update ops: `begin`, `delta`, `ready`, `cancelled` **[BIN]**. So commands are streamed *while still being generated* (`preview`, `append`, `beginsTyping`, `inkPreview` fields): typing and ink start before the line is complete **[INFERRED]**. Errors: "Command before typing completed.", "Overlapping typing command.", "Invalid typing delta.", "Overlapping ink previews.", "Oversized text command."

JSON command `type` values **[BIN]**: `move`, `click`, `drag`, `scroll`, `press`, `hold`, `hotkey`, `sleep`, `wait`, `stop`, `hangup`, `release`, `inspect`, `fill`, `rect`, `line`, `platter`, `circle`, `polyline`, `canvas`, `angle`, `confirm`, `confirm.cancel`, `canvas.list`, `annotations.clear`, `task.activate`, `task.dismiss`, `task.finish`, plus text and ink.

JSON field names **[BIN]**: `absolute`, `relative`, `button`, `character`, `name`, `from`, `center`, `radius`, `points`, `origin`, `title`, `style`, `degrees`, `timestamp`, `action`, `drawing_id`, `canvas_id`, `start_degrees`, `end_degrees`, `task_id`, `preview`, `append`, `field`, `color`, `width`, `text_style`, `command_type`, `command_id`, `frame_id`, `window_index`, `updates`, `outcome`, `explanation`, `error`, `code`, `delivery`, `client_event_id`, `batch_seq`, `update`, `chunk`, `state_revision`, `submission_id`, `label_id`, `check_id`, `call_id`, `held_mod…` (truncated; `held_modifiers`).

Error / close codes **[BIN]**: `stale_context`, `invalid_command`, `execution_failed`, `review_cancelled`, `inspection_pending`, `inspection_timeout`, `too_many_canvases`, `unsupported_event`, `oversized`, `invalid_json`, `invalid_event`, `rate_limit_exceeded`, `revision_conflict`, `task_state_conflict`, `state_resync_required`, `history_unavailable`, `history_already_started`, `history_writer_fenced`, `history_checkpoint_failed`, `history_store_unavailable`, `service_unavailable_error`, `main_dot_unavailable`; close reasons `client_closed`, `expired`, `protocol_error`, `server_closed`.

Limits **[BIN]**: event ≤ 65,536 bytes; text input 1–8192 bytes; application context ≤ 32,768 bytes; offer ≤ 10 MiB; bootstrap session ≤ 8 MiB; task snapshot ≤ 7 MiB; history attachments ≤ 32 MiB per update, ≤ 8,388,608 bytes per blob; canvas list ≤ 32.

Session options seen **[META/BIN]**: `reasoning_effort` (`none`, `xlow`, `low`, `medium`, `high`, `xhigh`, `2xhigh`, `3xhigh`), `symbolic_hotkeys`, `previews`, `canvases`, `command_extensions`, `client_action_freshness`, `inference_transport`, `state_snapshot`, `state_checkpoint`, `frame telemetry`.

---

## 2. Overlay / "Guide" commands

There are **two separate drawing systems**. Which one the model sees depends on template flags (`{{#ink}}`, `{{#writers}}`, `{{#pens}}`, `{{draw_commands}}`) and on the user setting "Enabled drawing tools: … Only use enabled tools." (`skydive.disabledInkTools`).

### 2.1 Raster "ink" tools (primary in the current prompt) **[CFG, verbatim forms]**

| Form | Effect |
| --- | --- |
| `text1 [COLOR] [SIZE] X,Y:TEXT` | "Draw a reply or label." Size 1–256, default 18. Max 4096 characters. Append with `text1 120,220 +:Hello` then `text1 : world`. |
| `bg on [COLOR]` / `bg off` | Auto-fit a backing marker behind new labels. Default: system window background at 92% opacity. |
| `bg move [@SPEED] X,Y …` / `bg down [COLOR] [WIDTH] [@SPEED]` / `bg up` | Manual highlighter. Width 20–1000, default 30. |
| `pen [COLOR] [WIDTH] [@SPEED] X,Y …` | Freehand stroke. Tool names `pen2`…`pen7` (UI "Pen 1"…"Pen 7"). Width 4–9, default 8.36. A line ending in `+` keeps the pen down; `penN up [X,Y]` lifts. |
| `selection X,Y …` | Lasso ink with a closed outline, then move/resize. `selection copy`, `selection cut`, `selection paste [X,Y]`, `selection up`. |
| `erase [WIDTH] [@SPEED] X,Y …` | Erase ink. Width >0 to 4096, default 30. `erase up [X,Y]`. |
| `clear` | "Remove all Skydive ink, text and shapes on this screen in one step." |

Shared rules **[CFG]**:

- "Each tool remembers its own position, color and size. Coordinates and widths use picture pixels. Start with an absolute point; signed axes are offsets from that tool's previous point."
- Tools can run **concurrently** and interleave; `stop` finishes queued strokes and keeps the ink.
- Colors: `red, orange, yellow, green, cyan, blue, purple, pink, white, black, gray`; semantic `primary`, `secondary`, `accent`; `#RRGGBB` / `#RRGGBBAA`. Pens default to `accent`.
- `@SPEED` is 1–10000 picture px/s, default 480, multiplied by the user's Drawing Speed setting ("Defaults to 4").
- Ink is the model's **only** way to answer: "I can't see your output messages, your only way to interact with me or respond to me is by interacting with the computer!" and "Use the available drawing tools to communicate with the user on screen. Do not open or use a text editor or any other app to deliver a message…"
- Placement guidance: keep marks near their subject; for replies with no target, place near the composer and task pills; keep the composer unobstructed; never clear to make room.
- `[[sf:NAME]]` inside label text inserts an SF Symbol (regex `\[\[sf:([a-zA-Z0-9.\-]+)\]\]`) **[BIN]**.

### 2.2 Vector shapes ("flat" drawings and glass platters) **[BIN, verbatim usage strings]**

```
rect X1,Y1,X2,Y2 [COLOR] [fill COLOR] [stroke COLOR] [width N] [id NAME]
fill X1,Y1,X2,Y2 …                       (same shape family; exact difference not recovered)
line X1,Y1,X2,Y2 [COLOR] [stroke COLOR] [width N] [id NAME]
circle CX,CY,R [COLOR] [fill COLOR] [stroke COLOR] [width N] [id NAME]
arc CX,CY,R,START,END [COLOR] [stroke COLOR] [width N] [id NAME]
polyline X1,Y1 X2,Y2 ... [COLOR] [stroke COLOR] [width N] [id NAME]
platter X1,Y1,X2,Y2 [tint COLOR] [radius N] [id NAME]
label X,Y [COLOR] [style STYLE | size N] [font "NAME"] [emphasized] [id NAME] : TEXT
canvas …                                  (opens/updates a separate canvas window)
```

- `STYLE` ∈ `largetitle, title1, title2, title3, headline, body, callout, subheadline, footnote, caption1, caption2`.
- `id NAME` uses `[a-z0-9_-]`; re-sending an ID updates that drawing ("… is ambiguous across canvases. Use unique drawing IDs.").
- A `platter` is a Liquid-Glass card (`PlatterGlassView`); a label whose anchor lies inside the most recent platter is laid out on it.
- "Coordinates and circle radius must be inside the picture. Width and size must be positive finite numbers."
- There is **no arrow, highlight or cursor-pointing verb**. Pointing is done by moving the agent cursor (`move`) and optionally rotating it (`angle DEG`); emphasis by `circle`/`arc`/pen underline **[INFERRED]**.

### 2.3 Dismissal

- Model: `clear` (everything on this screen), `erase` (selective), re-send by `id`, or click a mark's × button after seeing it in a fresh picture.
- User: hovering a mark group shows a close button — "Erase this drawing" / "Erase drawings in this window" (`GlassCloseButton`, `InkClosePanel`). "Use a plain left click to dismiss an annotation."
- The client reports it to the model: "Dismissed annotation.", "User cleared desktop shapes, labels and ink. Tools reset. Start with absolute coordinates."
- Drawings are per display ("Drawings persist per display") and can be retained across tasks (`retainedDrawings`).
- Interruptions: "Drawing paused. Ink is preserved. Restart tools with absolute coordinates." / "Ink interrupted. Start a new stroke with absolute coordinates."

### 2.4 Rendering **[BIN/META]**

Click-through windows (`DesktopCanvasWindows`, `DesktopDrawingOverlay`), raster ink (`RasterInkSurface`, `RasterInkPen`, `RasterInkMarker`, `RasterInkLabel`), Metal shaders (`SubmittedInk.metallib`, `BlossomSurface.metal`), MIT-licensed "Inkwash". Ink plays back animated along the path with pacing (`InkPlayback`, `InkPacing`, `InkCursor`).

---

## 3. User-facing feature inventory

### 3.1 Modes

There is **no "Guide" vs "Do it" mode switch** in this build. The model decides per request whether to act or draw. Input modes are `text`, `voice`, `voiceWithEditor` (`skydive.launcherInput`). Composer placeholders: "Control computer", "Talk or type", "Speak to Skydive".

### 3.2 Reasoning effort and model speed

- Reasoning picker (`skydive.showReasoningEffort`, `skydive.reasoning`): Extra Low / Low / Medium / High / Extra High; icons `composer-gauge-instant|low|medium|high|extra-high|max|pro`.
- "Model Speed" picker, options served by config. Current: `{"label":"Default","model":"sd-fast","caption":"For everyday work","id":"fast"}` **[CFG]**.
- Cursor speed: Deliberate / Balanced / Fast (`cursorSpeed`).

### 3.3 Voice

- Bidirectional voice straight to the model, plus a separate "Native Mic" path (`skydive.nativeMic`, `skydive.nativeMicShortcut`).
- Labels: "Start Voice", "Stop Voice", "Starting voice", "Listening", "Voice paused", "Voice unavailable", "Microphone muted", "Unmute microphone", "Cancel voice connection", "Expand voice input".
- Cues: `VoiceSounds/start.caf`, `end.caf` (48 kHz), registered as UI sounds; `DeadAir.m4a`.
- Optional system audio to the model (`skydive.sendSystemAudio`, `skydive.systemAudioVolume`).
- Settings: `skydive.opensWithVoice`, `skydive.microphoneVolume`, `voice.startPrompt`, `voice.stopPrompt`, `audioTurnPrompt`.

### 3.4 UserDefaults keys (all found)

`skydive.shortcut`, `skydive.stopShortcut`, `skydive.launcherShortcut`, `skydive.nativeMicShortcut`, `skydive.borrowedSpotlightShortcut`, `skydive.borrowedPreviousInputSourceShortcut`, `skydive.launcherInput`, `skydive.launcherText`, `skydive.launcherHistory`, `skydive.opensWithVoice`, `skydive.startWithChatGPT`, `skydive.systemPrompt` (custom instructions), `skydive.saveFolder`, `skydive.reasoning`, `skydive.showReasoningEffort`, `skydive.modelName`, `skydive.modelSpeed.*`, `skydive.startupModels`, `skydive.temperature`, `skydive.contextWindow`, `skydive.contextResetPercent`, `skydive.modelReplyTimeout`, `skydive.stopContinuations`, `skydive.textEventMilliseconds`, `skydive.pointerQuietPeriodMilliseconds`, `skydive.keyboardQuietPeriodMilliseconds`, `skydive.clickQuietPeriodMilliseconds`, `skydive.virtualKeyboardInput`, `skydive.virtualMouseInput`, `skydive.showInputStatusHUD`, `skydive.displayUUID`, `skydive.singleDisplay`, `skydive.displayFrameRate`, `skydive.includeSkydiveUI`, `skydive.compositeVideoCursor`, `skydive.remoteQuality`, `skydive.sendSystemAudio`, `skydive.systemAudioVolume`, `skydive.saveSystemAudio`, `skydive.saveVideo`, `skydive.saveVoiceAudio`, `skydive.videoFolder`, `skydive.lastVideo`, `skydive.recordingRotationMinutes`, `skydive.recordingTrailingSeconds`, `skydive.audioSampleRate`, `skydive.opusPacketMilliseconds`, `skydive.audioWindowSeconds`, `skydive.microphoneVolume`, `skydive.nativeMic`, `skydive.drawingDiagnosticsEnabled`, `skydive.rasterSpeedMultiplier`, `skydive.rasterSmoothingAmount`, `skydive.disabledInkTools`, `skydive.notesPerTask`, `skydive.wordsPerNote`, `skydive.permanentMemoryWords`, `skydive.taskRetentionDays`, `skydive.notesAlwaysOnTop`, `skydive.composerTopOffset`, `skydive.transceiverTelemetry`, `skydive.showDeveloperSettings`, `skydive.developerGroup`, `skydive.remotes.v1`, `skydive.selectedRemote`, `skydive.remoteAlwaysOnTop`, `skydive.onboardingStep`, `skydive.onboardingFlow`, `skydive.onboardingFlowOwner`, `skydive.onboardingLaunch`, `skydive.onboardingFirstText`, `skydive.onboardingPostSetupRequest`, `skydive.onboardingRecoveringCompletedLaunch`, `skydive.pendingScreenPermissionRestart`, `skydive.didMergeCoreSettings`, `skydive.didResetReasoning`, `skydive.legacyFolderDefaults`, `skydive.preference.*`, `skydive.updateComposerVisible.*`, plus non-prefixed `keepSessionWhenComposerHidden`, `relativeMouseMethod`, `rotateVideoFiles`, `registeredAgentBundle`.

Values present on this Mac: `skydive.launcherInput = text`, `skydive.nativeMic = 0`, `skydive.onboardingStep = complete`, `registeredAgentBundle = "Skydive.app"`; legacy domain `com.openai.Tinysky` has `skydive.reasoning = xhigh`.

Settings UI is hosted by ChatGPT (`codex://settings/native-companion`) over a Unix socket (`SKYDIVE_SETTINGS_SOCKET`, `SKYDIVE_SETTINGS_TOKEN`); row kinds `toggle`, `choice`, `slider`, `text`, `action`, `info`; pages `general`, `localMac`, `recordings`/`record`, `appearance`, `developer` (groups `connections`, `modelAndInput`, `captureAndRecording`).

Setting labels and help text **[BIN]**: "Custom instructions" ("Applies next time you stop Skydive."), "Keep sessions active when the composer is hidden", "Type to Skydive while it controls your apps" ("Typing stays in Skydive until you click elsewhere." / "Typing follows the active field." / "Keep focus in Skydive"), "Save task recordings" ("Saves a movie and a session log with prompts and actions."), "Include microphone in recordings", "Reset Skydive's memory", "Pointer Quiet Period", "Keyboard Quiet Period", "Click Quiet Period", "Composer Top Offset" (default 12 pt), "Text Event Delay", "Composite Cursor" ("Draw an arrow at the Mac pointer position in the video sent to the model."), "Capture Frame Rate" / "Fixed Frame Rate" / "Match Display (up to …)", "Let the model see Skydive's UI", "Capture Size", "Drawing Speed", "Drawing Tools", "Path Smoothing" ("Smooths new pen and eraser strokes."), "Canvas Windows", "Drawing Diagnostics", "Virtual Mouse Input (Experimental)", "Show Virtual Input debug HUD", "Remote Pointer Event Method", "Reset Onboarding & TCC".

Cursor style choice: "Skydive Cursor", "Black Cursor", "Click Effects", "CUA Cursor", "System Cursor (Takeover)", "Local Cursor". Help: "System Cursor lets Skydive take over the Mac pointer. The other styles keep your pointer parked while Skydive works."

### 3.5 Hotkeys

- Launcher: global Carbon hotkey held by the sandboxed helper (`CarbonHotKey`, MachService `com.openai.sky.dive.agent`). Default not recoverable as text (stored as key code); official docs say Control+Space.
- Stop: "Escape pressed twice" and a separate stop shortcut ("Stop shortcut pressed"); accessibility label "Command Shift Period to stop".
- Conflict handling: "That shortcut is already used for Skydive.", "<x> is already in use. Choose another shortcut.", "Use this shortcut for Skydive?", "Skydive will return the shortcut when you quit, change it, or clear it.", "When enabled, Skydive Helper keeps the shortcut after you quit."
- It can borrow Spotlight / "Previous Input Source" symbolic hotkeys and checks other apps' hotkeys: `com.raycast.macos` (`raycastGlobalHotkey`) and **Claude Desktop** (`Library/Application Support/Claude/claude_desktop_config.json` → `quickEntryShortcut`).
- During a `confirm` review, **Tab** continues immediately ("user pressed Tab to continue").
- "Reconnecting in <n> … Escape cancels."

### 3.6 Onboarding and permissions

Steps (`skydive.onboardingStep` enum) **[BIN]**: `welcome`, `permissions`, `shortcut`, `account`, `microphone`, practice exercises `expense_form`, `schedule_meeting`, `podcast_trim`, `remove_duplicates`, then `finish`, `openingLauncher`, `complete`. Server config picks the exercises (`{"screens":["expense_form"],"expense_item_count":3,"calendar_variant":"first_day"}`).

Copy: "Welcome to Skydive" / "Control your computer at the speed of thought, just by speaking or typing." / "Skydive works with macOS" / "Allow both in System Settings to use your Mac with Skydive." / "Let Skydive see your screen while it is working." (Screen Recording) / "Let Skydive click and type when you ask." ("Device Control and Data Access" = Accessibility) / "Skydive is better with voice" / "Use your computer entirely hands-free." / "Continue without voice" / "You can change this shortcut later in settings." / "Skydive is ready".

Practice prompts: "Fill out the expense form", "Remove the duplicate charges", "Trim the silence and save", "Schedule 30 minutes when we're all free". Server-supplied suggestions: "Draw as I speak", "Help me triage my emails", "Make a presentation", "Model a house in Blender".

Permission guidance is a separate package (`SkyPermissions`): a floating guide panel with an arrow that tracks System Settings and lets the user **drag the app icon into the TCC list** ("COMPLETE IN SYSTEM SETTINGS", `waitForUserToDragAppToSystemSettings()`). Only two TCC grants are required: Accessibility and Screen Recording (+ Microphone for voice). Usage strings: "Skydive looks at your screen to help you use your Mac.", "Skydive uses your mic so you can control your Mac with your voice."

Entitlements (verified with `codesign -d`): main app is **not sandboxed**; has `com.apple.security.automation.apple-events`, `com.apple.security.device.audio-input`, app group `2DC432GLL2.com.openai.sky.Skydive`. Helper is sandboxed only.

### 3.7 Error and status strings (composer notices)

"Sign in to ChatGPT to continue", "This account doesn't have Skydive access", "Your ChatGPT account changed", "Couldn't verify your access", "Allow Accessibility to control your Mac", "Allow Screen Recording to see your screen", "Screen capture was blocked", "Allow microphone access to use voice", "Microphone access is off", "Couldn't detect keyboard or mouse input", "Couldn't capture your screen", "Capture size is too large" / "Choose a smaller capture size", "Couldn't start voice", "This Skydive model is unavailable", "Skydive is unavailable", "Couldn't connect to Skydive", "The conversation ended", "Couldn't start the task", "Couldn't save your request", "Couldn't load saved tasks", "Another Skydive session is using this account's tasks. Close it and try again.", "Shorten your request to send it", "Couldn't restore the conversation", "Couldn't send approval", "Task stopped for safety", "Action blocked by auto-review", "Checking this action for safety", "Slow connection", "Model is busy", "Connection lost".

Issue enum **[META]**: `signIn, signingIn, accessDenied, credentialsUnavailable, accessUnavailable, accountChanged, networkRequirements, accessibility, screenRecording, screenCaptureDenied, microphoneRequest, microphoneSettings, inputMonitor, captureFailed, captureScale, voiceFailed, voiceStopFailed, modelUnavailable, serviceUnavailable, connectionFailed, disconnected, conversationEnded, taskNotStarted, taskSaveFailed, taskLoadFailed, taskStoreInUse, requestTooLong, historyUnavailable, approvalFailed, safetyBlocked, safetyStopped, safetyCheck, slowConnection, chooseEngine, …`.

### 3.8 Usage limits

"<x> of your free trial left", "Free trial limit reached", "Out of usage until <time>", "Limit reached", "Get more usage", "Add credits", "Request more", "View usage", "Using credits", "Try for free", "From now through January 2, you can try Skydive for free for one hour each week.", "Dismiss usage notice". Quota endpoint `chatgpt.com/backend-api/wham/usage`; reasons `plus_rate_limit_reached`, `pro_rate_limit_reached`, `free_trial_rate_limit_reached`, `workspace_owner_credits_depleted`, … Analytics milestones: `usageNoticeShown`, `usagePaused`, `usageContinued`, `usageDenied`, `usageInterrupted`, `usageUpsellClicked`.

### 3.9 Feedback and recordings

Feedback window ("Feedback for Skydive", "Worked well" / "Needs improvement", "What happened?", "Copy session ID", "Diagnostics about this session are shared with OpenAI. No video or audio is attached to the feedback."). Optional local task recordings: movie + session log to `~/Movies/Skydive` (`part-%03d.mp4`, `annotated.mp4`), file rotation, "Record After Task Ends".

---

## 4. Safety mechanisms in the client

### 4.1 Forbidden-target list **[BIN]**

Under the key `ComputerUseAllowForbiddenTargets` (an override flag) sits one contiguous bundle-ID table. It is longer than the community notes say:

- System/security: `com.apple.ScreenContinuity`, `com.apple.keychainaccess`, `com.apple.Passwords`, `com.apple.UserNotificationCenter`, `com.apple.LocalAuthenticationRemoteService`, `com.apple.SecurityAgent`
- Password managers: `com.1password.1password`, `com.1password.safari`, `com.bitwarden.desktop`, `com.dashlane.dashlanephonefinal`, `com.lastpass.LastPass`, `com.nordsec.nordpass`, `me.proton.pass.electron`, `me.proton.pass.catalyst`
- Terminals: `com.apple.Terminal`, `com.googlecode.iterm2`, `dev.warp.Warp-Stable`, `net.kovidgoyal.kitty`, `com.github.wez.wezterm`, `com.mitchellh.ghostty`, `com.raphaelamorim.rio`, `dev.commandline.waveterm` (also nearby: `org.alacritty`, `co.zeit.hyper`, `org.tabby`)
- Browsers: `com.google.Chrome`, `com.openai.atlas(.alpha/.beta)`, `ai.perplexity.comet`, `com.brave.Browser`, `com.microsoft.edgemac`, `com.operasoftware.Opera`, `com.vivaldi.Vivaldi`, `company.thebrowser.browser`, `net.imput.helium`, `org.chromium.Chromium`, `app.floorp.Floorp`, `app.zen-browser.zen`, `io.gitlab.librewolf-community.librewolf`, `net.librewolf.librewolf`, `net.waterfox.*`, `org.mozilla.firefox`, `org.mozilla.nightly`

**Caveat:** this table lives in shared code (`SystemSoftware` / the Codex "computer use" library, analytics prefix `codex_computer_use.*`). Skydive clearly *does* drive browsers and terminals, so the browser/terminal groups are categories for classification (e.g. private-window detection — the same region holds "Private Browsing" window-title strings in ~30 languages), not a flat block list. Which groups hard-block in Skydive could not be determined statically **[INFERRED]**. The password-manager and system-auth groups are the plausible hard blocks.

### 4.2 Secure input and password fields

- `IsSecureEventInputEnabled` is imported; session info logs `secureInputPID` and `isScreenLocked` (`CGSessionCopyCurrentDictionary`).
- `SecureInputFocus` class: when another app holds Secure Input, Skydive manages keyboard focus explicitly ("Could not acquire keyboard focus for Secure Input", "Could not identify the keyboard destination for Secure Input.", "macOS did not transfer keyboard focus to Skydive."). This is about keeping **the user's typing into the Skydive composer** working while a password field is focused, not about typing passwords for the user **[INFERRED]**.
- Debug HUD: "Show virtual input, Secure Input and its owner PID, and borrowed key focus on this Mac."
- Model keystrokes abort on focus change: "Keyboard focus changed during model input.", "The keyboard destination exited during model input."

### 4.3 Physical input monitor (user always wins)

`PhysicalInputMonitor` uses event taps (`KeyboardTaps`, `PointerTracking`, `PointerRecovery`). Callbacks: `onEscape`, `onPacingTab`, `onDirectKey`, `onPhysicalPointer`, `onPointerTapStarted`, `onUnavailable`.

Three scopes, as told to the model **[CFG]**:

- `pointer` — "the user moved the mouse and interrupts clicks and drag starts."
- `keyboard` — interrupts keyboard and mouse commands.
- `all` — "the user clicked, dragged, or scrolled."
- "Drawing commands can proceed through any of these conflicts."
- "An interrupted command may have partially executed. Completed actions stay in effect. The app releases conflicting holds."

Quiet periods (user-tunable extra delay before the agent may resume) **[BIN]**:

- Pointer: "Extra time before clicks and drag starts can resume after you move the mouse."
- Keyboard: "Extra time before keyboard commands, clicks, and drag starts can resume after key or modifier input."
- Click: "Extra time before commands can resume after you click, drag, or scroll."

Default durations are numeric constants I could not recover.

Stop paths (`StopReason`): "Escape pressed twice", "Stop shortcut pressed", "Stopped from the menu", "Stopped from the Dock", "Stopped from composer", "Stopped by hangup", "Input monitor was disabled", "Pointer delivery monitor was disabled". On stop it releases everything ("clearing held keys and flags"). If the monitor cannot run, the session refuses to act ("Couldn't detect keyboard or mouse input", "Allow Skydive in Accessibility to monitor keyboard input.").

Other guards: `PeriodSubstitutionGuard` temporarily disables `NSAutomaticPeriodSubstitutionEnabled` (double-space → period) while typing and restores it (`SkydivePeriodSubstitutionRestore`). `SystemFocusStealPreventer` / `SyntheticAppFocusEnforcer` stop other apps from stealing focus mid-action. Steering: typing a new message mid-task yields "Commands interrupted for launcher steering."

### 4.4 Confirmation flow (`confirm`)

Client side: `ClickPacing` class, `ClickPausePill` UI, states `reviewing` / `elapsed` / `continued`. The prompt **[CFG]**:

- "Before making a consequential change outside the conversation (such as notifying another person, placing an order, or deleting a file), use a `confirm` command to pause for a brief period, giving the user a moment to optionally intervene, or manually confirm if they don't want to wait the full period. Skip this pause when the user just asked for that exact action."
- "To start the review, provide `confirm MILLISECONDS X,Y : ACTION`. The user will be shown a prompt like "Tab to ACTION now"; for ACTION, name the effect in 1–3 words … Use about five seconds for a simple send; consider a longer delay for complex or irreversible actions."
- "While the caption says "reviewing", inspect the picture and return an empty reply." Voice approval → `confirm cancel`, then act. "On expiry or user pressing Tab … issue a `click` or a key press if the fresh picture still shows the intended action, which will automatically dismiss the review."
- ACTION text is validated by regex `\A\p{L}[\p{L}\p{M} '-]{0,31}\z` (letters only, ≤32 chars) **[BIN]**.
- Client errors: "A review is pending. Click or press a key when ready, or use confirm cancel to dismiss it.", "The review is still in progress. Check the next picture.", "The paused click target is no longer available.", "Use release before confirm.", "The confirm command requires the local Mac."

### 4.5 Server-side safety gate ("guardian")

- `computer.safety.started` → composer shows "Checking this action for safety"; `computer.safety.finished` with `allowed` / `blocked` / `cancelled` / `unavailable`.
- Blocked → "Action blocked by auto-review" with a `GuardianCard`; the user may override: "Send approval for this action immediately" (`offersApproval`, `isGuardianApproval`, inline string "I approv…"). Hard stop → "Task stopped for safety".
- Cached config: `{"mode":"confession","thresholds":{"guardian_external:deny":0.2308}}` **[CFG; meaning inferred]**.

### 4.6 Behavioural rules in the prompt **[CFG]**

- "If you decide to download/install software as part of a larger goal, if the user didn't explicitly ask for the software, check with the user before continuing."
- "Don't permanently change system settings unless the user asks. When you're done, restore any app or system settings you changed as a side effect of the task."
- "Don't put a window in full screen unless the user asks."
- "Don't attempt to solve problems with code or reverse engineering unless asked."
- "…be mindful of thrash - changing your overall approach too often may feel bad to the user watching…"

---

## 5. Perception

### 5.1 Capture

- ScreenCaptureKit (`SCStream`, `SCStreamOutput`, `getShareableContentExcludingDesktopWindows`, `SCStreamFrameInfoDisplayTime`), one stream per display (`LocalDisplayCapture`, `PaddedScreenCapture`).
- Frame rate: `skydive.displayFrameRate`; UI "Capture Frame Rate", "Fixed Frame Rate", "Match Display (up to <n>)". Server cap `skydive-fps-cap = {"fps": 30}` **[CFG]**. Sending is demand-driven (`ModelVideoCadence`, `forceNextFrame`, `permitsSendingRawFrame(capturedAt:)`), so effective rate is lower **[INFERRED]**.
- Scale: `VideoScalePicker`, modes `division` / `powerOfTwo` / `videoLines`; "This resolution is too big for video. Choose a smaller scale.", "Choose a remote video scale of at least 64 px that fits the model's video budget."
- Encode: VideoToolbox H.264 (HEVC optional; also a JPEG path), Annex-B, injected into LiveKit WebRTC (`ExternalScreenEncoderFactory`). Encoder modes `lowLatency`, `realtime`, `software`. Audio: 48 kHz stereo PCM → Opus.
- A warm-up picture is encoded before the first request (`WarmupPicture`, "preparing the launcher video").
- The macOS cursor is not in SCK frames by default; optional "Composite Cursor" draws an arrow into the video. The agent's own cursor position is reported in text ("Cursor reports and bounds … use desktop points", ". Mouse at ").

### 5.2 Own-UI exclusion

SCK content filter excludes Skydive's windows ("ScreenCaptureKit could not identify Skydive to hide its windows."). Opt-in setting "Let the model see Skydive's UI" (`skydive.includeSkydiveUI`). Consequence stated in the prompt: remote ink "is invisible in your video", and the model needs text feedback about its own annotations.

### 5.3 Multi-monitor composite **[BIN, model-facing text]**

- `MultiDisplayComposition`: one large active view at top left plus a thumbnail strip.
- "The large view follows the mouse by default. The red thumbnail outline marks the mouse's display. The user may be looking elsewhere. Peek to find relevant windows."
- "Thumbnails may be stale or gray. Click a thumbnail (moveX,Y then click) to peek. Wait for a fresh picture. Peek or draw without moving the mouse. When you start working on another display, move the mouse there with moveX,Y inside the large view. Drawings persist per display. Do not mention this internal view to the user."
- "Display IDs in thumbnail order (left,top,right,bottom in desktop points): …"
- Setting `skydive.singleDisplay` / `skydive.displayUUID` pins one display.

### 5.4 Frame fence

`DisplayFrameFence` and `SkydiveFrameSubmissionFence`; fields `requireFreshPicture`, `pictureRequiredAfter`, `displayGeneration`, `captureAfter`, `retiredPictureNTP`. Behaviour **[INFERRED from strings]**: after a display switch, annotation change, interruption or failure, commands are rejected until a frame captured *after* that moment has been sent. Strings: "The pointer changed displays. Wait for a fresh picture.", "Released held input while waiting for a new display frame.", "Skipped command without a current display picture.", "Skipped Skydive command: stale input context.", "Input queued for the next picture.", "Continue the unfinished tasks silently using the new picture. The display changed, and earlier actions may already have taken effect. Verify their effects before repeating an action and use only current coordinates." Commands carry a `frame_id`; telemetry carries `input_video_capture_ntp_ms`.

### 5.5 "App context" and Accessibility

What is demonstrably sent as text (≤ 32,768 bytes; "Try shortening your custom instructions.") **[BIN]**: "User's custom instructions:", "Default save folder:", "Default text1 SIZE=", display geometry, drawing metrics ("Styles (font size / line height):", "Default stroke width:", "Platter padding…", "Composer gap:"), enabled drawing tools, cursor speed, held modifiers, recent confirmed commands, clock values.

The `AccessibilitySupport` module is large (full AX tree reader with Markdown rendering, tree diffing, `UIRecorder`, pruning options such as `pruneNonDescriptiveSubtrees`, Electron/Chromium enablement via `AXManualAccessibility` / `AXEnhancedUserInterface`). It is shared Sky/Codex-computer-use code. In Skydive I found evidence of AX use only for: focus tracking (`SystemFocusedUIElementObserver`, `KeyWindowTracker`), frontmost-app tracking, focus-steal prevention, Dock tile lookup (`AXApplicationDockItem`), and scroll bars. **I found no string indicating an AX tree dump is sent to the Skydive model**; perception is pixels plus the text block above **[INFERRED — absence of evidence]**.

Private symbols are resolved at runtime through an obfuscated `SoftLink` helper, so some private-API use is not visible in imports.

### 5.6 Input injection backends

`cgEvent`, `cgEventPointerLock` ("CGEvent (Pointer Lock)"), `ioHIDPostEvent`, `ioHIDManager` ("IOHIDPostEvent + HID Manager"). Imports: `IOHIDPostEvent`, `CGEventPost`, `CGEventPostToPid`, `CGEventKeyboardSetUnicodeString`, `CGWarpMouseCursorPosition`, `CGDisplayHideCursor`, `UCKeyTranslate` (layout-aware key mapping). Pointer acceleration is modelled (`PointerAccelerationProfiles`) so relative HID moves land where intended.

---

## 6. Task model

### 6.1 Files

`~/Library/Application Support/com.openai.sky.dive/Tasks/<64-hex account/profile hash>/primary.sqlite3` (+ `-wal`, `-shm`). `PRAGMA user_version = 4`, WAL, `synchronous=FULL`, `foreign_keys=ON`. The binary also defines a second, older "account database" (`skydive.sqlite3`, user_version 1) and `~/Library/Application Support/LocalInputStatistics/activity.sqlite3`; neither exists on this Mac.

### 6.2 Schema of `primary.sqlite3` (from `.schema`)

```sql
CREATE TABLE state (
  singleton INTEGER PRIMARY KEY CHECK(singleton=1), revision INTEGER NOT NULL,
  last_update_id TEXT, last_digest BLOB, writer_epoch TEXT, next_task_id INTEGER NOT NULL,
  import_id TEXT, import_started REAL, last_receipt_id TEXT, last_receipt_revision INTEGER);
CREATE TABLE pending (
  sequence INTEGER PRIMARY KEY, id TEXT UNIQUE NOT NULL, kind TEXT NOT NULL, payload BLOB NOT NULL,
  accepted INTEGER NOT NULL DEFAULT 0);            -- kind: 'submission' | 'intent'
CREATE TABLE tasks (
  id INTEGER PRIMARY KEY CHECK(id>0), record BLOB NOT NULL, wire_bytes INTEGER NOT NULL DEFAULT 0);
CREATE TABLE files (
  id TEXT PRIMARY KEY NOT NULL CHECK(length(id)>0), owner_task_id INTEGER REFERENCES tasks(id) ON DELETE CASCADE,
  revision INTEGER NOT NULL CHECK(revision>=1), ciphertext TEXT NOT NULL CHECK(length(ciphertext)>0),
  wire_bytes INTEGER NOT NULL DEFAULT 0);
CREATE TABLE file_task_refs (file_id TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
  task_id INTEGER NOT NULL REFERENCES tasks(id) DEFERRABLE INITIALLY DEFERRED,
  PRIMARY KEY(file_id,task_id)) WITHOUT ROWID;
CREATE TABLE history_items (
  id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL, created REAL NOT NULL, expires_at REAL NOT NULL,
  revision INTEGER NOT NULL, record BLOB NOT NULL);
CREATE TABLE file_item_refs (file_id TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
  item_id TEXT NOT NULL REFERENCES history_items(id) DEFERRABLE INITIALLY DEFERRED,
  PRIMARY KEY(file_id,item_id)) WITHOUT ROWID;
CREATE TABLE history_blobs (
  id TEXT PRIMARY KEY NOT NULL, item_id TEXT NOT NULL REFERENCES history_items(id) ON DELETE CASCADE,
  media_type TEXT NOT NULL, byte_count INTEGER NOT NULL CHECK(byte_count BETWEEN 1 AND 8388608),
  sealed BLOB NOT NULL CHECK(length(sealed)=byte_count));
CREATE TABLE history_session (
  singleton INTEGER PRIMARY KEY CHECK(singleton=1), number INTEGER NOT NULL DEFAULT 0, id TEXT,
  confirmed INTEGER NOT NULL DEFAULT 0, activity REAL NOT NULL DEFAULT 0, writer_pid INTEGER, writer_process TEXT);
CREATE TABLE rtc_reservation (singleton INTEGER PRIMARY KEY, id TEXT, pid INTEGER, encrypted BLOB);
-- indexes: file_task_refs_by_task, task_wire_sizes, file_wire_sizes, history_by_created,
--          history_retention, file_item_refs_by_item, blobs_by_item, archive_file_sizes, archive_history_order
```

Row counts here: state 1, pending 0, tasks 6, files 2, history_items 1812, history_blobs 0, history_session 1, rtc_reservation 1.

### 6.3 Record shapes (content redacted)

Task `record` is plain JSON:

```json
{"id": 3, "title": "<short title>", "request": "<user's text>", "source": "typed",
 "state": "done", "reason": "paused", "hidden": false,
 "submission_id": "<uuid>", "origin_item_id": "session3/window0/item000002",
 "created": 1797890629.71, "changed": 1797890748.47, "activated": 1797890629.71,
 "deactivated": 1797890748.47, "last_accessed": 1797890985.10}
```

- `state` ∈ `active`, `queued`, `done` (also `inactive`/`paused` in the legacy store).
- `reason` ∈ `success`, `paused`, `appQuit`, `unexpectedExit` (absent on some rows).
- `source` ∈ `typed`, `spoken_summary`.
- `hidden`: true for tasks the model `dismiss`ed (quick one-shot actions, empty title) — 3 of 6 here.
- Timestamps are Unix epoch seconds (fractional).

History item `record` is JSON with an **encrypted body**:

```json
{"id": "session1/window0/item000004", "kind": "command", "created": …, "expires_at": …,
 "revision": 1, "task_ids": [1], "ciphertext": "AQAA…"}
```

- ID format `^session[1-9][0-9]{0,18}/window(0|[1-9][0-9]{0,18})/item[0-9]{6}\z`.
- Kinds present: `command` 242, `command_result` 870, `reasoning` 694, `user_text` 6. Retention: 7 days for command/result/reasoning, 30 days for `user_text`.
- `ciphertext` is sealed by the server ("sealed history attachment", `OpenAI-Cache-Expires-At`); the client stores and replays it but cannot read it. I did not attempt decryption. `files.ciphertext` (task notes) is sealed the same way ("Encrypted Notes").
- `rtc_reservation.encrypted` caches a pre-negotiated WebRTC reservation ("Skydive WebRTC reservation v1") for instant connect.

So: the server owns conversation state; the client is a durable encrypted cache that replays it on reconnect (`memory.history.request/page`, `state_snapshot`, `state_checkpoint`, revision numbers, `writer_epoch` single-writer fencing).

### 6.4 Task commands the model uses **[CFG, verbatim]**

```
request vNUMBER TEXT   Give each actionable spoken request an alias (v1…) and summarize what you heard.
title TASK TITLE       Assign or update a short title. (aim < 10 words or 32 characters)
activate TASK          Acknowledge the launcher message and start work.
pause TASK             Pause the task … The task stays visible.
deactivate TASK        Archive the task as inactive …
dismiss TASK           For input performed directly, or only used to update notes on another task.
finish TASK            Mark the task complete once you have verified the outcome.
peek TASK              Show the task's notes without activating it.
note TASK INDEX TEXT   Replace one numbered note. `note TASK INDEX` clears it.
memorize TEXT          Replace permanent memory. `memorize` alone clears it.
```

- Notes and memory are bounded: `{{notes_per_task}}`, `{{words_per_note}}`, `{{memory_words}}` (settings `skydive.notesPerTask`, `skydive.wordsPerNote`, `skydive.permanentMemoryWords`). Notes are injected as `<task_notes task_id=…>…</task_notes>`.
- "When no task is active, the app activates the oldest queued task." Client nudge: "Work on the queued tasks in priority order. Activate a task to work on it, or stop it if no work remains."
- Crash/quit recovery: "This task was automatically paused because the app crashed. Resume this task on user request." / "…because the user quit the app…"
- Context is compacted (`skydive.contextWindow`, `skydive.contextResetPercent`, counters `compactions`); notes are how work survives compaction: "Keep notes up to date with the goal, constraints, wording or links you will need, what you have verified, and what to do next."
- A memory VFS tool also exists (verbs `list`, `read`, `write`, `append`, `search`, `patch` with `*** Begin Patch` format, paths like `notes.md` or `task1/notes.md`, `preferences.md`) **[BIN; wiring inferred]**.

---

## 7. UI structure

### 7.1 Windows and panels **[META/BIN]**

- **Composer / launcher** — `LauncherPanel` (window title "Skydive Launcher", text area label "Instructions"), Liquid-Glass pill that floats below the menu bar (12 pt offset), draggable, snaps, can "fly" to and from the Dock (`ComposerFlight`, `DockPullFlight`).
- **Activity platter / task pills** — `ActivityPlatter`, `GlassActivityPill`, `ComposerWorkingPill`: shows the current task title with shimmer, a stop button, queued submissions.
- **Notice pills** — usage, slow connection, safety check, guardian denial card with Approve.
- **Agent cursor** — `SkydiveCursorView`, `AgentCursorView`, `AngledCursorView`, `SharedControlCursorPanel`; rotation via `angle`; click effects (`Ring`, `TapBurst`, `Smear`, `Ripple`). The user's real pointer stays parked unless "System Cursor (Takeover)".
- **Click-pause pill** — `ClickPausePill` ("Tab to ACTION now" / "reviewing").
- **Overlay canvases** — `DesktopCanvasWindows`, `DesktopDrawingOverlay`, `InkClosePanel`, separate "Canvas Windows".
- **Dock tile** — animated (`GlassDockTile`, `DockArtwork-*.plist`, `DockMotionBlur.metal`); Dock menu has Stop / Send Feedback.
- **Menu bar** — "Session" menu: Show Composer, Hide Composer, Stop Skydive, Start/Stop Voice, "Stop Skydive and Hide Composer", Open Settings, Send Feedback, About Skydive, Quit Skydive.
- **Other** — onboarding window, feedback window, notes window ("Shared Memory", "Permanent memory", "Keep Notes Window on Top"), input-status HUD, remote desktop window, permission guide panel.

### 7.2 State names

- Composer work state: `idle`, `working`, `paused`, `standby`, `executing`, `inactive`, `composing`, `connecting`, `reconnecting`.
- Voice: `starting`, `listening`, `muted`, `paused`, `unavailable`, `speaking`.
- Task pill: `Pending`, `Submitted`, `Working`, `Completed`, `Paused`.
- Review: `reviewing`, `elapsed`, `continued`.
- Visual: the "Blossom" orb (`BlossomMetalRenderer`; states `thinking`, `speaking`, `working`, `swirl`, `pulse`, `breath`) driven by a microphone FFT meter; submit animation ("SubmittedInk" paper-fold shader); parachute canopy onboarding animation. All honour Reduce Motion / Reduce Transparency.

### 7.3 Sounds

`VoiceSounds/start.caf`, `VoiceSounds/end.caf` (voice toggle cues), `DeadAir.m4a`, `SkydiveWelcome.mov`. No per-click sounds found.

---

## 8. Other core disciplines worth replicating

1. **Vision-only replies.** The model has no chat channel. Everything it "says" is ink on the screen or an action.
2. **Empty reply = "show me the next frame".** Waiting is done by returning nothing, not by sleeping.
3. **Don't buffer across UI transitions.** Commands that open a menu/window/app end the batch.
4. **Commands are "in flight" until echoed** in "Confirmed commands" of the next observation.
5. **Fail closed, release everything.** Any failure or interruption clears all holds, skips the rest of the reply and tells the model what happened.
6. **Pre-warming.** Capture, encoder and connection are prepared while the user is still typing (`rtc_reservation`, warm-up picture, `preparedTransceiverEncoder`). Telemetry tracks `submitToFirstActionMs` and `speechToFirstActionMs`.
7. **Steering mid-task.** New typed/spoken input interrupts the running batch; each input becomes a task the model must acknowledge (`activate`/`dismiss`/…).
8. **Reconnect and resume.** Auto-reconnect on `server_closed` / `expired` (config `skydive-session-end-reconnect`), with history replay and "Replaying submitted instructions with a new picture".
9. **User typing while the agent works.** "Virtual input" routes the user's keystrokes to the composer without stealing app focus (`VirtualInputRouter`, `BorrowedFocusNotifications`).
10. **Local activity statistics** (clicks, scrolls, characters, millimetres moved) and optional local recordings with a prompt/action log.

Not needed for a clone: `RemoteDesktop` ("Skydive RemoteScreen v2", pairing, remote MP4 stream), Statsig/analytics, the ChatGPT settings socket, usage metering.

---

## Implications for a clone

- Adopt the line DSL as-is in spirit: one command per line, terse no-space numeric forms, executed line by line as tokens stream. With Claude this means parsing the streamed text of a response, not waiting for a tool call.
- Minimum verb set: `move`, `click [button]`, `drag button`, `scroll dy[,dx]`, bare key names, `press CHAR`, `text …`, `hold`, `release`, `sleep`, `stop`, `confirm ms x,y : action`, `confirm cancel`.
- Use picture-pixel absolute coordinates plus `+/-` relative offsets in points; tell the model the picture size and scale each turn.
- Model combos as `hold` + key + `release`; make `release` global and idempotent; refuse `text` while anything is held.
- Send a compact text observation with every screenshot: wall time, monotonic time, frame time, held modifiers, the list of confirmed commands, and any error/NACK line.
- Treat a command as unconfirmed until it has appeared in an observation; never let the model assume success.
- Implement a frame fence: after display change, interruption, failure or overlay change, drop commands until a frame captured afterwards has been delivered.
- On any failed command: release all holds, skip the rest of the reply, report the problem with the next picture.
- Physical input monitor with three scopes (pointer / keyboard / all) and separate quiet periods; pointer movement blocks only clicks and drag starts, drawing continues.
- Double-Esc and a dedicated stop shortcut must work even when the app is not focused; stop always releases held input.
- `confirm` is the consequential-action gate: timed pill ("Tab to ACTION now"), Tab to proceed early, voice approval, re-verify the target on a fresh picture before clicking.
- Add a separate pre-execution safety check hook (allowed / blocked / cancelled / unavailable) with a user-override button.
- Hard-block password managers, Keychain/Passwords and system auth dialogs (SecurityAgent, LocalAuthentication); decide deliberately about terminals and private browser windows.
- Exclude the app's own windows from capture; since the model then cannot see its overlay, feed overlay state back as text.
- Give the model an on-screen voice: at least `text1 [COLOR] [SIZE] X,Y:TEXT` with auto background, one pen, `erase` and `clear`; let the user dismiss marks with a hover × and report dismissals to the model.
- Keep a virtual agent cursor separate from the user's pointer by default; offer "takeover" as an option.
- Composite multi-monitor into one picture with clickable thumbnails, or start with single-display pinning (`singleDisplay`).
- Three cursor-speed presets (deliberate / balanced / fast) plus an optional per-move speed; default text delay ≈ 0.25 ms per key event.
- Prefer low-level input (IOHIDPostEvent with CGEvent fallback) and layout-aware key translation (`UCKeyTranslate`); disable double-space-period substitution while typing.
- Task model: every user input is a task (`queued` → `active` → `done` with reason); numbered bounded notes per task plus one small permanent memory; notes survive context compaction.
- Store tasks locally in SQLite (WAL) with a single-writer guard; auto-pause active tasks on quit/crash and resume only on request.
- Pre-warm capture and the model connection when the launcher opens; measure submit-to-first-action.
- Prompt rules worth copying in substance: no long waits, don't buffer across UI changes, avoid thrash, restore changed settings, ask before installing software, no full screen unless asked.
- Write our own prompt text. The cached OpenAI template is useful as a specification of behaviour, but it is their copyrighted wording; do not ship it verbatim.
