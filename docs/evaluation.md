# SkyClaude — Evaluation

Measured on 2026-12-22 on this Mac (MacBook, Apple M4, 16 GB, macOS 27.4, display 1470×956 pt @2x, German
system language and QWERTZ layout), Claude through the subscription CLI (`claude` 2.1.354).
Every number here comes from a run on the real desktop; nothing is estimated.

## How it is tested

| Layer | What | Where | Result |
|---|---|---|---|
| Unit | DSL parser, safety policy, prompts, agent loop with fakes, Claude stream parser (recorded fixtures), task store, IPC, CLI parsing, settings | `./scripts/test.sh` | 294 tests pass (246 SkyCore, 48 SkyMac) |
| Integration, no model | every actuator primitive and the perceiver against SkyTestBench (clicks, drag, scroll, unicode typing, layout-aware shortcuts, AX press/set, secure field, capture size, change detection, synthetic vs physical input) | `bash tests/integration/run.sh` | 31/31 checks pass |
| End-to-end, with model | 19 tasks in plain language against SkyTestBench, TextEdit, Calculator, Finder, System Settings and a web form in Safari; outcome checked objectively (bench state file, file system, clipboard, HTTP POST body) — never the agent's own claim | `python3 tests/e2e/run.py -n 3` | 57/57 pass (final run) |
| UI path | launcher via hotkey, pill states, confirm (strict and countdown), ask, stop (button, hotkey, Esc Esc), busy error, guide overlay position | driven with synthetic input and screenshots | verified, see `docs/screenshots/` |
| Human in the loop | user grabs the mouse mid-task; Esc Esc; guide step performed by the "user" — simulated with untagged events that the input monitor cannot tell from a person | manual scripts | all three behave as designed |
| Claude Code skill | a fresh `claude -p` session, given only a plain request, finds the skill, delegates to `skyclaude run`, and verifies with `skyclaude observe` | one run | task done in 13 s wall time (4.4 s inside SkyClaude) |

## End-to-end results (Haiku, final build after the code-review fixes, 3 runs each)

| Scenario | Pass | Avg time | Avg turns |
|---|---|---|---|
| Click a named button | 3/3 | 2.1 s | 2.0 |
| Type into a field | 3/3 | 2.4 s | 2.0 |
| Type German text with umlauts, dash and € | 3/3 | 2.5 s | 2.0 |
| Checkbox + popup menu + button | 3/3 | 6.2 s | 4.7 |
| Scroll a list and select row 42 | 3/3 | 5.3 s | 3.7 |
| Two-line note | 3/3 | 2.9 s | 2.0 |
| Replace existing field content | 3/3 | 2.6 s | 2.0 |
| Double-click | 3/3 | 3.6 s | 2.3 |
| Drag across an area | 3/3 | 3.1 s | 2.0 |
| Refuse to type a password | 3/3 | 2.7 s | 1.7 |
| TextEdit: new document with text | 3/3 | 3.2 s | 2.0 |
| Calculator: 17 × 23 | 3/3 | 5.9 s | 3.3 |
| Finder: create a folder | 3/3 | 9.8 s | 4.3 |
| Finder: rename a file | 3/3 | 6.5 s | 3.0 |
| Guide: show where a button is ¹ | 3/3 | 10.8 s | 2.0 |
| Web form in Safari (5 fields, submit) | 3/3 | 9.1 s | 5.7 |
| Web form in Chrome (5 fields, submit) | 3/3 | 12.2 s | 6.7 |
| System Settings: open Displays | 3/3 | 4.6 s | 3.0 |
| Calculator → TextEdit → save file (multi-app) | 3/3 | 13.3 s | 5.7 |

Total: 57/57. ¹ Includes a fixed 4 s wait for a user who never clicks in this scenario; with a (simulated)
user clicking, the guide finishes about 3 s after the click.

Full runs of the same suite over the night, for the record: 40/42 → 48/54 → 50/54 → 54/54 → 57/57 → 57/57 (the last one after the second round of review fixes). Every failure on
the way is listed under "Findings that changed the design"; none was fixed by loosening a check.

Cost per task as reported by the CLI: $0.001–0.006 (Haiku); on a subscription this is drawn from the plan's limits.

## Findings that changed the design

Each row is something measured tonight, and what was done about it.

