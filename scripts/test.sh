#!/bin/zsh
# Runs the unit tests. With Command Line Tools only (no Xcode), SwiftPM intermittently fails to find the
# Swift Testing macro plugin ("plugin for module 'TestingMacros' not found"); a retry resolves it.
cd "$(dirname "$0")/.."
for attempt in 1 2 3 4; do
  out=$(swift test "$@" 2>&1); code=$?
  if echo "$out" | grep -a -q "plugin for module 'TestingMacros' not found"; then continue; fi
  echo "$out" | grep -a -E "✘|error:|Test run with|recorded an issue" | cut -c1-400
  exit $code
done
echo "error: TestingMacros plugin not found after 4 attempts"; exit 1
