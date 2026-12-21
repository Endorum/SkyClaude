# Action/Control Layer & Harness Design for a DIY macOS Computer-Use Skill (subscription Claude Code/Desktop)

Research date: 2026-12-21. Notes in English; the final report will be in German.

> **Headline finding (read first):** Subscription Claude Code **already includes a first-party computer-use MCP server** (`computer-use`) on macOS for Pro, Max and Ultra plans. It works in the CLI (interactive sessions only, not `-p`) and in Desktop, with per-app approval, background mode, Esc to stop, and a one-session lock. A DIY Skill therefore competes with, or complements, a built-in feature. The DIY value lies in speed and batching (a command language), AX-tree/text-first observation, custom safety policy, and a "live" capture daemon. Full source and details are in Q3.

## 1. Input tools on macOS: trade-offs, permissions, TCC attribution

### Takeaway
Every synthetic-input path needs a TCC grant: Accessibility, called "Device Control and Data Access" on macOS 27.0–27.2 and moved under "System & App Protection Override" on 27.3+. This applies to cliclick, System Events, CGEvent, AX actions and pyautogui alike. TCC attributes the grant to the **responsible process**, which for scripts started by Claude Code is normally the terminal app (Terminal, iTerm, Ghostty) or Claude Desktop, not the script. The robust pattern, used by cua-driver and OpenLogi, is a **dedicated signed helper `.app`/agent** that owns the grants. The terminal should not hold "control your whole Mac" rights.

