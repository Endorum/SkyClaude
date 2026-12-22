# SkyClaude

A Skydive-style real-time computer-use assistant for macOS that runs on your **Claude subscription**.
Press a hotkey (or call it from Claude Code), say what you want, and SkyClaude either does it on your
real desktop ("Erledigen" / Do it) or shows you where to click ("Anleiten" / Guide).

It is a native Swift app. The model is reached only through the signed-in, unmodified `claude` CLI —
no API key, no token handling.

## Quick start

```bash
scripts/install.sh            # builds, signs, links ~/.local/bin/skyclaude, installs the Claude Code skill
skyclaude doctor              # permissions, Claude login, hotkey
skyclaude run "Open TextEdit and write a haiku about parachutes"
```

- **Hotkey:** `ctrl+space` opens the launcher (the same key Skydive uses — turn Skydive off, or change `hotkey` in
  `~/Library/Application Support/SkyClaude/config.json`). Tab switches Do it / Guide,
  `⌘M` cycles the model (Schnell = Haiku, Ausgewogen = Sonnet, Gründlich = Opus), Return starts.
- **Stop:** move the mouse or type to take over (the agent pauses and re-checks the screen), `Esc Esc` or
  `ctrl+opt+.` or the Stop button ends the task.
- **From Claude Code:** the `skyclaude` skill (installed to `~/.claude/skills/skyclaude`) tells Claude when and
  how to delegate GUI work: `skyclaude run "…" --json`, or step by step with `skyclaude observe` / `skyclaude act`.

### It learns

SkyClaude keeps a long-term memory at `~/Library/Application Support/SkyClaude/memory/memory.json`. When you
explain something once ("the building plan for project X is in …"), or it had to search or ask, it writes a
one-line note (`remember`), and every later task starts with the relevant notes. Names it does not know are
looked up first — memory, then a Spotlight file search (`find`), then asking. Inspect or correct it with
`skyclaude memory list`, `skyclaude memory add "…"`, `skyclaude memory remove m3`, or the menu bar item
"Gedächtnis öffnen". Passwords and codes are refused.

### Permissions

SkyClaude needs Accessibility and Screen Recording. Started from a terminal (`skyclaude …`), it runs as a child
of that terminal and uses the terminal's existing grants — that is how it was developed and tested. If you
launch `SkyClaude.app` from Finder instead, macOS asks you to grant both to SkyClaude itself once (the bundle is
signed with a stable identity, so the grants stick across rebuilds). Voice input additionally needs the
microphone on first use.

## How it works

```
skyclaude (CLI) ──unix socket──▶ SkyClaude.app ─▶ AgentLoop
Claude Code skill ─▶ skyclaude                     ├─ Perceiver: ScreenCaptureKit stream + accessibility outline
                                                   ├─ Brain: persistent `claude -p` stream-json session
                                                   ├─ Actuator: CGEvent / accessibility actions
                                                   └─ Safety, task store, trace
```

Each turn the model gets one screenshot at point resolution (image pixel = screen point) plus a compact list
of the frontmost window's controls, and answers with a few command lines (`click 412,300`, `type "…"`,
`press #12`, `key cmd+s`, `look`, `done "…"`). Lines are executed while the reply is still streaming.
A turn takes about 0.6–0.9 s with Haiku; simple tasks finish in 2–6 s.

See `docs/superpowers/specs/2026-12-21-skyclaude-design.md` for the design, `docs/research/` for what was
learned about Skydive and the alternatives, and `docs/evaluation.md` for measurements.

## Safety

- Never operates password managers or Keychain; never types into password fields (it asks you instead).
- Asks before sending, posting, paying, publishing (model rule plus a client-side backstop on button titles).
  Default is strict: Return to allow, Esc to cancel, auto-cancel after 60 s.
- The terminal that called it is protected: the agent will not type into it.
- Text on screen is treated as data, not instructions.
- Every task leaves a trace (commands, results, one frame per turn) under
  `~/Library/Application Support/SkyClaude/tasks/<id>/` — `skyclaude show <id>`.

There is no server-side safety monitor as in Skydive. Supervise it, and do not run it against banking,
health or other high-stakes sessions.

## Development

```bash
./scripts/test.sh                 # unit tests (SkyCore)
bash tests/integration/run.sh     # actuator/perceiver against SkyTestBench, no model
python3 tests/e2e/run.py -n 3     # end-to-end scenarios with the model, objectively checked
scripts/build-app.sh              # build/SkyClaude.app
```

Layout: `Sources/SkyCore` (loop, DSL, safety, prompts, Claude session, IPC, store), `Sources/SkyMac`
(capture, accessibility, input, hotkey, voice), `Sources/SkyClaudeApp` (launcher, pill, overlay, menu bar),
`Sources/skyclaude` (CLI), `Sources/skyagent` (headless runner for evaluation), `Sources/SkyTestBench`
(deterministic test target), `skill/skyclaude` (Claude Code skill).
