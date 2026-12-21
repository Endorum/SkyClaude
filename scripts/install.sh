#!/bin/zsh
# Builds SkyClaude.app and links the CLI into ~/.local/bin.
#   scripts/install.sh [--dry-run]     (--dry-run only prints what would be done)
set -euo pipefail
cd "$(dirname "$0")/.."

DRY=0
[[ "${1:-}" == "--dry-run" ]] && DRY=1
TARGET="$PWD/build/SkyClaude.app/Contents/MacOS/skyclaude"
LINK="$HOME/.local/bin/skyclaude"

run() { if (( DRY )); then echo "would run: $*"; else "$@"; fi }

run scripts/build-app.sh

if [[ -e "$LINK" && ! -L "$LINK" ]]; then
  echo "error: $LINK exists and is not a symlink; not touching it. Remove it or link manually:" >&2
  echo "  ln -s \"$TARGET\" \"$LINK\"" >&2
  exit 1
fi
run mkdir -p "$(dirname "$LINK")"
run ln -sfn "$TARGET" "$LINK"
(( DRY )) || echo "linked $LINK -> $TARGET"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) echo "note: $HOME/.local/bin is not on your PATH" ;;
esac
