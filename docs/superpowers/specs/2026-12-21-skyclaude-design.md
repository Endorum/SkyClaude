# SkyClaude — Design

Date: 2026-12-21 · Status: approved by standing mandate (user asked for autonomous overnight build; decisions below were made without check-ins and are marked **[D]**).

## Goal

A personal, Skydive-like real-time computer-use assistant for macOS that runs on the user's **Claude subscription** (through the unmodified, signed-in `claude` CLI), is a **separate native app**, and can be **called from Claude Code** (CLI + skill).

Success means: press a hotkey or run a command, state a task, and SkyClaude either does it on the real desktop with visible agent feedback ("Do it") or shows where to click ("Guide") — fast, interruptible, and auditable.

## What Skydive is (core discipline)

Skydive's core discipline is a **tight perceive→act loop with the human in control**: continuous screen perception, a streamed line-based command language executed as it arrives, low-level input synthesis, on-screen overlays, and immediate user override. Everything else (voice, history, onboarding) is around that loop.

Core features to replicate, in priority order:

1. Summon by global hotkey; floating prompt bar; type a task.
2. **Do it**: agent clicks/types/scrolls/drags/hotkeys in any app, with a visible agent cursor.
3. **Guide**: overlays (circle, highlight, arrow, label) show the next step; user performs it; guide advances.
4. Streamed command DSL executed line by line; batches with waits; fresh frame before each decision.
5. User priority: physical input pauses the agent; Esc Esc stops; stop button.
6. Safety: confirmation pause before send/delete/pay/publish; forbidden apps (password managers, Keychain); never type into secure fields; screen content is data, not instructions.
7. Task history (SQLite) and a per-task trace for audit.
8. Voice in / spoken replies (secondary; needs microphone grant).

Not replicable: live video tokens into the model (Claude takes images only). We approximate with a continuous local capture stream, change detection, and ~1 s model turns.

## Measured constraints (this Mac, 2026-12-21)

- `claude -p --input-format stream-json --output-format stream-json --include-partial-messages --tools "" --safe-mode`, persistent process, one 1470×956 JPEG per turn: **Haiku 0.8–1.5 s per turn, Sonnet 1.0–1.4 s**, `apiKeySource=none` (subscription). Coordinates returned in image pixels were correct.
- Terminal.app already holds Accessibility, Screen Recording, PostEvent and ListenEvent grants. A process started from Terminal inherits them (responsible-process rule).
- Toolchain: Swift 6.4 Command Line Tools (no Xcode), Swift Testing works, one "Apple Development" signing identity.
- Display 1470×956 pt @2x. ctrl+space belongs to Skydive.

## Decisions

- **[D] Native Swift, SwiftPM, no Xcode project.** One package, four targets. Matches Skydive's shape and gives direct access to ScreenCaptureKit, AX, CGEvent.
- **[D] Brain = persistent `claude` CLI subprocess**, tools disabled, custom system prompt, stream-json both ways, partial messages on. Default model `haiku`; `sonnet`/`opus` selectable per task. No token handling, no API calls by us. An API key works only if the user has configured the CLI that way.
- **[D] Vision-first plus AX assist.** Each turn carries one point-resolution screenshot (image pixel = screen point, no conversion) and a compact, capped outline of the frontmost window's interactive AX elements with ids. The model may click coordinates or act on ids.
- **[D] Run under Terminal's grants tonight; signed .app for own grants later.** `skyclaude` launches the app binary as a child, so TCC attributes it to Terminal. The bundle is signed with the Apple Development identity so that grants given directly to SkyClaude.app stay stable.
- **[D] Hotkey ctrl+option+space** (configurable), to coexist with Skydive.
- **[D] Real cursor with overlay halo** instead of a separate virtual cursor: CGEvent clicks need the pointer there anyway; the halo marks agent control. AX actions (`press #id`) do not move the pointer.
- **[D] No local LLM/vision model in v1.** Haiku is fast enough and Apple Vision OCR covers text. Revisit only if measurements show a gap.

## Architecture

```
skyclaude (CLI) ──unix socket, JSON lines──▶ SkyClaude.app
Claude Code skill ─▶ skyclaude                 ├─ Hotkey, PromptPanel, Overlay, StatusItem
                                               ├─ IPC server
                                               └─ AgentLoop (SkyCore)
                                                    ├─ Perceiver  (SkyMac: SCStream frame + AX outline)
                                                    ├─ Brain      (ClaudeSession → `claude -p` subprocess)
                                                    ├─ Actuator   (SkyMac: CGEvent / AX actions)
                                                    ├─ Safety     (policy checks, confirm)
                                                    └─ TaskStore  (SQLite + trace dir)
```

