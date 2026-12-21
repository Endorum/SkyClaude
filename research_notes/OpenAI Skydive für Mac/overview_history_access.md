# OpenAI Skydive für Mac: Überblick, Herkunft, Zugang, Preise (Stand 21.12.2026)

Source legend: **[P]** = primary OpenAI source (openai.com, help.openai.com, learn.chatgpt.com); **[3P]** = third-party press; **[WIKI]** = aiwiki.ai only (unverified against primary sources unless noted).

## 1. What exactly is Skydive, and how does OpenAI describe it officially?

### Takeaway
Skydive is a real-time computer-use mode in the ChatGPT desktop app. It launched on macOS on Dec 14, 2026, and OpenAI's launch post says it reached Windows on Dec 18. OpenAI describes it as "a new interface for your computer that turns words into actions". It streams live video of the desktop and audio to a GPT-6-family model, so the user can talk or type while it guides them or works the computer for them.

### Cited Findings
- Official tagline: "a new interface for your computer that turns words into actions"; launch post "Meet Skydive" dated **December 14, 2026** [P]. — [OpenAI: Meet Skydive](https://openai.com/index/meet-skydive/)
- Technical approach: Skydive streams a **live video feed of the desktop plus a continuous audio stream** to the model instead of taking repeated screenshots [P]. — [OpenAI: Meet Skydive](https://openai.com/index/meet-skydive/)
- Model: built on the **GPT-6 model family**. Speed and accuracy benchmarks were run with **GPT-6.1 Terra**, a computer-use-focused model; press coverage says it was released in October 2026 [P]. — [OpenAI: Meet Skydive](https://openai.com/index/meet-skydive/)
  - Conflict/oddity: a TechCrunch summary names the model "Astra". This is likely a misreading or a separate internal name; OpenAI's own page says Terra [3P]. — [TechCrunch](https://techcrunch.com/2026/12/14/openais-skydive-offers-high-speed-voice-controlled-computer-use/)
- Help Center description: Skydive can "guide you through a task in an app on your computer or carry it out for you" [P]. — [OpenAI Help: Using Skydive on Mac and Windows (20001745)](https://help.openai.com/en/articles/20001745)
- **Modes (Help Center only)** [P]:
  - **Guide**: points to controls on screen or explains in text where to find them.
  - **Do it**: Skydive uses its own cursor to make the change (example: turning on dark mode).
  - **Voice or typing**: Cmd+D switches between them on Mac; the microphone can be muted at any time.
  — [OpenAI Help 20001745](https://help.openai.com/en/articles/20001745)
  - The launch post does **not** use the terms "Guide" or "Do it". It describes typing or voice (switchable within a session), on-screen overlays of text, drawings and annotations (customizable), and the ability to watch, give feedback, interrupt or redirect [P]. — [Meet Skydive](https://openai.com/index/meet-skydive/)
- The German learn.chatgpt.com page frames it this way: ChatGPT can already do tasks *for* you, and Skydive lets it do them *with* you. In voice mode it can start acting while you are still speaking [P]. — [learn.chatgpt.com (de-DE) Skydive](https://learn.chatgpt.com/de-DE/docs/features/skydive)
- Marketing line: Skydive "lets you work at the pace of your ideas"; "Skydive can keep up with your pace" [3P quoting OpenAI]. — [MacRumors](https://macrumors.com/2026/12/14/openai-skydive-real-time-mac-control)
- Launch: Ari Weinstein, head of OpenAI's **"frontier interfaces" team**, is quoted calling Skydive a "bit compute-intensive to run". Others quoted: Ryan Hileman (product/engineering; has a hand-pain condition that motivated an accessibility focus), Hanson Wang (research) and Tomer (safety) [3P]. — [TechCrunch](https://techcrunch.com/2026/12/14/openais-skydive-offers-high-speed-voice-controlled-computer-use/)
- Accessibility positioning: the launch post closes with Danny Kurtzman and Steve Way (co-founders of The Good Bad Things; Kurtzman has muscular dystrophy) editing video by voice. Kurtzman called it "a gift" [P]/[3P]. — [Meet Skydive](https://openai.com/index/meet-skydive/); [TechCrunch](https://techcrunch.com/2026/12/14/openais-skydive-offers-high-speed-voice-controlled-computer-use/)

**Speed claims, all OpenAI-reported and not independently verified:**
- Response time (seeing new info and clicking): **17× faster at Default** and **26× faster at Fastest**, compared with GPT-6.1 Terra on the Fast tier of existing ChatGPT computer use [P]. — [Meet Skydive](https://openai.com/index/meet-skydive/)
- Headline elsewhere on the same page: "**over 10× faster**" than existing computer use [P]. — [Meet Skydive](https://openai.com/index/meet-skydive/)
- OSWorld 2.1: about **2 min per task vs. about 11 min** before, "over 5× faster" with similar accuracy. Median human time is reported as 1.6 hours per task [P]. — [Meet Skydive](https://openai.com/index/meet-skydive/)
- Click test details (60-second blue-square grid test): Computer Use (Fast) 12 hits at 4,656 ms; Skydive Default 210 hits at 276 ms (about 17×); Skydive Fastest 322 hits at 178 ms (about 26×) [WIKI]. This is consistent with TechCrunch's report that Fastest mode clicks about 300 times per minute, roughly 26× faster than Terra in ChatGPT (Hanson Wang) [3P]. — [aiwiki](https://aiwiki.ai/wiki/skydive/raw); [TechCrunch](https://techcrunch.com/2026/12/14/openais-skydive-offers-high-speed-voice-controlled-computer-use/)
- TechCrunch writes "17x faster than its existing **Voice** offering". This contradicts OpenAI's own baseline, which is existing *computer use*, so treat it as likely press imprecision [3P]. — [TechCrunch](https://techcrunch.com/2026/12/14/openais-skydive-offers-high-speed-voice-controlled-computer-use/)
- Some press (TweakTown) uses only "more than 10× faster" [3P]. — [TweakTown](https://www.tweaktown.com/news/115294/openai-unveils-skydive-the-new-way-and-faster-way-to-control-a-computer/index.html)
- Limitation OpenAI admits: Skydive is limited by how fast apps and websites respond, and some apps cap how fast they can be operated [P]. — [Meet Skydive](https://openai.com/index/meet-skydive/)

**Safety and privacy, official:**
- Real-time safeguards can block a response or stop an action. User input takes priority over the agent: moving the mouse takes control. Skydive pauses a few seconds before actions such as sending a message or permanently deleting files. Details are in the Skydive appendix of the GPT-6.1 Terra system card [P]. — [Meet Skydive](https://openai.com/index/meet-skydive/)
- No retention of screen images, video or microphone audio. If safety checks flag a concern, OpenAI may keep a transcript, a text summary of the screen and an action record [P]. Flagged records are kept 30 days per VentureBeat [WIKI]. — [Meet Skydive](https://openai.com/index/meet-skydive/); [aiwiki](https://aiwiki.ai/wiki/skydive/raw)
- Two-stage safety stack: a probe on internal activations, then a reasoning reviewer for flagged cases [3P]. — [TechCrunch](https://techcrunch.com/2026/12/14/openais-skydive-offers-high-speed-voice-controlled-computer-use/)
- Stopping: press Stop, or Esc twice within one second. On Mac the X only minimizes the window; quit via the Dock icon [P]. — [Help 20001745](https://help.openai.com/en/articles/20001745)

### Inferences
- The "10×", "17×", "26×" and "5×" figures measure different things: the headline, reaction latency at two tiers, and end-to-end task time. A German report should explain this rather than quote only "26×".
- The "Guide vs. Do it" distinction appears to be Help Center terminology added after or alongside launch. It is not part of the launch marketing.

### Gaps
- No independent benchmark of the speed claims was found.
- The "Astra" model name in TechCrunch could not be reconciled.

## 2. Lineage: Sky (Software Applications Inc.) → acquisition → Skydive

### Takeaway
Software Applications Incorporated was founded in 2023 by former Apple engineers Ari Weinstein and Conrad Kramer, the creators of Workflow, which became Apple's Shortcuts. It previewed the Mac AI assistant Sky in May 2025. OpenAI acquired the company on Oct 23, 2025 (terms undisclosed) to bring Sky's macOS integration into ChatGPT. Weinstein now leads OpenAI's frontier interfaces team, which shipped Skydive about 14 months later. OpenAI's launch post itself does not mention Sky; the lineage comes from press and from the acquisition announcement's stated intent.

### Cited Findings
- **Oct 23, 2025**: OpenAI announces it has acquired Software Applications Incorporated, maker of Sky, "a natural-language interface for the Mac" that can read what is on screen and act in apps. The whole team joins OpenAI, and OpenAI will "bring Sky's macOS integration and product craft into ChatGPT" [P]. — [OpenAI: acquires Software Applications Incorporated](https://openai.com/index/openai-acquires-software-applications-incorporated/)
- Quotes: Nick Turley (VP and Head of ChatGPT): "We're building a future where ChatGPT doesn't just respond to your prompts, it helps you get things done." Ari Weinstein (co-founder and CEO): "…we built Sky, an AI experience that floats over your desktop to help you think and create." [P] — [OpenAI acquisition post](https://openai.com/index/openai-acquires-software-applications-incorporated/)
- Deal led by Nick Turley and Fidji Simo and approved by the board's independent Transaction and Audit Committees. An investment fund associated with **Sam Altman held a passive investment** in the company. **No price disclosed** [P]. — [OpenAI acquisition post](https://openai.com/index/openai-acquires-software-applications-incorporated/)
- The company was founded in 2023 and had raised about **$6.5M in seed funding** from investors including Sam Altman, Dylan Field (Figma) and Context Ventures [3P]. — [TechCrunch 2025-10-23](https://techcrunch.com/2025/10/23/openai-buys-sky-an-ai-interface-for-mac/); [Dealroom](https://app.dealroom.co/news/feed/openai-acquires-software-applications-for-6-5m)
- Weinstein and Kramer co-created **Workflow**, which Apple acquired in 2017 and turned into **Shortcuts**. They left Apple in 2023 [3P]. — [9to5Mac 2025-05-28](https://9to5mac.com/2025/05/28/shortcuts-creators-debut-sky-a-new-mac-app-for-ai-assistance/); [MacRumors](https://macrumors.com/2026/12/14/openai-skydive-real-time-mac-control)
- **Sky preview, May 28, 2025**: Federico Viticci of MacStories published an exclusive preview. Sky could act and answer questions about any window or app on the Mac, and worked with Claude and GPT-4.1 models. Viticci said it would "fundamentally change" his macOS workflow. Sky was never released publicly; it was still in beta at acquisition [3P]. — [MacStories Sky preview](https://www.macstories.net/stories/sky-for-mac-preview/); [9to5Mac](https://9to5mac.com/2025/05/28/shortcuts-creators-debut-sky-a-new-mac-app-for-ai-assistance/); [Daring Fireball 2025-10-28](https://daringfireball.net/linked/2025/10/28/openai-acquires-sky)
- MacRumors and BetaNews explicitly frame Skydive as following or built on the Sky acquisition [3P]. — [MacRumors](https://macrumors.com/2026/12/14/openai-skydive-real-time-mac-control); [BetaNews](https://betanews.com/article/openai-skydive-chatgpt-mac-voice-control/) (403 on fetch; only the search snippet was seen)
- Weinstein leads OpenAI's "frontier interfaces" team and is a Skydive spokesperson [3P]. — [TechCrunch](https://techcrunch.com/2026/12/14/openais-skydive-offers-high-speed-voice-controlled-computer-use/); [CryptoBriefing](https://cryptobriefing.com/openai-skydive-ari-weinstein-computer-interface/)
- **The launch post "Meet Skydive" does not mention Sky** [P]. — [Meet Skydive](https://openai.com/index/meet-skydive/)

### Inferences
- The name "Skydive" is likely a nod to "Sky". No official explanation of the name was found.
- Conrad Kramer's role at OpenAI and on Skydive is not documented in the sources reviewed.

### Gaps
- Acquisition price is unknown (not disclosed).
- No official statement on Kramer's current role or on the origin of the name.

## 3. Who can use it, and how is usage metered and priced?

### Takeaway
At launch, Skydive is available to ChatGPT **Pro (Pro 100 / 200 / 500) outside the EEA, UK and Switzerland** and to **Business Premium seats worldwide**. It requires **macOS 26+**. It draws on the **shared ChatGPT Work + Codex allowance**, including time spent listening in the background, and switches to per-second credits once the allowance is used up. There is no separate Skydive price. A holiday promo gives Plus and Business Standard users up to 60 minutes per week until Jan 2, 2027.

### Cited Findings
**Plans and seats**
- Rollout: "all Pro users outside the EEA, UK, and Switzerland, and all Business Premium users globally" [P]. — [Meet Skydive](https://openai.com/index/meet-skydive/)
- Help Center: Pro 100, Pro 200, Pro 500, or a ChatGPT Business **Premium** seat. Standard Business seats can request a Premium seat. Business Premium can be used in the EEA, UK and Switzerland [P]. — [Help 20001745](https://help.openai.com/en/articles/20001745); [learn.chatgpt.com](https://learn.chatgpt.com/de-DE/docs/features/skydive)
- Not available for Free, Go or Plus (outside the promo) [3P]. — [MacRumors](https://macrumors.com/2026/12/14/openai-skydive-real-time-mac-control)
- **Enterprise/Edu**: not mentioned on any official Skydive page. That ChatGPT Enterprise access and EU Pro availability will "follow later" appears only in [WIKI]. — [aiwiki](https://aiwiki.ai/wiki/skydive/raw)

**Holiday promotion** [P]
- Up to **60 min per week free at Default speed**, rolling out gradually to Plus users outside the excluded regions and to Standard Business seats. It ends **Jan 2, 2027, 10:00 PT** unless the user upgrades. — [Help 20001745](https://help.openai.com/en/articles/20001745)
- The hour resets every 7 days from first use [WIKI]. — [aiwiki](https://aiwiki.ai/wiki/skydive/raw)

**Platform requirements**
- **macOS 26 or later** [P]. — [Help 20001745](https://help.openai.com/en/articles/20001745); [learn.chatgpt.com](https://learn.chatgpt.com/de-DE/docs/features/skydive). The ChatGPT desktop app itself requires macOS 14+ [WIKI].
- **Apple Silicon**: no official statement either way. One guide claims "Apple silicon" but admits no OpenAI page says so, and a geekblog table claims "macOS 15+, Apple silicon, 8GB". That conflicts with the official macOS 26 requirement, so treat it as unreliable [3P]. — [geekblog](https://geekblog.net/tech-news/chatgpt-skydive-mac-price-limits-requirements/)
- Permissions on Mac: Screen Recording, Accessibility (or Device Control and Data Access); microphone optional [P]. — [Help 20001745](https://help.openai.com/en/articles/20001745)
- Access: Skydive button at the bottom of the sidebar, or default shortcut **Control+Space** (Mac, changeable). If it doesn't appear, switch to an eligible account, update and restart [P]. — [Help 20001745](https://help.openai.com/en/articles/20001745)
- **Windows: conflicting statements.** The launch post body says Windows is coming "soon", but an update on the same page dated **Dec 18, 2026** says it is now available in the Windows app. The Help Center article is now titled "Using Skydive on Mac and Windows" [P]. Windows requirement: Windows 10 2004 (build 19041)+ / Windows 11 [P, learn.chatgpt.com]. Older press (MacRumors, iGeeksBlog) says Mac only or Windows "planned" [3P]. — [Meet Skydive](https://openai.com/index/meet-skydive/); [Help 20001745](https://help.openai.com/en/articles/20001745); [learn.chatgpt.com](https://learn.chatgpt.com/de-DE/docs/features/skydive); [iGeeksBlog](https://www.igeeksblog.com/openai-skydive-chatgpt-mac/)

**Usage metering** [P unless noted]
- Skydive **shares the included usage with ChatGPT Work and Codex**. Time spent listening in the background counts even when the user is silent. — [Help 20001745](https://help.openai.com/en/articles/20001745); [learn.chatgpt.com](https://learn.chatgpt.com/de-DE/docs/features/skydive) ("Die Zeit, in der Skydive im Hintergrund zuhört, zählt zu deiner Nutzung, auch wenn du nichts sagst.")
- Estimated weekly hours if the full allowance goes to Skydive: **Pro 100: 5 h; Pro 200: 10 h; Pro 500: 25 h (Default) / 2.7 h (Fastest); Business Premium: 5 h**. — [Meet Skydive](https://openai.com/index/meet-skydive/); confirmed by [MacRumors](https://macrumors.com/2026/12/14/openai-skydive-real-time-mac-control) and [TechCrunch](https://techcrunch.com/2026/12/14/openais-skydive-offers-high-speed-voice-controlled-computer-use/)
- Usage is checked about once a minute, with notices as limits approach. At **50% of the 5-hour or weekly allowance** Skydive pauses and asks whether to continue. — [Help 20001745](https://help.openai.com/en/articles/20001745)
- After the included allowance: paid **credits billed per second**. Default costs **50 credits per minute** (250 per 5 min). Fastest costs **2,500 credits per 5 min** and is Pro 500 only. Business owners can set monthly limits on automatic credit purchases. Business Premium members need permission to use workspace credits [WIKI]. — [Help 20001745](https://help.openai.com/en/articles/20001745); [aiwiki](https://aiwiki.ai/wiki/skydive/raw)
- Speed settings: Model speed is Default or Fastest (Pro 500). Action speed is Deliberate, Balanced (default) or Fast, independent of model speed. — [Help 20001745](https://help.openai.com/en/articles/20001745)
- No dollar price per credit was found in the sources reviewed (gap).

**Pricing context (no separate Skydive price)**
- Pro 100 costs $100/mo, Pro 200 $200/mo, Pro 500 $500/mo [P/3P via search]. — [OpenAI Help: About ChatGPT Pro tiers](https://help-lb.openai.com/en/articles/9793128-what-is-chatgpt-pro)
- A Business Premium seat costs **$100/user/mo billed annually or $125 billed monthly**; Standard is $20/$25. Premium seats were introduced Aug 24, 2026, and Work+Codex allowances were raised for Pro and Business Premium on Oct 29, 2026 [P]. — [ChatGPT Business release notes](https://help.openai.com/en/articles/11391654-chatgpt-business-release-notes); [OpenAI: Premium seats](https://openai.com/index/premium-seats-chatgpt-business)
- The Business release notes contain **no Skydive entry** as of the fetch [P]. — [Business release notes](https://help.openai.com/en/articles/11391654-chatgpt-business-release-notes)

### Inferences
- The effective entry price for Skydive is $100/mo (Pro 100, or a Business Premium seat billed annually) for about 5 h/week, and only if nothing else (Work, Codex) uses the shared allowance.
- EEA/UK/CH users can get Skydive today only through a Business Premium seat. This is relevant for a German audience.

### Gaps
- No official statement on Apple Silicon vs. Intel.
- No Enterprise/Edu availability or date in primary sources.
- Dollar price per credit not found.

## 4. Roadmap, reception and caveats

### Takeaway
Official roadmap statements are vague: bring Skydive to Pro users in the EEA/UK/CH and to Windows (the latter apparently done on Dec 18), and "continue refining and improving the product over time". Early reception is strongly positive on speed but raises security concerns (acoustic injection, actions in logged-in sessions).

### Cited Findings
- "Working to bring it to Pro users" in the EEA, UK and Switzerland; Windows "soon"; "continue refining and improving the product over time". Users "will also be able to" customize mouse speed [P]. — [Meet Skydive](https://openai.com/index/meet-skydive/)
- Enterprise access and EU Pro availability later, with no dates [WIKI only]. — [aiwiki](https://aiwiki.ai/wiki/skydive/raw)
- Launch limits per Viticci: no pinch-to-zoom, no operation while the Mac is locked. Viticci called the demo "the single most impressive AI computer use demo I've ever seen" [WIKI only; MacStories article not located]. — [aiwiki](https://aiwiki.ai/wiki/skydive/raw)
- Axios (Dec 15): the author wrote a whole column with Skydive without touching keyboard or mouse [3P]. Every tested a prerelease from Dec 8 [3P]. Gruber says it is impressive but not "even close" to voice-first computing [3P]. — [Axios](https://www.axios.com/2026/12/15/openai-skydive-review-future-computing); [Every](https://every.to/vibe-check/vibe-check-open-ai-skydive); [Daring Fireball](https://daringfireball.net/2026/12/skydemo)
- Security: on Dec 17, a researcher (Yuhang Yao, "Acoustic Cascade") reportedly made Skydive open a webpage in 2.6 s via a recorded voice command played over a call. On Dec 19, Axios reported Skydive acting inside logged-in sessions (Amazon, NYT, Bank of America) [WIKI; not verified against originals]. — [aiwiki](https://aiwiki.ai/wiki/skydive/raw)
- System-card figures (about 400 h of red teaming with 18 testers; 4,598 candidate jailbreak attacks) [WIKI]. — [aiwiki](https://aiwiki.ai/wiki/skydive/raw)
- The aiwiki page shows date inconsistencies: it is marked updated Dec 21 but cites sources accessed Dec 22, 2026. Treat its unique claims with caution. — [aiwiki](https://aiwiki.ai/wiki/skydive/raw)

### Inferences
- Windows availability is official per OpenAI's Dec 18 update. Any German report should say "Mac (seit 14.12.) und Windows (seit 18.12.)" while noting that the launch was Mac-first and that much press coverage still says "Mac only".

### Gaps
- The MacStories Skydive article itself, the TechRadar/XDA reviews and the system-card appendix were not fetched directly.
- No official timeline for the EEA/UK/CH Pro rollout or for Enterprise.
