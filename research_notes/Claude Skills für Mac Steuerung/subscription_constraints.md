# Computer-use harness on SUBSCRIPTION Claude (Pro/Max/Ultra): capabilities, limits, rules (as of 2026-12-21)

## Q1: Does Anthropic already offer computer use to subscription users? How does it work, and how does a DIY Skill compare?

### Takeaway
Yes. Computer use is built into both the Claude Code CLI and the Claude Desktop app. It launched as a research preview on 2026-03-23 (macOS, Pro/Max) and came to Windows about 10 days later. As of Dec 2026 it's available on Pro, Max and Ultra, and in beta for Team/Enterprise. In the CLI it ships as a built-in MCP server called `computer-use`, using screenshots plus macOS Accessibility. It has per-app approval, app tiers, background mode and safety checks. A DIY Skill would mostly rebuild this. The real reasons to build one are custom behaviour, cheaper or structured perception (e.g. reading the accessibility tree instead of screenshots), or working around the built-in's limits. Its biggest limit: it doesn't work in `claude -p` (non-interactive) mode.

### Cited Findings
**Launch and timeline**
- Anthropic announced computer use in Cowork and Claude Code as a research preview on Mar 23, 2026: Pro and Max only (not Team/Enterprise), macOS only. It pairs with "Dispatch", which lets you assign tasks from your phone — [Anthropic: Put Claude to work on your computer](https://claude.com/resources/articles/dispatch-and-computer-use); [Engadget](https://engadget.com/ai/claude-code-and-cowork-can-now-use-your-computer-210000126.html); [VentureBeat](https://venturebeat.com/technology/anthropics-claude-can-now-control-your-mac-escalating-the-fight-to-build-ai)
- Windows support (Desktop app, Pro/Max) followed around Apr 3, 2026, about ten days after the macOS debut — [The Decoder](https://the-decoder.com/claude-code-and-cowork-now-let-anthropics-ai-take-control-of-your-mac-or-windows-desktop/) (secondary source, per search summary)
- Cowork itself launched in January 2026 as a research preview for Max subscribers on macOS — [TechCrunch 2026-01-12](https://www.techcrunch.com/2026/01/12/anthropics-new-cowork-tool-offers-claude-code-without-the-code/)
- Early hands-on report: [PCWorld: "Claude controlled my Mac for half an hour… wild, worrisome ride"](https://www.pcworld.com/article/3097542/claude-controlled-my-mac-for-half-an-hour-it-was-a-wild-worrisome-ride.html)

**Current availability (Dec 2026)**
- CLI docs: "In the CLI, computer use requires macOS 14 or later and an interactive session. Computer use is available for Pro, Max, and Ultra plans, and in public beta for Team and Enterprise plans." Team/Enterprise need Claude Code ≥ v2.1.336 and an Owner must turn it on — [Claude Code docs: computer use](https://code.claude.com/docs/en/computer-use)
- Help Center: "Computer use is available for Pro, Max, and Ultra plans in Cowork and Claude Code in the Claude Desktop application for both macOS and Windows." Team/Enterprise are in beta, off until an owner enables it, and rolling out gradually — [support.claude.com 14128542](https://support.claude.com/en/articles/14128542-let-claude-use-your-computer-in-cowork). Conflict: an older version of the help page, seen in search results, said Team/Enterprise "don't have access at this time". Treat the current docs as authoritative.
- Feature-availability table: Computer use (CLI) is ✓ on Pro, Max and Ultra, and "Owner-enabled" on Team/Enterprise. Computer use and the Chrome extension are listed among "Features that require a Claude subscription". They are not reachable with a Console API key or Bedrock/Vertex/Foundry — [Feature availability](https://code.claude.com/docs/en/feature-availability)
- Plan renaming: "Ultra is the new name for the Max 20x plan, and Max is the new name for Max 5x." Max and Ultra have the same Claude Code features — [Feature availability](https://code.claude.com/docs/en/feature-availability)
- Separate product: "Claude Duet for Mac" can also use computer use and folders. It requires macOS 26.5+ and Apple silicon — [support.claude.com 18942477](https://support.claude.com/en/articles/18942477-install-and-use-claude-duet-for-mac) (search snippet only; not fetched)

**How it works (CLI)**
- It's a built-in MCP server named `computer-use` and is off by default. You enable it via `/mcp` → `computer-use` → Enable, or answer "Turn on computer use?" when asked mid-task — [CLI docs](https://code.claude.com/docs/en/computer-use)
- macOS permissions: Accessibility ("lets Claude click, type, and scroll") and Screen Recording ("lets Claude see what's on your screen"). On macOS 27.0–27.2, Accessibility is called "Device Control and Data Access". On 27.3+ you add the terminal under System Settings > Privacy & Security > System & App Protection Override, and "Choose Apps" breaks reliable clicking — [CLI docs](https://code.claude.com/docs/en/computer-use)
- Tool priority: an MCP server for the service, then Bash, then Claude in Chrome for browser work, and computer use only "if none of those apply". "Computer use is the broadest and slowest" — [CLI docs](https://code.claude.com/docs/en/computer-use). The Desktop/Cowork order is: connectors, then the browser (built-in Desktop browser or Claude in Chrome), then screen interaction — [Help Center](https://support.claude.com/en/articles/14128542-let-claude-use-your-computer-in-cowork)
- Per-session app approval ("Allow for this session" or "Deny"). Sentinel warnings appear for terminals/IDEs ("Can run commands"), Finder ("open, change, or delete any file") and System Settings — [CLI docs](https://code.claude.com/docs/en/computer-use)
- App tiers: browsers and trading/crypto platforms are view-only; terminals and IDEs are click-only (no typing); most other apps get full access. Music, video-streaming and e-book apps are off-limits by default — [CLI docs](https://code.claude.com/docs/en/computer-use); [Help Center](https://support.claude.com/en/articles/14128542-let-claude-use-your-computer-in-cowork)
- On Desktop, approval lasts for the session and expires after 2 h idle or 24 h at most — [Help Center](https://support.claude.com/en/articles/14128542-let-claude-use-your-computer-in-cowork)
- Background mode: "On macOS 15 or later with Claude Code v2.1.340 or later, you can keep using your Mac while Claude works in the background. Otherwise, Claude takes full control of your screen." In full control, other apps are hidden and restored at the end of the turn — [CLI docs](https://code.claude.com/docs/en/computer-use). In Background mode on a locked Mac, Claude can see approved apps until the display sleeps, but it can't click or type — [Help Center](https://support.claude.com/en/articles/14128542-let-claude-use-your-computer-in-cowork)
- "Claude Code downscales large screenshots before sending them to the model." The terminal window is excluded from screenshots — [CLI docs](https://code.claude.com/docs/en/computer-use)
- One session at a time: a lock is taken at the first action and released only when the session exits — [CLI docs](https://code.claude.com/docs/en/computer-use)
- Stopping: press Esc in the terminal (or in an approved app under full control), or Ctrl+C — [CLI docs](https://code.claude.com/docs/en/computer-use)
- Not available with `-p`: "Computer use isn't available in non-interactive mode with the `-p` flag." It requires claude.ai authentication, not Bedrock, Vertex or Foundry — [CLI docs](https://code.claude.com/docs/en/computer-use)
- CLI vs Desktop: Desktop runs on macOS and Windows and is enabled with a Settings toggle; the CLI is macOS-only and enabled via `/mcp`. The CLI uses Desktop's "Denied apps" list (≥ v2.1.339) — [CLI docs](https://code.claude.com/docs/en/computer-use)
- Limitations (Help Center): the computer must be awake and the Desktop app open; complex multi-step workflows may need retries; it's slower than connectors; Cowork's deletion protection doesn't cover computer use — [Help Center](https://support.claude.com/en/articles/14128542-let-claude-use-your-computer-in-cowork)

### Inferences
- A DIY "Skydive-style" Skill for Claude Code on a Mac largely duplicates a first-party feature that already has a permission model, app tiering, prompt-injection checks and background mode. Reasons a DIY layer could still add value:
  - Use the accessibility tree / AX API instead of screenshots, which is cheaper on tokens and more precise.
  - Add task-specific Skills (instructions and recipes) on top of the built-in `computer-use` MCP rather than replacing it.
  - Work in `claude -p` / headless scripts, where the built-in is unavailable.
  - Avoid the single-session lock.
- The lowest-risk design is probably a Skill that orchestrates the built-in `computer-use` server, plus a custom MCP server for AX-tree reading and scripted actions (AppleScript/`osascript`, Shortcuts).
- A custom screen-control MCP server would not inherit the built-in safeguards (app tiers, sentinel warnings, terminal exclusion, action review). The harness author would have to rebuild them.

### Gaps
- No primary Anthropic changelog entry for the exact CLI version that first shipped `computer-use`. One search summary mentions v2.1.85 as a minimum, but the current docs list other version gates (v2.1.336, v2.1.339, v2.1.340); unverified.
- Exact Windows launch date comes from secondary press only.
- Whether the built-in uses the accessibility tree for perception, or only screenshots plus Accessibility for input, isn't stated. The docs only say Accessibility is used for click/type/scroll and Screen Recording for seeing.

## Q2: Can the computer-use tool / Agent SDK be used with subscription auth? What do the terms say about subscription credentials in third-party tools and automation?

### Takeaway
The raw API computer-use tool (`computer_20xx`) is an API feature. With a subscription you get computer use only through Anthropic's own clients (Claude Code CLI or Desktop). Anthropic draws a firm line: subscription OAuth tokens may be used only in Claude Code and native Anthropic apps, never inside third-party harnesses. OpenCode was forced to remove this support in Feb 2026. The Agent SDK and `claude -p` signed in with your own plan are tolerated for personal use: they "still draw from your subscription limits" per a help article dated Oct 2026. But the legal page tells *developers building products* to use API keys. A personal Skill/plugin/MCP server running inside the unmodified Claude Code binary, signed in with the user's own account, is clearly within the rules.

### Cited Findings
- Legal and compliance page (current): "OAuth authentication is intended exclusively for purchasers of Claude Free, Pro, Max, Ultra, Team, and Enterprise subscription plans and is designed to support ordinary use of Claude Code and other native Anthropic applications." — [Claude Code legal & compliance](https://code.claude.com/docs/en/legal-and-compliance)
- Same page: "Developers building products or services that interact with Claude's capabilities, including those using the Agent SDK, should use API key authentication through Claude Console or a supported cloud provider. Anthropic does not permit third-party developers to offer Claude.ai login into their own applications, or to route requests through Free, Pro, Max, or Ultra plan credentials on behalf of their users. Moreover, developers may not collect, store, or intermediate Claude.ai credentials or session tokens — sign-in to a Claude account must complete through Anthropic's own flow." — [Legal & compliance](https://code.claude.com/docs/en/legal-and-compliance)
- Same page: this does not prevent "an end user from signing in to the unmodified Claude Code binary with their own Claude subscription". Also: "Anthropic reserves the right to take measures to enforce these restrictions and may do so without prior notice." — [Legal & compliance](https://code.claude.com/docs/en/legal-and-compliance)
- Same page: "Advertised usage limits for Pro, Max, and Ultra plans assume ordinary, individual usage of Claude Code and the Agent SDK." Pro/Max/Ultra fall under the Consumer Terms — [Legal & compliance](https://code.claude.com/docs/en/legal-and-compliance)
- Same page: products that embed Claude Code must not modify the binary or remove its auth methods, and each end user must authenticate with their own credentials — [Legal & compliance](https://code.claude.com/docs/en/legal-and-compliance)
- Consumer Terms (effective Oct 8, 2025), Section 3 item 7 forbids accessing the Services "through automated or non-human means, whether through a bot, script, or otherwise", except via an Anthropic API key or where Anthropic "otherwise explicitly permit[s]" it. Section 4: "You are responsible for all Inputs you submit to our Services and all Actions." Also: "Actions may not be error free or operate as you intended." — [Consumer Terms](https://www.anthropic.com/legal/consumer-terms)
- Timeline of the crackdown (The Register, 2026-02-20):
  - January 2026: Anthropic (Thariq Shihipar) said it had blocked tools from "spoofing the Claude Code harness", citing "unusual traffic patterns without any of the usual telemetry".
  - Feb 19, 2026: OpenCode removed Claude Pro/Max support, citing "anthropic legal requests".
  - Feb 20, 2026: Anthropic revised its terms and compliance page with the line: "Using OAuth tokens obtained through Claude Free, Pro, or Max accounts in any other product, tool, or service … constitutes a violation of the Consumer Terms of Service."
  - The article reported that this included the Agent SDK at that time.
  - [The Register](https://www.theregister.com/2026/02/20/anthropic_clarifies_ban_third_party_claude_access); also [VentureBeat](https://venturebeat.com/technology/anthropic-cracks-down-on-unauthorized-claude-usage-by-third-party-harnesses), [The New Stack](https://thenewstack.io/anthropic-claude-harness-restrictions/)
- Server-side blocking reportedly began on Jan 9, 2026, with full enforcement cited for Apr 4, 2026 — search summaries of [lilting.ch](https://lilting.ch/en/articles/anthropic-claude-code-openclaw-third-party-paygo) / [MindStudio](https://www.mindstudio.ai/blog/anthropic-openclaw-ban-oauth-authentication) (secondary; not verified against primary)
- Conflicting later report: OpenCode "brings Claude subscriptions back ten months after Anthropic shut" it off — [Dealroom](https://dealroom.co/news/168710-opencode-brings-claude-subscriptions-back-ten-months-after-anthropic-shu) (date and mechanism not verified, and possibly via an officially sanctioned route). A June 2026 Zenn article calls the situation unsettled — [Zenn](https://zenn.dev/ryoushin/articles/addd79c36e4e19)
- Agent SDK / `claude -p` with plan sign-in (Help Center, page dated Oct 30, 2026): when signed in with a Claude plan, the Agent SDK and `claude -p` "still draw from your subscription limits". On June 15, 2026, Anthropic paused previously announced changes, under which SDK/`-p` usage would have stopped counting against plan limits and used a separate monthly credit; "Agent SDK, claude -p, and third-party app usage still draw from subscription limits". On Oct 7, 2026, Max, Ultra and Team plans got monthly API credits usable with a Console API key — [support.claude.com 15036540](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan)
- A user report says `claude -p` billed at API rates despite a Max OAuth login (bug report, not policy) — [GitHub issue #43333](https://github.com/anthropics/claude-code/issues/43333)
- Computer use (built-in) is not available via third-party providers and needs claude.ai auth — [CLI docs](https://code.claude.com/docs/en/computer-use)

### Inferences
- Safe zone: a personal Skill or plugin plus local scripts or a local MCP server, loaded into the unmodified Claude Code CLI or Desktop and signed in with the user's own Pro/Max account. Everything goes through Anthropic's own client and telemetry, so the Feb 2026 ban doesn't apply.
- Grey zone: driving the loop from your own Python/TS program using the Agent SDK with subscription login, or cron jobs with `claude -p`. Anthropic's help center explicitly documents this and meters it against plan limits. That amounts to the "explicit permission" Consumer Terms §3.7 requires, at least for personal use. The legal page still says product developers "should" use API keys. Sources conflict over time: Feb 2026 press said Agent SDK with OAuth is banned, while the Oct 2026 help article treats it as supported. Recommendation: personal use only; don't distribute it as a product that uses others' subscriptions.
- Not allowed: extracting the OAuth token and calling the Messages API (with `computer_20xx`) directly from a custom harness, using OpenCode-style spoofing, or offering "log in with Claude" in a distributed app.
- The API `computer_20xx` tool itself is effectively API-only. Under a subscription, the equivalent is the built-in `computer-use` MCP server or a custom MCP server returning screenshots as image content.

### Gaps
- No primary Anthropic statement found that explicitly blesses or bans *personal* Agent SDK scripts with OAuth after Oct 2026, beyond the help article's metering description.
- OpenCode's current (Dec 2026) status is unverified.
- The current Consumer Terms text on the website still showed an effective date of Oct 8, 2025, so the Feb 2026 "OAuth tokens" wording may live in the Claude Code legal page rather than the Consumer Terms. Not fully reconciled.

## Q3: Usage limits on Pro/Max and how image-heavy loops consume them

### Takeaway
Subscription limits use a rolling 5-hour session window plus a weekly cap. Usage is shared across claude.ai, Claude Code and Desktop. Agent SDK / `-p` usage also counts. Anthropic publishes multipliers (Max = 5× Pro, Ultra = 20× Pro, formerly Max 20x), not token counts. Screenshots are expensive: on Claude 4.7+ models a full-HD screenshot costs about 2,700 visual tokens per image, and screenshots pile up in context on every turn. I found no official numbers for how quickly computer-use loops drain limits; there's only anecdotal evidence that Cowork and screenshot loops burn faster.

### Cited Findings
- Image cost formula: "An image … costs ⌈width / 28⌉ × ⌈height / 28⌉ visual tokens." High-resolution tier (Claude 4.7 and later): max long edge 2,576 px and 4,784 visual tokens. Standard tier: 1,568 px and 1,568 tokens. A 1920×1080 screenshot costs 2,691 tokens on high-res (not resized) or 1,560 on standard (downsized to 1456×819). A 1000×1000 image costs 1,296 — [Vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
- Max dimensions are 8000×8000 px. With more than 20 images in one request (including screenshots inside `tool_result` from earlier turns), a stricter per-image limit applies. Keep each image ≤ 3,000 px or keep ≤ 20 images. Computer-use tool_result images exceeding model limits are *rejected*, not downscaled, on the API — [Vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
- Limits structure: rolling 5-hour session plus weekly cap across models. Max is about 5× Pro, and the larger tier (now Ultra) about 20× — search summaries of [DataCamp](https://www.datacamp.com/tutorial/claude-code-usage-limits), [ClickForest](https://www.clickforest.com/en/blog/claude-limits-explained) (secondary). Weekly limits were introduced Aug 2025 — [TechCrunch 2025-07-28](https://techcrunch.com/2025/07/28/anthropic-unveils-new-rate-limits-to-curb-claude-code-power-users/)
- Reports (secondary, unverified) of verified Ultra accounts having no 5-hour limit (weekly limit still applies) — [Let's Data Science](https://letsdatascience.com/news/anthropic-removes-five-hour-claude-limit-for-verified-ultra-56c3c5dc); [The New Stack](https://thenewstack.io/claude-ultra-session-limit/)
- Cowork consumes limits faster than chat, per Anthropic's pricing page as summarised by search. Anthropic ran a promotion that doubled the Cowork 5-hour limit from June 5 to July 5, 2026 (weekly unchanged). It has since expired — [support.claude.com 15400594](https://support.claude.com/en/articles/15400594-claude-cowork-june-2026-usage-promotion) (search snippet)
- Third-party claim that Cowork uses 5–20× more allocation than chat (unverified) — [fast.io rate limits guide](https://fast.io/resources/claude-rate-limits-guide/)
- GitHub issue titles report "Chrome MCP screenshots accumulate in context causing extreme token drain" (#27869), "Context limit reached with only 25% context usage when taking screenshot via Playwright MCP" (#21230), and "MCP ImageContent returned as text … (10-20x token waste)" (#31208). Search snippets only; the mirror site was unreachable — [GitHub anthropics/claude-code issues](https://github.com/anthropics/claude-code/issues/20021)
- Agent SDK and `claude -p` signed in with a plan draw from the same subscription limits — [support.claude.com 15036540](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan)

### Inferences
- Example: with 30 steps per task and a 1920×1080 screenshot each step, a high-res model sees about 2.7k tokens per new image. Old screenshots are re-sent every turn unless cleared or compacted, so cumulative input grows roughly quadratically. Prompt caching softens this on the API side; how caching is weighted against subscription limits is not public.
- Mitigations for a DIY harness:
  - Capture only the active window or a cropped region instead of the full screen.
  - Downscale to ≤ 1,280 px on the long edge.
  - Prefer text from the accessibility tree over pixels.
  - Return file paths instead of base64.
  - Hand screenshot-heavy steps to a Haiku/Sonnet subagent whose context is thrown away afterwards.

### Gaps
- No official Anthropic per-plan token numbers. No official data on how computer-use or screenshot loops consume limits. No reliable Reddit/HN measurements found within this search budget.
- The official Max plan usage article (support 11014257) returned 404, so current official wording on limits wasn't retrieved.

## Q4: Claude Code features relevant to a harness (Skills, plugins, MCP images, hooks, background tasks, subagents, headless, image limits)

### Takeaway
Everything needed for a DIY harness works under subscription auth:
- Skills, with bundled scripts and an optional forked subagent and model.
- Plugins, MCP servers, hooks and subagents.

The main constraints:
- Built-in computer use isn't available in `-p` mode.
- MCP image results hit an output-token cap (25k by default), and there are known bugs around image handling.
- Cowork and cloud sessions don't read `~/.claude/skills`.

### Cited Findings
- Subagents, hooks, commands, skills, CLAUDE.md, plugins and MCP servers work on every provider, including subscription auth — [Feature availability](https://code.claude.com/docs/en/feature-availability)
- Skill format: a folder with `SKILL.md`, YAML frontmatter (`name`, `description`/`when_to_use` truncated at 1,536 chars combined, `allowed-tools`, `disallowed-tools`, `model`, `effort`, `context: fork`, `agent`, `background`, `hooks`, `paths`, `shell`, `disable-model-invocation`, `user-invocable`) and a Markdown body — [Skills docs](https://code.claude.com/docs/en/skills)
- Skill locations: personal `~/.claude/skills/<name>/SKILL.md`, project `.claude/skills/`, plugin `<plugin>/skills/` (namespaced `/plugin:skill`), enterprise managed. "Cowork and cloud sessions don't read ~/.claude/skills/. They use skills enabled on your claude.ai account." — [Skills docs](https://code.claude.com/docs/en/skills)
- Progressive loading: only descriptions sit in context until invoked. Supporting files load on demand, and scripts are "executed, not loaded into context". Use `${CLAUDE_SKILL_DIR}` to reference bundled scripts. `allowed-tools: Bash("${CLAUDE_SKILL_DIR}/scripts/x.sh" *)` lets them run without a prompt. `` !`cmd` `` injects command output before Claude sees the skill. Keep SKILL.md under 500 lines — [Skills docs](https://code.claude.com/docs/en/skills)
- `context: fork` runs the skill as a subagent (type from `agent`), and `model` sets that subagent's model, e.g. a cheaper model for screenshot-heavy loops. Forks run in the background by default; `background: false` makes the caller wait — [Skills docs](https://code.claude.com/docs/en/skills)
- MCP tool output defaults to a 25,000-token cap, adjustable via `MAX_MCP_OUTPUT_TOKENS`. Reported image bugs: base64 counted as text (a screenshot of about 137k tokens hit the cap), ImageContent duplicated into structuredContent, and ImageContent returned as text. Some MCP servers return file paths instead — search summaries of [claudeissues mirror #9152/#31208/#70280](https://claudeissues.com/issue/9152-bug-claude-code-mcp-image-responses-token-exceeds-25000-tokens), [Figma MCP docs](https://developers.figma.com/docs/figma-mcp-server/mcp-clients-issues/) (unofficial; not verified against Claude Code docs)
- Per-image limits: 5 MB base64 per image (an error some users hit in Claude Code), and 8000×8000 px max — [GitHub issue #20021](https://github.com/anthropics/claude-code/issues/20021); [Vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
- Headless: `claude -p` works with subscription login and draws from plan limits — [support 15036540](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan). But built-in computer use "isn't available in non-interactive mode with the -p flag" — [CLI docs](https://code.claude.com/docs/en/computer-use)
- Features requiring a subscription (not an API key): Claude Code Desktop, the Chrome extension, Computer use, Remote Control, cloud scheduled tasks, Channels and more. `/loop` is the local alternative for scheduling — [Feature availability](https://code.claude.com/docs/en/feature-availability)
- Built-in subagents: when the parent runs Fable, the Explore subagent runs on Opus under subscription auth — [Feature availability](https://code.claude.com/docs/en/feature-availability)

### Inferences
- Packaging recommendation: a plugin containing:
  - a Skill for when and how to control the Mac;
  - a local MCP server (screenshot → downscaled PNG as image content, plus AX-tree text, click/type via CGEvent or `cliclick`/AppleScript);
  - optional hooks, e.g. PreToolUse to confirm risky actions.
- A forked Skill with `model: haiku`/`sonnet` can run the screenshot loop cheaply and return a text summary to the main session.
- For unattended or scripted runs (`-p`), a custom MCP server is the only path, since the built-in computer use is interactive-only.

### Gaps
- Official Claude Code docs on how MCP `ImageContent` is passed to the model (native image vs text) and on the `MAX_MCP_OUTPUT_TOKENS` default weren't fetched; the evidence comes from issue mirrors.
- Hooks, Monitor and background-task docs weren't fetched in detail within budget (availability is confirmed via the feature-availability page).

## Q5: ToS / safety constraints on automating the desktop

### Takeaway
Automating your own desktop through Claude Code is explicitly supported: Anthropic ships it. The user is contractually responsible for all "Actions". Anthropic's guidance says to:
- avoid sensitive apps (banking, health, government);
- not let Claude enter passwords or card numbers, or trade;
- confirm before sending messages or submitting forms;
- treat on-screen content as untrusted (prompt-injection risk).

Screenshots are stored with the chat and may be kept by Anthropic's safety checks.

### Cited Findings
- Consumer Terms §4: Claude can "take actions on your behalf, such as software manipulation, data processing, and system interactions". "You are responsible for all Inputs you submit to our Services and all Actions." Also: "You should not rely on any Outputs or Actions without independently confirming their accuracy." — [Consumer Terms](https://www.anthropic.com/legal/consumer-terms)
- Consumer Terms §3: "You are responsible for all activity under the account". Credentials must not be shared — [Consumer Terms](https://www.anthropic.com/legal/consumer-terms)
- Claude Code usage is subject to the Anthropic Usage Policy — [Legal & compliance](https://code.claude.com/docs/en/legal-and-compliance); [AUP](https://www.anthropic.com/legal/aup)
- Safety guidance:
  - Claude is trained to avoid high-risk actions (trading, entering passwords or card numbers) and should confirm actions not clearly covered by the request (sending messages, submitting forms).
  - It treats on-screen content as information, not instructions.
  - An automated action review runs only in "Automatically approve" mode.
  - "Screenshots are saved with the chat… The automated check can see screenshots, and Anthropic may keep a copy."
  - Avoid banking, healthcare and government apps; close sensitive files.
  - Safeguards "aren't perfect".
  - [Help Center 14128542](https://support.claude.com/en/articles/14128542-let-claude-use-your-computer-in-cowork)
- CLI warning: "Unlike the sandboxed Bash tool, computer use runs on your actual desktop with access to the apps you approve. Claude checks each action and flags potential prompt injection from on-screen content, but the trust boundary is different." — [CLI docs](https://code.claude.com/docs/en/computer-use)

### Inferences
- A DIY harness should copy the built-in guardrails:
  - app allow/deny lists;
  - view-only treatment for browsers and finance apps;
  - excluding the terminal from screenshots;
  - an Esc kill switch;
  - confirmation hooks before send/submit/delete;
  - a single-instance lock.
- Fully unattended, scheduled desktop automation on a subscription touches the "automated or non-human means" clause (§3.7). It's defensible when run via Claude Code / `claude -p`, which Anthropic documents for plan use. Running it as a 24/7 bot farm or for other people would conflict with the "ordinary, individual usage" assumption.

### Gaps
- The Usage Policy (AUP) text wasn't fetched within the tool budget, so specific clauses on agentic or automation use aren't quoted.
- No Anthropic statement found specifically on third-party (non-Anthropic) desktop-control MCP servers used with a subscription. They appear permitted as ordinary MCP use inside Claude Code, but this is inference.
