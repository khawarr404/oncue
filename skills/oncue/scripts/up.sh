#!/bin/bash
# Starts everything detached and returns at once: the listener, the question watcher (writes questions.log)
# and the live dashboard. For agents that cannot keep a command running in the background or stream its
# output (Cursor, Codex, Gemini CLI, Copilot, ...). Then loop on next-question.sh.
# --answer also starts the standalone answerer (answer.py: your own model, e.g. Ollama, no coding agent
# needed). --float also opens the floating answer window (float.py: small, always on top; needs a desktop
# session and python3 with tkinter). Other arguments go to listen.py, e.g. --no-mic. Logs: $ONCUE_HOME/run/*.log
source "$(dirname "$0")/_lib.sh"
S="$SKILL_DIR/scripts"
ANSWER=0; FLOAT=0; LISTEN_ARGS=()
for a in "$@"; do
  case "$a" in
    --answer) ANSWER=1 ;;
    --float) FLOAT=1 ;;
    *) LISTEN_ARGS+=("$a") ;;
  esac
done
[ -x "$HOME_DIR/.venv/bin/python" ] || { echo "not set up yet: run scripts/setup.sh"; exit 1; }

if alive listen; then
  echo "listener: already running"
else
  rm -f "$HOME_DIR/sessions/LATEST"
  stop_pid watch > /dev/null   # a watcher left from an earlier meeting would follow the old transcript
  nohup "$HOME_DIR/.venv/bin/python" "$S/listen.py" "${LISTEN_ARGS[@]}" > "$RUN_DIR/listen.log" 2>&1 < /dev/null &
  LISTENER=$!
  echo "listener: started"
fi

if alive watch; then
  echo "watcher: already running"
else
  nohup bash "$S/watch.sh" > /dev/null 2> "$RUN_DIR/watch.log" < /dev/null &
  echo "watcher: started"
fi

if alive dashboard; then
  echo "dashboard: already running"
else
  nohup python3 "$S/dashboard.py" > "$RUN_DIR/dashboard.log" 2>&1 < /dev/null &
  echo "dashboard: started"
fi

if [ "$ANSWER" = 1 ]; then
  if alive answer; then
    echo "answerer: already running"
  else
    nohup python3 "$S/answer.py" > /dev/null 2>> "$RUN_DIR/answer.log" < /dev/null &
    echo "answerer: started (${ONCUE_PROVIDER:-ollama}; log $RUN_DIR/answer.log)"
  fi
fi

if [ "$FLOAT" = 1 ]; then
  if alive float; then
    echo "floating window: already running"
  elif [ "$(uname -s)" = Darwin ]; then
    echo "floating window: not started (not on macOS yet; use the dashboard's compact view: key C)"
  elif [ -z "${DISPLAY:-}" ]; then
    echo "floating window: not started (no desktop session: \$DISPLAY is not set)"
  elif ! python3 -c "import tkinter" 2>/dev/null; then
    echo "floating window: not started (python3 has no tkinter; Debian/Ubuntu: sudo apt install python3-tk)"
  else
    nohup python3 "$S/float.py" > /dev/null 2>> "$RUN_DIR/float.log" < /dev/null &
    echo "floating window: started"
  fi
fi

# Wait (up to 60 s, the speech model loads first) for the new meeting's transcript, or for the listener to
# give up (e.g. no recorder, or on macOS no loopback device).
gave_up() { [ -n "${LISTENER:-}" ] && ! kill -0 "$LISTENER" 2>/dev/null; }
for _ in $(seq 1 60); do
  F=$(latest_transcript); [ -n "$F" ] && [ -f "$F" ] && break
  gave_up && break
  sleep 1
done
F=$(latest_transcript)
if [ -n "$F" ]; then echo "transcript: $F"
elif gave_up; then echo "listener: stopped. $(tail -n 3 "$RUN_DIR/listen.log" 2>/dev/null)"
else echo "listener not ready yet; see $RUN_DIR/listen.log"; fi
echo "dashboard: http://127.0.0.1:${ONCUE_PORT:-8765}"
