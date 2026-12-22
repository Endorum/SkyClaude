#!/bin/zsh
# Sets up local voice input: whisper.cpp from Homebrew plus the speech models. Safe to run again; it only fetches
# what is missing or damaged. Never touches the microphone permission (macOS asks on first use of voice input).
#
#   scripts/setup-voice.sh            default model (large-v3-turbo, best German) + language-ID model
#   scripts/setup-voice.sh --fast     also fetch the small model (≈3× faster, clearly less accurate in German)
set -u
cd "$(dirname "$0")/.."

MODELS_DIR="$HOME/Library/Application Support/SkyClaude/models"
BASE_URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main"
# name  bytes  sha256
MODELS=(
  "ggml-large-v3-turbo-q5_0.bin 574041195 394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"
  "ggml-base.bin 147951465 60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"
)
if [[ "${1:-}" == "--fast" ]]; then
  MODELS+=("ggml-small-q5_1.bin 190085487 ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb")
fi

echo "==> whisper.cpp"
if [[ -n "${SKYCLAUDE_WHISPER_PATH:-}" ]] || command -v whisper-cli >/dev/null || [[ -x /opt/homebrew/bin/whisper-cli || -x /usr/local/bin/whisper-cli ]]; then
  echo "    already installed"
else
  if ! command -v brew >/dev/null; then
    echo "error: Homebrew is not installed (https://brew.sh); install it, or set SKYCLAUDE_WHISPER_PATH to whisper-cli" >&2
    exit 1
  fi
  brew install whisper-cpp || { echo "error: brew install whisper-cpp failed" >&2; exit 1; }
fi

ok() {   # ok FILE BYTES SHA → 0 when the file is complete and intact
  [[ -f "$1" ]] || return 1
  [[ "$(stat -f %z "$1")" == "$2" ]] || return 1
  [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$3" ]]
}

mkdir -p "$MODELS_DIR"
for entry in "${MODELS[@]}"; do
  name=${entry%% *}; rest=${entry#* }; bytes=${rest%% *}; sha=${rest#* }
  file="$MODELS_DIR/$name"
  echo "==> $name ($((bytes / 1000000)) MB)"
  if ok "$file" "$bytes" "$sha"; then echo "    present, checksum ok"; continue; fi
  if [[ -f "$file" ]]; then echo "    present but damaged; fetching again"; mv -f "$file" "$file.part"; fi
  # A partial download larger than the real file cannot be resumed.
  if [[ -f "$file.part" && "$(stat -f %z "$file.part")" -gt "$bytes" ]]; then : > "$file.part"; fi
  for attempt in 1 2 3; do
    curl -fL -C - --retry 3 --retry-delay 2 --progress-bar -o "$file.part" "$BASE_URL/$name" && break
    echo "    download interrupted (attempt $attempt); resuming"
  done
  if ok "$file.part" "$bytes" "$sha"; then
    mv -f "$file.part" "$file"
    echo "    downloaded, checksum ok"
  else
    echo "error: $name is incomplete or its checksum does not match (got $(stat -f %z "$file.part" 2>/dev/null || echo 0) of $bytes bytes)." >&2
    echo "       Run this script again to resume; if it keeps failing, delete \"$file.part\"." >&2
    exit 1
  fi
done

echo "==> status"
PROBE=""
for candidate in .build/release/skyprobe .build/debug/skyprobe; do [[ -x $candidate ]] && { PROBE=$candidate; break; }; done
if [[ -z "$PROBE" ]]; then
  echo "    building skyprobe…"
  swift build --product skyprobe >/dev/null 2>&1 || swift build --product skyprobe >/dev/null 2>&1
  PROBE=.build/debug/skyprobe
fi
if [[ -x "$PROBE" ]]; then "$PROBE" voice-status; else echo "    (skyprobe could not be built; models are in $MODELS_DIR)"; fi
