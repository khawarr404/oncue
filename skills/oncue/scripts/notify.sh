#!/bin/bash
# Shows a suggested answer as a desktop pop-up and appends it to answers.md in the current session.
# Usage: notify.sh "question" "answer"   (ONCUE_NO_POPUP=1 skips the pop-up)
# A multi-line answer (a recap) keeps its lines: blank lines are dropped and the rest indented under it.
HOME_DIR="${ONCUE_HOME:-$HOME/oncue}"
F=$(cat "$HOME_DIR/sessions/LATEST" 2>/dev/null)
A=$(printf '%s\n' "$2" | sed '/^[[:space:]]*$/d' | sed '2,$s/^[[:space:]]*/    /')
[ -n "$F" ] && printf -- "- **Q (%s):** %s\n  **Say:** %s\n\n" "$(date +%H:%M:%S)" "$1" "$A" >> "$(dirname "$F")/answers.md"
if [ -z "$ONCUE_NO_POPUP" ]; then
  if command -v osascript >/dev/null; then
    # macOS. The texts are passed as arguments, never pasted into the script: they come from the call.
    osascript -e 'on run argv' -e 'display notification (item 2 of argv) with title (item 1 of argv)' \
      -e 'end run' "💬 $1" "$2" >/dev/null 2>&1
  elif command -v notify-send >/dev/null; then
    notify-send -u critical -a "OnCue" "💬 $1" "$2"
  fi
fi
true
