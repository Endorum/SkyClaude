#!/bin/zsh
# Voice integration test: synthesizes spoken commands with macOS `say` (German and English voices), transcribes them
# with `skyprobe transcribe` and checks the word error rate per utterance; silence, hiss and clicks must come back empty.
# Uses no microphone and asks for no permission.
#
#   Tests/voice/run.sh          the default model; exit 1 if an utterance is over its threshold
#   Tests/voice/run.sh --all    plus every other candidate model found in the models directory (comparison only)
#
# Synthetic speech is cleaner than a person at a laptop microphone: treat the numbers as an upper bound on quality.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
OUT="${VOICE_TEST_OUT:-$HERE/out}"
MODELS_DIR="$HOME/Library/Application Support/SkyClaude/models"
DEFAULT_MODEL="ggml-large-v3-turbo-q5_0.bin"
mkdir -p "$OUT"

echo "==> building skyprobe"
PROBE="${SKYPROBE:-}"
if [[ -z "$PROBE" ]]; then
  (cd "$ROOT" && { swift build --product skyprobe 2>&1 || swift build --product skyprobe 2>&1; } | grep -E "error|Build complete" )
  PROBE="$ROOT/.build/debug/skyprobe"
fi
[[ -x "$PROBE" ]] || { echo "error: skyprobe not built"; exit 1; }
"$PROBE" voice-status >/dev/null || { "$PROBE" voice-status; echo "error: voice input is not set up (scripts/setup-voice.sh)"; exit 1; }

echo "==> synthesizing utterances"
python3 "$HERE/voicetest.py" generate "$OUT" || exit 1
FILES=(${(f)"$(python3 -c "import json,sys; print('\n'.join(m['file'] for m in json.load(open(sys.argv[1]))))" "$OUT/manifest.json")"})

run() {   # run LABEL MODEL [skyprobe flags…] → scores into $OUT/<label>.txt; returns the scorer's exit code
  local label=$1 model=$2; shift 2
  local base="$OUT/${${label//[^A-Za-z0-9._-]/_}//__/_}"
  if [[ -z "${VOICE_TEST_REUSE:-}" || ! -s "$base.jsonl" ]]; then   # VOICE_TEST_REUSE=1: rescore existing transcripts
    "$PROBE" transcribe "${FILES[@]}" --json --model "$model" "$@" > "$base.jsonl" 2> "$base.err"
  fi
  python3 "$HERE/voicetest.py" score "$OUT/manifest.json" "$base.jsonl" "$label" > "$base.txt"
  local code=$?
  TABLES+=("$base.txt")
  return $code
}

TABLES=()
echo "==> $DEFAULT_MODEL (warm server, language auto)"
run "turbo-q5 warm (default)" "$DEFAULT_MODEL" --server; RESULT=$?
grep -v "^SUMMARY" "${TABLES[-1]}"
echo "==> $DEFAULT_MODEL (whisper-cli per utterance)"
run "turbo-q5 cli, cold" "$DEFAULT_MODEL" || true

if [[ "${1:-}" == "--all" ]]; then
  echo "==> comparison runs"
  run "turbo-q5 warm, language given" "$DEFAULT_MODEL" --server --lang-by-file || true
  run "turbo-q5 warm, no language model" "$DEFAULT_MODEL" --server --no-langid || true
  for entry in "medium-q5:ggml-medium-q5_0.bin" "small-q5_1:ggml-small-q5_1.bin" "base:ggml-base.bin"; do
    name=${entry%%:*}; file=${entry#*:}
    if [[ -f "$MODELS_DIR/$file" ]]; then run "$name warm" "$file" --server || true; else echo "    ($file not installed; skipped)"; fi
  done
fi

python3 "$HERE/voicetest.py" summary "${TABLES[@]}"
echo
if [[ $RESULT -eq 0 ]]; then echo "voice test: PASS (default model)"; else echo "voice test: FAIL (default model) — see $OUT"; fi
exit $RESULT
