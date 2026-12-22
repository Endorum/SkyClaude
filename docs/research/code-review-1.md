# SkyClaude — independent correctness review 1

Date: 2026-12-22 · Scope: SkyCore (AgentLoop, Safety, Prompts, DSLParser, ClaudeSession, ClaudeStreamParser, IPC,
TaskStore), SkyMac (ScreenPerceiver, AXReader, InputSynth, InputMonitor, KeyCodes, Hotkey), SkyClaudeApp
(AppController, IPCHandlers, EventSink, MacPlatform, PillController, LauncherPanel), skyclaude (main, AppLauncher).

Method: reading only. Nothing was built, run or tested, so every finding is a code-path argument, not an observed
failure. Confidence is stated per finding. Line numbers refer to the working tree on `main` at review time.

Severity: **critical** = safety hole reachable from a model reply or `act` request; **important** = wrong
behaviour, hang, crash or stuck input in a plausible scenario; **minor** = edge case or hardening.

---

## Critical

### 1. `open_url` opens any scheme, including `file:` — runs local files and apps with no check
- Where: `Sources/SkyMac/InputSynth.swift:448-453`, `Sources/SkyCore/Safety.swift:73-83`; related
  `InputSynth.swift:410-415` (`open_app`).
- What goes wrong: `openURL` only requires a non-empty scheme and calls `NSWorkspace.shared.open`. Safety treats
  `open_url`/`open_app` as "leaving an app" and skips the forbidden/protected check; there is no confirmation.
  A reply line `open_url "file:///Users/me/Downloads/x.command"` executes that script in Terminal;
  `file:///…/Some.app` launches it; `facetime:`/`tel:` start a call; `shortcuts://run-shortcut?name=…` runs a
  Shortcut; `x-apple.systempreferences:` and other app schemes act inside apps. This also works while a forbidden
  app is frontmost, and through `skyclaude act`.
  `open_app` has a path traversal: the name is appended to `/Applications/` unchecked, so
  `open_app "../Users/me/Downloads/Evil"` launches any bundle on disk. `open_app "1Password"` is allowed too
  (it only brings the forbidden app forward; later actions are then refused).
- Fix: in `SafetyPolicy.check`, `case .openURL(let s)`: parse, allow only `http`/`https` (optionally `mailto`),
  return `.deny` for `file`, `javascript`, `data`, and `.needsConfirm` (or deny) for every other scheme. In
  `openApp`, reject names containing `/` or `..`; resolve the bundle id first and deny when it is in
  `forbiddenBundleIDs`.
- Confidence: high.

### 2. `press` / `set` / `focus` act on the app that was observed, not the app that is checked
- Where: `Sources/SkyCore/Safety.swift:75-82, 100-104`; `Sources/SkyMac/InputSynth.swift:328-331, 341-396`.
- What goes wrong: the forbidden/protected test uses `live.bundleID` (frontmost now), but the AX handle comes
  from the turn's outline, which belongs to whatever app was frontmost when the frame was taken. AX actions work
  on background apps. Sequence in one reply: observation taken with 1Password (or the protected terminal — the
  normal first frame of `skyclaude run` started from a terminal) in front → `open_app "Safari"` (always allowed)
  → `press #12 "Copy"` / `set #5 "…"`. At the second command the live front app is Safari, so it is allowed, and
  the action is performed on the 1Password/terminal element. The non-malicious version: the model chains
  `open_app` and `press #id` in one reply and presses a control of the old app.
