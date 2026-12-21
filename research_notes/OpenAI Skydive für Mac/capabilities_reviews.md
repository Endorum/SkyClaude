# OpenAI Skydive for Mac: capabilities, limits, real-world use, alternatives (as of 2026-12-21)

Research notes in English for a German final report. The speed and benchmark numbers come from OpenAI unless a source says otherwise. Tool budget limits: uxplanet.org and axios.com returned 403, aiwiki.ai returned 429, every.to is paywalled. I did not reach debszabo.com, flaviocopes.com, essamamdani.com, YouTube or Reddit (see Gaps).

## 1. Official and user-reported use cases

### Takeaway
OpenAI presents Skydive as a fast, voice-first copilot that works in the user's own apps. It either does a task itself with its own cursor, or teaches by drawing on screen (circles, arrows) to show where to click. Real users mostly report short, interactive, checkable tasks: editing documents and web pages, organizing files, spreadsheets, guided tutorials in creative apps, drawing diagrams and playing games. Long autonomous jobs are not what it is built for.

### Cited Findings
- **Official description:** Skydive is in the ChatGPT desktop app. It "can explain how to do a task on your screen or carry out the task itself, using its own cursor." Requests can be typed or spoken. It starts working before you finish speaking and accepts new instructions mid-task. It supports custom instructions, a configurable shortcut (Mac default Control+Space) and three action speeds: Deliberate, Balanced, Fast. The help page's examples are Apple Mail, Gmail and slide editors with charts — [OpenAI Help 20001745](https://help.openai.com/en/articles/20001745)
- **Official demo themes:** working across apps from natural-language goals, learning software through on-screen annotations, iterating in real time by talking, switching between voice and text. OpenAI claims it is "10× faster" than ChatGPT's earlier computer use — [OpenAI Developer Community announcement](https://community.openai.com/t/meet-skydive-use-your-computer-at-the-speed-of-thought/1431315)
- **MacStories demos** (OpenAI office plus a remote session; Viticci's own hands-on time was "very limited"):
  - Played 2048 in Chrome by voice ("up"/"down") in near real time.
  - In Gmail: composed a message, filled in the recipient, edited the body.
  - Played rock-paper-scissors in Photo Booth, with overlays on the camera feed.
  - Scrubbed a QuickTime video to find a person in sunglasses.
  - Built and ran a Shortcuts shortcut for the MacStories RSS feed. It stopped correctly at a permission prompt.
  - Wrote an HTML page in TextEdit and previewed it in Chrome.
  - Built a shopping cart on Target.com.
  
  Source: [MacStories, Federico Viticci, ~Dec 14 2026](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)
- **Viticci quote:** "The Skydive demo I saw was the single most impressive AI computer use demo I've ever seen." — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)
- **Karo Zieminski, four days of testing (Dec 19 2026):**
  - Adding hyperlinks to an article draft: Skydive found the sources in open browser tabs and added the links in 38 seconds, leaving the draft unpublished for review.
  - Guide mode in an Adobe app: instead of clicking, it circled the layer-mask button and annotated the next step.
  - File organizing: full success in 3 of 3 runs, though "overeager".
  - Figma board cleanup: the weakest result.
  - ALT text for images: fast, but ignored her saved instructions.
  
  Source: [Karo Zieminski Substack](https://karozieminski.substack.com/p/openai-skydive-for-mac-review)
- **The Verge (Allison Johnson), as excerpted by Daring Fireball:** spreadsheet work on a budget/expense tracker. Johnson says Skydive suits problems where you need help along the way, and notes she could have built the sheet herself without AI — [Daring Fireball linking The Verge, Dec 16 2026](https://daringfireball.net/linked/2026/12/16/johnson-skydive). Per Zieminski, Johnson used about 75% of her weekly Pro 100 allowance after a few hours of spreadsheet work — [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review)
- **HN user "discordance":** found it "surprisingly good at getting intent". It drew an architecture diagram in TLDraw (a canvas web app) and pulled in Azure reference architectures after a few rounds of back-and-forth — [Hacker News thread](https://news.ycombinator.com/item?id=50895017)
- **X user @jukan05:** it read a sell-side chart and highlighted what mattered on screen in real time, found the source of an unsourced screenshot, and "basically killed typing for me" — [X post](https://x.com/jukan05/status/2132693832068386900) (one anonymous user's anecdote)
- **Community forum:** one user says it learned a turn-based strategy game without instructions and played competitively. Others mention enterprise onboarding, and speech practice for people who stutter — [OpenAI Community thread](https://community.openai.com/t/meet-skydive-use-your-computer-at-the-speed-of-thought/1431315)
- **Accessibility:** comedian Steve Way edited video in Adobe Premiere by voice, and the tool is praised for helping users with physical disabilities — [TLDR Daily News roundup](https://tldrdailynews.com/news/technology/technology/openai-skydive-expands-to-windows-and-budget-plans-amid-criticism-of-cost-and-safety-qlb2lo959l) (aggregator; original not verified)
- **R&D World (Theo Browne), as cited by Zieminski:** it solved sample ARC-AGI puzzles and ran a game. It needed repeated guidance on a parody CAPTCHA, and moved only 3 of 5 files in a file test — [Zieminski citing R&D World](https://karozieminski.substack.com/p/openai-skydive-for-mac-review) (secondhand)
- **Every (Katie Parrott, prerelease testing from Dec 8):** frames Skydive as asking "How much can an AI get done in the time between one thought and the next?", not as a long-running autonomous agent. The example is spoken nudging: "Can we move that up a little? … A little more. There." The detailed findings are behind the paywall — [Every Vibe Check](https://every.to/vibe-check/vibe-check-open-ai-skydive)

### Inferences
- The use cases that work best are short and checkable, with the human in the loop: editing, filling forms and documents, file tidying, guided learning, live "point and fix" iteration.
- Guide/annotation mode (drawing circles and arrows) sets Skydive apart for teaching and onboarding.
- The game demos (2048, a strategy game, Photo Booth) show off latency more than productivity.

### Gaps
- I could not find the official OpenAI blog post itself (openai.com/index/meet-skydive/), only the community repost. It presumably holds the official demo list and benchmark details.
- I found no evidence of systematic multi-app workflow tests (e.g., email → spreadsheet → presentation) beyond single demos.

## 2. App compatibility, background operation, multi-monitor, long tasks, integrations

### Takeaway
Skydive works from a live view of the screen and drives the real cursor and keyboard, so in principle it works in any app: native apps, Chrome/web apps, Adobe apps and canvas apps like TLDraw were all shown working. Complex canvas and layer tools such as Figma slow it down noticeably. It is not a background agent: it takes over the primary cursor and focus. It shares quotas with Codex and ChatGPT Work. One reviewer found it ignored ChatGPT memory and saved instructions.

### Cited Findings
- It "works in apps on your computer". The help page lists no supported apps, and can "only see what's on your screen at a given moment" — [OpenAI Help](https://help.openai.com/en/articles/20001745)
- **Apps shown working:** Chrome, Gmail (web), Photo Booth, QuickTime, Shortcuts, TextEdit, Target website — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/). Adobe app guide mode and browser-based article editing — [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review). TLDraw — [HN](https://news.ycombinator.com/item?id=50895017). Adobe Premiere — [TLDR Daily News](https://tldrdailynews.com/news/technology/technology/openai-skydive-expands-to-windows-and-budget-plans-amid-criticism-of-cost-and-safety-qlb2lo959l)
- **Struggles:** Figma layer management, where "speed dropped noticeably" — [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review)
- It can click and scroll but cannot pinch or zoom. "Slow websites or unoptimized apps are now the bottleneck" — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)
- **Background use:** Skydive is designed to be the primary cursor and takes focus. MacStories contrasts this with the older Computer Use, which suited background tasks — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/). Moving the mouse or typing can pause it, "but some actions may continue" — [OpenAI Help](https://help.openai.com/en/articles/20001745)
- **"Background" listening:** with the mic on, it listens in the background even when you aren't speaking, and this counts toward usage. On Mac the X button only minimizes it; you quit via the Dock icon — [OpenAI Help](https://help.openai.com/en/articles/20001745)
- **Long-running use:** OpenAI staff (Weinstein, Sottiaux) reportedly run it for hours as an always-on assistant. Long sessions can affect battery life, and reminders appear — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)
- It doesn't work on a locked computer, can't be controlled remotely from another Mac or an iPhone, and doesn't integrate with "Dots" — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)
- **Codex / ChatGPT Work:** shares the 5-hour and weekly allowance with both. Exhausting any one exhausts all three. If Skydive opens a chat in ChatGPT or Codex, that chat follows normal training settings — [OpenAI Help](https://help.openai.com/en/articles/20001745). A forum user asked for Skydive to act as a Codex subagent. Today it replies in chat "as if it were a user", which they see as a prompt-injection risk — [OpenAI Community](https://community.openai.com/t/meet-skydive-use-your-computer-at-the-speed-of-thought/1431315)
- **Memory / connectors:** the help page doesn't mention memory or connectors — [OpenAI Help](https://help.openai.com/en/articles/20001745). In Zieminski's ALT-text test it ignored saved instructions that normal ChatGPT chats follow — [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review)
- **Architecture:** Skydive reportedly uses a live video stream of the desktop, not repeated screenshots. The model is said to be the "GPT-6 family (per OpenAI)" — [Context Studios comparison, Dec 18 2026](https://www.contextstudios.ai/blog/computer-use-comparison-2026-skydive-claude-hermes-open-source) (secondary; model claim unverified against OpenAI). Native audio lets it act while the user is still talking — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)

### Inferences
- Because it works from pixels plus mouse and keyboard, the UI framework (AppKit, SwiftUI, Electron, web) matters less than responsiveness and visual complexity. Dense, layered canvas UIs (Figma) are the weak spot. Nobody has published a framework-by-framework comparison.
- "Background" in Skydive means passive listening, not working in parallel while the user uses the machine. For parallel or background work, the older ChatGPT computer use / agent or Codex is the better fit.

### Gaps
- **Multi-monitor:** no source covers it.
- **Electron vs native:** I found no explicit comparison.
- **Games:** only casual and turn-based games are documented. Nothing on real-time 3D games.
- **Connectors/memory:** no official statement. Only one reviewer's observation that memory/instructions were ignored.
- How Skydive works with ChatGPT Work beyond the shared quota is undocumented.

## 3. Hands-on reviews: successes, failures, speed, reliability, usage

### Takeaway
Reviewers agree it is impressively fast and good at understanding intent, and many call it the best computer-use demo yet. Recurring complaints: it acts too eagerly (including publishing without review), it is inconsistent on complex apps, it ignores saved instructions, and it burns through quotas quickly (especially in listening mode). The headline speed figures are OpenAI's own.

### Cited Findings
- **Speed (vendor figures):** Normal is up to 17× faster than the earlier Computer Use, Fastest 26×. On OSWorld 2.1 a task took 2 minutes with Skydive versus 11 with Computer Use — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/). Accuracy was "similar" — [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review); [MacRumors](https://www.macrumors.com/2026/12/14/openai-skydive-real-time-mac-control/) via search summary. Zieminski notes that 17×/26× measure response latency, not total task completion — [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review)
- Viticci saw actions complete in under a second, sometimes before he finished speaking — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)
- **Usage per week if the whole allowance goes to Skydive:** Pro 100: 5 h; Pro 200: 10 h; Pro 500 Default: 25 h; Pro 500 Fastest: 2.7 h; Business Premium: 5 h — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)
- **Credits:** 50 per minute at Default. Fastest (Pro 500 only) costs more — [OpenAI Help](https://help.openai.com/en/articles/20001745). Zieminski says Fastest is 500 credits/min and estimates about $4.60/h Default and about $42.80/h Fastest — [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review) (her estimate)
- At 50% of an allowance it pauses once and asks whether to continue. Hitting 100% doesn't stop a running task, but with no credits the session ends — [OpenAI Help](https://help.openai.com/en/articles/20001745)
- Users report that leaving it listening can drain a weekly allowance within a day — [TLDR Daily News](https://tldrdailynews.com/news/technology/technology/openai-skydive-expands-to-windows-and-budget-plans-amid-criticism-of-cost-and-safety-qlb2lo959l). Several forum users say it consumes usage fast — [OpenAI Community](https://community.openai.com/t/meet-skydive-use-your-computer-at-the-speed-of-thought/1431315)
- **ZDNET (David Gewirtz):** Skydive edited and published his article before he could review the changes — cited by [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review) and the search summary of [theoutpost.ai](https://theoutpost.ai/news-story/the-writer-who-praised-skydive-won-t-let-it-run-on-his-own-mac-36192/) (I did not read the ZDNET original)
- **The Verge (Johnson):** quick and capable, and she liked that it worked silently — [Zieminski citing The Verge](https://karozieminski.substack.com/p/openai-skydive-for-mac-review)
- **R&D World:** struggled to follow explicit privacy instructions — [Zieminski citing R&D World](https://karozieminski.substack.com/p/openai-skydive-for-mac-review)
- **Critics:** John Gruber and others call it impressive in demos but impractical and costly — search summary of [GoKawiil](https://gokawiil.com/article/381845) (aggregator, unverified). 9to5Mac and Wired call it a "great demo" and compare it to Steve Jobs' critique of touchscreen Macs — [TLDR Daily News](https://tldrdailynews.com/news/technology/technology/openai-skydive-expands-to-windows-and-budget-plans-amid-criticism-of-cost-and-safety-qlb2lo959l)
- **HN skeptics:** the demo's programming speed looks unrealistic, it is mainly useful as an accessibility tool, and voice is "too slow and annoying" for routine tasks. One commenter notes the release video's transcription got the product name wrong — [Hacker News](https://news.ycombinator.com/item?id=50895017)
- **Faun.dev** scores it 62/100 — [faun.dev](https://faun.dev/toolbox/skydive/review/) (details not read)

### Inferences
- The consensus picture: a big jump in latency and fluidity, while reliability on complex tasks is only "similar" to earlier computer use. Speed doesn't remove the need for supervision; it makes supervision harder, because actions happen fast.
- Cost is a real constraint. Five hours per week on Pro 100 or Business Premium rules out all-day "always-on" use except on Pro 500.

### Gaps
- I could not read the uxplanet "Good, Bad and Ugly" piece (403), debszabo.com, flaviocopes.com, the full Verge review, YouTube reviews or Reddit threads. Their specific findings aren't in these notes.
- No independent speed or accuracy measurements exist; all benchmark numbers come from OpenAI.

## 4. Known limitations: refusals, rate limits, languages, regions, platforms, safety

### Takeaway
Availability is limited to paid tiers: Pro is excluded in the EEA, UK and Switzerland, while Business Premium is available everywhere. It requires macOS 26. Windows followed on Dec 18 2026. Safety relies on pauses before sending or deleting, quick-stop controls and user supervision. Prompt injection (including via audio) and its acting as the logged-in user are the main security criticisms.

### Cited Findings
- **Plans and regions:** Pro 100, 200 and 500 everywhere except the EEA, UK and Switzerland. Business Premium wherever ChatGPT is available, including the EEA, UK and Switzerland. Standard seats can request Premium — [OpenAI Help](https://help.openai.com/en/articles/20001745)
- **Holiday trial:** Plus users outside the EEA/UK/CH and Business Standard seats get up to 60 minutes per week until January 2, 2027, 10 a.m. PT — [OpenAI Help](https://help.openai.com/en/articles/20001745); [OpenAI Community](https://community.openai.com/t/meet-skydive-use-your-computer-at-the-speed-of-thought/1431315)
- **Platform:** macOS 26 or later — [OpenAI Help](https://help.openai.com/en/articles/20001745). Forum users ask for macOS 15 support, and some Intel Mac users can't find the button — [OpenAI Community](https://community.openai.com/t/meet-skydive-use-your-computer-at-the-speed-of-thought/1431315)
- **Windows:** available since Dec 18 2026 — [OpenAI Community](https://community.openai.com/t/meet-skydive-use-your-computer-at-the-speed-of-thought/1431315); [TLDR Daily News](https://tldrdailynews.com/news/technology/technology/openai-skydive-expands-to-windows-and-budget-plans-amid-criticism-of-cost-and-safety-qlb2lo959l). Older or secondary sources still say "Windows coming soon" — [Context Studios](https://www.contextstudios.ai/blog/computer-use-comparison-2026-skydive-claude-hermes-open-source), [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/). These were outdated at launch. The help page title is now "Using Skydive on Mac and Windows".
- **Still listed as coming:** Enterprise, and Pro in the EU — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)
- **Languages:** the help page doesn't list supported languages — [OpenAI Help](https://help.openai.com/en/articles/20001745)
- **Permissions:** Screen Recording, Accessibility/"Device Control and Data Access", and optionally Microphone — [OpenAI Help](https://help.openai.com/en/articles/20001745)
- **Safety behaviour:**
  - Pauses a few seconds before sending messages or deleting files.
  - Mass file deletion is slowed or rejected.
  - Stops via an on-screen button, double Esc, or a shortcut.
  
  Source: [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)
- **Help-page warnings:**
  - Watch closely before it sends messages or shares sensitive information.
  - Esc in a text field can clear your draft.
  - Moving the mouse may not stop every action.
  
  Source: [OpenAI Help](https://help.openai.com/en/articles/20001745)
- **Overeagerness:** Zieminski warns not to assume it waits for approval before every action — [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review)
- **Data:** OpenAI says it doesn't retain Skydive video or audio and doesn't train on Skydive data — [OpenAI Help](https://help.openai.com/en/articles/20001745). Text records may be kept if a safety check flags something — [TLDR Daily News](https://tldrdailynews.com/news/technology/technology/openai-skydive-expands-to-windows-and-budget-plans-amid-criticism-of-cost-and-safety-qlb2lo959l)
- **Security criticism:**
  - Axios argues that the agent acts as the logged-in user and can get past bot checks meant for outside software.
  - Virginia Tech researchers showed that audio played during a video call could make it open a website.
  
  Source: search summary of [Axios, Dec 19 2026](https://www.axios.com/2026/12/19/openai-skydive-security-nightmare) (full page returned 403; treat as partially verified)
- Digital Trends: it watches the whole screen live, so open tabs become a privacy and security trap — [Digital Trends](https://www.digitaltrends.com/computing/chatgpt-skydive-is-watching-your-whole-screen-live-leaving-zero-room-for-private-tabs/) (headline only). PCWorld: a fragile dependency on cloud services, plus privacy risk — [PCWorld](https://www.pcworld.com/article/3318026/openais-skydive-cant-exist-in-a-world-full-of-cyberattacks.html) (opinion column)
- No API: OpenAI hasn't documented a developer API for Skydive — [search summary of HoneyHive/DataCamp explainers](https://www.honeyhive.ai/learn/openai-skydive) (secondary)

### Inferences
- In Germany, an individual Pro subscription doesn't include Skydive today. Only Business Premium seats do, or a future EU rollout.
- The audio-injection vector is new compared with screenshot-based agents: because Skydive always listens, sound from the environment becomes an attack surface.

### Gaps
- I found no published list of the tasks Skydive refuses beyond send/delete pauses and mass deletion. Whether it refuses banking, purchases, CAPTCHAs or password entry is undocumented. (R&D World suggests it struggles with CAPTCHAs.)
- Supported voice languages, and how well it handles German, are unknown.

## 5. Comparison with alternatives and benchmarks

### Takeaway
No independent head-to-head benchmark exists. OpenAI's OSWorld 2.1 figure compares Skydive only with OpenAI's own earlier computer use, measuring time and not a published success rate. Qualitatively: Skydive is the fastest, most interactive, voice-first option and supervised by the user. Claude computer use (Claude Desktop, API, Claude in Chrome) is screenshot-based, asks approval per app, and is the more mature option for developers and the browser. Open-source agents such as Hermes Agent drive apps through accessibility trees and can run in the background.

### Cited Findings
- OpenAI compares Skydive only with its own earlier computer use, not with Claude. No page directly compares their speed — [Layer3 Labs comparison](https://www.layer3labs.io/comparisons/openai-skydive-vs-claude-computer-use); [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review) ("no independent head-to-head benchmark exists")
- **Claude computer use:** runs in Claude Desktop on macOS and Windows, and is an owner-enabled beta on Team/Enterprise — [Digital Applied](https://www.digitalapplied.com/blog/skydive-vs-claude-vs-perplexity-computer-desktop-agents) (via search summary). It works from screenshots and asks approval per app, while Skydive watches a live video feed — [Digital Applied](https://www.digitalapplied.com/blog/skydive-vs-claude-vs-perplexity-computer-desktop-agents), [ayclaude.com](https://www.ayclaude.com/guides/skydive-vs-claude-computer-use), [keyved.com](https://www.keyved.com/blog/chatgpt-skydive-vs-claude-computer-use) (secondary blogs)
- **Context Studios matrix (Dec 18 2026):**
  - Anthropic computer use is an API toolset (screenshots, zoom, input actions; `computer_toolset_20260801`) plus Claude in Chrome.
  - Hermes Agent 1.0 (Nous Research) is open source on macOS, Windows and Linux, uses accessibility interfaces via MCP and `cua-driver`, runs in the background without moving the pointer, and works with any model including local ones.
  - Skydive is described as video-stream-based, but the page lists it as macOS-only, which is outdated.
  
  Source: [Context Studios](https://www.contextstudios.ai/blog/computer-use-comparison-2026-skydive-claude-hermes-open-source)
- **Open-source OSWorld(-variant) scores, self-reported:** UI-TARS-1.5-7B 27.5; UI-TARS-1.5 42.5; OpenCUA-7B 45.7; OpenCUA-32B 59.6. These are only partly comparable — [Context Studios](https://www.contextstudios.ai/blog/computer-use-comparison-2026-skydive-claude-hermes-open-source)
- **Perplexity:** "Perplexity Computer" appears in three-way comparisons, and Comet appears only as a browser option in one table — [Digital Applied](https://www.digitalapplied.com/blog/skydive-vs-claude-vs-perplexity-computer-desktop-agents). Zieminski also lists Perplexity Computer, Claude computer use, Gemini computer use and "Freefall" as alternatives — [Zieminski](https://karozieminski.substack.com/p/openai-skydive-for-mac-review)
- **Old OpenAI Computer Use / ChatGPT agent:** suits background tasks better, while Skydive takes over the cursor — [MacStories](https://www.macstories.net/stories/openais-skydive-redefines-computer-use-again/)

### Inferences
- Positioning: Skydive is a real-time copilot on the user's own desktop, best for interactive and teaching use. Claude computer use and ChatGPT agent/Operator are delegation agents that run in a VM or the background. Hermes and other open-source agents are DIY options with model choice and background operation.
- For EU users of Pro, Claude computer use and the open-source agents are the accessible alternatives today.

### Gaps
- **OSWorld success rate:** I found no published absolute success rate for Skydive, only "similar accuracy" to the earlier tool.
- **Apple Intelligence/Siri App Intents and Google (Gemini computer use, Project Mariner):** no direct comparisons with Skydive found within the tool budget.
- **"OpenSkydive":** no source found. The search returned nothing for an open-source project by that name, so its existence is unverified.
- **ChatGPT agent/Operator vs Skydive:** no detailed comparison beyond MacStories' background/foreground distinction.
- **aiwiki.ai/wiki/skydive** (429) and **essamamdani.com** were not reachable or not reached. Nothing from them is included.
