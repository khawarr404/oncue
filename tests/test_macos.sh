#!/bin/bash
# The macOS paths, run on any system with stand-ins: listen.py recording through ffmpeg (avfoundation), the
# start-up checks for ffmpeg and the loopback device, setup.sh's checks, up.sh reporting a listener that
# could not start, notify.sh through osascript, and watch.sh / next-question.sh with BSD-like tools (a tail
# without --pid, a wc that pads its count). From a copy of the repo with a temporary ONCUE_HOME.
# No Mac, microphone, ffmpeg or speech model needed; needs python3 with numpy.
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
PY=$(command -v python3)
if ! "$PY" -c "import numpy" 2>/dev/null; then echo "SKIP macOS test (python3 has no numpy)"; exit 0; fi
WORK="$(mktemp -d)"
export ONCUE_HOME="$WORK/home" ONCUE_NO_POPUP=1 ONCUE_PORT=$((20000 + RANDOM % 20000))
export ONCUE_AUDIO=avfoundation ONCUE_TEST_WORK="$WORK"
unset ONCUE_MAC_SPEAKER ONCUE_MAC_MIC
FAIL=0
pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; FAIL=1; }
cleanup() {
  bash "$WORK/repo/skills/oncue/scripts/stop.sh" --all > /dev/null 2>&1
  [ -n "${SECOND:-}" ] && kill "$SECOND" 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT
wait_for() { for _ in $(seq 1 "${2:-40}"); do eval "$1" && return 0; sleep 0.25; done; return 1; }

cp -r "$REPO" "$WORK/repo"
S="$WORK/repo/skills/oncue/scripts"
H="$ONCUE_HOME"
mkdir -p "$WORK/bin" "$WORK/bsd" "$WORK/py" "$H/.venv/bin"
ln -s "$PY" "$H/.venv/bin/python"

# Fake ffmpeg. -list_devices: prints the device list in $WORK/devices like ffmpeg on macOS does (on stderr,
# then fails). Otherwise notes its arguments in $WORK/ffmpeg.args and plays 1.5 s of loud noise, then 1 s of
# silence, forever (16 kHz, 16-bit mono on stdout); with $WORK/ffmpeg.fail it fails like a refused device.
cat > "$WORK/bin/ffmpeg" <<'EOF'
#!/usr/bin/env python3
import os, sys, time
work = os.environ["ONCUE_TEST_WORK"]
if "-list_devices" in sys.argv:
    sys.stderr.write(open(os.path.join(work, "devices")).read())
    sys.exit(1)
with open(os.path.join(work, "ffmpeg.args"), "a") as f:
    f.write("|".join(sys.argv[1:]) + "\n")
if os.path.exists(os.path.join(work, "ffmpeg.fail")):
    sys.stderr.write("[avfoundation @ 0x1] Failed to create AV capture input device\n")
    sys.exit(1)
loud, quiet = os.urandom(48000), bytes(32000)
try:
    while True:
        sys.stdout.buffer.write(loud + quiet); sys.stdout.buffer.flush(); time.sleep(0.5)
except (BrokenPipeError, KeyboardInterrupt):
    pass
EOF
# Fake osascript: notes its arguments, one per line.
cat > "$WORK/bin/osascript" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" > "$ONCUE_TEST_WORK/osascript.args"
EOF
# BSD-like tail (no --pid) and wc (pads the count), as on macOS.
cat > "$WORK/bsd/tail" <<EOF
#!/bin/bash
for a in "\$@"; do case "\$a" in --pid*) echo "tail: illegal option -- -" >&2; exit 1 ;; esac; done
exec "$(command -v tail)" "\$@"
EOF
cat > "$WORK/bsd/wc" <<EOF
#!/bin/bash
printf '%8s\n' "\$("$(command -v wc)" "\$@")"
EOF
chmod +x "$WORK/bin/ffmpeg" "$WORK/bin/osascript" "$WORK/bsd/tail" "$WORK/bsd/wc"
# Fake faster_whisper: every piece of speech becomes the same line.
cat > "$WORK/py/faster_whisper.py" <<'EOF'
class _Seg:
    text = " Sam, is the roadmap ready?"
class WhisperModel:
    def __init__(self, *a, **k): pass
    def transcribe(self, audio, **k): return [_Seg()], None
EOF
export PATH="$WORK/bsd:$WORK/bin:$PATH" PYTHONPATH="$WORK/py"
printf 'Sam\n' > "$H/name.txt"

devices() {  # devices NAME...: the audio devices the fake ffmpeg lists
  { echo "[AVFoundation indev @ 0x7f8a] AVFoundation video devices:"
    echo "[AVFoundation indev @ 0x7f8a] [0] FaceTime HD Camera"
    echo "[AVFoundation indev @ 0x7f8a] [1] Capture screen 0"
    echo "[AVFoundation indev @ 0x7f8a] AVFoundation audio devices:"
    local i=0 d
    for d in "$@"; do echo "[AVFoundation indev @ 0x7f8a] [$i] $d"; i=$((i + 1)); done
    echo "[in#0 @ 0x6000] Error opening input: Input/output error"
  } > "$WORK/devices"
}
devices "BlackHole 2ch" "MacBook Pro Microphone"

