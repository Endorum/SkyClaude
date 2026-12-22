# SkyClaude — correctness review 2 (after the fixes for review 1)

Date: 2026-12-22 · Scope: commit `99cca5f` (core logic) and the merge of `fix/review-mac-app` (`99cca5f..HEAD`, head
`c754c24`): Safety, AgentLoop, DSLParser, Prompts, IPC, RedactingPerceiver, BuildInfo, Settings, ClaudeSession
(SkyCore); InputSynth, ActuatorGuards, InputMonitor, ScreenPerceiver, AXReader, Voice (SkyMac); AppController,
IPCHandlers, PillController, Theme/KeyPanel, MacPlatform, EventSink (SkyClaudeApp); skyclaude CLI.

Method: reading and `git` inspection only. Nothing was built or run (the desktop was in use by an evaluation), so
every item is a code-path argument. Two items depend on macOS behaviour I could not check by reading; they are
marked "verify" and come with the check to run. Line numbers refer to `main` at `c754c24`.

Severity as in review 1: **critical** = safety hole reachable from a model reply or `act`; **important** = wrong
behaviour, hang, stuck state or a safety rule that fails open in a plausible scenario; **minor** = edge case.

No critical problem found. Seven important, thirteen minor.

---

## Part 1 — status of the 23 findings

| # | Finding | State | Evidence / what is left |
|---|---|---|---|
| 1 | `open_url` any scheme, `open_app` path | closed, one gap | `Safety.swift:120-131`, `ActuatorGuards.swift:9-34`, `InputSynth.swift:434-452`. Gap: a credential manager is only refused by bundle id (`Safety.swift:129`); `open_app "1Password"` / `"Passwords"` still opens it (N8). |
| 2 | element actions on the observed app | closed for safety; possible functional regression | `Safety.swift:112-119`, `InputSynth.swift:354-363`, `:396-398`. The pid comparison may reject helper-process elements (N3). |
| 3 | approving a confirm aborts the next command | partially closed | Keyboard approval in the loop: closed (`AgentLoop.swift:408-413`; key-up is not monitored, `InputMonitor.swift:57-59`). Not closed in `act` (N1). Mouse approval can still abort (N5). |
| 4 | killed `skyclaude run` leaves the agent running | closed | `IPC.swift:605-625, 716-723`, `IPCHandlers.swift:24-33`, `skyclaude/main.swift:44-55`. |
| 5 | `observe` during a task remaps ids | closed | `IPCHandlers.swift:56-57`; `actObservation = nil` at task start (`AppController.swift:370`). |
| 6 | `releaseAll` releases the user's input | closed | `InputSynth.swift:49-64`, `ActuatorGuards.swift:57-78`. Side effect N11 (untracked non-modifier key). |
| 7 | coordinate actions checked against frontmost / stale outline | partially closed | Live hit-test in loop and `act` (`AgentLoop.swift:325-328`, `IPCHandlers.swift:168-173`). It fails open in three ways (N6). |
| 8 | `key` into a password field | closed, over-blocks | `Safety.swift:148-153` (N9). |
| 9 | `act` cannot be stopped / never yields | closed, with N1 and N12 | `IPCHandlers.swift:83-96, 117-124`, `AppController.swift:403-410`, `InputSynth.swift:129-141`, scroll clamp `DSLParser.swift:286`. See Part 3. |
| 10 | client that stops reading freezes the loop | closed | `IPC.swift:674-694` (queue, 1 MiB backlog, drop). |
| 11 | crash on null rect | closed | `AXReader.swift:45-49, 138-142, 322-323, 336`, `Prompts.swift:193`, `IPC.swift:696-701`, `Output.swift` `whole`. |
| 12 | `ask` waits forever | closed | `AgentLoop.swift:278-280`, `PillController.swift:161-166` (120 s). |
| 13 | quit and signals skip cleanup | closed, with N4 and N10 | `AppController.swift:156-203`, `ClaudeSession.swift` `terminateAll`. |
| 14 | pill swallows agent clicks | closed | `PillController.swift:333-343`, `InputMonitor.swift:44-47`, `Theme.swift` `KeyPanel.sendEvent`. The human can still click Stop: any physical pointer event makes the pill clickable again on the next 30 Hz tick. Keyboard side: N17. |
| 15 | forbidden apps read, sent, stored | partially closed | Only when the app is frontmost (`RedactingPerceiver.swift:22-34`). A visible, non-frontmost credential window is still captured (N8). |
| 16 | versions never compared | closed, new side effects | `AppLauncher.swift:74-90`, `IPC.swift:318-327` (unknown events skipped). See N7. |
| 17 | prose executed as a command | closed, new fail-open | `DSLParser.swift:209-218, 288-345`. Unquoted `confirm`/`ask` are now dropped while the batch goes on (N2). |
| 18 | answers lost on rollover | closed | `AgentLoop.swift:285`. |
| 19 | second instance without IPC | closed | `AppController.swift:220-229`, `IPC.swift:534-546`. |
| 20 | one confirm whitelists the reply | partially closed | `AgentLoop.swift:326, 341`: an approval lasts until the first sensitive action, so an unrelated `confirm` still covers the next "Send". Not applied in `act` at all (N13). |
| 21 | frame fence on arrival time | closed, two soft spots | `ScreenPerceiver.swift:188-193`, `ActuatorGuards.swift:81-90` (N14). The one-shot fallback is still reached when no frame arrives (`ScreenPerceiver.swift:283-290`). |
| 22 | identical hotkeys | closed | `Settings.swift:74-78`. |
| 23 | only `\n` flattened | partially closed | `Prompts.swift:195-202`. The app name is still inserted raw (`Prompts.swift:146`); `AXReader.clean` (`AXReader.swift:173`) still flattens `\n` only, which is what `skyclaude observe` prints (N15). |

