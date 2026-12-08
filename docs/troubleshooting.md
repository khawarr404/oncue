# Troubleshooting

| Problem | Fix |
|---|---|
| `MISSING: pw-record` | Your system has no PipeWire (or not its tools). Install `pipewire-bin` (Debian/Ubuntu) or `pipewire-utils` (Fedora). PulseAudio-only Linux and Windows are not supported yet; use paste mode. |
| `MISSING: ffmpeg` (macOS) | `brew install ffmpeg`. |
| `MISSING: audio device "BlackHole 2ch"` (macOS) | `brew install blackhole-2ch`, restart the Mac, and make a Multi-Output Device: see [platforms.md](../skills/oncue/references/platforms.md#macos). Another loopback device: set `ONCUE_MAC_SPEAKER` to its name. |
| macOS: no `THEM` lines | The call is not playing into BlackHole. Choose the Multi-Output Device as the sound output (and in the call app's speaker setting), then stop and start again. |
| macOS: `recorder stopped` in `~/oncue/run/listen.log`, or no lines at all | Your terminal app may not use the microphone. Allow it in System Settings > Privacy & Security > Microphone, then start again. |
| macOS: volume keys do nothing | A macOS limit of Multi-Output Devices. Set the volume before you switch to it, or per device in Audio MIDI Setup. |
| Transcript stays empty | Check `~/oncue/run/listen.log`. Is the call's audio playing through the default output? Switching headphones mid-call: stop, then start again. |
| My own words show as `THEM` | You are on speakers. Restart with `--no-mic`, or use headphones. |
| No alerts for questions to me | Add the ways your name gets misheard to `name.txt` (one per line), and project words to `topics.txt`. Say *"check transcript"* to catch up. |
| Too slow (answers lag) | `ONCUE_MODEL=base.en`, or tune `ONCUE_THREADS` (about your performance-core count). |
| Dashboard says "Dashboard offline" | Run `python3 skills/oncue/scripts/dashboard.py`; port in use: `--port 8766`. |
| `next-question.sh` prints a watcher warning | Run `scripts/up.sh` again; it only starts what is missing. |
| No pop-ups | Linux: install `notify-send` (`libnotify-bin`). macOS: allow notifications from Script Editor (System Settings > Notifications); they may be hidden while you share your screen. Answers still show in the chat and dashboard. |
| Quick-action button says "Not listening" | The listener is stopped; start OnCue again. |
| Dashboard page reloads when I press a button | The dashboard was restarted and the page had the old token; it reloads to get the new one. |
| No answers with `up.sh --answer` | Read `~/oncue/run/answer.log`. Ollama: is `ollama serve` running and the model pulled (`ollama pull llama3.2`)? Check with `python3 skills/oncue/scripts/answer.py --test`. |
| Answerer answers too slowly | Use a smaller model (`ONCUE_LLM_MODEL=llama3.2:1b`) or a hosted provider. |
| Skill not found by my agent | Check the folder for your tool in [setup.md](setup.md), and that the link points to the repo's `skills/oncue`. |
