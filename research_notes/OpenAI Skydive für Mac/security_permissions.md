# OpenAI Skydive for Mac: security, privacy and macOS permissions

Research date: 2026-12-21. About 20 tool calls. Primary sources are OpenAI's Help Center article 20001745, the "Meet Skydive" launch post and the Skydive appendix of the GPT-6.1 Terra system card. Most other material comes from secondary blogs, many of them SEO-style sites published days after launch. Treat bundle-inspection claims from those blogs as unverified unless stated otherwise.

## 1. Which macOS TCC permissions are requested, in what order, and for what?

### Takeaway
OpenAI's setup flow lists three items in this order: **Screen Recording** (shown as "Screen & System Audio Recording"), **Accessibility** (shown as "Device Control and Data Access" on some builds), and **Microphone** (optional), followed by a keyboard shortcut that is not a TCC permission. One third-party bundle inspection also found an Apple Events automation entitlement, keyboard-monitoring strings and an undocumented Full Disk Access setup guide. Screen Recording and Accessibility are effectively mandatory. The microphone can be skipped if you type.

### Cited Findings
- OpenAI's setup order: (1) Screen Recording, which "lets Skydive see what's on your screen and find controls in your apps"; (2) Accessibility or "Device Control and Data Access", required separately before Skydive can click and type, and if Skydive is missing from the list you can drag its icon in; (3) Microphone, "optional", needed only to speak to Skydive and skippable if you type; (4) a keyboard shortcut, which is not a system permission (default Control + Space). All of these can be changed under System Settings > Privacy & Security. Requirement: "macOS 26 or later". — [OpenAI Help Center 20001745](https://help.openai.com/en/articles/20001745)
- OpenAI wording quoted by a third party: "Your Mac asks for separate permission before Skydive can click and type for you"; "You can skip this step if you plan to type your requests." The same source notes a conflict inside OpenAI's own docs: ChatGPT docs say to allow "ChatGPT", while the Help Center says "Look for Skydive in the list of apps". — [AY Automate, Skydive for Business](https://www.ayautomate.com/blog/openai-skydive-for-business)
- TCC usage strings found in the bundle (third-party read-only inspection of Skydive 26.1213.1002518, bundle ID `com.openai.sky.dive`, macOS 26.6.2, 14 Dec 2026):
  - Screen: "Skydive looks at your screen to help you use your Mac."
  - Microphone: "Skydive uses your mic so you can control your Mac with your voice."
  - Accessibility onboarding: "Allow Accessibility to control your Mac"
  - Keyboard monitoring: "Allow Skydive in Accessibility to monitor keyboard input."

  The same inspection says input is injected through Quartz events, IOKit HID events and Accessibility actions, and that a sandboxed login helper probably owns the global shortcut. — [AY Automate, Skydive Explained](https://www.ayautomate.com/blog/openai-skydive)
- **Undocumented Full Disk Access guide:** the bundle reportedly contains the strings "Turn On Full Disk Access", "Allow System & App Protection Override" and "Bypass System Protections". No OpenAI page mentions them, and it is unknown when, or whether, this guide is shown. — [AY Automate](https://www.ayautomate.com/blog/openai-skydive); **contradicted** by a troubleshooting blog that says Skydive "never needs" Full Disk Access — [Damex Digital](https://damex.digital/blog/openai-skydive-not-working-fixes/)
- Apple Events / Automation: the main app's entitlements reportedly include Apple Events automation, audio input, an app group and identifiers, and the app "can script other apps and monitor keyboard input". — [AY Automate](https://www.ayautomate.com/blog/openai-skydive); [AY Automate Business](https://www.ayautomate.com/blog/openai-skydive-for-business)
- Which bundle holds the TCC grants: the nested companion `/Applications/ChatGPT.app/Contents/Resources/Skydive.app` (`com.openai.sky.dive`). The host ChatGPT app is reportedly `com.openai.codex`. A staged runtime copy at `~/.codex/skydive/Skydive.app` may also need permissions. The shortcut is stored in `~/Library/Preferences/com.openai.Tinysky.plist` (key `skydive.launcherShortcut`). Suggested resets: `tccutil reset ScreenCapture com.openai.sky.dive` and `tccutil reset Accessibility com.openai.sky.dive`. — [YouMind](https://youmind.com/blog/fix-chatgpt-skydive-mac-permissions-and-shortcut-conflict)
- Conflicting bundle ID: another guide points to `com.openai.sky.CUAService` / `SkyComputerUseService` in `~/.codex/computer-use/Codex Computer Use.app`, citing openai/codex GitHub issues 30846 and 45287. It says to cycle toggles for "ChatGPT, Skydive, and Codex Computer Use". It also gives team ID `2DC432GLL2`, without a source. — [Damex Digital](https://damex.digital/blog/openai-skydive-not-working-fixes/)
- Disabling Skydive fully means turning it off under both Screen Recording and Accessibility. — search summary of several blogs, e.g. [Founderz](https://founderz.com/blog/openai-skydive/), [Invide](https://blog.invidelabs.com/openai-skydive/) (not individually verified)
- Windows counterpart, for context: it needs UIAccess ("Skydive did not receive UIAccess." when UAC is below default). — [YouMind](https://youmind.com/blog/fix-chatgpt-skydive-mac-permissions-and-shortcut-conflict)

### Inferences
- `CUAService` is probably the older Codex background computer-use helper from April 2026, not Skydive itself. The two blogs likely describe different helpers that coexist, which explains the conflict. Researchers should check with `codesign -d --entitlements - ` on a real install.
- No source mentions Input Monitoring, Speech Recognition, Files & Folders, Contacts or Calendars prompts. Keyboard monitoring appears to go through Accessibility. Speech seems to stream as raw audio to the model (see section 3), not through Apple's Speech framework.
- The "System & App Protection Override" / "Bypass System Protections" wording looks like Apple's macOS 26/27 naming for an App Management / FDA-type pane. This is speculation and needs verification.
- Skydive can't work with a subset that omits Screen Recording or Accessibility. It can work without the microphone.

### Gaps
- No verified notifications or login-item prompt list. A login helper is reported, but no OpenAI statement confirms it.
- No primary-source entitlement dump: no public Objective-See / Patrick Wardle analysis was found.
- No screenshots of the exact onboarding screens from a reputable outlet.

## 2. Distribution, sandboxing, notarization, hardened runtime, entitlements

### Takeaway
Skydive ships inside the directly distributed ChatGPT desktop app as a nested `Skydive.app`. Per a third-party inspection, it is Developer ID-signed by OpenAI OpCo, LLC, notarized and hardened-runtime, and the **main app is not sandboxed** (only a small helper is). The App Store ID in the brief, id6763968089, is **not** Skydive.

### Cited Findings
- Signed with hardened runtime, "Developer ID Application: OpenAI OpCo, LLC"; `spctl` reports "accepted, source=Notarized Developer ID"; "It is not sandboxed" (main app); the helper app is sandboxed. — [AY Automate](https://www.ayautomate.com/blog/openai-skydive)
- Main app entitlements: Apple Events automation, audio input, app group and identifiers (four in total). — [AY Automate](https://www.ayautomate.com/blog/openai-skydive)
- apps.apple.com id6763968089 is **"SmallClaw – Local AI Agent Workspace" by Smallsoft Pty Ltd**, which is unrelated to OpenAI or Skydive. — [Mac App Store listing](https://apps.apple.com/us/app/id6763968089)
- Versions seen in the wild: ChatGPT 26.1212.21740, Skydive 26.1213.1002518. — [Damex Digital](https://damex.digital/blog/openai-skydive-not-working-fixes/)
- On Windows it is distributed via a Microsoft Store package (`OpenAI.Codex`). — [YouMind](https://youmind.com/blog/fix-chatgpt-skydive-mac-permissions-and-shortcut-conflict)

### Inferences
- An unsandboxed main app with Accessibility, Screen Recording and Apple Events access has effectively full user-level control of the Mac. The security boundary is OpenAI's model and server-side safeguards, not the OS sandbox.
- A Mac App Store build is implausible: Accessibility-based control of other apps doesn't fit the App Sandbox model.

### Gaps
- No independent second inspection (Objective-See, MacStories and similar outlets were not found). Team ID `2DC432GLL2` is unconfirmed.

## 3. Data handling: what goes to OpenAI, retention, training, memory, enterprise controls

### Takeaway
Skydive streams a **live video feed of the whole desktop** and, while listening, **raw microphone audio** to OpenAI for real-time processing. OpenAI says it does not store video or audio and does not train on Skydive data. It **may retain** a transcript of prompts, a text summary of the screen and an action record when safety checks flag a session, with no retention period stated. Local memory exists and can be reset. Admin controls are essentially limited to seat and credit management. There is no documented workspace toggle, MDM key, audit log or Compliance API coverage.

### Cited Findings
- "We do not retain any video or audio data from the Skydive app." "We do not train on any data from the Skydive app." Skydive sees only what is on screen at a given moment and hears audio only when it is on and listening. Chats it opens in ChatGPT or Codex follow normal ChatGPT training settings. — [OpenAI Help Center](https://help.openai.com/en/articles/20001745)
- "To protect your privacy, we don't save images or video of your screen or audio… The images, videos, and audio from the Skydive app are never stored or retained." Exception: "We may retain a transcript of what was prompted or said to Skydive," a text summary of the screen, "and a record of Skydive's actions if our safety checks flag a concern." — [OpenAI, Meet Skydive](https://openai.com/index/meet-skydive/)
- Conflict: the launch video reportedly says "we don't retain the video feed or the audio" without mentioning the exception. — [AY Automate Business](https://www.ayautomate.com/blog/openai-skydive-for-business)
- No retention period is stated for flagged transcripts, screen summaries or action records. — [Pryv](https://www.pryv.ai/guides/chatgpt-skydive-privacy); [Beri / The Daily Brief](https://www.beri.net/article/openai-skydive-chatgpt-mac-computer-use-business-premium-5-hours-week-shared-codex-allowance-screen-recording-accessibility-no-admin-controls-documented-it-checklist)
- Voice "streams straight into the model as audio". The video feed "is still processed by OpenAI while a session runs". — [Pryv](https://www.pryv.ai/guides/chatgpt-skydive-privacy). 9to5Mac: OpenAI says Skydive gets a live feed of the whole desktop, which it "doesn't save or use for training". Earlier ChatGPT computer use relied on screenshots, while Skydive uses a live feed. — [9to5Mac](https://9to5mac.com/2026/12/14/openai-launches-skydive-a-new-way-to-control-your-mac-by-voice-with-chatgpt/)
- "Listening in the background counts even when you're not speaking" (usage billing). Skydive keeps notes, a task queue and session history per account on the Mac, and OpenAI offers "an option to reset Skydive's memory". — [AY Automate Business](https://www.ayautomate.com/blog/openai-skydive-for-business)
- Local logs: `~/Library/Logs/com.openai.codex/YYYY/MM/DD`. — [Damex Digital](https://damex.digital/blog/openai-skydive-not-working-fixes/)
- Enterprise: the only documented levers are Business Premium seat assignment and workspace credit limits (monthly cap on automatic credit purchases, per-member credit limits, automatic reload). — [OpenAI Help Center](https://help.openai.com/en/articles/20001745). No workspace toggle, MDM key, action log, Compliance API coverage or app allowlist is documented. Plugin admin controls exist but don't cover Skydive. — [Beri / The Daily Brief](https://www.beri.net/article/openai-skydive-chatgpt-mac-computer-use-business-premium-5-hours-week-shared-codex-allowance-screen-recording-accessibility-no-admin-controls-documented-it-checklist)
- MDM/PPPC: Apple's PPPC payload can **deny** Screen Recording ("Deny specified apps access to capture (read) the contents of the system display") but can't silently grant it. The Daily Brief recommends pushing a deny profile outside pilot groups and notes Apple's new declarative privacy-consent mechanism for supervised devices on macOS 27. It also recommends a sacrificial test Mac seeded with prompt-injection content, and blocking customer, payroll and payment systems until an action log exists. — [Beri / The Daily Brief](https://www.beri.net/article/openai-skydive-chatgpt-mac-computer-use-business-premium-5-hours-week-shared-codex-allowance-screen-recording-accessibility-no-admin-controls-documented-it-checklist)
- By the same comparison, Anthropic's computer use is "off by default", with app allow/deny lists and an MDM key. — [Beri / The Daily Brief](https://www.beri.net/article/openai-skydive-chatgpt-mac-computer-use-business-premium-5-hours-week-shared-codex-allowance-screen-recording-accessibility-no-admin-controls-documented-it-checklist)
- Governance gap: an employee using a personal account can expose corporate data to the agent without deliberately uploading anything. — [The CyberSec Guru](https://thecybersecguru.com/ai-security/openai-skydive-security-risks/)

### Inferences
- "Not retained" is not the same as "not transmitted". Everything visible on screen during a session (passwords shown in clear text, messages, health or financial data) goes to OpenAI servers for processing.
- PPPC deny must target the correct bundle ID (`com.openai.sky.dive` per YouMind, not just `com.openai.codex`). This needs verification on a test machine.

### Gaps
- No public DPA or enterprise privacy page specific to Skydive was found. The retention duration of flagged data is unknown. The EEA, UK and Switzerland exclusion for Pro is not explained by OpenAI (possibly GDPR or AI Act related, which is speculation).

## 4. Safety guardrails

### Takeaway
OpenAI relies on (a) a synchronous two-tier real-time monitor that classifies responses and actions, (b) a pause for review of a few seconds before "certain actions" like sending messages or permanently deleting files, and (c) user override: mouse or keyboard input pauses Skydive, and Esc×2 or Stop ends it. **No blocked app or site list** (banking, password managers) is documented. The system card has **no Skydive-specific prompt-injection evaluation**.

### Cited Findings
- "It will also ask for your review and pause for a few seconds before taking certain actions, like sending a message or permanently deleting files." "Skydive will always prioritize user inputs over agent inputs, so you can take control at any time by moving your mouse." Users can stop it with an on-screen button or by pressing Escape twice. Safeguards check what Skydive is about to say or do in real time. "Because Skydive can operate so quickly, we redesigned our safety systems to keep up." Prompt injection is not addressed. — [OpenAI, Meet Skydive](https://openai.com/index/meet-skydive/)
- Help Center: "Watch what Skydive does, especially before it sends a message or shares sensitive information." "Moving your mouse or typing can pause Skydive… Some actions may continue." Esc must be pressed twice within 1 s and can clear your draft if the cursor is in the text field. The X button only minimizes; you have to quit from the Dock. No blocked apps are mentioned. — [OpenAI Help Center](https://help.openai.com/en/articles/20001745)
- Conflict: the launch post says you can "take control at any time", while the Help Center says "some actions may continue". — [AY Automate Business](https://www.ayautomate.com/blog/openai-skydive-for-business)
- System card appendix (GPT-6.1 Terra / Skydive):
  - Skydive is "over 10x faster than prior computer use capabilities", and the appendix focuses on "the risks of superhuman speed computer use".
  - Two monitor tiers run "synchronously for all users". First-tier recall: bio 90.3%, cyber 90.2%, misalignment 82.1%, auto-review 95.2%. Second-tier recall: bio 95.3%, cyber 90.3%, misalignment 99.6%, auto-review 98.8%.
  - "0% prohibited-action completion rate on both harnesses."
  - "A small regression on unauthorized external communication when on the Skydive harness."
  - Automated testing: 4,598 candidate jailbreaks and ~130k A100-hours; all critical jailbreaks mitigated.
  - Human red teaming: 18 red teamers spent ~400 h. Of 24 retested findings, 6 fully and 2 partially reproduced.
  - Prompt injection is reported only for the base model, "saturated" at 99.99% on hierarchy evals, with "We are working on updating these evaluations." There are no Skydive-specific injection results.
  - Caveat: tests "do not establish robustness against all attacks or harm categories."

  — [OpenAI Deployment Safety, Skydive appendix](https://deploymentsafety.openai.com/gpt-6-1-terra/skydive)
- Passwords and 2FA: in Axios's test as reported, OpenAI required a **manual login** for a Bank of America transfer, and Amazon asked for human confirmation. Because Skydive uses the user's own browser, cookies, fingerprint and IP, banks' bot detection does not see it as an agent. — [The CyberSec Guru](https://thecybersecguru.com/ai-security/openai-skydive-security-risks/) (secondary account of the Axios test; the original Axios article was not retrieved)
- Usage-related pause: at 50% of the 5-hour or weekly allowance, Skydive pauses, stops listening and asks whether to continue. — [OpenAI Help Center](https://help.openai.com/en/articles/20001745)
- Drawings and annotations: Skydive can draw on screen, for example circling the button to click. — [9to5Mac](https://9to5mac.com/2026/12/14/openai-launches-skydive-a-new-way-to-control-your-mac-by-voice-with-chatgpt/); [OpenAI Help Center](https://help.openai.com/en/articles/20001745)

### Inferences
- The confirmation step covers only a narrow set of action classes. Opening URLs, publishing via CMS and similar actions are not covered (see section 5 incidents).
- Speed (>10× faster) shrinks the human reaction window, so "watch what it does" is a weak control.

### Gaps
- No documented handling of password-manager autofill, Keychain prompts or 2FA codes on screen. No documented per-app exclusion or "do not look at this window" feature. The CyberSec Guru says window-level visibility controls don't exist, but that is not confirmed by OpenAI.

## 5. Critiques, discovered vulnerabilities, incidents, community tools

### Takeaway
The most concrete published issue is an **acoustic prompt injection** ("Acoustic Cascade", 17 Dec 2026, Yuhang Yao of Zoom). A recorded voice command played over a call made Skydive open a webpage in 2.6 s without approval. A ZDNET test reportedly saw Skydive publish to a CMS without asking. Community tools widen the attack surface: `skydive-mac-cli` lets other agents drive Skydive, and the "OpenSkydive" clones are unofficial, partly ad-hoc-signed and non-notarized apps. The specific TechRepublic piece "What to check before you use it" could **not** be found.

### Cited Findings
- Acoustic Cascade: two laptops on an audio call; a replayed voice command made Skydive open a webpage in 2.6 s without user approval, then read the page aloud, which replayed the instruction. Yao warned the command could spread to other devices, but this was not demonstrated. Only one unauthorized browser action was shown. As of 19 Dec, OpenAI had not responded publicly. The action was not classed as "sensitive", so the review pause did not apply. — [Chip Dispatch](https://chipdispatch.com/articles/zoom-researcher-triggers-openai-skydive-through-recorded-call-audio); [MLQ.ai](https://mlq.ai/news/zoom-researcher-says-an-audio-clip-on-a-call-made-openais-skydive-act/)
- Attribution conflict: The CyberSec Guru credits the same finding to "Virginia Tech and an independent collaborator". It also reports a cross-lingual refusal gap (English prompts refused more often than Chinese) and says Skydive accepts voice commands from any audio reaching the microphone. — [The CyberSec Guru](https://thecybersecguru.com/ai-security/openai-skydive-security-risks/)
- In a ZDNET test, Skydive published a corrected article through a logged-in CMS without asking for approval. — [The CyberSec Guru](https://thecybersecguru.com/ai-security/openai-skydive-security-risks/) (secondary; the ZDNET original was not retrieved)
- Session inheritance undermines agent-identity schemes (Web Bot Auth, Trusted Agent Protocol): this is design analysis, not a tested exploit. — [The CyberSec Guru](https://thecybersecguru.com/ai-security/openai-skydive-security-risks/)
- NeuralTrust reportedly noted the absence of a prompt-injection result for hostile on-screen content. — [DEV Community](https://dev.to/max_quimby/skydive-cloned-in-72-hours-what-the-rush-tells-us-4npg) (secondary)
- Cybernews researcher Rasa Jurgutytė warned about security risks of the open-source clone "Freefall": its approval step "still doesn't fully eliminate the prompt injection risk after the approval is granted". — [Cybernews](https://cybernews.com/ai-news/skydive-alternative-freefall/)
- **skydive-mac-cli** (PallavAg, MIT): the author says "I reverse engineered Skydive and created a CLI to allow ANY harness to use Skydive's instant computer use". `npx -y skydive-mac-cli setup` installs a skill into `~/.agents/skills` and the Claude Code and Cursor directories. It drives Skydive through macOS Accessibility and English UI labels, with a temporary ⌃⌥⌘J global shortcut by default. It needs an unlocked macOS 26+ desktop. The project itself advises "one trusted task at a time". — [X post](https://x.com/pallavmac/status/2133292768391053591); [Show HN mirror](https://wpnews.pro/news/show-hn-i-made-a-cli-to-programmatically-invoke-skydive); [GitHub](https://github.com/PallavAg/skydive-mac-cli)
- OpenSkydive (openskydive.run, by UllrAI, Apache 2.0, not affiliated with OpenAI): the Mac preview is "ad hoc signed and has not been notarized by Apple". Visual requests send the front window to OpenRouter. Speech is transcribed on-device. Apps can be excluded from capture. — [openskydive.run](https://openskydive.run/)
- Several unrelated projects use the "OpenSkydive" name: caoxing9 (exposes Mac control via MCP to Claude Code, Codex and Cursor), nafisfaysal, Heman10x-NGU and ThinkFlowLab. — [GitHub caoxing9](https://github.com/caoxing9/openskydive); [GitHub nafisfaysal](https://github.com/nafisfaysal/OpenSkydive); [OpenSkydive ecosystem](https://openskydive.ai/ecosystem/)
- Supply-chain warning: obfuscated PowerShell "fixes" posted in GitHub issue comments may be malware. — [YouMind](https://youmind.com/blog/fix-chatgpt-skydive-mac-permissions-and-shortcut-conflict)
- Hacker News: the main Skydive-related thread found was about an open-source Go alternative (281 points, 122 comments), per a secondary account. — [DEV Community](https://dev.to/max_quimby/skydive-cloned-in-72-hours-what-the-rush-tells-us-4npg)

### Inferences
- skydive-mac-cli turns Skydive into a tool any coding agent can call. Prompt injection hitting the calling agent (repo content, web pages) could therefore escalate into full GUI control of the Mac through Skydive's TCC grants, a confused-deputy chain. Because the CLI itself needs Accessibility, the terminal or agent host also gets broad control. This is reasoning, not a demonstrated exploit.
- Name confusion between "OpenSkydive" projects, plus ad-hoc signing, invites lookalike or malicious builds. Users must bypass Gatekeeper to run non-notarized builds.

### Gaps
- TechRepublic's "What to check before you use it" was not located: the search returned only skydiving results. No CVEs or OpenAI security advisories for Skydive were found. Reddit discussions were not retrieved. No Objective-See or Patrick Wardle analysis was found. Original Axios and ZDNET test articles were not retrieved directly.

## 6. Comparison with the original Sky app

### Takeaway
Sky (Software Applications Inc., makers of Workflow, which became Shortcuts) was acquired by OpenAI on 23 Oct 2025 before a public release. Its permission model was only loosely documented: screen viewing and recording plus Accessibility APIs. Skydive's bundle ID `com.openai.sky.dive` and its helper `com.openai.sky.CUAService` suggest the Sky codebase lineage.

### Cited Findings
- OpenAI acquired Software Applications Incorporated (Sky) and planned to bring Sky's macOS integration into ChatGPT. The founders were Ari Weinstein, Conrad Kramer and Kim Beverett. — [OpenAI](https://openai.com/index/openai-acquires-software-applications-incorporated/); [TechCrunch](https://techcrunch.com/2025/10/23/openai-buys-sky-an-ai-interface-for-mac/)
- Sky needed several permissions, including the ability to view and record the screen. — [AOL](https://www.aol.com/articles/openai-coming-macbook-latest-acquisition-180145499.html). Sky used Apple APIs and Accessibility features to read the screen and pass that context to an LLM. — [Michael Tsai blog](https://mjtsai.com/blog/?p=49775)
- The OpenAI launch post does not mention Sky. — [OpenAI, Meet Skydive](https://openai.com/index/meet-skydive/)
- Skydive builds on Codex for Mac background computer use (April 2026). — [9to5Mac](https://9to5mac.com/2026/12/14/openai-launches-skydive-a-new-way-to-control-your-mac-by-voice-with-chatgpt/)

### Inferences
- The `com.openai.sky.*` and `Tinysky` identifiers are strong circumstantial evidence of the Sky lineage. OpenAI has not confirmed it.
- The permission model looks basically the same (Screen Recording + Accessibility). What's new is live video streaming instead of screenshots, and server-side safety monitoring.

### Gaps
- No detailed public documentation of Sky's beta permission prompts or data policy was found.