- Fix: carry the owning app in the check. Simplest: in `SafetyPolicy.check` for `.press/.set/.focus`, deny when
  `observation.bundleID` is forbidden/protected or `observation.bundleID != live.bundleID` ("the outline is from
  another app; `look` first"). Defence in depth in `MacActuator.element(_:)`: `AXUIElementGetPid` → bundle id →
  refuse if it differs from the frontmost app. Also make `MacActuator.set` refuse when the live subrole is
  `AXSecureTextField` (it reads `secure` at line 363 but only uses it to skip verification).
- Confidence: high.

## Important

### 3. Approving a `confirm` with the keyboard or mouse makes the next command abort as "user took control"
- Where: `Sources/SkyCore/AgentLoop.swift:284-287` and `306-311`; `Sources/SkyClaudeApp/PillController.swift:277-283`;
  `Sources/SkyMac/InputMonitor.swift:116-117`.
- What goes wrong: in strict mode (the default) the user approves with Return or a click on Allow. That is
  physical input, so the session event tap sets `lastPhysical`. `ui.confirm` returns within milliseconds
  (`focus.restore()` returns at once, the pill is a non-activating panel), and the next line of the same reply —
  the action the confirmation was for — reaches `act()`, where `secondsSinceUserInput() < 0.35` → "skipped: the
  user took control", batch aborted, 1.5 s pause. Next turn `turn.confirmed` is false again, the model asks
  again, the user presses Return again, same result. The prompt requires the action to follow `confirm` in the
  same reply, so this is the normal path. The evaluation drove confirm with synthetic input, which the monitor
  ignores, and `--confirm=deny`; the unit test uses a fake activity source. Countdown mode is unaffected.
  The client-side `needsConfirm` path is unaffected (the activity check comes before it).
- Fix: add `func acknowledgeUserInput()` to `UserActivitySource` (sets `lastPhysical = 0`) and call it in
  `AgentLoop.resolveConfirm` after `ui.confirm` returns and after `ui.ask` returns; or keep an
  `ignoreInputBefore` timestamp in the loop and compare against it in `act()`.
- Confidence: high on the code path; not reproduced.

### 4. A killed or timed-out `skyclaude run` leaves the agent operating the Mac
- Where: `Sources/skyclaude/main.swift:67-70`; `Sources/SkyCore/IPC.swift:565-581`;
  `Sources/SkyClaudeApp/IPCHandlers.swift:21-26`.
- What goes wrong: only SIGINT is turned into a `stop`. When the CLI gets SIGTERM/SIGHUP/SIGKILL (Claude Code's
  Bash tool timeout, closing the terminal), the server's `readLine` returns nil and the connection is closed,
  but the task keeps running for up to 10 minutes with nobody reading the result. The outer agent then sees a
  timeout and its next `run` gets "busy".
- Fix: server side, tie a waiting `run` to its connection: give `Handler` an `onDisconnect` hook (or a
  `connection.isClosed` check) and call `stopTask(reason: "client disconnected")` when the connection of a
  `wait != false` run closes. Client side, install the same handler for SIGTERM and SIGHUP as for SIGINT.
- Confidence: high.

### 5. `skyclaude observe` during a running task remaps element ids under the agent
- Where: `Sources/SkyClaudeApp/IPCHandlers.swift:45-49` (no busy check); `Sources/SkyMac/AXReader.swift:349`;
  `Sources/SkyMac/ScreenPerceiver.swift:312`.
- What goes wrong: every `observe` replaces the single id→AXUIElement table. If an outer agent polls `observe`
  while a task runs (`run --no-wait` then `observe`), the agent's `press #7`/`set #7` — safety-checked against
  its own outline (title, `secure`, sensitive words) — is executed on whatever element is #7 in the newer
  snapshot. The confirm backstop and the password-field check are bypassed by accident.
- Fix: refuse `observe` while `isBusy` (as `act` already is), or version the table: `snapshot()` returns a
  generation number stored in `Observation`, `axHandle(id, generation:)` fails with "outline is outdated" when
  it does not match.
- Confidence: high.

### 6. `releaseAll` releases buttons and modifiers the *user* is holding
- Where: `Sources/SkyMac/InputSynth.swift:44-63`; called from `AgentLoop.swift:393` (`yieldToUser`) and `:213`.
- What goes wrong: it posts `leftMouseUp`/`rightMouseUp` whenever `CGEventSource.buttonState(.combinedSessionState…)`
  is true, and key-up for all nine modifier keys unconditionally. `yieldToUser` runs exactly when the user has
  grabbed the mouse; if they are mid-drag (moving a window, dragging a file, selecting text), the synthetic
  mouse-up ends their drag at the current pointer position. Same at the end of every task and after a failed
  `act`. A physically held Shift/Cmd is reported as released to apps.
- Fix: release only what the actuator put down: post mouse-up only if `heldButton != nil`, key-up only for
  `heldModifiers` (both are already tracked under the lock). Keep the blanket release for an explicit
  "panic" path only.
- Confidence: medium-high (standard CGEvent behaviour; not run).

### 7. Coordinate actions are checked against the frontmost app only, and against a stale outline
- Where: `Sources/SkyCore/Safety.swift:75-88, 116-129`; `Sources/SkyClaudeApp/IPCHandlers.swift:95-102`.
- What goes wrong:
  (a) `click/right_click/scroll/drag X,Y` on a visible window of a forbidden or protected app is allowed while
  another app is frontmost. A right-click does not activate the target app, so the next `click` on its context
  menu item ("Paste" in the protected terminal, "Copy password" in a password manager window) is also allowed.
  Menu-bar extras of password managers never become frontmost at all.
  (b) The send/pay backstop looks the point up in the turn's outline. After the first click of a reply
  navigates, later clicks in the same reply (the prompt allows six) are matched against the old page. In
  `act`, the cached outline of an earlier `observe` is reused "as long as the same app is in front", however
  old it is.
- Fix: at action time hit-test live: `AXUIElementCopyElementAtPosition(systemWide, x, y, &el)`, then
  `AXUIElementGetPid` → bundle id for the forbidden/protected test, and role/title of that element (walk up to
  the nearest button/link/menu item) for the sensitive-word test. Feed the result to `SafetyPolicy.check` through
  `LiveState` (e.g. `targetBundleID`, `targetTitle`, `targetRole`). Do it for both endpoints of a drag.
- Confidence: medium-high.

### 8. `key` can type into a focused password field
- Where: `Sources/SkyCore/Safety.swift:95-99`.
- What goes wrong: with secure input active only a bare single character is refused. `key shift+p` types "P",
  `key opt+2` types a symbol, `key cmd+v` pastes the clipboard. The actuator even sets the characters explicitly
  for shift/opt combos (`InputSynth.swift:310-313`).
- Fix: when `live.secureInputActive`, allow only named keys (`KeyNames.named`) with or without modifiers, plus
  `cmd+a`; deny every combo whose key is a single character unless it contains `cmd`/`ctrl` and is not `v`.
- Confidence: high.

### 9. `skyclaude act` cannot be stopped and never yields to the user
- Where: `Sources/SkyClaudeApp/IPCHandlers.swift:67-73, 86-162`; `AppController.swift:100, 312-313`;
  `Sources/SkyCore/DSLParser.swift:270`; `Sources/SkyMac/InputSynth.swift:189-200, 246-264`.
- What goes wrong: Esc Esc, the stop hotkey, the Stop button and `skyclaude stop` all go through `stopTask`,
  which returns nil when `current == nil`; the stop hotkey is not even registered. `runDirect` has no
  cancellation and no `secondsSinceUserInput` check, so an outer agent's batch (`wait 30` lines, a long `type`,
  a drag) runs to the end whatever the user does. The parser accepts `scroll X,Y 0,100000`: 100 000 wheel
  events at ≥1 ms each, uninterruptible in `act`. In the agent loop the user-takeover check also runs only
  between commands, so the user's typing interleaves with a long `type`.
