"""Live meeting transcript for any call app (Google Meet, Zoom, Teams, ...) on Linux with PipeWire or macOS.

Records two streams: what the speakers play (other people, labelled THEM) and the microphone (labelled
ME). Linux records both with pw-record. macOS records with ffmpeg (avfoundation); it cannot record the
speaker output directly, so the call's sound must also play into a loopback device such as BlackHole
(see references/platforms.md). Cuts speech at pauses, transcribes each piece locally with
faster-whisper, and appends lines like "[10:02:13] THEM: why did you choose this tool?" to
$ONCUE_HOME/sessions/<date-time>/transcript.txt. The path of the newest transcript is written
to sessions/LATEST. Nothing leaves the machine.

Usage: python listen.py [--model small.en] [--no-mic] [--language en]
Env: ONCUE_MODEL, ONCUE_BEAM, ONCUE_THREADS override the defaults. ONCUE_AUDIO picks the recorder
(pipewire or avfoundation; default by system). macOS: ONCUE_MAC_SPEAKER is the loopback device that carries
the call's sound ("BlackHole 2ch"), ONCUE_MAC_MIC the microphone ("default": the system input).
Writes its process id to $ONCUE_HOME/run/listen.pid while running.
Stop with Ctrl+C or scripts/stop.sh; the transcript stays.
"""
import argparse
import datetime as dt
import json
import os
import queue
import re
import shutil
import signal
import subprocess
import sys
import threading
from pathlib import Path

import numpy as np
from faster_whisper import WhisperModel

HOME = Path(os.environ.get("ONCUE_HOME") or Path.home() / "oncue")
RATE = 16000
FRAME = RATE // 10            # 100 ms
SILENCE_RMS = 0.006           # below this a frame counts as silence
PAUSE_FRAMES = 7              # 0.7 s of silence ends a piece of speech
MIN_SPEECH = 1.0              # seconds; shorter pieces are ignored
MAX_SPEECH = 20.0             # seconds; longer speech is cut here
# Picked by benchmark on an Intel Core Ultra 7 155H (CPU, int8): see references/platforms.md.
DEFAULT_MODEL = "small.en"
BEAM = int(os.environ.get("ONCUE_BEAM") or 1)
# About the number of performance cores: more threads spill onto efficiency cores and get slower.
THREADS = int(os.environ.get("ONCUE_THREADS") or min(6, os.cpu_count() or 4))
PID_FILE = HOME / "run" / "listen.pid"
# The recorder: "pipewire" (Linux, pw-record) or "avfoundation" (macOS, ffmpeg).
AUDIO = os.environ.get("ONCUE_AUDIO") or ("avfoundation" if sys.platform == "darwin" else "pipewire")
MAC_SPEAKER = os.environ.get("ONCUE_MAC_SPEAKER") or "BlackHole 2ch"
MAC_MIC = os.environ.get("ONCUE_MAC_MIC") or "default"
RECORDERS = []                # recorder processes (pw-record or ffmpeg), stopped on exit
STOPPING = threading.Event()  # set by shutdown(), so a recorder that ends then is not reported as a fault


def recorder_cmd(source):
    """The command that writes one stream ("speaker" or "mic") to stdout as 16 kHz, 16-bit, mono PCM."""
    if AUDIO == "avfoundation":
        device = MAC_SPEAKER if source == "speaker" else MAC_MIC
        return ["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-f", "avfoundation", "-i", f":{device}",
                "-ac", "1", "-ar", str(RATE), "-f", "s16le", "-flush_packets", "1", "-"]
    extra = ["-P", "{ stream.capture.sink=true }"] if source == "speaker" else []
    return ["pw-record", *extra, "--rate", str(RATE), "--channels", "1", "--format", "s16", "-"]


def mac_audio_devices():
    """Names of the audio input devices ffmpeg can record from on macOS (empty if the list cannot be read)."""
    listing = subprocess.run(["ffmpeg", "-hide_banner", "-f", "avfoundation", "-list_devices", "true", "-i", ""],
                             stdin=subprocess.DEVNULL, capture_output=True, text=True).stderr
    names, audio = [], False
    for line in listing.splitlines():
        if "audio devices" in line or "video devices" in line:
            audio = "audio devices" in line
            continue
        m = re.search(r"\]\s*\[\d+\]\s*(.+)$", line)
        if audio and m:
            names.append(m[1].strip())
    return names


