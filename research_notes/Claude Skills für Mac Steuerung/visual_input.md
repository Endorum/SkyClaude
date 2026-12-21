# Visual Input for a DIY macOS Computer-Use Harness (subscription Claude Code / Desktop)

Research date: 2026-12-21. Local measurements were taken on the researcher's Mac (Darwin 27.4 / macOS 27, built-in Liquid Retina display, "looks like" 1470x956 points). They are marked **[local test]** and are single-machine observations, not sourced facts.

> **Most important finding up front:** Claude Code now ships an **official built-in `computer-use` MCP server** for Pro/Max/Ultra subscribers on macOS (CLI: macOS 14+, interactive sessions only), and Claude Desktop has the same feature. A DIY harness would compete with or complement it, so the report should present it as the baseline/alternative. — [Claude Code docs: computer use](https://code.claude.com/docs/en/computer-use.md)

## 1. Capture options on macOS

### Takeaway
`screencapture` is the simplest way for a Skill to capture the screen. It is fast (~70–80 ms warm, measured locally), supports region/window/display capture and JPG output, and already works through the terminal's Screen Recording permission. `CGWindowListCreateImage`/`CGDisplayCreateImage` are obsoleted in the macOS 15 SDK, and ScreenCaptureKit (`SCScreenshotManager`, macOS 14+) is the official replacement. Peekaboo wraps both.

### Cited Findings
- `screencapture` flags relevant for a harness: `-x` no sound; `-t <fmt>` format (png default, jpg, pdf, tiff…); `-R x,y,w,h` capture rect; `-l <windowid>` capture a specific window; `-o` omit window shadow; `-D <n>` pick a display; `-m` main monitor only; `-C` include cursor (non-interactive only); `-r` don't add DPI metadata; `-c` to clipboard; `-T <s>` delay; `-v`/`-V <s>` video recording; `-k` show clicks in video. One output file per screen when several displays are attached. — [ss64 screencapture](https://ss64.com/mac/screencapture.html)
- **[local test]** `screencapture -x -t jpg` full screen: first call 0.31 s, then 0.07–0.08 s. Output 2940x1912 px (Retina 2x of 1470x956 points), ~790 KB JPG. `screencapture -x -R 0,0,800,600` produced **1600x1200 px**, so `-R` takes **points** and the output is in **physical pixels** (2x). Downscaling to 1456 px wide with `sips -Z 1456 -s format jpeg -s formatOptions 70` took ~0.05 s and gave 1456x947, ~263 KB. `ffmpeg`, `peekaboo` and pyobjc `Quartz` were not installed by default (pyobjc needs `pip install pyobjc-framework-Quartz`).
- `CGWindowListCreateImage` fails to build against the macOS 15 SDK with "'CGWindowListCreateImage' is unavailable: obsoleted in macOS 15.0". Apple points developers to ScreenCaptureKit. — [WebKit bug 277564](https://bugs.webkit.org/show_bug.cgi?id=277564); [Apple forum: CGWindowListCreateImage -> ScreenCaptureKit](https://developer.apple.com/forums/thread/740493)
- `CGDisplayCreateImage` is likewise obsolete in macOS 15 (wxWidgets/MacPorts build breakage). — [wx-dev thread](https://groups.google.com/g/wx-dev/c/iReuuqxtGyk); [MacPorts #70756](https://trac.macports.org/ticket/70756)
- `SCScreenshotManager` (ScreenCaptureKit, macOS 14.0+) captures single frames using a content filter (display/window/app) plus a configuration. — [Apple docs SCScreenshotManager](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager.md)
- Developers report ScreenCaptureKit is "NOT a full replacement" for CGWindowListCreateImage: it is async, and high-frequency calls (e.g. on mouse move) lag. — [Apple forum thread 849969](https://developer.apple.com/forums/thread/849969); [thread 740493](https://developer.apple.com/forums/thread/740493). Unconfirmed user reports say CGWindowListCreateImage (runtime, older binaries) returns grey images on macOS 27. The search summary surfaced this, but I did not verify it against an Apple statement.
- Peekaboo's `see` command offers `--capture-engine auto|modern|cg` (modern = ScreenCaptureKit, cg = classic CGWindowList), `--window-id`, `--roi` (crop within one window in window-local points), `--format png|jpg`, and `--retina` (changes pixel density only; bounds stay in logical points). Requires macOS 15+. — [Peekaboo see.md](https://github.com/steipete/Peekaboo/blob/main/docs/commands/see.md); [Peekaboo README](https://github.com/steipete/Peekaboo)
- Permissions: screen capture needs the Screen Recording TCC permission. For Claude Code that permission belongs to the terminal app, and macOS may require restarting the app after granting it. — [Claude Code docs: computer use](https://code.claude.com/docs/en/computer-use.md)

### Inferences
- For a Skill, a ~20-line bash script (`screencapture -x -t jpg` → `sips -Z <target>` → print path + scale factor) is enough. At 70–130 ms total, capture is negligible next to model latency.
- Per-window capture (`-l <id>`) shrinks images and cuts token cost. Window IDs can be obtained via a small Swift/pyobjc helper (`CGWindowListCopyWindowInfo`, which is still available; only the *image* functions are obsolete) or via Peekaboo `window list`.
- Change detection (capture only when the screen changed) needs no new API: hash a tiny downscaled capture (e.g. `sips -Z 64` + md5) and skip the Read when unchanged. Continuous video (ffmpeg avfoundation, `screencapture -V`) has little value because Claude cannot take video (see §2).

### Gaps
- No primary source found for ScreenCaptureKit screenshot latency numbers, or for ffmpeg avfoundation performance on macOS 26/27.
- No dedicated sources on change-detection daemons for LLM harnesses. The approach above is the researcher's suggestion.
- Whether the `screencapture` CLI internally uses ScreenCaptureKit on macOS 15+ is not documented in the sources found.

## 2. How images enter Claude Code (subscription), limits and costs

### Takeaway
There are three routes for images into Claude Code: the Read tool on PNG/JPEG/GIF/WebP files, MCP tool results with image content, and pasted images. Claude Code resizes/recompresses them automatically. There is no video input, and animated GIFs only contribute their first frame. Cost scales with visual tokens = ⌈w/28⌉×⌈h/28⌉, capped at ~1,568 tokens (standard tier) or 4,784 (Claude 4.7+ high-res tier, which includes Opus 5.5 etc.).

### Cited Findings
- Read tool: "PNG, JPEG, GIF, and WebP files are returned as visual content… Claude Code resizes and recompresses large images to fit the model's image size limits before sending them, so Claude may see a downscaled version of a large screenshot." The docs recommend cropping with ImageMagick via Bash for fine detail. Hard refusal above 128 MB. — [Claude Code tools reference](https://code.claude.com/docs/en/tools-reference#read-tool-behavior)
- The Read tool's image output includes optional `dimensions` {originalWidth, originalHeight, displayWidth, displayHeight} "for coordinate mapping" (Agent SDK schema). — [Agent SDK Python reference](https://code.claude.com/docs/en/agent-sdk/python#read)
- MCP tools: "When an MCP tool returns a PNG, JPEG, GIF, or WebP image, Claude sees the image inline… may be scaled down or compressed". Claude Code also saves the original bytes to the session's `tool-results` dir and gives Claude the path (v2.1.283+). The 25,000-token MCP output limit (`MAX_MCP_OUTPUT_TOKENS`) is described for results "with no image content". — [Claude Code MCP docs](https://code.claude.com/docs/en/mcp#images-in-tool-results); [Agent SDK MCP](https://code.claude.com/docs/en/agent-sdk/mcp#tool-output-exceeds-maximum-allowed-tokens)
- Supported formats: JPEG, PNG, GIF, WebP. "Animations are unsupported, and only the first frame is used." — [Vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
- Token formula (current docs): visual tokens = ⌈width/28⌉ × ⌈height/28⌉ (28×28-px patches). Tiers: **High-resolution (Claude 4.7 and later): max long edge 2,576 px, max 4,784 visual tokens**. **Standard (all other models): 1,568 px, 1,568 tokens.** Example: 1920x1080 → standard tier downsized to 1456x819 (1,560 tokens), high-res tier not resized (2,691 tokens). 3840x2160 → high-res tier 2576x1449 (4,784 tokens). — [Vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
  - Note: the older "width*height/750" and "~1.15 MP / 1568 px" guidance is superseded by the 28-px patch formula in the current docs. The computer-use page still shows a 1568 px / 1.15 MP scale-factor snippet for earlier models. — [Computer use tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool)
- High-res images "can use up to roughly three times more visual tokens". The docs recommend downsampling if you don't need the fidelity. They also warn that heavy JPEG compression can make text hard to read. — [Vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
- Request limits (API; also relevant because Claude Code re-sends history): 20 images per message on claude.ai; 100 per request for 200k-context models, 600 for others; 8000x8000 px max. If a request contains more than 20 images, a stricter per-image dimension limit applies (keep ≤3,000 px per side). Images in earlier turns and inside tool_results count. 10 MB per image (base64), 128 MB total request. — [Vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
- Computer-use docs: "Each screenshot adds roughly 1,000–1,800 input tokens." — [Computer use tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool)
- Claude Code's built-in computer use "downscales every screenshot before sending it to the model. If on-screen text or controls are too small for Claude to read after downscaling, increase their size in the app." — [Claude Code docs: computer use](https://code.claude.com/docs/en/computer-use.md)
- Community bug reports (not official; claudeissues.com mirror, unreachable for verification during research): Read tool estimates image cost from base64 length and downsamples based on file bytes rather than pixel area, so large PNGs arrive blurrier than equivalent smaller-byte JPGs. Oversized images caused "Image was too large" loops and 400 errors after compaction. Images are re-sent on every subsequent message. — [Search results: claudeissues #70010, #58233, #27611, #29969, #42256](https://claudeissues.com/issue/58233-bug-read-tool-downsamples-png-based-on-file-size-not-pixel-area-same-image-at-sm)

### Inferences
- **Pre-resize yourself** to the exact target, e.g. 1456x947 for a 1470x956-pt display on standard tier, or 1:1 points on high-res tier, and use JPEG ~70–80 quality. Claude Code then doesn't recompress unpredictably, and coordinates map back deterministically.
- On a Retina Mac with Opus 4.7+/5.x (high-res tier), a capture at **logical point resolution** (e.g. 1470x956 = 53×35 = 1,855 tokens) is a sweet spot: 1 image px = 1 screen point, so no scaling math is needed.
- Every screenshot stays in context and is re-sent until compaction. 50 screenshots ≈ 50–90k tokens of context. A subscription plan has no per-token billing, but this burns usage limits and context. Strategies: prefer small window crops, only take screenshots when needed, and offload vision to subagents (§6).
- No native video: "streaming" like Skydive is impossible. The closest substitute is periodic stills or contact sheets (several frames tiled into one image). Each frame still costs tokens.

### Gaps
- No official number for the exact resize thresholds Claude Code's Read tool uses (bytes vs. pixels). Only community reports.
- No official figure for "how many images before compaction issues" in Claude Code. It depends on context window size (200k vs 1M) and the per-request image limits above.

## 3. Downscaling and coordinate mapping, grids, set-of-mark, zoom

### Takeaway
Claude returns pixel coordinates in the image it *processed* (after any resize). So pre-resize, then map back: `screen_pt = img_px × (screen_pts / img_px_width)`, keeping in mind that the Retina capture is 2x points. Use absolute pixel coordinates (not normalized). Use crop/zoom for small targets. Set-of-mark overlays or AX element IDs replace raw coordinate guessing.

### Cited Findings
- "Claude works best with absolute pixel coordinates… Claude does not work well when you ask for normalized coordinates (0–1000)." Origin is top-left. Coordinates refer to the image after Claude's resize. Padding to multiples of 28 px is bottom/right only, so you must divide by the resized dimensions, not the padded ones. — [Vision coordinates docs](https://platform.claude.com/docs/en/build-with-claude/vision-coordinates)
- Resize rule: largest aspect-preserving size satisfying both the edge limit and the visual-token limit. "For nearly all photos and screenshots, the visual token limit is what determines the final size… a 1920×1080 screenshot resizes to 1456×819, not 1568×882." The docs include a reference `resized_size()` implementation. — [Vision coordinates docs](https://platform.claude.com/docs/en/build-with-claude/vision-coordinates)
- "Small elements lose precision when an image is downscaled: for fine targets, crop the region of interest and send the crop (offset returned coordinates by the crop origin)". On HiDPI, also divide by the display scale factor. — [Vision coordinates docs](https://platform.claude.com/docs/en/build-with-claude/vision-coordinates)
- Computer-use docs: on macOS Retina, screenshots are captured at device pixel ratio 2. Either downscale by 2x before sending, or halve coordinates before clicking. The docs give scale-factor code. If clicks are consistently offset in one direction, the coordinates are being applied to a display of a different size without scaling. — [Computer use tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool)
- **Zoom action** (computer_20251124 and newer): input `region: [x0,y0,x1,y1]`. It returns that region at full resolution, scaled to fit normal screenshot dimensions. Claude keeps reporting coordinates in full-screenshot space. — [Computer use tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool). Reference impl: crop the raw full-res capture with ImageMagick (`-crop … +repage -resize`). — [claude-quickstarts computer.py](https://raw.githubusercontent.com/anthropics/claude-quickstarts/main/computer-use-demo/computer_use_demo/tools/computer.py)
- Set-of-Mark: overlay bounding boxes with unique numeric IDs so the model picks an ID instead of predicting x,y. OmniParser (icon detector + captioner + OCR + SoM labels) "significantly improves GPT-4V's performance on ScreenSpot". — [OmniParser paper](https://arxiv.org/html/2408.00203v1); [Microsoft Research blog](https://www.microsoft.com/en-us/research/articles/omniparser-for-pure-vision-based-gui-agent). Counterpoint: UGround argues label-based grounding is a bottleneck. It reports up to 20% absolute gains from direct coordinate grounding. — [UGround paper](https://arxiv.org/html/2410.05243v1)
- Peekaboo `see --annotate` overlays element bounds and IDs from the AX tree, with label placement that avoids dense areas. `click --snapshot <id>` then acts on an element ID. — [Peekaboo see.md](https://github.com/steipete/Peekaboo/blob/main/docs/commands/see.md)
- Anthropic prompting tips: put instruction text before the screenshot (improves click accuracy); ask about specific regions so Claude uses zoom; use keyboard shortcuts for dropdowns and scrollbars; describe targets by position. Sonnet 4.6 is more click-precise than Opus 4.6. Opus 4.7 is comparable, and its higher resolution limit means less downscaling. — [Computer use tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool)

### Inferences
- Recommended DIY pipeline: capture at 2x → resize to logical points (high-res tier) or to `resized_size()` (standard tier) → script prints `scale=<screen_pts_per_img_px>` alongside the path → click script multiplies. A "zoom" Skill command = `screencapture -R` on a points region (output is automatically 2x) + resize. That is a cheap re-implementation of the official zoom action.
- Light grid overlays (e.g. every 100 px with labels, drawn via ImageMagick/Pillow) are a common DIY trick. I found no Anthropic source recommending them, and SoM from the AX tree is better grounded.

### Gaps
- No quantitative source on click accuracy for Claude specifically with SoM overlays vs. raw coordinates.
- No source on grid overlays specifically for Claude.

## 4. Complementary non-visual inputs (AX tree, Vision OCR, AppleScript)

### Takeaway
Text-based inputs are much cheaper than screenshots and often more precise: an Accessibility (AX) tree dump of the frontmost app/window (roles, labels, frames in points), Apple Vision OCR (text + boxes, locally), and AppleScript/System Events. Use these first and fall back to pixels only when needed.

### Cited Findings
- Peekaboo `see` collects AX metadata: each element has role, title, label, value, description, identifier, actionability flags and bounds in top-left-origin logical points. `--tree --no-screenshot` gives an AX text tree with no pixel capture at all. Default limits: depth 12, 1,000 elements, 250 children per node. AX trees are cached for ~1.5 s unless `--fresh`. Observation doesn't steal focus. — [Peekaboo see.md](https://github.com/steipete/Peekaboo/blob/main/docs/commands/see.md)
- Peekaboo `--ocr` adds Apple Vision text as non-actionable `staticText` with global logical bounds and confidence. It runs locally and "sends no pixels to an AI provider". — [Peekaboo see.md](https://github.com/steipete/Peekaboo/blob/main/docs/commands/see.md)
- Peekaboo exposes its tools as an MCP server for Claude Code/Codex/Cursor. Its CLI covers `see`, `click`, `type`, `press`, `scroll`, `drag`, `set-value`, `menu`, `window`, `app`, `dialog`, `space` and more. macOS 15+. — [Peekaboo README](https://github.com/steipete/Peekaboo)
- mediar-ai/mcp-server-macos-use: Swift MCP server built on MacosUseSDK. It opens apps, traverses the accessibility tree, clicks, types, presses keys, and returns AX traversals. (Info mostly from directories.) — [mcp.so listing](https://mcp.so/server/mcp-server-macos-use)
- domdomegg/computer-use-mcp: TypeScript MCP server (nut.js) for screenshots, mouse and keyboard. Screenshot-based, no AX. MIT, `npx -y computer-use-mcp`. — [npm computer-use-mcp](https://www.npmjs.com/package/computer-use-mcp)
- Apple Vision OCR CLIs using VNRecognizeTextRequest with JSON + bounding boxes: seeV (Nexuist/seeV, can draw boxes onto the image), macocr (`-j` JSON with boxes), mac-ocr (npm, JSON with boxes/confidence), swiftocr (top-left origin coords); ocrmac (Python). — [seeV](https://github.com/Nexuist/seeV); [macocr](https://github.com/hjgyuhuk/macocr); [mac-ocr](https://github.com/privatenumber/mac-ocr); [ocrmac](https://github.com/straussmaximilian/ocrmac); [Apple: Recognizing text in images](https://developer.apple.com/documentation/vision/recognizing-text-in-images.md)
- Other AX-based macOS MCP projects found: CursorTouch/MacOS-MCP, adamrdrew macos-accessibility-mcp, axterminator, mac-cua. — [MacOS-MCP](https://github.com/CursorTouch/MacOS-MCP); [axterminator](https://docs.rs/crate/axterminator/0.9.1/source/README.md); [mac-cua](https://github.com/hyprcat/mac-cua)
- Claude Code's own computer-use guidance puts precise tools first: an MCP server for the service first, then Bash, then Claude in Chrome for browser work, and only then computer use ("the broadest and slowest"). — [Claude Code docs: computer use](https://code.claude.com/docs/en/computer-use.md)

### Inferences
- For a DIY Skill: `ax_dump` (Swift script or pyobjc using AXUIElementCopyAttributeValue on the frontmost app, output as compact JSON/indented text, filtered to actionable elements) + `ocr` (Vision) = an "observe" call that costs a few hundred to a few thousand text tokens instead of ~1.5–4.8k image tokens, with exact point coordinates for clicking. Electron/canvas/game UIs expose poor AX trees, so those need the screenshot fallback.
- AppleScript `tell application "System Events" to get entire contents of window 1 of process "X"` works without extra tooling but is slow on large trees (no source found for timings).

### Gaps
- No benchmark source comparing token cost or accuracy of AX-first vs. screenshot-first for Claude.
- No primary source found for a standalone `axdump` CLI. Peekaboo `see --tree` covers that role.

## 5. Anthropic reference implementation and docs recommendations

### Takeaway
Anthropic recommends low resolutions (1024x768 / 1280x720 for desktop, ≤1920x1080 max), scaling down and mapping coordinates back, a short post-action delay, batched actions, and zoom for detail. The current API tool is `computer_toolset_20260801` (Opus 5.5 accepts only that). None of that API tooling is directly usable from a subscription, but Claude Code's built-in `computer-use` MCP server gives subscribers equivalent capability.

### Cited Findings
- Tool versions: `computer_toolset_20260801` (current, 17 member tools incl. `screenshot`, `zoom`, no beta header); `computer_20251124` (beta header `computer-use-2025-11-24`; Opus 4.7/4.6, Sonnet 4.6, Opus 4.5); `computer_20250124`. "Claude Opus 5.5 on the Claude API accepts only `computer_toolset_20260801`". — [Computer use tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool)
- Resolution guidance: general desktop 1024x768 or 1280x720; web apps 1280x800 or 1366x768; avoid >1920x1080; try 1280x720 as a baseline if accuracy is poor. The API does **not** downscale computer-use tool_result screenshots; it rejects oversized ones. — [Computer use tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool); [Vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
- Reference demo (claude-quickstarts): `MAX_SCALING_TARGETS` = XGA 1024x768, WXGA 1280x800, FWXGA 1366x768. It picks the target whose aspect ratio is within 0.02 of the screen's. Screenshot delay 2.0 s after actions. Typing is done in 50-character chunks at 12 ms delay, with one screenshot afterwards. Zoom = crop the raw full-res capture + resize. (Linux/xdotool-based, not macOS.) — [claude-quickstarts computer.py](https://raw.githubusercontent.com/anthropics/claude-quickstarts/main/computer-use-demo/computer_use_demo/tools/computer.py)
- Claude Code built-in computer use (subscription): built-in MCP server `computer-use`, disabled by default, enabled via `/mcp`. Pro/Max/Ultra (Team/Enterprise in public beta). CLI on macOS 14+, interactive only (not `-p`). Per-app approval per session. Tiered control: view-only for browsers and trading platforms, click-only for terminals and IDEs, full for others. Terminal excluded from screenshots. Machine-wide lock (one session). Background mode on macOS 15+ with v2.1.340+. Not available via Bedrock/Vertex/Foundry. — [Claude Code docs: computer use](https://code.claude.com/docs/en/computer-use.md)

### Inferences
- What applies to subscription Claude Code: the image limits/tiers (model-side), the coordinate rules, the prompting tips, and the built-in computer-use MCP. What is API-only: the `computer_toolset_*` tool definitions, `transformations.oversized_image`, the Files API, and per-token pricing. A DIY harness on a subscription must deliver images via Read or MCP image results, and Claude Code may recompress them.
- A DIY Skill can still add value over the built-in server: AX/OCR-first observation, window crops, SoM overlays, deterministic scaling, use in `-p`/headless mode (where built-in computer use is unavailable), and finer control over what gets captured.

### Gaps
- The docs page was truncated, so the full "earlier tool versions" model mapping was not captured.
- No public documentation of the internal resolution or scaling Claude Code's built-in computer-use server uses.

## 6. Realistic loop speed and speed-ups

### Takeaway
Capture plus resize costs ~0.1–0.15 s locally. The dominant cost is the model turn (inference over a context containing images, plus tool-call overhead). No official seconds-per-cycle figure exists. Speed-ups: batch actions, smaller/cropped images, AX/OCR-first, a screenshot only at the end of an action batch, and offloading vision to cheaper/faster subagents.

### Cited Findings
- **[local test]** `screencapture` 0.07–0.08 s warm (0.31 s cold); `sips` resize+JPEG 0.05 s.
- Anthropic: "Claude can return several actions in one response, which saves round trips." Run them in order and stop at the first failure. End each group of actions with a screenshot for verification. Wait after actions (example 500 ms). The `wait` member pauses up to 300 s. — [Computer use tool docs](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool)
- The reference demo waits 2.0 s before each post-action screenshot. — [claude-quickstarts computer.py](https://raw.githubusercontent.com/anthropics/claude-quickstarts/main/computer-use-demo/computer_use_demo/tools/computer.py)
- Claude Code calls computer use "the broadest and slowest" path and prefers MCP/Bash/Chrome. — [Claude Code docs: computer use](https://code.claude.com/docs/en/computer-use.md)
- Images cost up to ~3x more tokens on high-res-tier models. Downsampling reduces cost and latency, and JPEG/WebP reduces request size and latency. — [Vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
- Peekaboo caches AX trees for ~1.5 s to speed up repeated observations. — [Peekaboo see.md](https://github.com/steipete/Peekaboo/blob/main/docs/commands/see.md)

### Inferences
- A realistic estimate (not sourced): several seconds to tens of seconds per observe→think→act cycle in Claude Code with Opus, dominated by model latency. That is far from Skydive-style live video.
- Speed-up options ranked by expected impact:
  1. Use AX/OCR text instead of a screenshot when possible.
  2. Make one script call execute a whole action sequence (click + type + key) and return the resulting state.
  3. Use window/region crops instead of full screen.
  4. Skip screenshots if a change-detection hash shows no change.
  5. Use a Haiku/Sonnet subagent that reads the screenshot and returns only a compact text description and coordinates. This keeps images out of the main context. Subagent context is separate in Claude Code, but I found no source benchmarking this pattern.
  6. Pick a faster model (Sonnet is also more click-precise than Opus 4.6 per Anthropic).

### Gaps
- No sourced measurement of per-turn latency for Claude Code with image inputs, or for the built-in computer-use server.
- No source on Haiku-subagent vision offloading for computer use in Claude Code.
- OpenAI Skydive was not researched here (out of scope for this researcher). The comparison point is only that Claude has no streaming-video input.