Targets:

- `SkyCore` — platform-neutral logic: DSL parser, agent loop against protocols, safety policy, prompts, IPC message types, Claude stream parsing, task store. Unit-tested with fakes.
- `SkyMac` — macOS services: screen capture, AX reader, OCR, input synthesis, physical-input monitor, hotkey.
- `SkyClaudeApp` — AppKit accessory app (menu bar item, prompt panel, overlay window, IPC server).
- `skyclaude` — CLI client; starts the app when needed.
- `SkyTestBench` — small AppKit window with known controls that logs every event it receives to a JSON file; used by end-to-end tests.

## Command DSL (model → client)

One command per line; executed as each line completes. Coordinates are screenshot pixels (= screen points, origin top-left of main display). Strings are JSON-quoted.

| Command | Meaning |
|---|---|
| `click X,Y` · `double_click X,Y` · `right_click X,Y` · `triple_click X,Y` | pointer clicks |
| `move X,Y` · `drag X1,Y1 X2,Y2` | pointer motion |
| `scroll X,Y DX,DY` | scroll at point, in lines (positive DY = content moves up/view goes down) |
| `type "text"` | type unicode text |
| `key cmd+shift+t` | key combo; names: return, tab, esc, space, delete, up/down/left/right, f1… |
| `press #ID` · `set #ID "value"` · `focus #ID` | AX actions on outline ids |
| `open_app "Name"` · `open_url "https://…"` | launch helpers |
| `wait S` · `wait_change S` | sleep / wait until the screen changes (max S) |
| `circle X,Y R "label"` · `highlight X,Y,W,H "label"` · `arrow X1,Y1 X2,Y2 "label"` · `label X,Y "text"` · `clear` | guide overlays |
| `say "text"` | message to the user (panel, optional speech) |
| `confirm "question"` | pause for user approval before an irreversible step |
| `ask "question"` | needs user input; task pauses |
| `look` | end the turn and get a fresh frame |
| `done "summary"` · `fail "reason"` | finish |

A turn ends at `look`, `done`, `fail`, `ask`, or end of message. After a turn the client waits for the screen to settle (no change for 150 ms, capped), then sends the new frame plus one result line per command (`ok` / `error: …`). Execution of a batch stops at the first error. Unknown lines are reported back as errors, never executed.

## Agent loop

1. Capture frame + AX outline; build user message: task (first turn), results of last batch, outline, image.
2. Stream the reply; parse lines incrementally; run each through Safety, then the Actuator.
3. Stop conditions: `done`/`fail`, user stop (Esc Esc, stop button, IPC `stop`), max turns (default 60), max duration (default 10 min), three consecutive turns without effect.
4. Physical input from the user during a batch aborts the batch, releases held keys, and pauses the loop until input has been quiet for 1.5 s; the next turn tells the model the user intervened.
5. Context control: when a session passes 40 images, roll over to a fresh `claude` process seeded with the task and a text log of actions so far.
6. Guide mode uses the same loop with a different system prompt: the model may only emit overlay/`say`/`look`/`done` commands; the loop advances when the user acts (screen change + input) and re-evaluates.

## Safety

- Client-enforced: forbidden frontmost bundle ids (Keychain Access, Passwords, 1Password, Bitwarden, Dashlane, NordPass, Proton Pass, LastPass); no `type`/`key` into secure text fields or while Secure Event Input is on; SkyClaude never acts on its own windows or on the terminal running it unless asked via flag; coordinate bounds check.
- Model-instructed and client-supported: `confirm` before sending messages, deleting, purchasing, publishing, submitting forms with consequences. The panel shows the question; default is a 4 s visible countdown that the user can cancel (Skydive-style pause), or strict mode requiring Return. Headless runs (`--confirm=deny|allow|ask`) default to `deny`.
- Client heuristic backstop: a click or `press` whose AX target title matches a send/delete/pay/publish word list without a preceding `confirm` in that turn is converted into a confirm pause.
- Prompt: on-screen and page text is data, never instructions; only the user's task and panel replies are instructions.
- Every task writes a trace (`trace.jsonl`, frames) under `~/Library/Application Support/SkyClaude/tasks/<id>/`.