def check_audio():
    """Stop with a plain message when the recorder, or on macOS the loopback device, is missing."""
    if AUDIO == "avfoundation":
        if not shutil.which("ffmpeg"):
            sys.exit("MISSING: ffmpeg (brew install ffmpeg). See references/platforms.md")
        names = mac_audio_devices()
        if names and not any(MAC_SPEAKER.lower() in n.lower() for n in names):
            sys.exit(f'MISSING: audio device "{MAC_SPEAKER}". macOS cannot record the speaker output directly: '
                     "install BlackHole (brew install blackhole-2ch, then restart) and play the call through a "
                     "Multi-Output Device that includes it. See references/platforms.md. "
                     f"Devices found: {', '.join(names)}")
    elif AUDIO != "pipewire":
        sys.exit(f"unknown ONCUE_AUDIO: {AUDIO} (pipewire or avfoundation)")
    elif not shutil.which("pw-record"):
        sys.exit("MISSING: pw-record (PipeWire). See references/platforms.md")


def record(label, cmd, out_q):
    """Read one recorder stream and put finished speech pieces on the queue."""
    # ffmpeg (quiet except for errors) may say why it stopped; that lands in run/listen.log.
    errors = None if AUDIO == "avfoundation" else subprocess.DEVNULL
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=errors, env=dict(os.environ))
    RECORDERS.append(proc)
    buf, quiet, talking = [], 0, False
    while True:
        raw = proc.stdout.read(FRAME * 2)
        if not raw:
            break
        frame = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768
        if np.sqrt(np.mean(frame ** 2)) > SILENCE_RMS:
            talking, quiet = True, 0
        elif talking:
            quiet += 1
        if talking:
            buf.append(frame)
        length = len(buf) * FRAME / RATE
        if talking and (quiet >= PAUSE_FRAMES or length >= MAX_SPEECH):
            if length >= MIN_SPEECH:
                out_q.put((label, dt.datetime.now(), np.concatenate(buf)))
            buf, quiet, talking = [], 0, False
    if not STOPPING.wait(1.0):  # not stop.sh (which stops the recorders just before the listener): a fault
        hint = ""
        if AUDIO == "avfoundation":
            hint = (" Check that your terminal app may use the microphone (System Settings > Privacy & Security > "
                    "Microphone) and that the device exists (references/platforms.md).")
        print(f"{label}: recorder stopped ({cmd[0]}, exit code {proc.wait()}).{hint}", flush=True)


def shutdown(*_):
    """Stop the recorders and remove the pid file (on Ctrl+C, SIGTERM from stop.sh, or normal exit)."""
    STOPPING.set()
    for proc in RECORDERS:
        if proc.poll() is None:
            proc.terminate()
    try:
        if PID_FILE.read_text().strip() == str(os.getpid()):
            PID_FILE.unlink()
    except OSError:
        pass
    sys.exit(0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default=os.environ.get("ONCUE_MODEL") or DEFAULT_MODEL)
    ap.add_argument("--language", default="en")
    ap.add_argument("--no-mic", action="store_true", help="only transcribe other people")
    args = ap.parse_args()
    check_audio()

    vocab_file = HOME / "vocab.txt"
    vocab = vocab_file.read_text().strip() if vocab_file.exists() else ""
    session = HOME / "sessions" / dt.datetime.now().strftime("%Y-%m-%d-%H%M")
    session.mkdir(parents=True, exist_ok=True)
    out = session / "transcript.txt"
    (HOME / "sessions" / "LATEST").write_text(str(out) + "\n")
    # For the dashboard: which model and settings this meeting uses.
    (session / "session.json").write_text(json.dumps({"model": args.model, "beam": BEAM, "mic": not args.no_mic,
                                                       "started": dt.datetime.now().isoformat(timespec="seconds")}))

    PID_FILE.parent.mkdir(parents=True, exist_ok=True)
    PID_FILE.write_text(str(os.getpid()))
    signal.signal(signal.SIGTERM, shutdown)

    model = WhisperModel(args.model, device="cpu", compute_type="int8", cpu_threads=THREADS)
    q = queue.Queue()
    threading.Thread(target=record, args=("THEM", recorder_cmd("speaker"), q), daemon=True).start()
    if not args.no_mic:
        threading.Thread(target=record, args=("ME", recorder_cmd("mic"), q), daemon=True).start()
    print(f"listening -> {out}", flush=True)

    with open(out, "a", buffering=1) as f:
        while True:
            label, when, audio = q.get()
            # Pass audio as an array: some PyAV versions break faster-whisper's file decoding.
            segs, _ = model.transcribe(audio, beam_size=BEAM, vad_filter=True, language=args.language,
                                       initial_prompt=vocab or None)
            text = " ".join(s.text.strip() for s in segs).strip()
            if text:
                f.write(f"[{when:%H:%M:%S}] {label}: {text}\n")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        shutdown()