- Fix: run `runDirect` in a stored `Task` (`directTask`), make `stopTask` cancel it and register the stop hotkey
  / honour Esc Esc while `directActionRunning`; apply the same `userActiveWindow` check before each line. Clamp
  scroll to a sane range in the parser (±200 lines). In `MacActuator.pause`, throw
  `ActionError("the user took control")` when `activity.secondsSinceUserInput()` is below a threshold.
- Confidence: high.

### 10. A client that stops reading freezes the agent loop
- Where: `Sources/SkyCore/IPC.swift:620-624` (blocking `writeAll` under the connection lock);
  `Sources/SkyClaudeApp/EventSink.swift:21`; `AppController.swift:275-277`.
- What goes wrong: events are written to the subscriber's socket synchronously from `onEvent`, i.e. inside the
  loop. If the CLI is suspended (Ctrl-Z) or blocked on its own stdout (`skyclaude run … | less`), the socket
  buffer (8 KB by default for local stream sockets) fills and `write` blocks. The loop stops mid-turn on a
  cooperative-pool thread; `stop()` only sets a flag and cancels the task, which cannot interrupt `write(2)`, so
  the task never finishes, `current` stays set and the app is busy until the client dies.
- Fix: make event delivery non-blocking: per-connection serial `DispatchQueue` with a bounded backlog (drop the
  connection when it exceeds e.g. 1 MB), or set `SO_SNDTIMEO` (≈2 s) on accepted sockets and treat a timeout as
  a lost client.
