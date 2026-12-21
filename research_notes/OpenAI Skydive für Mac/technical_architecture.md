# OpenAI Skydive für Mac – Technical Architecture (research notes, as of 2026-12-21)

Source-quality legend used below:
- **[OFFICIAL]**: OpenAI launch post, help center, system card.
- **[PRIMARY-CODE]**: source code I read directly (PallavAg/skydive-mac-cli Swift sources), or bug reports with concrete paths and versions.
- **[COMMUNITY-RE]**: community reverse engineering (static binary analysis, packet capture). Useful, but unverified by OpenAI. Parts of it are probably LLM-written.
- **[SECONDARY]**: journalists, blogs, aggregators.

---

## 1. Perception: how Skydive sees the screen (pixels/video vs. AX tree vs. app integrations)

### Takeaway
Skydive is mainly a **vision system**. It streams the desktop as **live video** (ScreenCaptureKit → hardware H.264/H.265 → WebRTC) to OpenAI's cloud, not discrete screenshots and not primarily the Accessibility tree. OpenAI confirms the video stream. Community reverse engineering says the client also contains an `AccessibilitySupport` module (AXUIElement focus, labels, scrollbars) as a secondary or structural aid. Nothing points to AppleScript or App Intents as a perception channel.

### Cited Findings
- OpenAI says Skydive gets a continuous "live video feed of the entire desktop," including while actions run, and that this replaces the older screenshot loop. The launch diagram reads: "The entire desktop streams in as live video, and your voice goes straight into the model as audio tokens." **[OFFICIAL]** — [OpenAI: Meet Skydive](https://openai.com/index/meet-skydive); diagram quote via [Latent Space AINews](https://latent.space/p/ainews-template-substack-style-6ccd999f58f86e89/)
- Help center: the **Screen Recording** permission is required "so Skydive can see the screen and find app controls." Skydive "sees only what is visible on screen at a given moment." **[OFFICIAL]** — [help.openai.com 20001745](https://help.openai.com/en/articles/20001745)
- The system card appendix says only that Skydive can "see" the screen. It does **not** mention video frames or accessibility-tree input. Evaluations used full screenshot trajectories in a sandboxed desktop. **[OFFICIAL]** — [GPT-6.1 Terra system card, Skydive appendix](https://deploymentsafety.openai.com/gpt-6-1-terra/skydive)
- Static binary analysis of `Skydive.app` 26.1214.1002552 found a `DesktopCapture` module (ScreenCaptureKit capture, `ScreenVideoEncoder`, `H264AnnexBSamples`). Frames are hardware-encoded with VideoToolbox into H.264 Annex-B (H.265 where supported) and injected into LiveKitWebRTC via `ExternalScreenEncoderFactory`, which avoids a second encode. Skydive's own UI is excluded from capture unless `skydive.includeSkydiveUI` is set. **[COMMUNITY-RE]** — [ramitbuilds/OpenSkydive docs/REVERSE_ENGINEERING.md](https://github.com/ramitbuilds/OpenSkydive) (raw: `docs/REVERSE_ENGINEERING.md`)
- **Multi-monitor:** per the same analysis, several displays are composited into one video stream: a large active display plus clickable thumbnails, with a red border on the display that holds the mouse. The model can "peek" at another monitor by clicking its thumbnail. A frame fence (`SkydiveFrameSubmissionFence`/`DisplayFrameFence`) keeps the model from acting on stale frames ("The pointer changed displays. Wait for a fresh picture"). **[COMMUNITY-RE]** — [ramitbuilds/OpenSkydive RE doc](https://github.com/ramitbuilds/OpenSkydive)
- The same analysis lists an `AccessibilitySupport` Swift module (13 classes) for "AXUIElement tree reading, focus observation, scroll/label inspection." It also lists `SecureInputFocus`, which detects Secure Keyboard Entry and password fields. **[COMMUNITY-RE]** — [ramitbuilds/OpenSkydive RE doc](https://github.com/ramitbuilds/OpenSkydive)
- Wire-protocol notes from client build 26.1213.1002518 describe the video as **send-only H.264, 90 kHz clock, packetization mode 1**. **[COMMUNITY-RE]** — [colonelpanic8/freefall docs/protocol.md](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md)
- One report says desktop images go out as "30 FPS continuous streaming." A blind test by Christian Sparks (Omnara team) put Skydive's **effective perception rate at about 3–5 FPS** in Fast mode and **image change to first click at about 500 ms** (measured 502 ms). **[SECONDARY]**, single source — [36kr](https://eu.36kr.com/en/p/4114212328785665)
- Multi-display behavior (OpenAI vs. community): OpenAI's FAQ material doesn't cover it. Only the RE doc describes the PiP compositing.
- Comparison table in the caoxing9/openskydive README: OpenAI Skydive targets "**pixels + AX**." This is the clone author's assessment, not evidence. **[SECONDARY]** — [caoxing9/openskydive](https://github.com/caoxing9/openskydive)
- The RE doc describes Skydive as "**Vision-First**" (picture-pixel coordinates), in contrast to AX-tree-first tools like `vercel-labs/agent-desktop`. **[COMMUNITY-RE]** — [ramitbuilds/OpenSkydive RE doc §6.1](https://github.com/ramitbuilds/OpenSkydive)
- Privacy: OpenAI told VentureBeat it does "not offer" a way to black out individual apps or windows before the video leaves the machine, per a news aggregation. **[SECONDARY]** — reported in search results citing VentureBeat; see [The Factum](https://thefactum.ai/articles/549ca067-d99d-4ba3-a633-80409727428b). I did not open the VentureBeat original.
- The RE doc lists a hard-coded **forbidden-target bundle-ID blocklist** (`ComputerUseAllowForbiddenTargets`): Keychain Access, Bitwarden, Dashlane, NordPass, Proton Pass. **[COMMUNITY-RE]** — [ramitbuilds/OpenSkydive RE doc §4.6](https://github.com/ramitbuilds/OpenSkydive)
- Optional **system audio**: `ScreenAudioMixer`, `skydive.sendSystemAudio` **[COMMUNITY-RE]** — [RE doc](https://github.com/ramitbuilds/OpenSkydive). Axios reported that audio played over a video call could make Skydive open a website. **[SECONDARY]** — [The Factum summary](https://thefactum.ai/articles/549ca067-d99d-4ba3-a633-80409727428b)

### Inferences
- Primary perception is pixels via video. The AX tree probably helps with focus, labels and secure-field detection, not as the main world model. That fits the official wording "see the screen and find app controls" under Screen Recording.
- The "click thumbnail to peek" design suggests the model's action space is defined in **picture coordinates of the composited stream**, not in AX element references.
- No source mentions AppleScript/Apple Events or App Intents as a perception path. An "Apple Events automation" entitlement was reported (see §5), but there is no evidence of what it's used for.

### Gaps
- Whether, and how much, AX-tree text is sent to the model alongside the video. The RE doc doesn't say whether AX data goes up the wire.
- The real frame rate and resolution of the stream. The 30 FPS figure is single-source, and the ~3–5 FPS figure measures perception, not capture.
- No official statement on multi-monitor behavior.

---

## 2. Actions: clicks, typing, overlay and annotation layer

### Takeaway
The model streams a compact, **line-oriented command DSL** over a WebRTC SCTP data channel. The local client executes each line as soon as it arrives. Input is synthesized mainly with **IOHIDPostEvent**, with **CGEvent** as fallback, and AX is used for focus. A **Metal-rendered click-through overlay** handles pointing, circling, labels and "ink" handwriting. A virtual agent cursor can act while the user's real pointer stays parked.

### Cited Findings
- Official: Skydive can "click, type and navigate apps," "draw overlays, annotate apps, and show on-screen text." It can point to controls, draw on the screen, or "use its own cursor." Mouse speed is adjustable (Deliberate/Balanced/Fast "action speed," which controls click and typing pace only, not model speed). **[OFFICIAL]** — [Meet Skydive](https://openai.com/index/meet-skydive); [help center](https://help.openai.com/en/articles/20001745)
- Official: the **Accessibility / "Device Control and Data Access"** permission is what lets Skydive click and type. **[OFFICIAL]** — [help center](https://help.openai.com/en/articles/20001745)
- Official safety UX: Skydive pauses a few seconds before sending messages or permanently deleting files. User input wins: moving the mouse takes control, and Esc pressed twice within 1 s stops it. **[OFFICIAL]** — [Meet Skydive](https://openai.com/index/meet-skydive); [help center](https://help.openai.com/en/articles/20001745)
- RE: action DSL primitives include `move X,Y [SPEED]` (absolute or `+dx,-dy`), `mouse_button_hold`/`mouse_button_release`, `left/right/middle`, `scrollDY,DX`, `text …` (literal UTF-8, about 0.25 ms inter-event delay), `hotkey`, `symbolic_hotkeys`, `release` (clears all held keys and buttons), and `wait TIMESTAMP` (for games and time-sensitive UI). **[COMMUNITY-RE]** — [ramitbuilds/OpenSkydive RE doc §4.5](https://github.com/ramitbuilds/OpenSkydive)
- RE: overlay DSL includes `circle`, `arc`, `line`, `polyline`, `platter`, `label … : TEXT`, raster "ink" (`bg move/down/up`, `text1`), and `clear`. Rendering uses click-through `DesktopCanvasWindows` with Metal (`SubmittedInk.metallib`, `BlossomSurface.metal`, the MIT-licensed "Inkwash" library). **[COMMUNITY-RE]** — [RE doc](https://github.com/ramitbuilds/OpenSkydive)
- Independent protocol notes: commands arrive as `computer.commands` batches (`batch_seq`, `updates`, only `op:"ready"` runs). Results return as `computer.command.results` (`command_id`, `status`, µs `timestamp`, `held_modifiers`). Other types are `computer.move`, `drag`, `scroll`, `hold`, `press`, `release`, `computer.text` (types into the focused app), `computer.ink` (tools `text1`, `pen`, `eraser`), `safety.started/finished`, `label.updated`, `hangup`, `confirm`, `confirm.cancel`. **[COMMUNITY-RE]**, partially corroborates the RE doc — [freefall protocol.md](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md)
- RE: input backends are `DesktopControl.IOHIDMouse` via **`IOHIDPostEvent`** (primary, works in games and custom surfaces) and **`CGEvent` pointer lock** as fallback. `AXUIElement` is used for focus and structure. A `ClickPacing` class exists. **[COMMUNITY-RE]** — [RE doc §4.6](https://github.com/ramitbuilds/OpenSkydive)
- RE: shared-control cursors (`SharedControlCursors`, `AgentCursorView`, `PointerPassthrough`) can keep the user's physical pointer parked while a virtual agent cursor acts. "System Cursor (Takeover)" moves the real pointer instead. **[COMMUNITY-RE]** — [RE doc](https://github.com/ramitbuilds/OpenSkydive)
- RE: a `PhysicalInputMonitor` with three quiet-period timers (`skydive.pointerQuietPeriodMilliseconds`, `clickQuietPeriodMilliseconds`, `keyboardQuietPeriodMilliseconds`) and double-Esc. On interruption it cancels the batch, releases held keys and sends `computer.input.nack`. `PeriodSubstitutionGuard` disables double-space-to-period while typing. **[COMMUNITY-RE]** — [RE doc](https://github.com/ramitbuilds/OpenSkydive)
- Skydive can navigate menus (e.g., Preview → Tools → Adjust Size), operate browsers, spreadsheets, email and video games, and point without clicking. **[SECONDARY]** — [flaviocopes.com/skydive](https://flaviocopes.com/skydive/)
- Fast mode reaches roughly **300 clicks/minute**, per @giffmana. **[SECONDARY]** — [Latent Space](https://latent.space/p/ainews-template-substack-style-6ccd999f58f86e89/); also [36kr](https://eu.36kr.com/en/p/4114212328785665)

### Inferences
- Streaming one command per line removes the "wait for the full JSON tool call, then act" latency of classic CUA loops. That is one plausible part of the speed claim.
- Using IOHIDPostEvent instead of plain CGEventPost explains why games work and fits the "Accessibility / Device Control" TCC requirement.

### Gaps
- Whether AX actions (`AXPress`, `AXSetValue`) are ever used to *execute* actions, or only to inspect. The RE doc describes AX as "structural fallback/inspection" without proof of AX-based execution.
- No evidence of Apple Events or AppleScript being used to act, despite the reported entitlement.

---

## 3. Models, local vs. cloud, data streamed to OpenAI

### Takeaway
Inference runs **entirely in OpenAI's cloud**. The Mac client captures, encodes and streams video and audio over WebRTC to `chatgpt.com/realtime/sd`, receives commands and executes them locally. Officially Skydive is "powered by GPT-6.1 Terra" (system card), described as a fast continuous-streaming variant. Some secondary sources name other models (Astra 6.3, Fable 5.2), which is likely confusion.

### Cited Findings
- System card appendix: "Skydive: a computer-use interface built into ChatGPT, **powered by [GPT-6.1] Terra**." It uses the same safeguard stack as GPT-6.1 Sol and GPT-6 Astra. **[OFFICIAL]** — [system card appendix](https://deploymentsafety.openai.com/gpt-6-1-terra/skydive)
- Launch post: Skydive is part of the GPT-6 family. Speed comparisons are against **GPT-6.1 Terra** on the Fast tier using the old computer use. The post does not name the exact serving model. **[OFFICIAL]** — [Meet Skydive](https://openai.com/index/meet-skydive)
- Livestream summary: Skydive runs on "a fast continuous-streaming model based on GPT-6.1 Terra." **[SECONDARY]** — [Latent Space](https://latent.space/p/ainews-template-substack-style-6ccd999f58f86e89/)
- **Conflicting claims:** 36kr names "Astra 6.3" and "Fable 5.2" or "GPT-6.3 Astra" as backing models. The likely origin is clone builders who used those models to *build* their clones. **[SECONDARY, low reliability]** — [36kr](https://eu.36kr.com/en/p/4114212328785665). Flavio Copes quotes Peter Steinberger saying OpenAI's Astra model "understands audio and video natively." **[SECONDARY]** — [flaviocopes.com](https://flaviocopes.com/skydive/)
- Freefall protocol notes: sending `session.model` returned "The requested model is unavailable." `reasoning_effort` accepts `none|xlow|low|medium|high|xhigh` but rejects `minimal`. `computer.speed` and `session.service_tier` were rejected. **[COMMUNITY-RE]** — [freefall protocol.md](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md)
- **Voice:** voice goes straight into the model as a stream of audio tokens, with no separate ASR. Skydive can start acting before the user finishes speaking and can be interrupted mid-action. **[OFFICIAL]** — [Meet Skydive](https://openai.com/index/meet-skydive). RE: audio is 48 kHz stereo PCM → Opus. `{"type":"audio_clear"}` flushes for barge-in. **[COMMUNITY-RE]** — [RE doc](https://github.com/ramitbuilds/OpenSkydive); `opus/48000/2`, 20 ms frames **[COMMUNITY-RE]** — [freefall protocol.md](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md)
- Transport is **WebRTC**, per @juberti (Justin Uberti, OpenAI). **[SECONDARY quoting OpenAI staff]** — [Latent Space](https://latent.space/p/ainews-template-substack-style-6ccd999f58f86e89/)
- Signaling: JSON SDP offer POSTed to `https://chatgpt.com/realtime/sd` with bearer auth and the ChatGPT account ID from the signed-in **Codex** account. UA `… SkydiveEvents/1`. `session.type: "skydive"`. A pre-negotiated SCTP data channel (id 0) carries UTF-8 JSON events. **[COMMUNITY-RE]** — [freefall protocol.md](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md); confirmed by the [freefall issue #73](https://github.com/colonelpanic8/freefall/issues/73) bisection. A min-version gate on `oai-client-version` returns 403 below `26.1215.40051`, and omitting the header works.
- RE: URI `https+skydive-v1://chatgpt.com/realtime/sd`, UA `Skydive/1.0 (macOS) SkydiveEvents/1`, header `X-Skydive-Preview`. Other endpoints: `chatgpt.com/backend-api/wham/usage` (quota), `…/conversation/voice/skydive/feedback/complete`, Statsig (`ab.chatgpt.com`), and analytics (`chatgpt.com/ces/v1/rgstr`). **[COMMUNITY-RE]** — [RE doc §4.3](https://github.com/ramitbuilds/OpenSkydive)
- RE: event types include `session.created`, `input.text.append`, `computer.commands`, `computer.command.results`, `computer.input.nack`, `computer.safety.started/finished`, `task.activate/dismiss/finish`, `memory.attachment.*`, `memory.history.*` (paged history from the local SQLite), `tool.result.submit`, and `telemetry.report` (`speechToFirstActionMs`, `submitToFirstActionMs`). Limits: 64 KiB per event, 8,192 bytes of text input, 32 KiB of app context. **[COMMUNITY-RE]** — [RE doc §4.4](https://github.com/ramitbuilds/OpenSkydive). The 8,192-byte prompt limit is corroborated independently by skydive-mac-cli docs ("must fit in 8,192 UTF-8 bytes") — [usage.md](https://github.com/PallavAg/skydive-mac-cli/blob/main/docs/usage.md)
- **Data handling:** images, video and audio are "never stored or retained" and not used for training. If safety checks flag a concern, a transcript, a text summary of the screen and an action record may be kept. **[OFFICIAL]** — [Meet Skydive](https://openai.com/index/meet-skydive); [help center](https://help.openai.com/en/articles/20001745). One secondary source claims 30-day retention, which conflicts. **[SECONDARY, disputed]** — per search aggregation; see [The Factum](https://thefactum.ai/articles/549ca067-d99d-4ba3-a633-80409727428b)
- **Safety runs in the cloud and synchronously:** two-tier probes (bio, cyber, misalignment, auto-review) escalate to a reasoning monitor and can block an action before it runs. **[OFFICIAL]** — [system card](https://deploymentsafety.openai.com/gpt-6-1-terra/skydive). This matches the RE `computer.safety.started/finished` gate ("Checking this action for safety…").
- **Local state:** a local SQLite store at `~/Library/Application Support/com.openai.sky.dive/Tasks/<64-hex profile>/primary.sqlite3` (WAL mode, `PRAGMA user_version = 4`, table `tasks` with JSON `record` holding `submission_id`, `state`, `title`, `source`, `request`). **[PRIMARY-CODE]** — [skydive-mac-cli Sources/TitleReply.swift](https://github.com/PallavAg/skydive-mac-cli/blob/main/Sources/TitleReply.swift). The RE doc lists further tables (`context_inputs`, `context_items`, `history_blobs` with sealed blobs, `files` with ciphertext, `rtc_reservation`). **[COMMUNITY-RE]** — [RE doc §4.7](https://github.com/ramitbuilds/OpenSkydive)
- Usage billing hints that the session is a continuous stream: 50 credits/min Default and 500 credits/min Fastest, charged per second. Background listening counts. **[OFFICIAL]** — [help center](https://help.openai.com/en/articles/20001745)

### Inferences
- The local Mac does no model inference. It is a thin capture, transport, execution and overlay client.
- Task titles and history are kept locally, and some may be sent back to the server on request (`memory.history.*`). That nuances the "nothing retained" claim, which officially refers to video and audio.

### Gaps
- Exact model name or variant served at `realtime/sd`. Official sources say only "powered by Terra."
- Whether a "text summary of the screen" is generated routinely or only when a safety check flags something.
- Whether any AX text or window metadata is sent as context. The RE doc mentions a 32 KiB "application context" limit, so some app context is probably sent, but its content is unknown.

---

## 4. What explains the speed claim ("up to 26x faster")

### Takeaway
The claim is vendor-reported and refers to **response time** (screen change → click) against GPT-6.1 Terra's old screenshot-loop computer use. End-to-end OSWorld 2.1 tasks are about **5.5× faster**. The speed comes from replacing the screenshot request/response loop with a **persistent full-duplex video and audio stream** into a streaming model, plus transport and execution engineering. It does **not** come from switching to the AX tree.

### Cited Findings
- Response time is 17× faster (Default) and 26× faster (Fastest) vs. GPT-6.1 Terra Fast-tier computer use. On OSWorld 2.1, tasks took about 2 min vs. 11 min at similar accuracy ("over 5×"). The headline "over 10×" summarizes these. **[OFFICIAL]** — [Meet Skydive](https://openai.com/index/meet-skydive)
- OpenAI notes that app and website responsiveness still sets a floor ("You still have to wait for the app to do its part"). **[OFFICIAL]** — via [Latent Space](https://latent.space/p/ainews-template-substack-style-6ccd999f58f86e89/); [HoneyHive](https://www.honeyhive.ai/learn/openai-skydive)
- @markchen90 credits "a ton of work" on seeing and hearing well and on making models efficient enough to keep up. @juberti reports reaction times better than the 273 ms human median. **[SECONDARY quoting OpenAI staff]** — [Latent Space](https://latent.space/p/ainews-template-substack-style-6ccd999f58f86e89/)
- RE names five client-side contributors:
  1. WebRTC pre-reservation (encrypted SDP/ICE reservation cached in SQLite `rtc_reservation`, which avoids 0.5–1.5 s of cold setup).
  2. Aggressive WebRTC field trials (`ForceDtls13`, `Sctp-Snap`, `IceHandshakeDtls`, `ProbingScreenshareBwe`, `Pacer-PadInSilence`).
  3. Zero-reencode VideoToolbox hardware H.264 injection.
  4. A streaming line DSL executed per line.
  5. Low-level IOHID input.

  **[COMMUNITY-RE]** — [RE doc §1](https://github.com/ramitbuilds/OpenSkydive). Its server-side explanations (persistent KV cache, token pruning) are labeled by the author as **inference from academic literature, not observed**.
- Model-level view: "multimodality plus token efficiency" (@teortaxesTex). **[SECONDARY]** — [Latent Space](https://latent.space/p/ainews-template-substack-style-6ccd999f58f86e89/)
- For contrast, some open-source clones get speed from the **AX tree** instead: caoxing9/openskydive "reads the macOS Accessibility tree in tens of milliseconds and aims at names … instead of guessing pixels". Freefall uses about 1 ms local "instant commands" without any model. **[SECONDARY]** — [caoxing9/openskydive](https://github.com/caoxing9/openskydive); [freefall README](https://github.com/walidboulanouar/freefall)

### Inferences
- The baseline is the *old* screenshot loop on the *same* model family, so "26×" mostly measures loop and latency removal, not raw model intelligence.
- The hypothesis that the speed comes from "accessibility tree instead of pixels" is **not supported** for OpenAI's Skydive. That approach describes some clones.

### Gaps
- No independent benchmark of the 17×/26× figures. The blind test reported by 36kr is the only third-party measurement found, and it is single-source.

---

## 5. Process architecture, bundle IDs, entitlements, app-bundle inspection

### Takeaway
Skydive is a **separate native Swift/AppKit/Metal app** (`com.openai.sky.dive`). It ships inside the ChatGPT desktop app (bundle ID `com.openai.codex`, Electron), is installed to `~/.codex/skydive/Skydive.app`, and is launched via the "Open Skydive" button in ChatGPT's sidebar. A resident `SkydiveHelper` (LaunchAgent with a MachService, holding the global hotkey) runs alongside it, and LiveKitWebRTC.framework is bundled. ChatGPT and Skydive talk over a token-protected Unix domain socket.

### Cited Findings
- Skydive's bundle ID is **`com.openai.sky.dive`**. The ChatGPT host app's bundle ID is **`com.openai.codex`**. The CLI verifies both with the code requirement `anchor apple generic and identifier "<id>" and certificate leaf[subject.OU] = "2DC432GLL2"` (OpenAI's Apple Team ID). **[PRIMARY-CODE]** — [skydive-mac-cli Sources/Setup.swift](https://github.com/PallavAg/skydive-mac-cli/blob/main/Sources/Setup.swift)
- Install location: `<HOME>/.codex/skydive/Skydive.app` (executable `Contents/MacOS/Skydive`). The ChatGPT desktop app (26.1212.42035, `com.openai.codex`) updates it from a bundled copy (installed 26.1213.1002518 → bundled 26.1214.1002552). A user-level **`SkydiveHelper`** process must be retired first via `Skydive --retire-agent`, which failed with `sandbox_extension_issue_file_to_process failed … Operation not permitted`. Both apps passed strict deep codesign verification. **[PRIMARY: OpenAI bug tracker]** — [openai/codex issue #68776](https://github.com/openai/codex/issues/68776)
- Another Codex-repo issue: "Couldn't connect to Skydive" (TimeoutError code 23) since the 26.1214.1002552 update. **[PRIMARY: bug tracker]** — [openai/codex issue #68518](https://github.com/openai/codex/issues/68518) (title only seen in search)
- RE (ChatGPT `ChatGPT-darwin-arm64-26.1212.32238`): nested bundle `ChatGPT.app/Contents/Resources/Skydive.app`. It is native arm64, `LSMinimumSystemVersion 26.0`, with an 18.3 MB executable, `SkydiveHelper.app` (255 KB) and `LiveKitWebRTC.framework` (`io.livekit.LiveKitWebRTC`, 12.3 MB). Hardening: PIE, stack protector, code signature. **[COMMUNITY-RE]** — [RE doc §2](https://github.com/ramitbuilds/OpenSkydive)
- RE: Swift modules include `Skydive` (115 classes: `DesktopSession`, `LauncherPanel`, `ComposerFlight`, `BlossomMetalRenderer`, `VirtualInput`, `PrimaryTaskStore`…), `DesktopControl`, `DesktopCapture`, `SkydiveTransceiver`, `AccessibilitySupport`, `SkyPermissions` (guided TCC onboarding incl. `FullDiskAccessSettings`), `Statsig`, `SwiftProtobuf` telemetry, `SkydiveSupport` (shared CarbonHotKey), and **`RemoteDesktop`** ("Skydive RemoteScreen v2", pairing and controlling remote machines, apparently unreleased). **[COMMUNITY-RE]** — [RE doc §4.1](https://github.com/ramitbuilds/OpenSkydive)
- RE: Electron host bridge. ChatGPT's main process creates `/tmp/codex-skydive-XXXXXX/settings.sock` and a 32-byte `SKYDIVE_SETTINGS_TOKEN`, then spawns Skydive.app with env vars `SKYDIVE_SETTINGS_SOCKET`, `SKYDIVE_SETTINGS_TOKEN`, `SKYDIVE_HELPER`, `SKYDIVE_BACKGROUND_LAUNCH`. Line-delimited JSON syncs settings, account state and Codex auth (`Skydive.ChatGPTLoginSession`, `CodexSettingsConnection`). **[COMMUNITY-RE]** — [RE doc §4.2](https://github.com/ramitbuilds/OpenSkydive)
- RE: `SkydiveHelper.app` lives at `Contents/Library/LaunchAgents/SkydiveHelper.plist`, with `KeepAlive {SuccessfulExit:false}` and MachService **`com.openai.sky.dive.agent`**. It holds the global Carbon hotkey (default Control+Space, optionally borrowing the Spotlight/Input Source symbolic hotkeys and checking Raycast's hotkey) so Skydive wakes instantly. **[COMMUNITY-RE]** — [RE doc](https://github.com/ramitbuilds/OpenSkydive). Control+Space as default is **[OFFICIAL]** — [help center](https://help.openai.com/en/articles/20001745)
- Codename lineage found in binaries: `com.openai.Tinysky` → `Hyperdrive` (`Hyperdrive.app`, with the asar remapping "Open Hyperdrive" → "Open Skydive") → `Skydive`. **[COMMUNITY-RE]** — [RE doc §2.2](https://github.com/ramitbuilds/OpenSkydive)
- Entitlements and sandbox: an independent read-only inspection of Skydive 26.1213.1002518 on macOS 26.6.2 (codesign -d --entitlements, plutil -p) reportedly found:
  - Signed by OpenAI OpCo, LLC and notarized.
  - Main app **not sandboxed**. Entitlements: **Apple Events automation, audio input, an app group** and identifiers.
  - Small helper **sandboxed**, started at login via LaunchAgent.
  - Conclusion: "Skydive is a separate native app, not a mode inside ChatGPT."

  **[SECONDARY, single source; original page not opened. Surfaced via web-search summary citing ayautomate.com / related write-ups]** — see [ayautomate: Skydive explained](https://www.ayautomate.com/blog/openai-skydive). The helper-sandboxed claim fits the sandbox-extension error in [codex #68776](https://github.com/openai/codex/issues/68776).
- An unsourced guide names a helper `com.openai.sky.CUAService` / `SkyComputerUseService` (Codex Computer Use). **Unverified, likely a different component** (Codex computer use, not Skydive).
- UI structure exposed via the AX tree (useful for automation). **[PRIMARY-CODE]** — [skydive-mac-cli Sources/Session.swift](https://github.com/PallavAg/skydive-mac-cli/blob/main/Sources/Session.swift)
  - The app has a **"Session"** menu-bar menu with items `Show Composer`, `Hide Composer`, `Stop Skydive`, `Stop Voice`, `Stop Skydive and Hide Composer`.
  - The composer is a window titled **"Skydive Launcher"** containing an `AXTextArea` with description **"Instructions"**.
  - The launcher is SwiftUI ("SwiftUI can render a placeholder before it exposes the text area").
  - ChatGPT's sidebar has an `AXButton` titled **"Open Skydive"**, which may be pointer-only in some versions.
- Help center: quit via the Dock icon. "Send Feedback" is in the Dock menu. Esc×2 stops a task. Command+D toggles voice and text. **[OFFICIAL]** — [help center](https://help.openai.com/en/articles/20001745)
- Skydive also ships in the **Codex desktop app**. **[SECONDARY]** — [Latent Space](https://latent.space/p/ainews-template-substack-style-6ccd999f58f86e89/). The bundle ID `com.openai.codex` for "ChatGPT" suggests ChatGPT and Codex desktop are the same Electron app.

### Inferences
- The architecture looks like a direct descendant of Sky (Software Applications Inc.: a native Swift floating panel summoned by hotkey). The codename `Tinysky`, the "Sky" prefixes (`com.openai.sky.dive`, `SkyPermissions`) and the team credit to **@AriX** (Ari Weinstein, Sky/Workflow co-founder) support this. Sources: [Latent Space credits](https://latent.space/p/ainews-template-substack-style-6ccd999f58f86e89/); MacStories on Sky: "AI-powered assistant that can perform actions and answer questions for any window and any app," floating panel via hotkey, acquired by OpenAI ([MacStories: Sky acquired by OpenAI](https://www.macstories.net/page/21/?page=82)).
- The reported Apple Events entitlement may be a Sky legacy (Sky ran AppleScript/Shortcuts-style actions), but there is no evidence of current use.

### Gaps
- No full verbatim entitlements plist found. The entitlement list is single-source and unverified.
- Whether a separate XPC service beyond the LaunchAgent MachService exists.
- No confirmed MacStories technical detail on Sky's perception method (AX vs. screenshots). I did not fetch the full MacStories preview.

---

## 6. API, URL scheme, CLI, MCP or automation hooks; community projects

### Takeaway
There is **no official API, URL scheme, CLI or MCP** for Skydive. OpenAI's developer docs still describe only the screenshot-based Responses API computer-use tool. Community projects hook in two ways:
- **UI automation of the real Skydive app** (PallavAg/skydive-mac-cli: AX + PID-targeted CGEvents + reading Skydive's local SQLite task store).
- **Talking directly to OpenAI's undocumented `realtime/sd` WebRTC backend** with the user's Codex/ChatGPT login (freefall/colonelpanic8).

Most "OpenSkydive" clones reimplement the concept with their own models.

### Cited Findings
- No API is documented. The developer guide still describes screenshot-based Responses API computer use. **[SECONDARY citing OpenAI docs]** — [HoneyHive](https://www.honeyhive.ai/learn/openai-skydive); OpenAI has not published an API for Skydive per search summary of [kingy.ai](https://kingy.ai/blog/openai-skydive/) et al.
- **PallavAg/skydive-mac-cli** (MIT, Swift, npm `skydive-mac-cli`, v1.1.0, about 50–83 stars) — **[PRIMARY-CODE]** read directly: [repo](https://github.com/PallavAg/skydive-mac-cli), [docs/usage.md](https://github.com/PallavAg/skydive-mac-cli/blob/main/docs/usage.md), [docs/title-replies.md](https://github.com/PallavAg/skydive-mac-cli/blob/main/docs/title-replies.md), [Sources/](https://github.com/PallavAg/skydive-mac-cli/tree/main/Sources)
  - **Purpose:** gives any shell-capable agent (Claude Code, Cursor, Codex…) a way to delegate a desktop task to Skydive and get the result back as text, lines or JSON. `npx -y skydive-mac-cli setup` installs a `SKILL.md` into `~/.agents/skills/skydive-mac-cli` and the Claude Code/Cursor skill dirs.
  - **Launching:**
    1. Finds or launches ChatGPT (`com.openai.codex`) and verifies its code signature against Team ID 2DC432GLL2.
    2. BFS-traverses ChatGPT's AX tree (container roles only) for the "Open Skydive" button.
    3. Presses it with `AXPress`, or with a hit-tested synthesized CGEvent click if the button is pointer-only.
  - **Submitting a task:**
    1. Drives Skydive's "Session" menu via AX (`Show Composer`, and `Stop Voice` to switch to text).
    2. Focuses the "Instructions" `AXTextArea`.
    3. Types the prefix "Task: " with **PID-targeted CGEvents** (`CGEvent.postToPid`, `keyboardSetUnicodeString`). "No global typing and no system pasteboard."
    4. Inserts the rest via `AXSelectedText` (falls back to chunked unicode key events), verifies the draft, then sends Return once.
  - **Getting replies:** "title replies." The CLI appends instructions asking Skydive to end the task with a one-line title such as `OK … <random 8-hex marker>` (or `NO <reason>`). It then opens Skydive's SQLite store **read-only** (`~/Library/Application Support/com.openai.sky.dive/Tasks/<profile>/primary.sqlite3`, schema `user_version` 4, active WAL required). It polls `tasks` rows newer than the pre-send max id where `$.source='typed'` and `$.request` matches exactly, until the state is complete, and validates the marker. It "never reads conversation history."
  - **Reply fallbacks:**
    - `--shortcut`: the CLI registers a temporary Carbon hotkey **Control-Option-Command-J** that opens its own borderless "Skydive Result" reply window. Skydive is asked to press the shortcut and *type the answer into that box*.
    - `--panel`: shows the reply box immediately.
  - **Limits:** 8,192-byte prompt. Title answers up to about 6 KB observed (6,144 bytes stored).
  - **Benchmarks** (prerelease, macOS 27.2.1, Skydive 26.1214.1002552, 16 Dec 2026): title replies had a 2.6–2.8 s median CLI time with 12/12 exact; the shortcut reply window took 4.47 s.
  - **Caveats:** requires English UI labels. One task at a time. It is an undocumented schema dependency, so it is fragile on updates.
- **walidboulanouar/freefall** ("#1 open-source alternative," widely reported as built in about 30 min by using Skydive itself plus the `morluto/rea` reverse-engineering tool; reported 6–8k stars) **[SECONDARY + README]** — [freefall README](https://github.com/walidboulanouar/freefall); [cybernews](https://cybernews.com/ai-news/skydive-alternative-freefall/); [36kr](https://eu.36kr.com/en/p/4114212328785665)
  - Architecture: ScreenCaptureKit capture that sends only changed, downscaled, timestamped frames. A planner model writes **one command per line**, executed as each line arrives, after a safety gate. A fast "decision model" answers bounded questions. About 1 ms local "instant commands" (scroll, next tab, …) skip the model entirely.
  - Other features: an AX "Background mode" (no mouse takeover), a `freefall mcp` server for Claude Code/Codex/Cursor, local Whisper STT option, any model (OpenAI, Anthropic, Gemini, Ollama, ChatGPT plan via Codex CLI), OpenAI Realtime/Gemini Live providers, double-Esc and mouse-touch pause.
- **colonelpanic8/freefall fork** connects to **OpenAI's actual Skydive backend**:
  - It POSTs an SDP offer to `chatgpt.com/realtime/sd` with the Codex sign-in and receives `session.created` and `computer.ink` commands.
  - A "parent-directed mode" lets an external planner (via unofficial `chatgpt.com/backend-api/codex/responses`) steer Skydive with tools `set_directive`, `message_skydive`, `wait_for_update`, `ask_user`, `finish_task`.
  - Works on Linux once the `oai-client-version` pin is dropped (PR #74, 20 Dec 2026).

  **[COMMUNITY-RE]** — [protocol.md](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md); [issue #73](https://github.com/colonelpanic8/freefall/issues/73)
- **ramitbuilds/OpenSkydive** — cross-platform Python. Its README says it was "built from static binary analysis of OpenAI's Skydive.app" v26.1214.1002552 using `morluto/rea`, and it ships the detailed `docs/REVERSE_ENGINEERING.md` cited throughout. Implementation:
  - Line DSL (`move`, `click`, `scroll`, `text`, `hotkey`, plus AX commands `ax_click`, `ax_focus`, `ax_set_value`).
  - Click-through overlay (`platter`, `circle`, `arrow`, `label`).
  - PNG capture with PiP multi-display.
  - WebSocket `openskydive.v1` protocol, stdio MCP.
  - Ollama, LM Studio, vLLM, OpenAI, Anthropic, Gemini and OpenRouter backends.

  — [ramitbuilds/OpenSkydive](https://github.com/ramitbuilds/OpenSkydive)
- **UllrAI/OpenSkydive** ("ullrai") — native SwiftUI/AppKit, Apple silicon, macOS 14+, Apache-2.0. On-device speech transcription. Visual requests send the **front window** to OpenRouter. Users can exclude apps from capture. Focus is on guidance (pointing) and "checked app actions" with interruptible, partially re-plannable steps. It is designed from OpenAI's public help page, not RE ("Our research separates observed behavior from OpenSkydive design choices," docs/skydive.md). — [UllrAI/OpenSkydive](https://github.com/ullrai/OpenSkydive)
- **Steelman-Labs/open-skydive** ("steelman open skydive") — Python (uv), Apple silicon.
  - Pipeline: tap the right Option key to talk; local MLX STT (Parakeet default, also Whisper/GigaAM); any OpenAI-compatible **Responses API** model that accepts screenshots does the planning.
  - Pointer and gesture execution goes to a separate **"Dexter-1"** pointing-model server over WebSocket (local MLX ≥700 ms round trip, or a 4090-class GPU). That is a planner + grounding-model split.

  — [Steelman-Labs/open-skydive](https://github.com/Steelman-Labs/open-skydive)
- **caoxing9/openskydive** — native Swift app **plus MCP server** (tools `observe`, `act`, `click`, `type`…) for Claude Code, Codex, Gemini CLI and Cursor.
  - **AX-first:** "reads the macOS Accessibility tree in tens of milliseconds and aims at names (`"Save"`, `button:Send`) instead of guessing pixels".
  - Its own virtual pointer. Clicks go through AX or straight to the app window, without taking the user's mouse. Password fields are never read.
  - Many steps per round trip. Gemini Live, OpenAI Realtime, OpenAI-compatible or local models.

  — [caoxing9/openskydive](https://github.com/caoxing9/openskydive)
- Other clones: nafisfaysal/OpenSkydive (Swift, Apple Intelligence/Qwen/Ollama; discrete step loop with CGEvent and a review mode), Valen-Team/open-skydive (cross-platform, local ASR+OCR, click approval), ThinkFlowLab/openSkydive (MCP), Heman10x-NGU/openskydive (on-device Parakeet, "Drive & Background modes"), wenfengwang/openskydive, Prakashmaheshwaran/OpenSkyDive, saadkamal/opensky (Electron, cross-platform, Gemini Live/OpenAI Realtime; routes fixed commands without a model, 266–309 ms scroll). **[SECONDARY]** — [search listing / GitHub](https://github.com/Valen-Team/open-skydive); [36kr](https://eu.36kr.com/en/p/4114212328785665); RE doc comparison table [§6](https://github.com/ramitbuilds/OpenSkydive)
- A further community repo, `moekoelueker/skydive-voice`, tracks "Known Skydive versions" (issue #1). Not examined. — [GitHub](https://github.com/moekoelueker/skydive-voice/issues/1)

### Inferences
- There are three integration strategies for coding agents like Claude Code:
  - (a) Delegate to the official Skydive app via UI automation and the local DB (skydive-mac-cli). This needs a Pro or Business Premium subscription, depends on undocumented internals, and breaks on updates.
  - (b) Hit OpenAI's private realtime endpoint directly (freefall fork). This likely violates ToS, and OpenAI already gates it by client version.
  - (c) Use an MCP-capable open clone (freefall, caoxing9, ThinkFlowLab, ramitbuilds) with any model.
- Clones split into **vision-first streaming** (freefall, ramitbuilds, mirroring Skydive) and **AX-first** (caoxing9; vercel-labs/agent-desktop). Clones with local STT differ from Skydive's native audio-token approach.

### Gaps
- No OpenAI statement on whether automation hooks (URL scheme, App Intents, Shortcuts actions) are planned.
- I did not verify freefall's star count, the security of any clone, or the full README of each repo.
- skillsllm star counts are inconsistent (about 50 vs. 83).
