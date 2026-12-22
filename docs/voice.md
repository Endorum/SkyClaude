# Voice input

Push-to-talk: hold the key, speak, release; the text arrives about 1.6 s later. Everything runs on the Mac. The only
permission involved is Microphone.

## What was chosen

| Part | Choice | Why |
|---|---|---|
| Engine | whisper.cpp 1.9.6 from Homebrew, run as a subprocess | No Speech-framework permission, no Xcode needed. The build uses Metal; it has no Core ML support. |
| Model | `ggml-large-v3-turbo-q5_0.bin` (574 MB) | The only candidate that got German right (table below). |
| Language | "auto", decided by `ggml-base.bin` (148 MB) | whisper.cpp runs the encoder a second time to detect the language. With the large model that costs 1.2 s; with the base model 0.2 s. |
| Process | warm `whisper-server` child on a unix socket | 0.3 s faster per utterance than starting `whisper-cli` each time. Falls back to `whisper-cli` if the server fails. |
| Spoken replies | `AVSpeechSynthesizer`, German or English voice picked from the text | No download. Off by default (`speakReplies`). |

The target was 1.0 s from end of speech to text. The default misses it by about 0.6 s. The models that meet it get
German commands wrong too often to act on.

## Measurements

Apple M4, 16 GB, macOS 27.4, 2026-12-22. 15 commands (8 German, 7 English) synthesized with macOS voices (Anna, Eddy,
Flo, Samantha, Daniel), each also as a "noisy" variant (speech at 35 % level, room noise 12 dB below it), 0.7–4.7 s
long. Latency is the wall time of one `transcribe` call. The machine was running another agent's GUI tests at the same
time (load average 2–5), so idle latency should be somewhat lower.

| Configuration | Utterances wrong | WER German | WER English | Median | Max |
|---|---|---|---|---|---|
| **large-v3-turbo-q5_0, warm, base language ID (default)** | 1 of 30 | 0.034 | 0.071 | **1.59 s** | 3.03 s |
| same, `whisper-cli` per utterance | 1 of 30 | 0.034 | 0.071 | 1.92 s | 3.60 s |
| same, warm, language given (`de` / `en`) | 1 of 30 | 0.034 | 0.071 | 1.46 s | 1.57 s |
| same, warm, the model detects the language itself | 1 of 30 | 0.034 | 0.071 | 3.11 s | 3.34 s |
| medium-q5_0, warm | 8 of 30 | 0.150 | 0.143 | 1.40 s | 3.22 s |
| small-q5_1, warm | 8 of 30 | 0.185 | 0.143 | 0.64 s | 1.20 s |
| base, warm | 11 of 30 | 0.272 | 0.089 | 0.22 s | 0.31 s |

"Wrong" means over the word-error threshold of `Tests/voice/voicetest.py` (exact for short commands, one word in a
long one) or the wrong language. Silence, room noise, loud hiss and key clicks came back empty in every configuration.

- The one miss of the default: a single quiet "Stop" in noise is heard as "So…" and returned as nothing. The stop
  hotkey remains the reliable way to stop.
- Typical errors of the smaller models: "Öffne den Finger und zeige mir die ordentliche Dokumente" (small),
  "Kohle nach unten" (base), "stock" for "Stop" (small, medium).
- The 3 s maximum of the default is the fallback path: when the base model is less than 80 % sure of the language, the
  large model detects it itself (one more encoder pass).
- Encoder time per pass on this machine: turbo 1.2 s (the unquantized 1.6 GB file is no faster), medium 0.7 s,
  small 0.23 s, base 0.07 s. The encoder always processes a 30 s window, so latency hardly depends on how long you speak.
- Shortening that window (`--audio-ctx`) makes the turbo model repeat the sentence up to eight times. It is off
  (`VoiceConfig.shortAudioContext`).
- A vocabulary prompt ("Öffne Safari. Scroll down. Stop.") fixed the noisy "Stop" but turned "Scrolle nach unten" into
  "Scroll down". No prompt is set by default (`VoiceConfig.prompt`).

**These numbers are optimistic.** Synthetic voices are cleaner than a person at a laptop microphone: no accent, no
hesitation, no room echo. Nothing here was measured with a real microphone.

Reproduce: `Tests/voice/run.sh --all` (about 10 minutes; `scripts/setup-voice.sh --fast` plus a manual download of
`ggml-medium-q5_0.bin` for the comparison rows).

## Enabling it

1. `scripts/setup-voice.sh` installs whisper.cpp with Homebrew if missing and downloads both models (722 MB) to
   `~/Library/Application Support/SkyClaude/models/`, verifying size and SHA-256. Safe to run again.
2. `skyprobe voice-status` shows the binary, the model and the microphone permission. It never prompts.
3. The first use of voice input shows the macOS microphone prompt once. If it was denied: System Settings › Privacy &
   Security › Microphone. Started from Terminal, the permission belongs to Terminal; started as `SkyClaude.app`, to
   the app (its Info.plist and entitlements already carry the microphone entries).

Try it: `skyprobe listen` (records until 1.2 s of silence, then prints the text), `skyprobe transcribe file.wav`,
`skyprobe say "Hallo"`.

Settings, as environment variables until the app has a settings UI:

| Variable | Meaning |
|---|---|
| `SKYCLAUDE_VOICE_LANG` | `auto` (default), `de`, `en`. A fixed language saves 0.15 s and removes the 3 s fallback. |
| `SKYCLAUDE_WHISPER_MODEL` | Model file name in the models directory, or a path. `ggml-small-q5_1.bin` is the fast, less accurate option. |
| `SKYCLAUDE_WHISPER_PATH` | `whisper-cli` binary or the directory holding the whisper binaries. Otherwise `PATH`, `/opt/homebrew/bin`, `/usr/local/bin`. |

## How it works

- `MicrophoneRecorder` taps `AVAudioEngine`, converts to 16 kHz mono PCM16 and keeps at most 60 s. It reports a level
  20 times per second and fires `onAutoStop` after 1.2 s of quiet once speech was heard. The detector compares each
  50 ms frame with the background level, so a steady fan does not count as speech.
- `WhisperTranscriber` first checks that the recording contains anything that stands out from its background for at
  least 0.15 s. If not, it returns empty text without running whisper, which otherwise invents words for silence.
  It then asks the base model for the language, sends the audio to the warm server, and removes artefacts
  ("[BLANK_AUDIO]", "(Musik)", subtitle credits such as "Untertitel der Amara.org-Community").
- A result in a language other than German or English is transcribed again in the system language
  (`VoiceConfig.expectedLanguages`).
- The warm server holds about 830 MB of memory. It stops after 10 idle minutes and whenever SkyClaude exits or is
  killed. The next key press starts it again in about 3 s. The very first start after installing takes longer while
  Metal compiles its kernels (about 7 s).

## Limits

- Latency is 1.5–1.9 s, not the 1.0 s target, and 3 s when the language is unclear.
- The first utterance after a cold start waits for the model to load (about 3 s) unless `prewarm()` was called earlier.
- A single short word in noise can be lost.
- Mixed-language sentences are transcribed in one language. English app names inside German sentences worked
  ("Screenshot", "Safari", "Finder").
- Numbers come back as digits ("17 mal 23", sometimes "17x23").
- The energy thresholds of the recorder (speech above RMS 0.012 and 3× the background) are estimates. They have not
  been tried with a real microphone and may need tuning.
- The brew package also ships `parakeet-cli` (Parakeet TDT v3). It was not evaluated; it may be the way to reach 1 s.
