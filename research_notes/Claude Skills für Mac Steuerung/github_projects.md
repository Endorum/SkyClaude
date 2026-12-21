# Open-source projects that let subscription Claude (Claude Code / Claude Desktop) see and control a Mac

Research date: 2026-12-21. Unless noted otherwise, star counts and "last push" dates come from the GitHub REST API (`gh api repos/<owner>/<repo>`), queried on 2026-12-21. Feature claims come from each project's own README and have not been checked independently. Most Skydive clones are only days or weeks old (OpenAI Skydive launched recently).

Methodological note: the awesome-skydive-alternatives list ([link](https://github.com/manuelpaulo/awesome-skydive-alternatives)) checked its star counts on 2026-12-18. Its numbers are lower than today's API numbers (for example Freefall 27,103 there vs. 38,439 via the API), which fits very fast growth. Use the API numbers.

---

## 1. Claude Code Skills (SKILL.md + scripts) for macOS computer use

### Takeaway
Pure skills (SKILL.md plus shell or Swift CLI, with no MCP server) exist, but they are small, young and have barely any stars (0–4). The most common pattern is `screencapture` + `cliclick` + `osascript`, or a custom Swift CLI that reads the AX tree first and only falls back to OCR or a screenshot. The bigger tools (Peekaboo, Cua Driver, skydive-mac-cli) also ship a skill on top of their CLI or MCP server.

### Cited Findings

**oil-oil/computer-use-skill**: Skill, macOS
- URL: https://github.com/oil-oil/computer-use-skill (the GitHub API returned 404 on 2026-12-21, so it may have been renamed or deleted). Listing at cultofclaude.com: first seen 2026-09-14, 4 stars — [cultofclaude](https://cultofclaude.com/skills/oil-oil-computer-use-skill/)
- Perception: `screencapture` screenshots on demand. Action: `cliclick` (Homebrew) for the mouse, `osascript` for keyboard input and app activation. No MCP server. Loop: screenshot → analyze → act → screenshot to verify — [cultofclaude](https://cultofclaude.com/skills/oil-oil-computer-use-skill/)
- Design tip: send keystrokes with `tell process "AppName"` inside System Events, because a bare `keystroke` can land in the wrong focused app. The whole skill folder, including `scripts/`, has to be copied — [cultofclaude](https://cultofclaude.com/skills/oil-oil-computer-use-skill/)
- Permissions: Screen Recording and Accessibility for the terminal app. Works with subscription Claude Code because it only uses Bash — [cultofclaude](https://cultofclaude.com/skills/oil-oil-computer-use-skill/)

**eman2XR/claude-click**: Swift CLI + Claude Code skill
- 0 stars, last push 2026-11-17, 4 commits, early stage, focused on Xcode workflows — [GitHub](https://github.com/eman2XR/claude-click)
- Perception: AX element queries first, OCR as fallback (`find-click "Submit" "App" || find-text-ocr ...`), screenshots in JPG/PNG, element dump as JSON plus an annotated PNG. `observe` returns JSON with focused app, window title, field text, visible text, elements and a screenshot — [GitHub](https://github.com/eman2XR/claude-click)
- Action: synthesized mouse and keyboard events, `--pixels` for screenshot coordinates, `set-value`/`clear-field` through AX (more reliable than cmd+a plus typing, because autocorrect can swallow keystrokes) — [GitHub](https://github.com/eman2XR/claude-click)
- Integration: `install.sh` builds to `~/bin/claude-click` and installs the skill to `~/.claude/skills/claude-click/`. Recommends the allowlist entry `Bash(~/bin/claude-click:*)` — [GitHub](https://github.com/eman2XR/claude-click)
- Design ideas: `--require-frontmost` (types only if the expected app is in front), a visible "claude-click active" badge, `wait-until-stable`, and trajectory recording to `episode.jsonl` — [GitHub](https://github.com/eman2XR/claude-click)

**kairothq/brave-computer-use**: Claude Code skill (browser plus Mac apps)
- 0 stars, last push 2026-12-08, 1 commit, MIT — [GitHub](https://github.com/kairothq/brave-computer-use)
- Scripts: `cu <tool> '<json>'` (wraps the cmux computer-use helper), `axtext` (AX tree as text), `jsread` (read-only JS in a tab), `hclick` (click with a random offset and pause), `htype` (types at human pace, then checks the field), `peek` (small or cropped screenshot) — [GitHub](https://github.com/kairothq/brave-computer-use)
- Principle: text first (AX/JS is "much cheaper than screenshots"), screenshots only to double-check. Real OS input, the user's cursor stays free. Confirmation before payments, sends and deletes. Page text is treated as data, not instructions — [GitHub](https://github.com/kairothq/brave-computer-use)
- Depends on the cmux computer-use helper — [cmux docs](https://cmux.com/docs/nightly/computer-use)

**bradthebeeble/mcp-macos-cua**: MCP server + `/cua` Claude Code skill
- 0 stars, last push 2026-04-16. Screenshots, clicks, typing, accessibility, AppleScript. Requires cliclick. Screenshot → act → verify loop — [GitHub](https://github.com/bradthebeeble/mcp-macos-cua)

**alhamodi/codex-computer-use-macos**: cliclick fork with screenshot commands and a `skills/computer-use-macos` folder (Codex-oriented). 0 stars, last push 2026-10-29 — [GitHub](https://github.com/alhamodi/codex-computer-use-macos)

**0xdeadd/claude-code-mac-kit**: helper for stable screen and click permissions for Claude Code on macOS, plus a restarter. 0 stars, last push 2026-12-04 — [GitHub](https://github.com/0xdeadd/claude-code-mac-kit)

**PallavAg/skydive-mac-cli**: lets an agent drive *OpenAI's* Skydive (not Claude)
- 84 stars, last push 2026-12-16 — [GitHub](https://github.com/PallavAg/skydive-mac-cli)
- Native Swift CLI. Uses macOS Accessibility against the ChatGPT Skydive UI (depends on English UI labels). Returns text, lines or JSON. `npx -y skydive-mac-cli setup` installs a portable agent skill (also listed on skills.sh). Requires macOS 26+, ChatGPT/Skydive access, and an unlocked Mac — [GitHub](https://github.com/PallavAg/skydive-mac-cli)
- Meaning: Claude Code delegates the GUI task to Skydive. That needs a ChatGPT plan, not a Claude subscription. The README speaks generically of "shell-capable agents" and does not name Claude Code — [GitHub](https://github.com/PallavAg/skydive-mac-cli)

**Awesome lists**: ComposioHQ/awesome-claude-skills (82,034 stars, last push 2026-09-18) and hesreallyhim/awesome-claude-code (60,487 stars, last push 2026-12-21) are the large general lists — [GitHub](https://github.com/ComposioHQ/awesome-claude-skills), [GitHub](https://github.com/hesreallyhim/awesome-claude-code). I did not search them in detail for computer-use entries.

### Inferences
- No pure skill has gained much traction yet. The established functionality sits in MCP servers or CLIs (Peekaboo, Cua Driver), which offer a skill as an extra.
- Recurring best practices in the skills: AX/text first and screenshots second, focus checks before typing, verifying after every action, small or cropped screenshots, and `Bash(...)` allowlisting so permission prompts don't block the loop.

### Gaps
- The oil-oil SKILL.md could not be read (404). I found no details on coordinate scaling (Retina vs. screenshot pixels) in the skills.
- I did not systematically search skillsllm.com, skills.sh or the plugin marketplaces.

---

## 2. MCP servers and CLIs commonly used with Claude Code / Desktop

### Takeaway
The most mature building blocks are **Peekaboo** (openclaw, formerly steipete, 5.6k stars, very active, CLI + MCP + skill, AX element map with IDs, background input), **Cua Driver** (trycua/cua, 36.7k stars, background MCP over stdio, AX tree, Claude Code skill), **steipete/macos-automator-mcp** (AppleScript/JXA), and **mediar-ai/mcp-server-macos-use** (Swift, AX traversal after every action). Generic options are domdomegg/computer-use-mcp and CursorTouch/MacOS-MCP. All of them run as local MCP servers or CLIs, so they work with subscription Claude Code/Desktop without an API key.

### Cited Findings

**Peekaboo** — https://github.com/openclaw/Peekaboo (steipete/Peekaboo redirects there)
- 5,654 stars, last push 2026-12-21 (very active), version 4.10.0 — [GitHub](https://github.com/openclaw/Peekaboo)
- Perception: `see` takes a screenshot of the screen or an app; with `--json` it returns a structured accessibility map with opaque element IDs — [GitHub](https://github.com/openclaw/Peekaboo)
- Commands: `see`, `screen list`, `window list`, `click`, `type`, `press`, `scroll`, `drag`, `set-value`, `action`, `app`, `window`, `menu`, `menubar`, `dock`, `dialog`, `space`, `agent`, `capture`, `mcp`, `browser` — [GitHub](https://github.com/openclaw/Peekaboo)
- Action: targets element IDs, coordinates or `--window-id`. Background delivery to apps that are not in front. Foreground actions need `--allow-foreground`. Recommends semantic actions such as `menu click` — [GitHub](https://github.com/openclaw/Peekaboo)
- Same toolset as MCP (Codex, Claude Code and Cursor named as clients). The repo has `skills/peekaboo` and `.agents/skills` folders — [GitHub](https://github.com/openclaw/Peekaboo)
- Requirements: macOS 15+ (released CLI/app), Node 22+ for npm/MCP, Screen Recording + Accessibility. Installs via `npx -y @steipete/peekaboo` or `brew install steipete/tap/peekaboo`. Sources disagree on macOS 14 vs. 15 — [GitHub](https://github.com/openclaw/Peekaboo); [npm](https://npmjs.com/package/@steipete/peekaboo-mcp)
- Optional visual question answering through local or remote AI models (repo description) — [GitHub](https://github.com/openclaw/Peekaboo)

**Cua Driver (trycua/cua)** — https://github.com/trycua/cua
- 36,695 stars (whole Cua repo), last push 2026-12-21 — [GitHub](https://github.com/trycua/cua)
- "Background computer-use driver for any agents. Speaks MCP over stdio; drives native macOS apps without stealing focus." Reads the accessibility tree — [cua-driver README](https://raw.githubusercontent.com/trycua/cua/main/libs/cua-driver/README.md); [cua.ai](https://cua.ai/cua-driver)
- Claude Code: MCP registration via `cua-driver mcp-config --client claude`, plus a skill. A special compatibility mode makes Claude Code's image grounding work on CuaDriver window screenshots, because plain CLI screenshots don't expose the tool name Claude Code apparently uses as its grounding cue — [cua-driver README](https://raw.githubusercontent.com/trycua/cua/main/libs/cua-driver/README.md)
- Token comparison by a competitor (Mars OpenSkydive benchmark): Cua Driver median 38.8 s and ~229k tokens per task vs. 12.2 s / ~21.9k for OpenSkydive. This is self-reported by a competitor — [GitHub Mars OpenSkydive](https://github.com/Mars-CRM-Agent/OpenSkydive)

**steipete/macos-automator-mcp** — https://github.com/steipete/macos-automator-mcp
- 884 stars, last push 2026-09-13. MCP server that runs AppleScript and JXA — [GitHub](https://github.com/steipete/macos-automator-mcp)

**mediar-ai/mcp-server-macos-use** — https://github.com/mediar-ai/mcp-server-macos-use
- 365 stars, last push 2026-09-30, Swift, stdio — [GitHub](https://github.com/mediar-ai/mcp-server-macos-use)
- Tools: `open_application_and_traverse`, `click_and_traverse` (x/y + PID), `type_and_traverse`, `press_key_and_traverse`, `refresh_traversal`. Every action returns a fresh AX snapshot (`traverseAfter`, `showDiff`, `onlyVisibleElements`) — [GitHub](https://github.com/mediar-ai/mcp-server-macos-use)
- Weaknesses: the MacosUseSDK dependency is poorly documented, and the coordinate system is ambiguous. No releases — [GitHub](https://github.com/mediar-ai/mcp-server-macos-use)
- mediar-ai/terminator (1,683 stars, last push 2026-06-02) is "playwright for windows computer use", so Windows, not Mac — [GitHub](https://github.com/mediar-ai/terminator)

**Other generic MCPs** (only the repo description was checked):
- domdomegg/computer-use-mcp: 420 stars, last push 2026-12-16, "Give AI models complete control of your computer (probably a bad idea)" — [GitHub](https://github.com/domdomegg/computer-use-mcp)
- CursorTouch/MacOS-MCP: 275 stars, last push 2026-12-21, "MCP server for computer use in MacOS" — [GitHub](https://github.com/CursorTouch/MacOS-MCP)
- ashwwwin/automation-mcp: 420 stars, last push 2025-06-11 (inactive), mouse, keyboard, screen and window management — [GitHub](https://github.com/ashwwwin/automation-mcp)
- hyprcat/mac-cua: AX tree + screenshots (listed on glama) — [GitHub](https://github.com/hyprcat/mac-cua); [glama](https://glama.ai/mcp/servers/hyprcat/mac-cua)
- cmux computer use (helper used by kairothq) — [cmux docs](https://cmux.com/docs/nightly/computer-use)

**Hermes Agent (NousResearch/hermes-agent)**: 275,197 stars, last push 2026-12-21, "The agent that grows with you" — [GitHub](https://github.com/NousResearch/hermes-agent). It shows up in the Skydive lists only as a model or agent option (for example in the Rust open-skydive) — [awesome-skydive-alternatives](https://github.com/manuelpaulo/awesome-skydive-alternatives). Not a dedicated Mac computer-use project for Claude.

### Inferences
- For a custom skill harness, Peekaboo or Cua Driver as the "actuator CLI" plus your own SKILL.md is the most robust base. Both already solve background input, the AX element map and permissions.
- The "act + traverse" pattern (mediar) and "observe/act with batch plans" (Mars, caoxing9) cut round trips and therefore tokens.

### Gaps
- I did not verify the exact MCP tool names for Peekaboo or how mature its skill folder is. I also did not look into the CursorTouch and domdomegg implementations.

---

## 3. Projects that explicitly imitate Skydive (or computer use) for Claude

### Takeaway
Since the Skydive launch there has been a wave of open-source clones (awesome-skydive-alternatives indexes 254 projects). The most relevant for subscription Claude are those that **use the signed-in `claude` CLI as their model** (Altitude, OsmoDive, scuba, mac-claude-skydive) and those that **offer an MCP server for Claude Code** (Mars-CRM-Agent/OpenSkydive, caoxing9/openskydive, Freefall `freefall mcp`, MiniSkydive). Freefall (38k stars) is by far the best known, but it needs an Anthropic API key for Claude. Only its ChatGPT route runs on a subscription (through the Codex CLI).

### Cited Findings

**awesome-skydive-alternatives (manuelpaulo)**: "Every open-source alternative to OpenAI Skydive, compared … 254 projects indexed" — [GitHub](https://github.com/manuelpaulo/awesome-skydive-alternatives)

**Freefall (walidboulanouar/freefall)**: 38,439 stars, last push 2026-12-21, MIT, v0.3.0 — [GitHub](https://github.com/walidboulanouar/freefall)
- Perception: ScreenCaptureKit, only changed frames, downscaled and timestamped. In Background mode, AX elements are given as numbered `#N` references. Live mode's `find` checks AX first, then a grounding model. No OCR mentioned — [GitHub](https://github.com/walidboulanouar/freefall)
- Action: Background mode (AX press/focus/insert, or input only to the target app, pointer stays put), Drive mode (real mouse/keyboard), Guide mode (only shows) — [GitHub](https://github.com/walidboulanouar/freefall)
- Claude: Anthropic only via `ANTHROPIC_API_KEY`. The subscription option is `chatgpt:` (Codex CLI as a subprocess after `codex login`). No Claude subscription route — [GitHub](https://github.com/walidboulanouar/freefall)
- MCP: `freefall mcp` (stdio, or HTTP on 127.0.0.1 with a bearer token). Tools: observe, run_task, task status/list, act, decide, point, stop, set_mode. Claude Code is named as a client — [GitHub](https://github.com/walidboulanouar/freefall)
- Latency (self-reported, M1 Pro): instant commands ~23 ms p50 without a model; typing ~46 ms (Freefall alone) or ~1.2 s with the model; pixel click ~1.7 s p50 with the model — [GitHub](https://github.com/walidboulanouar/freefall)
- Design: planner and fast decision model kept separate; commands run line by line while the model streams; per-app notes only while that app is active; checks that Cmd+A really selected everything; dry run is the CLI default; Esc Esc stops; password fields are never read — [GitHub](https://github.com/walidboulanouar/freefall)
- Unsigned DMG, no Intel Macs — [GitHub](https://github.com/walidboulanouar/freefall)

**Altitude (carbongotfound/altitude)**: 80 stars, last push 2026-12-16 — [GitHub](https://github.com/carbongotfound/altitude)
- Default provider: signed-in Claude Code CLI ("no API key"). The CLI's own tools, MCP and settings are turned off, so it is used purely as a model. One `claude` process is kept warm for up to 60 s idle to hide startup latency. Prompt caching — [GitHub](https://github.com/carbongotfound/altitude)
- Perception: only the newest screenshot, as a 1024 px JPEG (~60–110 KB, "low detail"), not re-sent if unchanged. Display under the pointer — [GitHub](https://github.com/carbongotfound/altitude)
- Action: own cursor, click/type/drag/arrange windows, overlays (arrows, checklists). Compact JSON reply, actions run while it streams. Validation before each action. Older turns fold into a running summary under a token budget. At most one self-check before "done" — [GitHub](https://github.com/carbongotfound/altitude)
- Demo runs use Claude Code CLI (Haiku) in real time. Aborts after two failed model calls. macOS 14+, not notarized — [GitHub](https://github.com/carbongotfound/altitude)

**OsmoDive (shreyvaughn/osmodive)**: 73 stars, last push 2026-12-21, MIT — [GitHub](https://github.com/shreyvaughn/osmodive)
- Runs on the Claude plan by starting Claude Code (checks `claude auth status`). Only the Claude path is marked "Tested" — [GitHub](https://github.com/shreyvaughn/osmodive)
- Perception: AX names as a numbered list first; screenshots optional ("Look at pictures", at most 8 per request, never saved) — [GitHub](https://github.com/shreyvaughn/osmodive)
- Action: one step per line, each step runs as soon as it arrives. A router without AI handles simple commands. Up to 60 rounds or 20 minutes per request. Safety rules in code (confirmation for send/delete/pay) — [GitHub](https://github.com/shreyvaughn/osmodive)
- Self-assessment: early, makes mistakes, weak in apps with unlabeled controls when pictures are off — [GitHub](https://github.com/shreyvaughn/osmodive)

**scuba (ImLukeF/scuba)**: 2 stars, last push 2026-12-17. "Runs on your Claude Code or Codex plan", Control+Space for voice — [GitHub](https://github.com/ImLukeF/scuba)

**mac-claude-skydive (pawarvivek539)**: 2 stars, last push 2026-12-17. Voice assistant "powered by Claude Code", local Whisper, "no API key", Python — [GitHub](https://github.com/pawarvivek539/mac-claude-skydive)

**OpenSkydive (Mars-CRM-Agent/OpenSkydive)**: 242 stars, last push 2026-12-21 — [GitHub](https://github.com/Mars-CRM-Agent/OpenSkydive)
- MCP with only two tools: `observe` (AX tree with indices) and `act` (multi-step plan: click by index or pixel, type, key, scroll, drag, `locate_click` via vision, wait with `ax_contains`/`ax_absent`/`screen_changed`/`vision`). HTTP `127.0.0.1:18790/mcp` or stdio — [GitHub](https://github.com/Mars-CRM-Agent/OpenSkydive)
- Background technique: single-window capture; AX actions; for pixel targets, mouse events are posted directly to the target process (with window and point), so pointer and front app stay put; operations that need focus fail instead of stealing focus; OCR fallback when the AX tree is empty — [GitHub](https://github.com/Mars-CRM-Agent/OpenSkydive)
- Claude Code: `claude mcp add --transport http openskydive http://127.0.0.1:18790/mcp`, or `openskydive claude` (a live Claude Code session acts as the decider) — [GitHub](https://github.com/Mars-CRM-Agent/OpenSkydive)
- Self-reported benchmarks: vs. step-by-step computer use (headless Claude, 4 runs) median 3 vs. 7 turns, $0.17 vs. $0.43, 19.6 s vs. 22.9 s. Across 108 runs with 4 models: 12.2 s / ~21.9k tokens vs. agent-desktop 18.9 s / 73k vs. Cua Driver 38.8 s / 229k. Everyday benchmark: OpenSkydive 6/8, ChatGPT Skydive 9/10, Freefall 4/10 — [GitHub](https://github.com/Mars-CRM-Agent/OpenSkydive)
- Never controls browsers, password managers or terminals. Hosted model and cloud memory are paid; MCP is free — [GitHub](https://github.com/Mars-CRM-Agent/OpenSkydive)

**caoxing9/openskydive**: 1 star, last push 2026-12-21, 76 commits, MIT, Swift — [GitHub](https://github.com/caoxing9/openskydive)
- MCP tools: `observe`, `act` (batch), `click`, `type`, `key`, `scroll`, `drag`, `open`, `arrange`, `find`, `permissions`. `claude mcp add openskydive -- ~/.local/bin/openskydive` — [GitHub](https://github.com/caoxing9/openskydive)
- AX tree as an outline with IDs and frames ("tens of milliseconds"); ScreenCaptureKit with change detection, at most 1 frame/s to the model; "settle, don't sleep" (~100–200 ms); batch stops at the first error; separate on-screen pointer — [GitHub](https://github.com/caoxing9/openskydive)
- Its own voice app needs BYOK (Gemini Live / OpenAI Realtime / local). Through MCP, Claude Code does the thinking on its own subscription — [GitHub](https://github.com/caoxing9/openskydive)

**Others**:
- MiG-NJU/MiniSkydive: 482 stars, last push 2026-12-21, research project, MCP server plugin + skill, macOS 14+ — [GitHub](https://github.com/MiG-NJU/MiniSkydive); [awesome list](https://github.com/manuelpaulo/awesome-skydive-alternatives)
- Anil-matcha/open-skydive: 4,601 stars, last push 2026-12-21, voice and screen agent; the list says it was created in 2023 and repurposed — [GitHub](https://github.com/Anil-matcha/open-skydive); [awesome list](https://github.com/manuelpaulo/awesome-skydive-alternatives)
- icodehq/icode-dive (formerly opensky): 577 stars, voice layer for Claude Code and many other coding agents — [GitHub](https://github.com/icodehq/icode-dive)
- Nexting-ai/open-skydive: 29 stars, local OCR, voice, interruptible; "External agent support is planned" — [GitHub](https://github.com/Nexting-ai/open-skydive)
- Rikinshah787/open-skydive: 42 stars, Rust, live voice + screen video to Gemini Live/OpenAI Realtime, "42 ms on-device reflexes", skills and MCP — [GitHub](https://github.com/rikinshah787/open-skydive)
- Steelman-Labs/open-skydive: 198 stars, Apple Silicon, OpenAI-compatible Responses endpoint plus local Dexter-1 0.8B model for clicks. No Claude/MCP support mentioned — [GitHub](https://github.com/Steelman-Labs/open-skydive); [awesome list](https://github.com/manuelpaulo/awesome-skydive-alternatives)
- supersational/computer-use-macos: 7 stars, last push 2024-12, port of the Anthropic computer-use demo to macOS using cliclick (API-based, outdated) — [GitHub](https://github.com/supersational/computer-use-macos)
- curtain: an audit/redaction layer for Claude computer use (shows what the agent sees) — [awesome list](https://github.com/manuelpaulo/awesome-skydive-alternatives)

### Inferences
- There are two ways to use a Claude subscription: (a) app/harness calls the `claude` CLI as its "brain" (Altitude, OsmoDive, scuba), or (b) Claude Code calls a local MCP/CLI as its "hands" (Mars, caoxing9, Freefall MCP, Peekaboo, Cua). The user's skill approach is variant (b).
- Approach (a) carries ToS risk around using the subscription inside third-party apps. The projects avoid reading the token and start the official CLI instead (OsmoDive says so explicitly).
- The design patterns that recur in the best projects: AX first / vision as fallback; batched `act` plans with wait conditions instead of single steps; change detection (don't re-send unchanged screens); background input per PID or window; Esc Esc kill switch; password fields never read; confirmation gates.

### Gaps
- I could not fetch details on MiniSkydive, Anil-matcha and the Rust open-skydive (how they perceive and act).
- Every benchmark comes from the projects themselves. There is no independent comparison.

---

## 4. Does Anthropic now ship computer use itself for subscription users?

### Takeaway
Yes. Computer use is built into **Claude Code CLI** (macOS 14+, built-in MCP server `computer-use`, enabled via `/mcp`) and into **Claude Desktop** (macOS and Windows, Cowork and Code) for Pro/Max/Ultra, with Team/Enterprise in beta. Since 2026-09 there is a **Background mode** on macOS 15+. There is also "Claude Duet for Mac" and Claude in Chrome for the browser. A custom harness is therefore only worthwhile for specific advantages: AX first, speed, token efficiency, streaming or voice, Skydive-style UX, or non-interactive `-p` runs (which the official feature does not support).

### Cited Findings
- Claude Code CLI: "computer use requires macOS 14 or later and an interactive session. Computer use is available for Pro, Max, and Ultra plans, and in public beta for Team and Enterprise plans" — [Claude Code Docs](https://code.claude.com/docs/en/computer-use)
- Built-in MCP server `computer-use`, off by default, enabled via `/mcp`. Needs Accessibility + Screen Recording (on macOS 27.3+ via "System & App Protection Override") — [Claude Code Docs](https://code.claude.com/docs/en/computer-use)
- Precedence: MCP server → Bash → Claude in Chrome → computer use as "the broadest and slowest" option — [Claude Code Docs](https://code.claude.com/docs/en/computer-use)
- Per-app approval per session. Permission tiers: view only for browsers and trading platforms, click only for terminals and IDEs, full access for other apps — [Claude Code Docs](https://code.claude.com/docs/en/computer-use)
- Background mode on macOS 15+ with v2.1.340+; otherwise full control, which hides other apps. Only one session at a time (lock). The terminal is excluded from screenshots. Screenshots are downscaled automatically. Not available in `-p` (non-interactive) mode or via Bedrock/Vertex/Foundry — [Claude Code Docs](https://code.claude.com/docs/en/computer-use)
- Desktop: macOS and Windows; CLI: macOS only — [Claude Code Docs](https://code.claude.com/docs/en/computer-use)
- Background mode beta on Pro/Max in the macOS Desktop app, changelog 2026-09-02 — [Claude changelog](https://claude.com/changelog/computer-use-background-mode)
- Claude Duet for Mac: Pro, Max, Ultra, Team; Apple silicon, macOS 26.5+; the Mac has to stay awake and unlocked — [Claude Support](https://support.claude.com/en/articles/18942477-install-and-use-claude-duet-for-mac) (summarized via search snippet, page not fetched)
- Safety guide — [Claude Support](https://support.claude.com/en/articles/14128542-use-computer-use)
- Reference implementation (API-based): anthropics/claude-quickstarts, 22,809 stars, last push 2026-12-21 — [GitHub](https://github.com/anthropics/claude-quickstarts)

### Inferences
- The official feature works on a screenshot basis (downscaling is mentioned; I found no mention of an AX tree in the docs). The open-source projects that are AX first claim large token and speed savings over that.
- A custom harness can be combined with the official feature: the skill steers toward AX/AppleScript/CLI first, so the official tool is only used as a last resort, which matches the official precedence rule.

### Gaps
- The search results conflict on Team/Enterprise availability (public beta vs. not available). The current docs page says public beta.
- I did not check whether the built-in `computer-use` MCP server also uses AX internally.

---

## 5. What authors report on speed, reliability, token/usage cost and limits

### Takeaway
Screenshot-based computer use is consistently described as slow and token-hungry (a few thousand tokens per screenshot, constant re-screenshots). AX-first and batching approaches report 3–10× fewer tokens and noticeably shorter run times. Every figure is self-reported. Subscription users also had trouble in 2026 with limits draining unusually fast.

### Cited Findings
- PCWorld test: Claude's computer use is a "privacy risk and a token hog"; constant clicking and screenshotting is slow and expensive — [PCWorld](https://www.pcworld.com/article/3097542/claude-controlled-my-mac-for-half-an-hour-it-was-a-wild-worrisome-ride.html) (via search snippet)
- One screenshot can cost a couple of thousand tokens — [UX Planet](https://uxplanet.org/how-to-stop-hitting-your-claude-code-limits-1524b3cc79f9) (via search snippet, member-only)
- Mars OpenSkydive: AX + batch plans give a median of 12.2 s / ~21.9k tokens per task vs. 73k (agent-desktop) and 229k (Cua Driver); 3 vs. 7 turns compared with step-by-step computer use — [GitHub](https://github.com/Mars-CRM-Agent/OpenSkydive)
- Freefall: no-model commands ~23 ms; pixel click with the model ~1.7 s p50 — [GitHub](https://github.com/walidboulanouar/freefall)
- Altitude: 1024 px JPEG ~60–110 KB, only the newest screenshot, running summary under a token budget, warm `claude` process; real time with Haiku — [GitHub](https://github.com/carbongotfound/altitude)
- OsmoDive: names first is "faster and more precise than screenshots"; screenshots add cost and latency; planning starts while you are still speaking, which counts toward usage — [GitHub](https://github.com/shreyvaughn/osmodive)
- caoxing9: AX read in "tens of milliseconds", settle-based waiting ~100–200 ms — [GitHub](https://github.com/caoxing9/openskydive)
- Reliability: OpenSkydive passed 6/8 everyday tasks, ChatGPT Skydive 9/10, Freefall 4/10 (Mars's own benchmark); failures included "Build a shortcut" and "Copy a PDF table into Numbers" — [GitHub](https://github.com/Mars-CRM-Agent/OpenSkydive)
- Known weak spots: Electron apps (focus), canvases and WeChat (empty AX tree, so OCR is needed), unlabeled controls, games and video — [Mars](https://github.com/Mars-CRM-Agent/OpenSkydive); [OsmoDive](https://github.com/shreyvaughn/osmodive)
- Claude Code subscription limits: in March 2026 many reported fast limit drain; Anthropic reset limits after a prompt-caching bug — [MacRumors](https://www.macrumors.com/2026/03/26/claude-code-users-rapid-rate-limit-drain-bug/); GitHub issue about Max limits since 2026-03-23 — [claudeissues](https://claudeissues.com/issue/38335-bug-claude-max-plan-session-limits-exhausted-abnormally-fast-since-march-23-2026)
- Cua Driver + Claude Code: grounding only works with the screenshot tool's compatibility mode — [cua-driver README](https://raw.githubusercontent.com/trycua/cua/main/libs/cua-driver/README.md)

### Inferences
- For a subscription harness, token efficiency matters directly, because it decides how fast the 5-hour or weekly limits run out. AX first, cropped/low-res screenshots, change detection and batching are the main levers.
- Using Haiku as a fast executor (Altitude) and a larger model for planning (Freefall's split) is a proven pattern.

### Gaps
- I could not read Reddit threads directly; only secondary coverage. I found no measurements of the token use of Anthropic's built-in `computer-use` server per action.
