# SkyClaude — Implementation Plan

Spec: `docs/superpowers/specs/2026-12-21-skyclaude-design.md`. Execution: parallel subagents in git worktrees
(`.worktrees/<name>`, branches `feat/<name>`), contracts fixed up front in `Sources/SkyCore/Contracts.swift`.
The desktop is a single shared resource: only one agent may drive the GUI at a time.

## Wave 0 — foundation (main thread)
- [x] Keep-awake watchdog, sleep disabled (restore: `sudo pmset -a disablesleep 0; sudo pmset -a sleep 1`)
- [x] Latency spike: persistent `claude` stream-json session with images
- [x] Package scaffold, contracts, spec

## Wave 1 — independent modules
- [x] `feat/dsl`: DSL parser, key normalisation, streaming line parser, task store, trace writer (TDD)
- [x] `feat/brain`: `ClaudeSession` + stream parser with recorded fixtures, live tests
- [x] main: agent loop, safety policy, prompts, tests with fakes
- [ ] `feat/mac`: ScreenCaptureKit perceiver, AX outline, input synthesis, input monitor, hotkey, SkyTestBench, integration script
- [ ] research: Skydive internals (done), alternatives survey

## Wave 2 — product
- [ ] `feat/app`: IPC, CLI, app controller, launcher, status pill, overlay, menu bar, build/sign scripts
- [ ] main: `skyagent` headless runner + `tests/e2e/run.py` evaluation harness
- [ ] Merge, wire MacPlatform, visual verification

## Wave 3 — quality
- [ ] E2E evaluation: every scenario ≥3 runs; fix failures at the root (prompt, loop, actuator)
- [ ] A/B: haiku vs sonnet, with/without AX outline; adopt what measures better
- [ ] Apply findings from the alternatives survey
- [ ] Head-to-head timing against the installed Skydive on bench tasks
- [ ] Claude Code skill + install script; verify by letting a fresh `claude -p` session use it
- [ ] Voice input (if the microphone grant is available without user interaction)
- [ ] README, final verification, restore power settings note