# --- listen.py: recorder commands and start-up checks ---
"$PY" - "$S/listen.py" <<'PY' && pass "listen.py: ffmpeg commands, device list, missing ffmpeg or device" || fail "listen.py: macOS checks"
import importlib.util, shutil, sys
spec = importlib.util.spec_from_file_location("oncue_listen", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)

def refused(text):
    try:
        m.check_audio()
    except SystemExit as e:
        assert text in str(e), e
        return str(e)
    raise AssertionError(f"check_audio() passed, expected: {text}")

assert m.AUDIO == "avfoundation", m.AUDIO
cmd = m.recorder_cmd("speaker")
assert cmd[0] == "ffmpeg" and cmd[cmd.index("-i") + 1] == ":BlackHole 2ch", cmd
assert cmd[cmd.index("-f") + 1] == "avfoundation" and cmd[cmd.index("-ar") + 1] == "16000", cmd
assert cmd[cmd.index("-ac") + 1] == "1" and "s16le" in cmd and "-nostdin" in cmd and cmd[-1] == "-", cmd
mic = m.recorder_cmd("mic")
assert mic[mic.index("-i") + 1] == ":default", mic
assert m.mac_audio_devices() == ["BlackHole 2ch", "MacBook Pro Microphone"], m.mac_audio_devices()
m.check_audio()
m.MAC_SPEAKER = "blackhole"          # part of the name, any case
m.check_audio()
m.MAC_SPEAKER = "Loopback Audio"
msg = refused('MISSING: audio device "Loopback Audio"')
assert "brew install blackhole-2ch" in msg and "MacBook Pro Microphone" in msg, msg
which, shutil.which = shutil.which, lambda *a, **k: None
refused("MISSING: ffmpeg")
m.AUDIO = "pipewire"
refused("MISSING: pw-record")
shutil.which = which
speaker = m.recorder_cmd("speaker")
assert speaker[0] == "pw-record" and "{ stream.capture.sink=true }" in speaker, speaker
assert m.recorder_cmd("mic")[:2] == ["pw-record", "--rate"]
m.AUDIO = "wasapi"
refused("unknown ONCUE_AUDIO")
PY

# --- setup.sh: device found, device missing (a note, not a failure) ---
OUT=$(bash "$S/setup.sh" 2>&1); CODE=$?
[ "$CODE" = 0 ] && echo "$OUT" | grep -q "^ready: " && ! echo "$OUT" | grep -q "NOTE: audio device" \
  && pass "setup.sh: ffmpeg and loopback device found" || { fail "setup.sh: device found"; echo "$OUT"; }
devices "MacBook Pro Microphone"
OUT=$(bash "$S/setup.sh" 2>&1); CODE=$?
[ "$CODE" = 0 ] && echo "$OUT" | grep -q '^NOTE: audio device "BlackHole 2ch" not found' && echo "$OUT" | grep -q "^ready: " \
  && pass "setup.sh: missing loopback device noted" || { fail "setup.sh: device missing"; echo "$OUT"; }

# --- up.sh: without the loopback device the listener refuses to start, and up.sh says why at once ---
START=$SECONDS
bash "$S/up.sh" > "$WORK/up.out" 2>&1
grep -q '^listener: stopped\. .*MISSING: audio device "BlackHole 2ch"' "$WORK/up.out" && [ $((SECONDS - START)) -lt 20 ] \
  && [ ! -f "$H/run/listen.pid" ] && [ ! -f "$H/sessions/LATEST" ] \
  && pass "up.sh: no loopback device -> listener refuses, reason shown at once" || { fail "up.sh: no loopback device"; cat "$WORK/up.out"; }
bash "$S/stop.sh" --all > /dev/null

# --- up.sh on the macOS paths: ffmpeg recorders, BSD-like tail and wc ---
devices "BlackHole 2ch" "MacBook Pro Microphone"
: > "$WORK/ffmpeg.args"
bash "$S/up.sh" > "$WORK/up.out" 2>&1
PID=$(cat "$H/run/listen.pid" 2>/dev/null)
[ -n "$PID" ] && kill -0 "$PID" 2>/dev/null && pass "up.sh: listener running" || { fail "up.sh: listener"; cat "$WORK/up.out" "$H/run/listen.log"; }
T=$(cat "$H/sessions/LATEST" 2>/dev/null)
wait_for 'grep -q "THEM: Sam, is the roadmap ready?" "$T" 2>/dev/null && grep -q "ME: " "$T"'
grep -q "^\[..:..:..\] THEM: Sam, is the roadmap ready?" "$T" 2>/dev/null && grep -q "^\[..:..:..\] ME: " "$T" \
  && pass "listen.py: THEM and ME lines from ffmpeg" || fail "listen.py: transcript lines"
grep -q -- "-f|avfoundation|-i|:BlackHole 2ch|" "$WORK/ffmpeg.args" && grep -q -- "-f|avfoundation|-i|:default|" "$WORK/ffmpeg.args" \
  && [ "$(grep -c . "$WORK/ffmpeg.args")" = 2 ] \
  && pass "listen.py: loopback device and default mic recorded" || { fail "listen.py: ffmpeg arguments"; cat "$WORK/ffmpeg.args"; }
