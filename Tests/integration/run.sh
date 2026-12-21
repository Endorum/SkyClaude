#!/bin/bash
# Integration test for SkyMac (no model involved): drives SkyTestBench through skyprobe and checks
# every actuator primitive and the perceiver against the bench's event log and state file.
# Needs a logged-in GUI session with Accessibility + Screen Recording for the calling terminal.
# Usage: tests/integration/run.sh [--no-build] [test-name-substring …]
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1

BUILD=1
if [ "${1:-}" = "--no-build" ]; then BUILD=0; shift; fi
if [ "$BUILD" = 1 ]; then
  if ! swift build >/tmp/skyclaude-it-build.log 2>&1; then
    grep -E "error" /tmp/skyclaude-it-build.log | head -20
    echo "FAIL: swift build (see /tmp/skyclaude-it-build.log)"
    exit 1
  fi
fi
BIN="$(swift build --show-bin-path)"
OUT="${SKY_IT_OUT:-$(mktemp -d /tmp/skyclaude-it.XXXXXX)}"
mkdir -p "$OUT"

pkill -x SkyTestBench 2>/dev/null && sleep 0.3
"$BIN/SkyTestBench" --log "$OUT/events.jsonl" --state "$OUT/state.json" >"$OUT/bench.log" 2>&1 &
BENCH=$!

cleanup() {
  "$BIN/skyprobe" release >/dev/null 2>&1      # never leave a button or modifier held
  kill "$BENCH" 2>/dev/null
  wait "$BENCH" 2>/dev/null
}
trap cleanup EXIT

python3 "$ROOT/tests/integration/bench_test.py" --bin "$BIN" --out "$OUT" "$@"
STATUS=$?
echo "artifacts: $OUT"
exit $STATUS
