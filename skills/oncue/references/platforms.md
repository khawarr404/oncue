# Platforms

The bundled scripts support **Linux with PipeWire** (most current distributions: Ubuntu 22.10+, Fedora 34+)
and **macOS** (with ffmpeg and a loopback audio device; new, reports welcome).

- Linux: the speaker output is captured with `pw-record -P '{ stream.capture.sink=true }'` and the mic with
  `pw-record`.
- macOS: both are captured with `ffmpeg -f avfoundation`, after the one-time audio setup below.

## macOS

macOS cannot record what the speakers play. The call's sound must also go to a loopback device: a virtual
input that carries whatever is played into it. The scripts expect
[BlackHole](https://github.com/ExistentialAudio/BlackHole) (free, open source) and record it with
`ffmpeg -f avfoundation -i ":BlackHole 2ch"`; the mic is `-i ":default"` (the system input).

One-time setup. Steps 2 to 4 are done by the user by hand; an agent cannot do them:

1. `brew install ffmpeg blackhole-2ch`, then restart the Mac (the BlackHole installer needs it).
2. Open **Audio MIDI Setup** (Applications > Utilities). Click **+** at the bottom left and choose
   **Create Multi-Output Device**. Tick your speakers or headphones and **BlackHole 2ch**. Keep the speakers
   or headphones as the primary (clock) device and tick **Drift Correction** for BlackHole.
3. Before a call, make the Multi-Output Device the sound output (System Settings > Sound > Output, or the
   sound menu in the menu bar). You hear the call as before and BlackHole gets a copy.
4. On the first start macOS asks whether your terminal app (Terminal, iTerm, VS Code, ...) may use the
   microphone. Allow it: recording BlackHole counts as a microphone too. To change it later: System
   Settings > Privacy & Security > Microphone.

Good to know:

- The volume keys do not work while a Multi-Output Device is the output (a macOS limit). Set the volume
  before you switch, or per device in Audio MIDI Setup.
- A call app with its own speaker setting (Zoom, Teams) must play to the system output or to the
  Multi-Output Device, not straight to the headphones.
- Other devices: `ONCUE_MAC_SPEAKER` names the loopback device (default `BlackHole 2ch`), `ONCUE_MAC_MIC`
  the microphone (default `default`). List the names with `ffmpeg -f avfoundation -list_devices true -i ""`.
- Pop-ups use `osascript` (Notification Centre). macOS may hide notifications while you share your screen;
  the dashboard always shows the answer.
- The floating answer window is not on macOS yet. Use the dashboard's compact view (`C`) in a small
  browser window beside the call.
- `ONCUE_AUDIO` (`pipewire` or `avfoundation`) overrides the recorder picked from the system.

## Not supported yet

Roadmap; contributions welcome, see CONTRIBUTING.md in the repository:
- **Windows:** record speaker output with WASAPI loopback (`soundcard` or `pyaudiowpatch` Python packages);
  pop-ups with a toast library (`win11toast`).
- **PulseAudio-only Linux:** `parec -d @DEFAULT_SINK@.monitor --rate 16000 --channels 1 --format s16le`.

## Speech model

faster-whisper on CPU, int8, `beam_size=1`, 6 threads, `vocab.txt` as `initial_prompt`. Audio goes to
`transcribe()` as a float32 numpy array (file decoding through PyAV is broken on some installs).

Benchmark, 2026-10-26, Intel Core Ultra 7 155H (Meteor Lake, 22 threads), no GPU: 5 clips of 5-7 s made
with `spd-say` and recorded from the speaker output, full of names and jargon from `vocab.txt`
(71 words). Seconds are per 7 s of audio.

| Model | beam 1 | beam 5 |
|---|---|---|
| `small.en` (default) | 87-92% words right, 1.5 s | 87%, 2.4 s |
| `large-v3-turbo` | 89%, 4.1 s | 89%, 4.6 s |
| `distil-large-v3` | 70%, 7.0 s | 72%, 6.4 s |

`small.en` stays the default: the large models are no more accurate on this jargon and too slow for a
live call (the aim is about 3 s per 7 s clip). `distil-large-v3` ignores the vocab hint. Beam 5 costs time
and gains nothing. Threads: 6 (about the performance-core count) was fastest; 8-16 threads spill onto the
efficiency cores and are slower (2.1-3.0 s). Override with `ONCUE_MODEL`, `ONCUE_BEAM`,
`ONCUE_THREADS`. On slow machines try `base.en`. For non-English meetings use a multilingual model
(`small`) and `--language`.

Known mis-hearings are fixed with data rather than a bigger model: add the word to `vocab.txt`, and for
the user's own name add each mis-hearing to `name.txt` (one per line) so questions still alert.