OUT=$(bash "$S/next-question.sh" 10)
echo "$OUT" | grep -q "^QUESTION .*THEM: Sam, is the roadmap ready?" && grep -q '^[0-9][0-9]*$' "$(dirname "$T")/.read_offset" \
  && pass "watch.sh + next-question.sh without tail --pid, padded wc" || { fail "next-question (BSD-like tools)"; echo "$OUT"; }
# A second watcher (a Monitor armed while up.sh's watcher runs) follows questions.log, and ends with the first.
bash "$S/watch.sh" > "$WORK/second.out" 2>&1 & SECOND=$!
wait_for '[ -s "$WORK/second.out" ]' 40 && grep -q "THEM: Sam, is the roadmap ready?" "$WORK/second.out" \
  && pass "watch.sh: second watcher follows the first (no tail --pid)" || { fail "watch.sh: second watcher"; cat "$WORK/second.out"; }

bash "$S/stop.sh" > /dev/null
sleep 1
kill -0 "$PID" 2>/dev/null && fail "stop.sh: listener still running" || pass "stop.sh: listener stopped"
pgrep -f "$WORK/bin/ffmpeg" > /dev/null && fail "stop.sh: recorder left running" || pass "stop.sh: ffmpeg recorders stopped"
grep -q "recorder stopped" "$H/run/listen.log" && { fail "listen.py: a normal stop reported as a fault"; cat "$H/run/listen.log"; } \
  || pass "listen.py: a normal stop is not reported as a fault"
wait_for '! kill -0 "$SECOND" 2>/dev/null' 20 && pass "watch.sh: second watcher ended with the first" || fail "watch.sh: second watcher still running"
wait_for '! pgrep -f "tail -n0 -F $(dirname "$T")" > /dev/null' 20 && pass "watch.sh: no tail left behind" \
  || { fail "watch.sh: tail left running"; pgrep -fl "tail -n0 -F"; }
SECOND=""
bash "$S/stop.sh" --all > /dev/null

# --- notify.sh: pop-up through osascript, the texts as arguments (never as script) ---
Q='Is "this" ok \ $(touch '"$WORK"'/pwned)?'
env -u ONCUE_NO_POPUP bash "$S/notify.sh" "$Q" "- first
- second"
A="$WORK/osascript.args"
grep -qxF "💬 $Q" "$A" 2>/dev/null && grep -qxF -- "- first" "$A" && grep -qxF -- "- second" "$A" \
  && grep -q "display notification (item 2 of argv) with title (item 1 of argv)" "$A" \
  && [ "$(grep -c "this" "$A")" = 1 ] && [ ! -e "$WORK/pwned" ] \
  && pass "notify.sh: osascript pop-up, texts passed as arguments" || { fail "notify.sh: osascript"; cat "$A" 2>/dev/null; }
grep -qF "**Q (" "$(dirname "$T")/answers.md" 2>/dev/null && pass "notify.sh: answers.md written" || fail "notify.sh: answers.md"

# --- other devices by name, --no-mic, and a recorder that stops by itself ---
devices "Loopback Audio" "USB Mic"
: > "$WORK/ffmpeg.args"
ONCUE_MAC_SPEAKER="Loopback Audio" ONCUE_MAC_MIC="USB Mic" bash "$S/up.sh" > "$WORK/up.out" 2>&1
wait_for '[ "$(grep -c . "$WORK/ffmpeg.args")" = 2 ]'
grep -q -- "-i|:Loopback Audio|" "$WORK/ffmpeg.args" && grep -q -- "-i|:USB Mic|" "$WORK/ffmpeg.args" \
  && pass "listen.py: ONCUE_MAC_SPEAKER and ONCUE_MAC_MIC" || { fail "listen.py: device settings"; cat "$WORK/up.out" "$WORK/ffmpeg.args"; }
bash "$S/stop.sh" --all > /dev/null
devices "BlackHole 2ch" "MacBook Pro Microphone"
: > "$WORK/ffmpeg.args"; touch "$WORK/ffmpeg.fail"
bash "$S/up.sh" --no-mic > "$WORK/up.out" 2>&1
wait_for 'grep -q "THEM: recorder stopped (ffmpeg, exit code 1)" "$H/run/listen.log"' 40 \
  && grep -q "Privacy & Security > Microphone" "$H/run/listen.log" && grep -q "Failed to create AV capture input device" "$H/run/listen.log" \
  && pass "listen.py: a recorder that stops by itself is reported with ffmpeg's error" || { fail "listen.py: recorder fault"; cat "$H/run/listen.log"; }
[ "$(grep -c . "$WORK/ffmpeg.args")" = 1 ] && pass "listen.py --no-mic: only the loopback device recorded" \
  || { fail "listen.py --no-mic"; cat "$WORK/ffmpeg.args"; }
rm -f "$WORK/ffmpeg.fail"

[ "$FAIL" = 0 ] || exit 1