- Confidence: medium-high.

### 11. Crash when a menu is open on a secondary display
- Where: `Sources/SkyMac/AXReader.swift:318-322, 343-344`; `Sources/SkyCore/Prompts.swift:170`;
  `Sources/SkyCore/IPC.swift:626-628`.
- What goes wrong: in the menu-bar pass the item frame is stored as `f.intersection(w.screen)` without a null
  check (the window walk has one at line 185). For a menu bar on another display the result is `CGRect.null`,
  whose origin is +∞. `Prompts.elementLine` then evaluates `Int(c.x.rounded())` on infinity, which traps: the
  app crashes on the next turn. Likely in Guide mode ("click the Apple menu") when the user's window is on the
  second display. Over IPC, `JSONEncoder` throws on non-finite numbers, `try?` swallows it and no response is
  sent, so `skyclaude observe` waits for its 30 s timeout.
- Fix: `let vis = f.intersection(w.screen); guard !vis.isNull, vis.width >= 1 else { continue }` at line 318.
  Filter non-finite frames once more when building `AXElementInfo`. In `Connection.send`, on encoding failure
  send `IPCResponse(id:, ok: false, error: "internal: response could not be encoded")`.
- Confidence: medium (depends on what AX reports for that menu bar; the trap itself is certain).

### 12. `ask` waits forever, outside every limit
- Where: `Sources/SkyCore/AgentLoop.swift:272-281`; `Sources/SkyClaudeApp/PillController.swift:156-160`.
- What goes wrong: `pill.ask` has no timeout (`confirm` has 60 s) and `maxSeconds` is only tested at the top of
  the loop. `ask` also ignores `confirmPolicy`, so a headless `skyclaude run --confirm deny` from Claude Code
  blocks until someone types into the pill; the CLI's `call(timeout: nil)` blocks with it.
- Fix: in `AgentLoop`, when `request.confirmPolicy != .ask` end the turn with `.needsInput(q)` without calling
  the UI; otherwise race `ui.ask` against `min(120 s, time left)` and treat the timeout as nil.
- Confidence: high.

### 13. Quit and signals skip all cleanup
- Where: `Sources/SkyClaudeApp/AppController.swift:120-126`; `IPCHandlers.swift:78-80`; no signal handlers
  anywhere in SkyClaudeApp.
- What goes wrong: `applicationWillTerminate` calls `loop.stop()` (flag + cancel) and returns; the process exits
  before the loop reaches `actuator.releaseAll()`. `skyclaude app quit|restart` or the menu during a `drag` or
  a key combo leaves a synthetic button or modifier down until the next physical press. SIGTERM/SIGINT/SIGHUP
  to the app skip even that. The `claude` children are not terminated either; they go away only because their
  stdin reaches EOF (the pre-warmed one may still be mid-startup).