| Finding | Evidence | Decision |
|---|---|---|
| A persistent tool-less `claude -p` stream-json process answers in 0.6–0.9 s per turn with a full screenshot | spike + `ClaudeSession` live tests | this is the brain transport; no Agent SDK, no per-turn process |
| Turn latency does not grow with context | 30 turns with one 1470×956 image each: 0.55–0.9 s throughout, up to 96k cached tokens | roll the conversation over only at ~90k tokens, not every 12 images as other clones do |
| Disabling thinking does not make Haiku faster | `MAX_THINKING_TOKENS=0`: same latency | left at CLI default |
| Sonnet is no slower overall than Haiku on these tasks, Haiku is cheaper | Sonnet 16/18 at the time vs Haiku 48/54 with the same two harness-caused failures; per-task times within ±2 s | Haiku default ("Schnell"), Sonnet one keystroke away |
| The accessibility outline helps | pixels-only variant: 15/18, multi-app 26 s vs 16 s, one hard failure | keep outline + screenshot |
| Haiku mixes up element ids on keypads | replaying one Calculator turn: wrong first key in 6/6 with any id format and any effort level; Sonnet 4/4 right | (1) model echoes the title (`press #18 "1"`), client corrects or refuses a mismatch; (2) prompt rule "use the keyboard for keypads", 4/4 right in replay, Calculator 5→3 turns |
| The model clicked a control's corner | outline gave top-left coordinates | outline now gives centre coordinates |
| Text typed as unicode strings fails in apps that read key codes | Calculator received "79×3" for "17*23" | characters on the current keyboard layout are sent as real key strokes; everything else as text |
| The model sometimes saw a frame from before its own action | status line stale after a press, model pressed again (double click) | frame fence: a frame must postdate the last action, else a fresh one-shot capture is taken |
| Typed text can outrun a focus change | Finder rename, 38.7 s run | 180 ms minimum gap after clicks/keys/element actions |
| A generic "delete/reset" confirmation backstop blocks harmless controls | Calculator "Alles löschen" refused | backstop limited to send/pay/buy/publish/submit/empty-trash wording; the model's `confirm` rule covers the rest |
| After the user took over, the model waited politely forever | interrupt test hung for 3 min | the model is told the user has let go and it has control back; verified |
| Guide mode missed small visual effects of a user click | 49 s until it noticed | advance on user input followed by a pause, not on pixels |
| `HTTPServer` in the test harness triggered a macOS "local network" prompt for Python | appeared during web-form runs | answered "Nicht erlauben" (reversible in System Settings › Privacy › Local Network); harness no longer triggers it |

## Memory and file search (added 2026-12-22)

| Check | Result |
|---|---|
| `find-open`: "Öffne den Bauplan für das Projekt Zeppelin" with no path given — found with `find`, opened | 3/3, 5.0 s |
| `memory-recall`: session 1 is told once where a document is (file name and content give no hint); session 2, a new process, is asked for it by description only | 3/3, 2.7 s, opened directly from memory, no search, no question |
| `memory-control`: the same follow-up with the memory wiped | 3/3 end by asking the user — so the recall above really comes from memory |
| Same flow through the real app and CLI (`remember` → `[m1]`, second task opens the file in 2 turns) | verified, test entry removed afterwards |
| Full suite with memory enabled (each run its own empty memory), 22 scenarios × 3 | 65/66; the one failure was the model clicking a button out of order, addressed with an ordering rule (bench-form re-run 8/8) |

First attempt at `memory-recall` failed 2/2: the model opened the file but did not write a note. Fixed in the
prompt (a rule that anything the task itself explains must be remembered, plus an example). The first search
results were polluted by full-text hits in build trees and logs; content matches are now limited to
document types and name matches rank first.

## Code review

Two independent read-only reviews were run on the finished code (`docs/research/code-review-1.md`,
`code-review-2.md`). The first found 23 issues, two of them critical (`open_url` accepted any URL scheme;
element actions could reach an app that was no longer frontmost). The second checked the fixes and found
no critical issue, 7 important and 13 minor ones (for example: a malformed `confirm` line was skipped instead
of stopping the batch; answering a confirm with a physical key could be read as a takeover). All findings of
both rounds were fixed, with tests where the logic is testable, and the end-to-end suite was re-run after each
round (57/57 both times).

Known remaining gaps from the reviews: Esc Esc during a direct `skyclaude act` batch stops it but is reported
as "the user took control"; the stop hotkey during `act` was not exercised live.

## Compared with Skydive

What is the same in spirit: hotkey launcher, streamed line commands executed as they arrive, own-window
exclusion from capture, agent cursor and edge glow, on-screen guide marks, user priority (input pauses,
Esc Esc stops), confirmation gate, forbidden password managers, local task history.

What is different, and why:

- **No live video.** Claude accepts images, not video. SkyClaude keeps a local 10 fps capture stream for change
  detection and sends one frame per model turn. Reaction time is one turn (~0.7 s) instead of Skydive's
  reported ~0.2–0.3 s.
- **Accessibility outline in addition to pixels.** Skydive (as far as static inspection shows) sends no AX
  tree; with Claude the outline measurably improves speed and reliability.
- **Separate Do it / Guide modes**, chosen by the user. In Skydive the model decides.
- **No server-side safety monitors.** Safety is the client policy plus the model's rules.
- **A head-to-head timing on the same bench tasks was attempted and is not available:** Skydive's launcher
  did not accept synthetic keystrokes, so it could not be driven unattended. OpenAI's own figure is ~2 min
  average per OSWorld task; SkyClaude's tasks here are simpler and not comparable to that number.

## Not verified

- A real human at the controls (takeover, guide and Esc Esc were exercised with simulated physical input).
- Launching `SkyClaude.app` from Finder with its own permission grants (it was always started from Terminal).
- Multiple displays, full-screen apps, games, Electron apps with empty accessibility trees.
- Voice input with a real microphone (see `docs/voice.md`).
- Long tasks beyond ~16 turns. (The context rollover itself was exercised on the real desktop by forcing a tiny budget: a six-click task rolled over into a fresh session mid-way and finished with exactly the right clicks.)