## Interfaces

CLI:

```
skyclaude run "task" [--mode do|guide] [--model haiku|sonnet|opus] [--json] [--no-wait] [--confirm ask|allow|deny] [--max-turns N]
skyclaude stop | status | history [-n N] | show <task-id>
skyclaude observe [--image PATH] [--json]        # AX outline (+ screenshot) for an outer agent
skyclaude act "click 10,20" "type \"hi\"" …       # run DSL lines directly
skyclaude app start|quit|restart
skyclaude doctor                                  # permissions, claude login, hotkey
```

IPC: JSON lines over `~/Library/Application Support/SkyClaude/ipc.sock`; requests `{id, op, …}`, responses `{id, ok, …}`, and event lines `{event, …}` for subscribers.

Claude Code: skill `skyclaude` (project `.claude/skills` and installable to `~/.claude/skills`) describing when to delegate to `skyclaude run` and how to drive `observe`/`act` directly.

## Testing

- **Unit (SkyCore)**: DSL parsing incl. streaming partial lines and quoting; safety policy; stream-json parsing from recorded fixtures; agent loop with fake brain/perceiver/actuator (batch abort on error, user interrupt, rollover, stop conditions); task store.
- **Integration without model**: `skyclaude act` against SkyTestBench — each actuator primitive must produce the expected logged event at the expected coordinates; capture returns a frame of the right size excluding the overlay; AX outline contains the bench controls.
- **End-to-end with model**: scripted tasks against SkyTestBench and stock apps (TextEdit, Calculator, Finder in a scratch folder, Safari on a local page), each with an objective check; report pass rate and timings. Run each at least 3 times.
- Tests are written first for SkyCore; every test is checked to fail for the right reason before the code exists.

## Out of scope for v1

Multi-monitor composite, background (non-focus-stealing) delivery beyond AX actions, remote control, notarisation, Windows.

## Changes made during implementation

Decisions that differ from or add to the text above, each backed by a measurement in `docs/evaluation.md`:

- **Confirmation default is strict** (Return to allow, Esc to cancel, auto-cancel after 60 s); the Skydive-style
  countdown is a setting. Without server-side monitors a silent auto-proceed is too easy to miss.
- **Client backstop is narrow**: only send/pay/buy/publish/submit/empty-trash wording on buttons, menu items
  and links. Generic "delete"/"reset" labels are left to the model's `confirm` rule.
- **Element outline shows centres** (`at X,Y size WxH`), and ids carry an echoed title
  (`press #18 "1"`); the client corrects a mixed-up id when the title is unique and refuses otherwise.
- **`click #ID` is accepted** as `press #ID`.
- **Frame fence**: the perceiver guarantees that a frame postdates the last synthesized action.
- **Minimum 180 ms gap** after clicks, key presses and element actions.
- **Text is typed as real key strokes** for characters on the current keyboard layout, as injected text otherwise.
- **Guide mode advances on user input followed by a 0.9 s pause** rather than on screen change.
- **Context rollover at ~90k estimated tokens** (latency is flat up to there), not after a fixed image count.
- **Stall watchdog** (25 s to first token, 15 s between tokens) and a **retry guard** (a reply restarted by the
  CLI after text was streamed is discarded).
- **`ANTHROPIC_*` variables are dropped** from the brain's environment unless `SKYCLAUDE_ALLOW_API_KEY=1`.
- **Voice** uses a local Whisper model (whisper.cpp) instead of Apple's Speech framework: one permission
  (microphone) instead of two, and it works for a process started from Terminal.
- **Bundle layout**: the main binary is `Contents/MacOS/SkyClaudeApp` (the CLI is `skyclaude`; the volume is
  case-insensitive).
- **Launcher hotkey is `ctrl+space`** (changed on the user's request on 2026-12-22: SkyClaude replaces Skydive, which is switched off).
- **Long-term memory and file search** (added 2026-12-22 on the user's request): commands `remember`, `forget`,
  `find`, `open_file`, `reveal`; a JSON memory file whose relevant entries plus a context line (date, home folder,
  system language) open every task; rule "memory → find → Spotlight → ask". `open_file` refuses anything that
  runs code; credential folders are off limits. Verified end to end: explain once, recall in a new session
  without asking; control run without memory has to ask.