- Fix: add a synchronous `releaseAllNow()` to the actuator (post the tracked releases directly) and call it in
  `applicationWillTerminate`; refuse or delay IPC `quit` while `isBusy` until the loop has ended (await
  `current?.task?.value` with a 2 s cap). Install `DispatchSource` handlers for SIGTERM/SIGINT/SIGHUP that call
  `NSApp.terminate`. Keep a registry of live `ClaudeSession` pids and `kill()` them in the same hook.
- Confidence: medium (window is short; mechanism is certain).

### 14. The pill swallows agent clicks aimed at what is underneath it
- Where: `Sources/SkyClaudeApp/PillController.swift:327-336, 345-346`; capture exclusion in
  `ScreenPerceiver.swift:116-117`.
- What goes wrong: own windows are excluded from the frame, so the model sees the toolbar/tab bar/address bar
  under the pill (392×44 pt, top centre, 4 pt below the menu bar, plus the 216 pt transcript when expanded).
  The hit-test timer uses `NSEvent.mouseLocation`, which follows the synthetic pointer, so after the 80–150 ms
  glide the panel accepts the click: it toggles the transcript, or hits Stop and the task ends as "Stopped by
  the user". The model sees "ok" and no effect.
- Fix: while a task is in phase `.acting` keep `panel.ignoresMouseEvents = true` unless the last *physical*
  input (from `PhysicalInputMonitor`) is recent; or have `willAct` move/hide the pill when the target point is
  inside its hit rects.
- Confidence: medium.

### 15. Forbidden apps are still read, sent to the model and stored
- Where: `Sources/SkyMac/ScreenPerceiver.swift:212-252`; `Sources/SkyCore/AgentLoop.swift:127-146`;
  `Sources/SkyClaudeApp/EventSink.swift:41`.
- What goes wrong: with a password manager frontmost the loop still captures the screenshot and the AX outline
  (including values of non-secure fields, e.g. a revealed password or a note), sends both to Claude and writes
  the frame to `tasks/<id>/frames/`. Only actions are refused. `skyclaude observe` does the same.
- Fix: in `observe`, when the front app's bundle id is in the forbidden set return an observation with no
  elements and no frame (or a blanked one) and a note "a credential app is in front"; do not save that frame.
  This needs the forbidden set to be passed to the perceiver or applied in the loop before `onEvent(.observed)`.
- Confidence: high that it happens; whether it violates the design ("never operates") is a judgment call.

## Minor

### 16. CLI and app versions are never compared
- Where: `Sources/skyclaude/AppLauncher.swift:72`; `Sources/SkyCore/IPC.swift:7, 292-300`.
- After a rebuild the old app keeps serving. A new op yields "bad request"; a new event name makes
  `decodeMessage` throw, the CLI exits 4 and the task carries on. `SkyClaudeInfo.version` is a constant, so even
  a comparison would not notice a rebuild.
- Fix: put a protocol number and a build stamp (git hash or binary mtime) into the ping response; in
  `ensureRunning`, if they differ and the app is idle, quit and relaunch, else fail with a clear message. Make
  the client skip unknown events instead of throwing.
- Confidence: high.

### 17. Prose that starts with a verb is executed
- Where: `Sources/SkyCore/DSLParser.swift:192-205, 273, 325-327`.
- `optionalString` accepts unquoted text, so "Type the address into the field" types that sentence, and
  "Done with the first part, now the second" ends the task as done (when the reply had no action). Unknown
  first words are ignored by design, which shows prose is expected.
- Fix: require a quoted argument for `type`, `set`, `open_app`, `open_url`, `say`, `ask`, `confirm`; accept
  `done`/`fail` only bare or with a quoted string; report anything else as "ignored: not a command".
- Confidence: high.

### 18. The user's answers are lost on rollover or brain restart
- Where: `Sources/SkyCore/AgentLoop.swift:133-137, 275-276`.
- The answer lives only in a one-turn `NOTE`. The replayed history has `ask "…" -> answered`, without the text;
  a fresh session asks again or guesses.
- Fix: record the outcome as `answered: <text>` (or keep a `userFacts` array that is always included when
  `needTask` is true).