---

## Part 2 — new problems, ranked

### N1. `act`: answering a confirm makes the rest of the batch "the user took control" — important
- Where: `Sources/SkyClaudeApp/IPCHandlers.swift:115-124` (reference time = batch start), `:138`, `:158-160`, `:179-180`.
- Scenario: `skyclaude act 'confirm "Send it?"' 'click 640,410'`. The user presses Return or clicks Allow. That is
  physical input after `started`, so `interruption()` returns "the user took control" at the top of the next
  iteration and the confirmed action is reported as `skipped`. Same for every line after a client-side
  `needsConfirm`: the confirmed action itself runs (the actuator's own reference starts later), all following lines
  are skipped. This is finding 3 again, in the path that got the new takeover check. Countdown mode is unaffected.
- Fix: make `started` a `var` and set it to `systemUptime` after each `confirm(...)` returns (both call sites); or
  keep an `ignoreInputBefore` stamp and compare `lastPhysical` against it.
- Confidence: high.

### N2. An unquoted `confirm` or `ask` is ignored and the batch continues — important
- Where: `Sources/SkyCore/DSLParser.swift:333-337` (`catch { throw unknown }`), `Sources/SkyCore/AgentLoop.swift:251-252`
  ("unknown command" → `ignored: not a command`, no abort).
- Scenario: the model writes `confirm Send the email to Anna now?` and then `key return` (or a click on a control
  whose title is not on the sensitive list). Before the fix this asked the user. Now the confirm line is dropped as
  prose and the next line runs. The client-side backstop only covers left clicks / `press` on send/pay words, so
  `key return`, "Delete", "Löschen" go through unasked. The e2e traces show Haiku does write off-format lines.
  `ask What is the PIN?` is dropped the same way and the reply carries on; `done All finished` becomes a stall turn
  with the unhelpful result "ignored: not a command".
- Fix: for `confirm` and `ask`, rethrow the quoting error (`error: the text must be in double quotes`), which aborts
  the batch — fail closed. Keep "ignored" only for `say`, and for `done`/`fail` return a result that names the
  format (`ignored: write done "summary"`).
- Confidence: high on the code path; how often a model omits the quotes is not measured.

### N3. `press`/`set`/`focus` may be refused for every element that lives in a helper process — important (verify)
- Where: `Sources/SkyMac/InputSynth.swift:354-363`, `Sources/SkyMac/ActuatorGuards.swift:46-52`.
- Scenario: the check requires `AXUIElementGetPid(element) == frontmost pid`. Elements that an app shows through a
  remote view are owned by another process: web content in Safari and in WKWebView apps (WebContent process),
  open/save panels of sandboxed apps (`openAndSavePanelService`), share and print sheets. For those the pid differs
  from the frontmost app's, so the action fails with "element #N belongs to Safari Web Content, which is no longer
  frontmost; look again" — and looking again does not help. The prompt tells the model to prefer `press #ID`.
  Chrome and Electron apps are not affected (their tree is served by the main process).
- Verify: with a Safari page in front, `skyclaude observe`, then `skyclaude act 'press #N'` on a link.
- Fix: do not compare the element's pid. Store the pid of the app that `AXReader.snapshot()` walked
  (`Snapshot.pid` exists) next to the handle table and require `frontmost pid == snapshot pid` in `element(_:)`.
  That is the property finding 2 needed. The same pid issue weakens the hit-test (N6c).
- Confidence: medium (about 65 % that the pid is the helper's; the consequence is certain if it is).

### N4. `SIG_IGN` is inherited by child processes; whisper-server may survive quit — important (verify)
- Where: `Sources/SkyClaudeApp/AppController.swift:158`; `Sources/SkyMac/Voice.swift:479` (sh wrapper), `:524-528`.
- Scenario: ignored dispositions survive `exec`. If Foundation's `Process` does not reset them, the `/bin/sh`
  wrapper starts with SIGTERM/SIGINT/SIGHUP ignored; POSIX sh cannot trap signals that were ignored on entry, and
  `whisper-server` (started with `&`) inherits the ignore. Both shutdown routes end in `kill $c` (plain SIGTERM),
  which the server then ignores; `wait $c` blocks, and the server with its loaded model outlives the app — after
  quit, after turning voice off, and after the idle timeout. `claude` children are safe either way
  (`terminateAll` and `terminateProcess` escalate to SIGKILL).
- Verify: `signal(SIGTERM, SIG_IGN)` in a scratch Swift script, run `/bin/sh -c 'trap "echo trapped" TERM; kill -TERM $$; echo survived'`
  through `Process`. "survived" means the problem is real.
- Fix (safe in both cases): install an empty handler with `sigaction` instead of `SIG_IGN` (handlers are reset to
  default on exec; the dispatch signal source still fires), and make the wrapper escalate:
  `kill $c; sleep 0.3; kill -9 $c`. Same `SIG_IGN` pattern in `skyclaude/main.swift:46` (harmless today, the app is
  spawned before it).
- Confidence: low-medium that `Process` leaves the dispositions; high on the rest of the chain.

### N5. A confirm approved with the mouse can still abort the approved action — important
- Where: `Sources/SkyMac/InputSynth.swift:133-140` (no grace), `Sources/SkyCore/AgentLoop.swift:408-413` (grace only
  in the loop's gate), `:359-361`.
- Scenario: the user clicks Allow. The loop's gate lets the action start (0.4 s grace), but `MacActuator.pause`
  throws on any physical event after `commandStart`. The hand still moving away from the button during the
  80–150 ms glide is enough: "error: the user took control", batch aborted, approval gone, the model asks again.
  Second defect in the same path: a takeover raised by the actuator is recorded as a plain error — no
  `yieldToUser`, no NOTE, no `.userInterrupted` — so the next model turn starts while the user is still busy and is
  then cut at the gate.
- Fix: after `ui.confirm` returns true, wait until `secondsSinceUserInput() >= 0.25` (cap 1 s) before acting. In
  `act()`'s catch, treat the actuator's takeover error like the gate does (note + `yieldToUser`); give it a typed
  error instead of matching the text.
- Confidence: medium (timing argument).

### N6. The live hit-test fails open in three ways — important
- Where: `Sources/SkyCore/Safety.swift:101-109, 176-178`; `Sources/SkyMac/ScreenPerceiver.swift:329-371, 377-387`.
- (a) `sensitiveTargetTitle` trusts any non-nil hit and never consults the outline: `if let hit … { return … : nil }`.
  When the hit is a group/web area more than six parents below the button, or has an empty title, a click on a
  "Send"/"Pay now" button that the outline lists is no longer confirmed. Before the fix the outline caught it.
- (b) Fallback for points under our own windows: `topWindowOwner` takes the first on-screen window of any layer
  that contains the point. Transparent full-screen windows of other processes (Stage Manager, screen annotation and
  overlay tools, some menu-bar utilities) win; the app-level hit-test then fails and the function still returns a
  `HitInfo` with that owner and empty role/title — which hides a forbidden app's window underneath and triggers (a).
- (c) A nil hit (0.15 s AX timeout, busy app) or a helper-process pid (see N3) silently falls back to the
  frontmost-app check only.
- Fix: (a) treat the click as sensitive when either the hit or the outline element at that point says so. (b) in
  `topWindowOwner` consider layer-0 windows only, and return nil from `elementInfo` when the app-level hit-test
  fails. (c) add an AX-independent test: deny when the topmost layer-0 window at the point (from
  `CGWindowListCopyWindowInfo`) belongs to a forbidden or protected bundle id.
- Confidence: high for (a) and (c) from the code; medium for (b).

### N7. Build handshake: a CLI from another checkout replaces the running app — important
- Where: `Sources/skyclaude/AppLauncher.swift:74-90`.
- Scenario: the stamp says "not my build", not "an older build of mine". An app started from `/Applications` (or
  the main checkout) is quit and replaced by the binary next to whatever CLI runs — a git worktree build, a second
  install. The other CLI does the same in reverse on its next call: no endless loop, but a restart per invocation.
  Each restart drops the previous launch arguments (`--socket` is kept, `--demo`/`--data-dir`/`--no-hotkey` come from
  the current `SKYCLAUDE_APP_ARGS` only) and re-parents the app to the calling terminal, which changes the
  privacy-permission attribution the comment at `:44-45` describes. "Idle" is judged by `phase` alone, so a running
  `act`, an open launcher or a voice recording is killed too. An app that reports `"unknown"` as its stamp is
  restarted on every call.
- Fix: add the app's resolved binary path to the ping response; restart automatically only when it equals the
  CLI's located binary. Otherwise fail with a message (or require `skyclaude app restart`). Treat
  `directActionRunning` as busy in the ping.
- Confidence: high.

### N8. Credential apps are still captured when visible but not frontmost; `open_app` by name still opens them — minor
- Where: `Sources/SkyCore/RedactingPerceiver.swift:22-34`; `Sources/SkyMac/ScreenPerceiver.swift:115-122`;
  `Sources/SkyCore/Safety.swift:129`.
- Scenario: a 1Password or Passwords window next to Safari, or the 1Password quick-access panel, is in every frame
  sent to the model and stored under `tasks/<id>/frames/`. `open_app "Passwords"` brings it forward.
- Fix: exclude the forbidden apps in `makeFilter` (`excludingApplications: own + forbidden`), which removes their
  windows from stream and one-shot captures whatever is frontmost. Resolve the name in `openApp` and refuse when the
  bundle id is forbidden (pass the set to the actuator, or expose a resolver to `SafetyPolicy`).
- Confidence: high.

### N9. The password-field rule now blocks all shortcuts, with a misleading message — minor
- Where: `Sources/SkyCore/Safety.swift:148-153`.
- Scenario: a login page focuses its password field. `key cmd+l`, `cmd+t`, `cmd+w`, `cmd+a` are refused with "a
  password field is focused … Ask the user to enter it", so the model asks for a password when it wanted to leave.
  With Secure Input stuck on (a known macOS state) every character shortcut fails for the whole task. `key space`
  is still allowed and types a character.
- Fix: as review 1 proposed — allow named keys except `space`, and character keys only with `cmd` or `ctrl` and not
  `v`. Use a different message for refused shortcuts.
- Confidence: high.

### N10. Quit can drop the final response of a waiting `run` — minor
- Where: `Sources/SkyClaudeApp/AppController.swift:178-185, 200`; `Sources/SkyCore/IPC.swift:559-571, 686-693`.
- Scenario: `finishTask` sets `current = nil` before the IPC handler has resumed and queued its response. If the
  40 ms poll in `requestQuit` wakes while `finishTask` is still running (it writes SQLite and rebuilds the menu), it
  runs first, `ipc.stop()` marks the connection closed, the queued or not-yet-queued response is discarded and
  `exit(0)` follows. The waiting CLI prints "the app closed the connection before answering" instead of the
  stopped result.
- Fix: before `ipc.stop()`, yield once more and drain: give `IPCServer` a `flush(timeout:)` that runs
  `writer.sync {}` on each connection, and wait until no request is pending (bounded, 300 ms).
- Confidence: medium.

### N11. A non-modifier key stays logically down when a command is cut between key-down and key-up — minor
- Where: `Sources/SkyMac/InputSynth.swift:340-342`, `:255-263`, `:267-270`, `:281-283`; tracking in `HeldInput`
  covers buttons and modifiers only.
- Scenario: `pause` now throws on user input, so this path is common. `key space` / a typed character gets its
  key-down, the user moves the mouse, the key-up is never posted. Apps that poll key state see the key held.
- Fix: track the main key in `HeldInput` (`press(key:)`/`release(key:)`) and post its key-up in
  `releaseHeldInput`; or post the key-up before rethrowing.
- Confidence: high on the path; impact low (no auto-repeat for synthetic keys).

### N12. `act`: a vanished client leaves its confirm prompt open and the app busy — minor
- Where: `Sources/SkyClaudeApp/IPCHandlers.swift:93` (`onCancel: { batch.cancel() }`), compare
  `AppController.swift:405-409`.
- Scenario: the CLI is killed while the pill shows a confirm for its batch. The batch task is cancelled but nothing
  resolves the prompt; `directActionRunning` stays true for up to 60 s and `run`/`observe`/`act` answer "busy".
- Fix: in `onCancel`, hop to the main actor and call `stopTask(reason: "client disconnected")` when no task is
  running (it cancels the batch and the prompts).
- Confidence: high.

### N13. Finding 20 is only half implemented — minor
- Where: `Sources/SkyCore/AgentLoop.swift:326, 341`; `Sources/SkyClaudeApp/IPCHandlers.swift:112, 172, 180`.
- An approval is kept until the first sensitive action, so `confirm "Open the menu?"`, a harmless click, then a
  click on "Send" still passes on the unrelated approval. In `act`, `confirmed` is never reset: one approval covers
  the whole batch.
- Fix: clear the approval after the next action of any kind; apply the same in `runDirect`. Alternatively show the
  target title in the pill when a covered sensitive click runs.
- Confidence: high.

### N14. Frame fence: unknown timestamps count as fresh; an older stream frame can replace a newer one-shot — minor
- Where: `Sources/SkyMac/ActuatorGuards.swift:84-89`; `Sources/SkyMac/ScreenPerceiver.swift:202-205`.
- `FrameClock.wallTime` returns `now` for a missing, future or older-than-2-s stamp, i.e. the frame passes the
  fence — the wrong direction. `ingest` overwrites `latestBuffer`/`latestTime` unconditionally, so a stream frame
  composed before the action that arrives just after `captureOneShot` replaces the fresh picture before `observe`
  reads it (window of microseconds).
- Fix: return `.distantPast` for unusable stamps (the one-shot fallback then takes over); in `ingest`, keep the
  stored frame when `captured < latestTime`.
- Confidence: medium; low impact.

### N15. Finding 23 leftovers — minor
- Where: `Sources/SkyCore/Prompts.swift:146` (app name raw), `Sources/SkyMac/AXReader.swift:173` (`\n` only),
  `Sources/skyclaude/Output.swift` `elementLine`.
- A bundle name or, for `skyclaude observe` readers, a title with `\r`/U+2028 still starts a new line.
- Fix: `truncate(o.appName, 60)`; flatten all newline and control characters in `AXReader.clean`.
- Confidence: high.

### N16. A redacted turn tells the model to "go by the screenshot" that is not there — minor
- Where: `Sources/SkyCore/Prompts.swift:152-153`; `Sources/SkyCore/RedactingPerceiver.swift:29-33`.
- With a credential app in front the message has no image and ends with "ELEMENTS: none available; go by the
  screenshot." The model works from the previous picture; every action is refused (safe), in Guide mode overlays are
  drawn for a stale screen. The loop, the trace (`EventSink.swift:41-45`) and later element ids are fine.
- Fix: when `RedactingPerceiver.isRedacted(obs)`, replace the ELEMENTS line with a NOTE: "A credential manager is
  in front: no screenshot this turn. Use open_app to go elsewhere, or stop."
- Confidence: high.

### N17. The agent's own keystrokes can press Stop while the pill has keyboard focus — minor
- Where: `Sources/SkyClaudeApp/Theme.swift` `KeyPanel.sendEvent` (pointer types only);
  `Sources/SkyClaudeApp/PillController.swift:262-268, 299-302`.
- Scenario: the user presses the hotkey during a task; the pill is key for 5 s with Stop armed. The agent resumes
  after 1.5 s of quiet and sends `key return` or types text: Return/Space stops the task, everything else is
  swallowed. The comment on `sendEvent` promises this cannot happen, but key events are not filtered, and the local
  monitor runs before `sendEvent` anyway. Mostly older than these fixes.
- Fix: in the local monitor, pass on events whose `cgEvent` carries `skySyntheticEventTag` without handling them;
  better, keep the loop paused while `model.stopFocused` is set.
- Confidence: medium.

### N18. Scroll is clamped to ±50 lines silently — minor
- Where: `Sources/SkyCore/DSLParser.swift:285-287`; `Sources/SkyCore/Prompts.swift:10`.
- `scroll 600,500 0,200` returns "ok" after 50 lines; the prompt does not state a limit. The model notices only on
  the next frame.
- Fix: add "at most 50 per command" to the command reference; optionally report `ok: scrolled 50 (limit)`.
- Confidence: high.

### N19. IPC details — minor
- Where: `Sources/SkyCore/IPC.swift:605-625, 703-713`.
- A client that half-closes its socket after sending (`shutdown(SHUT_WR)`, `nc -U`) is treated as gone: its waited
  `run` is stopped and the response is never written. `track` can run after `finished` for a fast handler, leaving
  the finished task in `pending` until disconnect (leak only). Event/response order is preserved (one serial write
  queue), and a dropped slow client does stop its task.
- Fix: document that the client must keep the socket open; in `track`, skip the insert when the token already
  finished (keep a `done` set, or insert before the task body starts).
- Confidence: high.

### N20. The click fallback of `press`/`focus` is not hit-tested — minor
- Where: `Sources/SkyMac/InputSynth.swift:390, 429`.
- When AXPress is unsupported the actuator clicks the element's centre. Safety was given no point for that command,
  so a floating window of another app over that spot (a password manager's quick-access panel) receives the click.
- Fix: resolve the fallback point before the safety check, or have the actuator call the hit-test and refuse when
  the owner is not the frontmost app.
- Confidence: medium.

---

## Part 3 — the two paths the fixer could not exercise

**Stop during IPC `act` (Esc Esc, stop hotkey, physical input).** By reading, all three reach the batch:
`onDoubleEscape` → `stopTask` → `directTask.cancel()` (`AppController.swift:114-116, 403-410`); the stop hotkey is
registered for the batch (`IPCHandlers.swift:88`); `skyclaude stop` answers "Stopping direct actions". Cancellation
is observed in `MacActuator.pause` (`InputSynth.swift:132`), in the `wait` loop and between lines; physical input
is observed in `pause` and by `interruption()`. Held buttons and modifiers are released on the error path
(`InputSynth.swift:37-41`) and at the end of a failed batch (`IPCHandlers.swift:203`). Defects found: N1 (a confirm
answer counts as takeover), N12 (prompt not cancelled on disconnect), N11 (main key). `wait_change` reacts to
cancellation but not to user input (at most 30 s).

**whisper-server shutdown on quit.** `shutDown()` calls `voice?.shutdown()` (`AppController.swift:196`) →
`VoiceInput.shutdown` → `WhisperTranscriber.shutdown` → `WhisperServer.stop` (closes the lifeline pipe, sends
SIGTERM, removes the socket directory). A server that is still loading is covered by the lifeline closing at
process exit. Every route ends in the wrapper's `kill $c`, so the result depends on N4. No deadlock found in the
quit path during confirm/ask (`cancelPrompts`, `promptsRefused`), during `act` (batch cancelled, 2 s cap) or while
the brain starts (2 s cap, then `terminateAll`).

---

## Checked and found sound

- Held input: buttons and modifiers are recorded before the event is posted and released on every error and
  cancellation path; the actuator does not fire on its own events (tagged, plus the 50 ms process-event rule).
- Own overlay and pill do not make every click "protected": hits on our own pid go to the fallback, which skips our
  windows (`ScreenPerceiver.swift:337-345, 380`).
- `promptGrace`: input up to 0.4 s after the answer is ignored, earlier and later input is judged normally.
- `ask` with a non-`ask` policy ends the task as `needsInput` without touching the UI; the CLI default is `ask`.
- Nothing the system prompts teach is rejected by the stricter parser (all examples are quoted).
- Signal handlers run on the main queue; a second signal exits at once.
- Bind race, null-rect guards, hotkey normalisation, unknown-event skipping: as described in the fix commits.

Outside the scope of these fixes, noticed in passing: `ActionSpeed.fast.factor` is 2.0 and is passed unchanged to
`MacActuator.speed`, which multiplies delays (`Settings.swift:8-14`, `InputSynth.swift:129-131`) — "fast" looks
slower than "balanced" for the real pointer while the overlay cursor gets faster. Worth a separate check.