### Cited Findings
**cliclick**
- Commands: `c:x,y` click, `dc:` double-click, `m:` move, `t:text` type into the frontmost app, `kp:key` key press, `kd:`/`ku:` modifier down/up (alt, cmd, ctrl, fn, shift), `w:ms` wait. Many commands fit in one invocation, e.g. `cliclick m:100,200 c:. w:200 t:'hi' kp:return`. Relative coordinates use `+`/`-`, `.` means the current position, `=` gives absolute negative coordinates for multi-monitor setups, and `-e <num>` sets easing. — [cliclick README](https://raw.githubusercontent.com/BlueM/cliclick/HEAD/README.md)
- "Terminal (or iTerm, or whichever app you use) must be allowed to control the computer" under Accessibility. If cliclick runs and nothing happens, the permission is missing. Since v5.1 it writes a warning to stderr. — [cliclick README](https://raw.githubusercontent.com/BlueM/cliclick/HEAD/README.md)

**AppleScript / System Events UI scripting**
- Apple's guide says the user must enable assistive access manually, app by app, including script apps. A typical failure is "System Events got an error: Script Editor is not allowed assistive access." — [Apple Mac Automation Scripting Guide: Automating the UI](https://developer.apple.com/library/archive/documentation/LanguagesUtilities/Conceptual/MacAutomationScriptingGuide/AutomatetheUserInterface.html)
- Keystrokes through System Events also need **Automation (Apple Events)** permission, which is separate from Accessibility. The Automation prompt can block a call until the user answers it. — [naisys macOS desktop driver source (unpkg)](https://app.unpkg.com/naisys@3.0.3/files/dist/computer-use/desktops/macosDesktop.js), via search summary
- Guidance: avoid UI scripting where an app's scripting dictionary can do the job. — [flaviocopes: avoid UI scripting when possible](https://flaviocopes.com/courses/automate-macos/avoid-ui-scripting-when-possible/)

**CGEvent / CGEventPostToPid / private SkyLight**
- Public `CGEvent.postToPid` exists ([Apple docs](https://developer.apple.com/documentation/coregraphics/cgevent/posttopid(_:).md)). Developers report that **mouse** events sent to background windows are often ignored, for example by a background app's open dialog, while keyboard events to background apps tend to work. Many apps check whether their window is key or main before they handle a click. — [Apple Dev Forums 724835](https://developer.apple.com/forums/thread/724835); [accessibility-dev 2012](https://lists.apple.com/archives/accessibility-dev/2012/Mar/msg00014.html)
- Without Accessibility permission, posting events returns no error and has no effect, so it fails silently. — [input-go docs](https://pkg.go.dev/github.com/LocalKinAI/input-go)
- Cua's blog says its background driver uses the **private SkyLight call `SLEventPostToPid`** and calls it the "missing piece" for background input. — [Cua blog: inside macOS window internals](https://cua.ai/blog/inside-macos-window-internals)
- mac-cua, an MCP server, uses `CGEventPostToPid` to click and type without moving the cursor or activating windows. It briefly activates a window only when it must target the key window. axcli defaults to per-pid posting and offers a "hardware" path that activates the app. — [hyprcat/mac-cua](https://github.com/hyprcat/mac-cua); [axcli README](https://raw.githubusercontent.com/andelf/axcli/HEAD/README.md)

**AX (AXUIElement) actions**
- Peekaboo exposes AX-level `set-value` and `action` commands next to coordinate `click`. `see --app X --json` returns elements with opaque IDs that later commands target. — [Peekaboo README](https://github.com/steipete/Peekaboo)
- macos-use (mediar-ai) drives apps through the Accessibility APIs and returns the AX tree after every action. — [mcp-server-macos-use](https://github.com/mediar-ai/mcp-server-macos-use)
- One developer reports that a TCC Accessibility grant can be in place while AX APIs sporadically return no data. — [Apple Dev Forums 703188](https://developer.apple.com/forums/thread/703188)

**TCC responsible-process attribution**
- macOS generally walks the chain from child to parent to find the **responsible code** and checks TCC against it. A child can break that chain. Quinn (Apple DTS) distinguishes responsible code from responsible process. — [Apple Dev Forums: What is a responsible process?](https://developer.apple.com/forums/thread/731504)
- A CLI tool started from Terminal is attributed to Terminal and uses Terminal's grants. — [Apple Dev Forums 741622](https://developer.apple.com/forums/thread/741622) (search summary)
- Processes launched by launchd, rather than as children, get a different responsible process. LLVM's lldb uses the undocumented `responsibility_spawnattrs_setdisclaim` to make the child responsible for itself. Steinberger (Peekaboo author) suggests disclaim for CLIs that run AppleScript. That CLI then needs an embedded Info.plist and entitlements, and he calls getting it working a "maze" of undocumented APIs. — [Michael Tsai: The Curious Case of the Responsible Process](https://mjtsai.com/blog/2025/07/07/the-curious-case-of-the-responsible-process/); [Qt blog](https://www.qt.io/blog/the-curious-case-of-the-responsible-process)
- Real failure case: a Swift parent app's Python child did **not** inherit the Screen Recording, Input Monitoring or Accessibility grants. The thread is unresolved. — [Apple Dev Forums 805245](https://developer.apple.com/forums/thread/805245)
- On macOS 26.1, plain (non-bundled) executables do not appear in the Screen & System Audio Recording list. — [Apple Dev Forums 807898](https://developer.apple.com/forums/thread/807898)
- TCC keys a grant to the requesting binary's **code-signing identity**. If the binary changes (rebuild, update, unsigned or ad-hoc signature), the grant can show as enabled while it no longer works. — search summary citing developer write-up ([dev.to: why element.click isn't a click](https://dev.to/achiya-automation/why-elementclick-isnt-a-click-9kd)); treat as moderately sourced
- **cua-driver model:** Accessibility and Screen Recording grants attach to a "responsible app identity", not an executable path. Standalone mode installs `CuaDriver.app`, grants go to the bundle, and `cua-driver permissions grant` starts its daemon. `cua-driver mcp --direct` uses the spawning host's attribution. In embedded mode a host app spawns a private daemon that inherits the host's grants. Running raw `cua-driver serve` outside the app is unsupported, and the README warns against granting permissions to arbitrary binary paths. — [cua-driver README](https://github.com/trycua/cua/blob/main/libs/cua-driver/README.md)
- OpenLogi puts its input hooks in a separate agent binary so that the agent is the TCC-responsible process, which keeps grants independent of the GUI. — [OpenLogi TCC architecture](https://instagit.com/AprilNEA/OpenLogi/openlogi-macos-tcc-access/)
- Claude Code's own computer use asks you to add **your terminal app** under Accessibility (macOS 27.3+: Privacy & Security > System & App Protection Override > "+" > Override System Protections) and under Screen Recording. If you click "Choose Apps", clicking and typing become unreliable. A restart may be needed after granting Screen Recording. — [Claude Code docs: computer use](https://code.claude.com/docs/en/computer-use)
- Screenshot MCP servers likewise tell users to grant Screen Recording to the terminal. An AppleScript-based mac-mcp-server needs Accessibility **and** Automation. — [glama mac-mcp-server](https://glama.ai/mcp/servers/@laststance/mac-mcp-server/tree/283f762237110aba06972f7f2d2ffa9389f8dbeb) (search summary)

### Inferences
- **Recommended stack for a DIY Skill.** One small Swift helper, built as a signed `.app` bundle with a stable bundle ID and Developer ID or at least a stable self-signed certificate, would:
  - send input through CGEvent (HID tap) for foreground work, and optionally per-pid posting for background work;
  - perform AX actions (`AXPress`, `AXSetValue`, focus, menu items);
  - capture the screen with ScreenCaptureKit.

  Scripts would call it through a CLI shim or local socket, so the grants stay with the helper and never land on Ghostty or iTerm. cliclick is the zero-code fallback, but it requires granting the terminal itself.
- **Preference order per action, cheapest and most robust first:**
  1. `open` URL schemes and `open -a App`;
  2. app AppleScript dictionaries and Shortcuts CLI (`shortcuts run`);
  3. AX actions by element (no coordinates, works off-screen and in background windows);
  4. coordinate CGEvent clicks.

  Claude Code's own docs use the same ordering: MCP, then Bash, then Chrome, then computer use.
- pyautogui, pynput and pyobjc-Quartz wrap the same CGEvent APIs. Their drawback is TCC attribution: the Python interpreter, or the terminal that launched it, becomes responsible, and Python binaries change with every brew or pyenv update, so grants get lost. That fits the forum failure above.
- An unsigned or ad-hoc helper that is rebuilt often will lose its grants. Sign it consistently.

### Gaps
- I found no primary-source benchmark comparing the reliability or latency of cliclick, System Events, CGEvent and AX.
- Not verified from sources: JXA specifics, Shortcuts CLI permission behavior, `open` URL-scheme permission behavior, pyautogui/pynput macOS issues, and the exact AXSetValue behavior in Electron or Chromium apps. These need direct testing.
- The exact `ask` schema for hooks was not fetched. It was confirmed only that deny and allow exist and that an "ask you" option is mentioned.

## 2. Harness patterns (loop, batching, verification, cursor, safety, timeouts)

### Takeaway
The reference loop (Anthropic computer-use-demo) is screenshot → model → one action → sleep about 2 s → screenshot. It is slow by design. A faster DIY harness should:
- batch several actions per call (a command language similar to cliclick or Skydive);
- verify cheaply, using the AX-tree diff or a small crop/zoom instead of a full screenshot every step;
- add safety controls: per-app allowlist, denylist, confirmation before irreversible actions, and Esc / kill switch.

### Cited Findings
- **Anthropic reference action space.** Versions by tool type:
  - `computer_20241022`: key, type, mouse_move, left_click, left_click_drag, right/middle/double_click, screenshot, cursor_position.
  - `computer_20250124`: adds left_mouse_down/up, scroll (direction and amount), hold_key, wait, triple_click, and modifier keys held during clicks.
  - `computer_20251124`: adds `zoom` (a region crop rendered at full resolution).
  - `computer_toolset_20260801`: each action becomes a separate member tool, and `key` gains `repeat` (1–100).

  — [computer.py, claude-quickstarts](https://github.com/anthropics/claude-quickstarts/blob/main/computer-use-demo/computer_use_demo/tools/computer.py)
- **Reference timing and scaling.** `_screenshot_delay = 2.0` s after most actions, followed by an automatic screenshot. Typing is split into 50-character chunks with a 12 ms per-key delay, and only one screenshot is taken at the end. Screenshots are downscaled to XGA, WXGA or FWXGA by aspect ratio, and model coordinates are scaled back up by the inverse factor. — [computer.py](https://github.com/anthropics/claude-quickstarts/blob/main/computer-use-demo/computer_use_demo/tools/computer.py)
- **Claude Code built-in.** It downscales large screenshots automatically. In full-control mode it **hides other apps** and **excludes the terminal window from screenshots**, which prevents prompt injection through the session's own text. Esc stops it, and Ctrl+C is the fallback. A lock file allows only one session at a time. — [Claude Code docs](https://code.claude.com/docs/en/computer-use)
- **Per-app tiers in Claude Code/Desktop.** Browsers and trading platforms are view-only. Terminals and IDEs are click-only. Most other apps get full access. Warnings flag Terminal/IDEs ("can run commands"), Finder (files) and System Settings. Desktop has a user-defined "Denied apps" list, which the CLI also uses (v2.1.339+). — [Claude Code docs](https://code.claude.com/docs/en/computer-use)
- **Virtual vs. real cursor.** Claude Background mode (beta, Pro/Max, macOS 15+) lets Claude click, type and open apps "while you keep working in another window". The previous takeover behavior is now called "Full control". — [Claude changelog, Sep 2, 2026](https://claude.com/changelog/computer-use-background-mode)
- cua-driver: "Background delivery lets agents work without moving your pointer or taking focus when the app and platform support it." — [trycua/cua](https://github.com/trycua/cua)
- A blog post argues that macOS can support two cursors at once. — [bridge.surf](https://bridge.surf/blog/macos-can-support-two-cursors-at-the-same-time) (not fetched; title only)
- **Peekaboo safety policy.** Background-only Agent/MCP actions require a fresh, exact, non-dialog snapshot. Window-only or pid-only key chords require explicit foreground consent (`--allow-foreground`). v4.10.0 adds `accept_dispatched` for unverified clicks. — [Peekaboo README](https://github.com/steipete/Peekaboo)
- **Verify by diff.** macos-use returns the AX traversal after every action (`traverseAfter` defaults to true), with an optional `showDiff` and `onlyVisibleElements`. The model sees the result without a screenshot. — [mcp-server-macos-use](https://github.com/mediar-ai/mcp-server-macos-use)
- **Speed (Skydive, vendor-reported).** OpenAI reports 17x faster (Default) and 26x faster (Fastest) than its previous CUA, OSWorld task time falling from about 11 to about 2 minutes, and actions per minute rising from about 12 to 200–300. The gain is attributed to removing the screenshot → wait → plan → act cycle in favor of continuous video and interleaved audio tokens. — [agentconn analysis](https://agentconn.com/blog/openai-skydive-agent-architecture); [Decrypt](https://decrypt.co/385095/openai-skydive-chatgpt-control-your-computer-real-time). The secondary sources do **not** describe a local "command language". The premise "move/click/text/scroll streamed commands" was not confirmed.
- **Accessibility scope risk.** A tool holding Accessibility can drive any app. One guide recommends narrowing the grant to one trusted tool and checking the frontmost app before sending events. — [dev.to](https://dev.to/achiya-automation/why-elementclick-isnt-a-click-9kd) (search summary)
- **Hands-on reliability.** One early review found Claude computer use worked "about half the time". — [PCWorld](https://www.pcworld.com/article/3097542/claude-controlled-my-mac-for-half-an-hour-it-was-a-wild-worrisome-ride.html) (search summary)

### Inferences
- **Recommended loop for the Skill.**
  1. *Observe:* the AX tree of the frontmost window as compact text with element IDs, plus an optional downscaled screenshot.
  2. *Plan:* Claude emits a **batch script**, for example `focus Safari; click #12; type "foo"; key cmd+l; wait 300; assert title~"Results"`.
  3. *Act:* the helper executes the batch atomically. It aborts on the first failed assert, if the frontmost app changes to a non-allowed app, or if the kill switch fires.
  4. *Return:* a short text result, the AX diff, and an image only when requested or when an assert fails.
- **Safety.**
  - Bundle-ID allowlist and denylist, enforced in the helper rather than only in the prompt, covering 1Password, Bitwarden, Keychain Access, banking apps, System Settings and Terminal.
  - Mandatory confirmation for verbs such as send, delete, buy or pay, via a PreToolUse hook on `mcp__mac__.*` or on Bash commands that call the helper.
  - A global hotkey kill switch, plus aborting the batch on any physical mouse or keyboard input. The helper can watch for HID events.
  - Per-action timeouts (about 5 s) and per-batch timeouts (about 30 s).
- Hold coordinates in screenshot space and let the helper do the scaling, as the reference implementation does.

### Gaps
- I found no source for the internal implementation of Claude's background mode (virtual cursor or per-pid events).
- Not fetched: OpenAI's own Skydive announcement or the system card. All Skydive details are secondary.

## 3. Packaging: Skill vs. MCP vs. both; hooks; subagents; context hygiene

### Takeaway
On subscription Claude Code the simplest serious option is **Skill (SKILL.md instructions) + a local stdio MCP server**. An MCP tool can return native image content to the model, whereas a Bash script can only write a PNG that Claude then `Read`s. Hooks add the safety gates. Before building, compare against the **built-in `computer-use` MCP server** and the open-source **cua-driver MCP**, which already run on Pro/Max.

### Cited Findings
- **Built-in computer use.**
  - Requirements: macOS 14+, an interactive session, Pro/Max/Ultra (Team/Enterprise in public beta). Not available with `-p` or with third-party providers such as Bedrock or Vertex.
  - Setup: enable it in `/mcp` (server name `computer-use`).
  - Approval and background mode: apps are approved per session. Background mode needs macOS 15+ and Claude Code v2.1.340+.

  — [Claude Code docs](https://code.claude.com/docs/en/computer-use)
- **Built-in precedence rule.** Claude prefers MCP for a service, then Bash, then Claude in Chrome for browser work, and uses computer use last. — [Claude Code docs](https://code.claude.com/docs/en/computer-use)
- Third-party coverage says computer use in Claude and Cowork launched as a Pro/Max, macOS-only research preview. — [MacRumors](https://macrumors.com/2026/03/24/claude-use-mac-remotely-iphone); [Engadget](https://engadget.com/ai/claude-code-and-cowork-can-now-use-your-computer-210000126.html)
- **cua-driver in Claude Code:** `claude mcp add --transport stdio cua-driver -- cua-driver mcp`, with `--text-only` for models without image input. Named tools include `get_window_state` (window tree plus screenshot), `get_desktop_state`, `zoom` and `list_apps`, using `snapshot_id`/`element_token` addressing. There is no standalone screenshot tool. — [cua-driver README](https://github.com/trycua/cua/blob/main/libs/cua-driver/README.md)
- **Peekaboo** offers `peekaboo mcp` for Claude Code, Codex and Cursor. The npm package `@steipete/peekaboo` needs Node 22+. — [Peekaboo README](https://github.com/steipete/Peekaboo)
- **MCP image returns.**
  - FastMCP `Image(data=bytes, format="png")` returns native image content.
  - mac-use-mcp returns an image block plus a text block with the coordinate mapping (`screen_x = originX + image_x * scaleX`).

  — [snipMCP (lobehub)](https://lobehub.com/it/mcp/rogerguess-snipmcp); [glama mac-use-mcp](https://glama.ai/mcp/servers/antbotlab/mac-use-mcp/tools/screenshot)
- **Known issues (status unverified).**
  - A bug report says Claude Code sometimes passed MCP ImageContent as base64 text, costing about 15k–25k tokens per image. — [claudeissues #31208](https://claudeissues.com/issue/31208-bug-mcp-imagecontent-returned-as-text-in-tool-results-instead-of-native-image-bl)
  - An MCP *resource* image fills context far more than a tool-result image. — [claudeissues #14962](https://claudeissues.com/issue/14962-bug-mcp-resource-returning-image-fills-up-context-with-1-image-whereas-tool-resu)
  - Claude Desktop does not render MCP-returned images to the user, although the model sees them. — [claudeissues #73503](https://claudeissues.com/issue/73503-feature-desktop-render-images-returned-by-mcp-tool-calls-inline-in-chat-revive-5)
- **Hooks.**
  - `PreToolUse` fires for MCP tools named `mcp__<server>__<tool>`. Matchers need regex such as `mcp__mac__.*`; a bare `mcp__mac` matches nothing.
  - Exit code 2 blocks the call, with stderr as the reason. `permissionDecision: "deny"` blocks via JSON.
  - `additionalContext` (up to 10,000 characters) injects a system reminder. `PostToolUse` can feed text back.
  - Further events: `PostToolBatch`, `PreCompact`/`PostCompact`, `FileChanged`.
  - `async`/`asyncRewake: true` hooks run in the background, and asyncRewake wakes Claude on exit 2.

  — [Claude Code hooks docs](https://code.claude.com/docs/en/hooks)
- **Hermes Agent (Nous Research)** connects its built-in computer-use toolset to **cua-driver over MCP**. It works in the background on macOS, Windows and Linux, needs Accessibility and Screen Recording, and has a `hermes computer-use doctor` command. — [Hermes docs: Computer Use](https://hermes-agent.nousresearch.com/docs/user-guide/features/computer-use). A "95% token reduction" claim appears only in a news flash and is unverified. — [KuCoin flash](https://www.kucoin.com/news/flash/hermes-agent-launches-macos-computer-control-with-95-token-usage-reduction)

### Inferences
- **Skill-only (Bash scripts + `Read` of PNG files)** works on any plan with no MCP. Each screenshot enters context through `Read`, which costs the same image tokens, and old screenshots stay until compaction.
- **Skill + MCP** has these advantages:
  - native image results, structured tools and lower per-call overhead;
  - the server can keep state (element cache, last frame) between calls;
  - hooks can match its tools precisely.
- **Subagents for vision.** Delegate "look at the screen and answer X / find the coordinates of Y" to a Haiku or Sonnet subagent, so screenshots load into the subagent's context and only a short text answer returns to the main thread. This is the main lever for keeping the main context small, since images cannot be deleted from context once sent. Inference, based on how subagent context isolation works; not separately sourced here.
- **Default to text.** Prefer AX-tree text, OCR text or diffs (as macos-use and the Peekaboo `see` JSON do) and request images only on demand, with a crop/zoom tool modeled on `computer_20251124` zoom.
- **Pragmatic recommendation.** Use the built-in `computer-use` or cua-driver for the heavy lifting. Write the Skill as the playbook: preference order, safety rules, batching conventions and app recipes. Add a thin custom helper only for things those don't offer, such as a batch command language, a live-frame daemon, or a custom denylist and confirm policy.

### Gaps
- I could not confirm whether the MCP image-as-text bug (#31208) is fixed in current Claude Code.
- No official documentation on whether Claude Code can drop or prune old screenshots from context, beyond compaction.

## 4. Open-source harnesses to learn from

### Takeaway
There are two families. **Pixel/coordinate agents** (Anthropic demo, Agent S, UI-TARS) use screenshots and coordinates. **AX-tree / element-ID agents** (macos-use, Peekaboo, cua-driver) use structured element handles and are far more token-efficient and reliable on macOS. The newest macOS work (cua-driver, Claude Background mode) targets **background, no-focus-steal** delivery.

### Cited Findings
- **Anthropic computer-use-demo:** Linux/X11 with xdotool. Action API and timing are as in Q2. A single tool is used in a loop with an automatic screenshot after each action. — [computer.py](https://github.com/anthropics/claude-quickstarts/blob/main/computer-use-demo/computer_use_demo/tools/computer.py)
- **Peekaboo (steipete, v4.10.0).**
  - Observe: `see` (UI map with element IDs, `--json`), `screen list`, `window list`.
  - Act: `click`, `type`, `press` (chords), `scroll`, `drag`, `set-value`, `action`.
  - System: `app`, `window`, `menu`, `menubar`, `dock`, `dialog`, `space`.
  - Agent mode: `peekaboo agent "<task>"` with a configurable model provider.
  - MCP: `peekaboo mcp`.
  - Permissions: Screen Recording and Accessibility.

  — [Peekaboo](https://github.com/steipete/Peekaboo)
- **macos-use (mediar-ai), Swift, stdio MCP.** Tools: `open_application_and_traverse(identifier)`, `click_and_traverse(pid,x,y)`, `type_and_traverse(pid,text)`, `press_key_and_traverse(pid,keyName,modifierFlags)`, `refresh_traversal(pid)`. Every action returns the AX tree, with an optional diff. — [mcp-server-macos-use](https://github.com/mediar-ai/mcp-server-macos-use)
- **cua / cua-driver (trycua, MIT).** Background driver for macOS, Windows and Linux, available as CLI, MCP or SDKs (Python `pip install cua`, TS `@trycua/cua`, Rust). Uses window-state snapshots with element tokens. A signed-app TCC model, as in Q1. Uses the private `SLEventPostToPid`, per the Cua blog. The repo warns that the `cuabot` npm package has known security issues. — [trycua/cua](https://github.com/trycua/cua); [cua-driver README](https://github.com/trycua/cua/blob/main/libs/cua-driver/README.md); [Cua blog](https://cua.ai/blog/inside-macos-window-internals)
- **mac-cua (hyprcat).** macOS MCP server that controls apps without touching the mouse or stealing focus, using CGEventPostToPid with brief activation when needed. — [hyprcat/mac-cua](https://github.com/hyprcat/mac-cua)
- **Agent S / S3 (Simular).**
  - The grounding agent (`OSWorldACI`) translates high-level actions into **pyautogui Python code**, which the harness runs with `exec(action[0])`. On macOS it launches apps through cmd+space Spotlight.
  - It recommends UI-TARS-1.5-7B for grounding, at 1920×1080 grounding space; UI-TARS-72B uses 1000×1000 normalized space. Model coordinates are mapped to screen space.

  — [Agent S README](https://raw.githubusercontent.com/simular-ai/Agent-S/main/README.md); [DeepWiki ACI](https://deepwiki.com/simular-ai/Agent-S/4-agent-computer-interface-(aci)); [arXiv 2510/2508 papers](https://arxiv.org/pdf/2508.03923v3)
- **UI-TARS Desktop (ByteDance)** is a VLM-driven desktop app for Windows and macOS that uses UI-TARS models exclusively. — [UI-TARS Desktop docs (algolia)](https://docsearch.algolia.com/mcp/docs/repo/bytedance/ui-tars-desktop)
- **Open Interpreter** runs locally and shows planned code for approval before running it. Details of the OS-mode action space were not found. — search summary; [aimultiple overview](https://aimultiple.com/computer-use-agents)
- **Hermes Agent** uses cua-driver over MCP (see Q3). — [Hermes docs](https://hermes-agent.nousresearch.com/docs/user-guide/features/computer-use)

### Inferences
- The Peekaboo `see` → act-by-element-ID pattern and macos-use's "act and return the AX diff" are the most directly reusable designs for a Claude Code Skill.
- The Agent S "model emits a pyautogui code block, harness execs it" pattern is close to the "batched command script" idea, but exec'ing arbitrary Python is a safety risk. A restricted DSL is better.

### Gaps
- Not researched in depth: Open Interpreter OS-mode internals, browser-use desktop variants, and UI-TARS action grammar details (`click(start_box=…)` etc.). No primary source was fetched for these.

## 5. Is a near-realtime "live" feel achievable in subscription Claude Code?

### Takeaway
Only partially. Claude Code is turn-based and cannot ingest a video stream; Skydive-style continuous video plus audio input is not available to Claude in any product found. Three mechanisms approximate a "live" feel:
- a **background capture daemon** that keeps the latest frame, AX snapshot and a change/diff summary on disk;
- the **Monitor tool**, which streams the daemon's stdout lines, such as "window X changed" or "dialog appeared", into the conversation as notifications;
- **batching** many actions per turn.

The realistic ceiling is a few seconds per observe/act turn, not 200+ actions per minute.

### Cited Findings
- **Monitor tool.** Runs a background process and streams **each stdout line** into the conversation as a notification without blocking. Only stdout is forwarded, not stderr or exit codes. Added around v2.1.98 (April 2026). — [agentpatterns.ai: Monitor tool](https://agentpatterns.ai/tools/claude/monitor-tool/); [claudefa.st guide](https://claudefa.st/blog/guide/mechanics/monitor) (third-party; official reference: code.claude.com/docs/en/tools-reference#monitor-tool, not fetched)
- PreToolUse hooks with a `Bash` matcher also fire on Monitor-started commands (v2.1.314+). To allow or rewrite them, use a `Bash|Monitor` matcher. — [Claude Code hooks docs](https://code.claude.com/docs/en/hooks)
- `asyncRewake` hooks can wake Claude when a background check exits 2. The `FileChanged` hook event exists. — [Claude Code hooks docs](https://code.claude.com/docs/en/hooks)
- **Skydive** gets its speed from a continuous video and audio stream to the model. Commentators note that no public API offers this video architecture. — [agentconn](https://agentconn.com/blog/openai-skydive-agent-architecture); [Fast Company](https://fastcompany.com/91658001/openai-skydive-ai-model-release)
- The reference harness waits 2 s after every action before the screenshot. That wait is a large share of per-step latency. — [computer.py](https://github.com/anthropics/claude-quickstarts/blob/main/computer-use-demo/computer_use_demo/tools/computer.py)

### Inferences
- **Proposed "pseudo-live" architecture.**
  - The daemon uses ScreenCaptureKit at 2–5 fps. It writes `latest.png` (downscaled) plus `latest_crop_*.png` and keeps `state.json` (frontmost app, window title, focused element, AX hash).
  - When the frame or AX hash changes, it prints one concise line to stdout, for example `t=12.3 app=Mail title="New Message" focused=AXTextArea dialog=none`. That line goes through Monitor.
  - The Skill tells Claude to read text state first and the image only when needed.
  - The action helper can "wait until condition" (title matches, element appears, pixels stable) instead of using fixed sleeps. This replaces the reference's fixed 2 s delay and is the biggest latency win.
- Monitor notifications consume context, so the daemon must throttle and deduplicate events and print only semantic changes.
- The built-in Background mode already avoids focus-stealing, so a DIY daemon adds value mainly through faster text-first state and custom wait conditions.

### Gaps
- Official Monitor tool docs were not fetched, so line-rate limits and context cost per notification are unknown.
- No measured latency figures exist for Claude Code computer-use turns, built-in or DIY.
- Unknown whether Claude Desktop (chat, not Code) supports Monitor or hooks. These appear to be Claude Code features.