- Confidence: high.

### 19. A second instance that loses the bind race stays alive without IPC
- Where: `Sources/SkyClaudeApp/AppController.swift:147-149`; `Sources/SkyCore/IPC.swift:495-511`.
- Two CLIs starting the app at once: both see no socket, the second `bind` fails with EADDRINUSE, which is only
  logged. That instance keeps running with no socket, so `skyclaude app quit` cannot reach it, and it may hold
  the hotkey.
- Fix: `exit(1)` when the IPC server cannot start (or retry the "already running" probe once before failing).
- Confidence: medium.

### 20. One `confirm` whitelists every sensitive click in the rest of the reply
- Where: `Sources/SkyCore/AgentLoop.swift:287, 316, 325`; `Safety.swift:109`.
- `confirm "Open the menu?"` followed by clicks on "Send" and "Pay now" needs one approval for an unrelated
  question.
- Fix: let an approval cover only the next action (reset `turn.confirmed` after one `act`), or show the target
  title in the pill when a covered sensitive click runs.
- Confidence: high (design trade-off).

### 21. Frame fence compares arrival time, not capture time
- Where: `Sources/SkyMac/ScreenPerceiver.swift:194, 267-270`.
- `latestTime = Date()` is set when the frame is ingested. A frame composed before the action but delivered
  50 ms after it passes the fence. The settle waits make this rare in the loop; `act` + `observe` is tighter.
- Fix: use the sample buffer's presentation timestamp (converted from host time) for stream frames.
- Confidence: medium; low impact.

### 22. Identical main and stop hotkeys lose the main hotkey
- Where: `Sources/SkyClaudeApp/MacPlatform.swift:9-18`; `AppController.swift:179-189`; `Settings.swift:68-71`.
- The registry is keyed by combo string: registering the stop hotkey replaces the main one, and unregistering
  it at task end removes the key altogether until restart.
- Fix: in `normalize()`, reset `stopHotkey` to the default when it normalises to the same combo as `hotkey`.
- Confidence: high.

### 23. Only `\n` is flattened in on-screen text placed in the turn message
- Where: `Sources/SkyCore/Prompts.swift:192-194`; `Sources/SkyMac/AXReader.swift:169-173`; app name at
  `Prompts.swift:146` is not flattened at all.
- A title containing `\r`, U+2028 or U+0085 followed by `NOTE: USER ANSWER …` starts what reads as a new line
  in the channel that also carries real notes.
- Fix: replace every character in `CharacterSet.newlines` and control characters with a space in `truncate`
  and `clean`, and apply `truncate` to the app name.
- Confidence: medium; low impact (60–80 character cap).

---

## Checked and found sound

- Socket reachability: the socket is in `~/Library/Application Support` (parent `~/Library` is 0700), chmod 0600
  after bind; with the usual umask others have no write bit even before the chmod. No TCP listener, so a web
  page cannot reach it. Any process of the same user can, by design.
- Malformed JSON and unknown ops get a "bad request" response; two clients are served concurrently and a
  second `run` gets "busy".
- `ClaudeSession`: continuations are resumed exactly once on every path I traced (turn end, error, interrupt,
  shutdown, process exit, deinit); `shutdown()` waiters are resumed in `finalize()`, which is also reached by the
  0.5 s fallback when a grandchild holds the pipes; children are reaped by `Process`. Not-logged-in and
  rate-limit results arrive as `is_error` → `.error` → two attempts → task fails with the CLI's message.
- Stall watchdog and retry guard: the reader runs independently of the consumer, so a long `confirm` does not
  trip it; a restarted reply kills the session and the next session gets the history, so no command is replayed.
- `AgentLoop.stop()` before `run()` registers is handled; `done` after actions in the same reply is deferred.
- Drag/key error and cancel paths call `releaseAll` (finding 6 is about it releasing too much, not too little).
- `PillController` confirm/ask continuations are cleared before resuming, so a timer and a key press cannot
  resume twice.
