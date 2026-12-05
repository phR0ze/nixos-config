"""Speak Claude Code replies with a local Kokoro voice. See `jarvis help`."""
import fcntl, json, os, re, signal, subprocess, sys
from pathlib import Path

HOME = Path.home()
# jarvis.nix replaces the placeholder with the Kokoro model's store path
MODEL = Path(os.environ.get("JARVIS_MODEL") or "@kokoro@")
CONF = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "jarvis-tts"
RUN = Path(os.environ["XDG_RUNTIME_DIR"])
DEFAULT_SCALE = 0.75  # Kokoro length scale, lower is faster
DEFAULT_SID = 24      # bm_daniel
# Claude Code entrypoints of scripted runs, which aren't spoken: `claude -p` (sdk-cli), the Agent
# SDKs (sdk-*), `claude mcp serve` and GitHub Actions. Interactive sessions in a terminal (cli) or
# an app, which names its own entrypoint, are.
SCRIPTED = ("sdk-", "mcp", "claude-code-github-action")
USAGE = """usage: jarvis <command>
  hook [TEXT]  read Claude Code Stop hook JSON on stdin and speak the reply, after TEXT if given
  say TEXT     speak text
  stop         stop everything being spoken or queued
  on | off     enable or disable speaking replies, off also stops what is being spoken
  toggle       switch between on and off and show a desktop notification
  speed [N]    show or set the length scale, 0.5-2.0, lower is faster

$JARVIS_MODEL replaces the packaged Kokoro model directory, e.g. to try another version.
$JARVIS_WAV=FILE writes the speech to a WAV file instead of playing it."""


def scale():
    try:
        value = float((CONF / "speed").read_text())
        return value if 0.5 <= value <= 2.0 else DEFAULT_SCALE
    except (OSError, ValueError):
        return DEFAULT_SCALE


def speakable(md):
    out, fence = [], None
    for line in md.splitlines():
        m = re.match(r"\s*(`{3,}|~{3,})", line)
        if m:
            mark = m.group(1)
            if fence is None:
                fence = mark
            elif mark[0] == fence[0] and len(mark) >= len(fence):
                fence = None
            continue
        if fence or re.match(r"\s*\|", line) or re.match(r"\s*([-*_]\s*){3,}$", line):
            continue
        out.append(line)
    text = "\n".join(out)
    text = re.sub(r"<!--.*?-->|</?[a-zA-Z][^>\n]*>", "", text, flags=re.S)
    text = re.sub(r"!\[[^\]]*\]\([^)]*\)", "", text)
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"https?://\S*[^\s.,;:!?)]", "link", text)
    # Say only the last part of a path
    text = re.sub(r"(?<![\w.])(?:~|\.{1,2})?/(?:[\w.@+-]+/)+([\w.@+-]*)", r"\1", text)
    lines = []
    for line in text.splitlines():
        line = re.sub(r"^\s*(?:>\s*)*(?:#+\s+|[-*+]\s+(?:\[[ xX]\]\s+)?|\d+[.)]\s+)?", "", line)
        line = re.sub(r"[*`]+|~~", "", line)
        line = re.sub(r"\s*(?:→|->|=>)\s*", " to ", line)
        line = re.sub(r"[\U0001F000-\U0001FAFF☀-➿️]", "", line).strip()
        if line:
            lines.append(line if line[-1] in ".!?:,;" else line + ".")
    return "\n".join(lines)


def speak(text):
    import numpy as np
    import sherpa_onnx as so

    lock = open(RUN / "jarvis-tts.lock", "w")
    pidfile = RUN / f"jarvis-tts.{os.getpid()}.pid"
    pidfile.touch()  # registered before waiting, so stop also clears the queue
    player = None

    def quit_now(*_):
        if player:
            player.kill()
        pidfile.unlink(missing_ok=True)
        os._exit(0)

    signal.signal(signal.SIGTERM, quit_now)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)  # one thread speaks at a time
        if os.environ.get("JARVIS_HOOK") and (CONF / "off").exists():
            return
        tts = so.OfflineTts(so.OfflineTtsConfig(
            model=so.OfflineTtsModelConfig(
                kokoro=so.OfflineTtsKokoroModelConfig(
                    model=str(MODEL / "model.onnx"), voices=str(MODEL / "voices.bin"),
                    tokens=str(MODEL / "tokens.txt"), data_dir=str(MODEL / "espeak-ng-data"),
                    lexicon=str(MODEL / "lexicon-gb-en.txt"), length_scale=scale()),
                num_threads=6),
            max_num_sentences=1))
        wav = None
        if os.environ.get("JARVIS_WAV"):  # debugging: write the speech to a file, don't play it
            import wave
            wav = wave.open(os.environ["JARVIS_WAV"], "wb")
            wav.setnchannels(2)
            wav.setsampwidth(2)
            wav.setframerate(tts.sample_rate)
        else:
            # PipeWire's own player: mpv appends ~100 ms of loud noise to raw audio from a pipe
            player = subprocess.Popen(
                ["pw-cat", "--playback", "--raw", f"--rate={tts.sample_rate}", "--channels=2",
                 "--format=s16", "-"],
                stdin=subprocess.PIPE)

        def chunk(samples, _progress):
            # Stereo, not Kokoro's mono: PipeWire plays mono on a surround output's center
            # channel only, which is silent when the speakers are on the front jack
            pcm = np.repeat((np.clip(samples, -1, 1) * 32767).astype("<i2"), 2).tobytes()
            if wav:
                wav.writeframes(pcm)
                return 1
            try:
                player.stdin.write(pcm)
                player.stdin.flush()
            except BrokenPipeError:
                return 0
            return 1

        tts.generate(text, sid=DEFAULT_SID, speed=1.0, callback=chunk)
        if wav:
            wav.close()
            return
        try:
            player.stdin.close()
        except BrokenPipeError:
            pass
        player.wait()
    finally:
        pidfile.unlink(missing_ok=True)


def stop():
    for pidfile in RUN.glob("jarvis-tts.*.pid"):
        pid = int(pidfile.name.split(".")[1])
        try:
            cmd = Path(f"/proc/{pid}/cmdline").read_bytes()
            if b"jarvis.py" in cmd:  # never signal a reused pid
                os.kill(pid, signal.SIGTERM)
                continue
        except (OSError, ProcessLookupError):
            pass
        pidfile.unlink(missing_ok=True)


def set_muted(muted):
    CONF.mkdir(parents=True, exist_ok=True)
    if muted:
        (CONF / "off").touch()
        stop()
    else:
        (CONF / "off").unlink(missing_ok=True)


def toggle():
    muted = not (CONF / "off").exists()
    set_muted(muted)
    # Feedback for a keyboard shortcut, which has no terminal; replaces the previous one
    try:
        subprocess.run(
            ["notify-send", "--app-name=Jarvis", "--expire-time=1500",
             "--hint=string:x-canonical-private-synchronous:jarvis",
             f"--icon=audio-volume-{'muted' if muted else 'high'}",
             "Jarvis muted" if muted else "Jarvis unmuted"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        pass


def main(argv):
    cmd = argv[0] if argv else "help"
    if cmd == "hook":
        data = json.load(sys.stdin)
        entrypoint = os.environ.get("CLAUDE_CODE_ENTRYPOINT", "")
        if entrypoint.startswith(SCRIPTED) or (CONF / "off").exists():
            return
        text = speakable(data.get("last_assistant_message") or "")
        announcement = speakable(" ".join(argv[1:]))
        if text and announcement:
            text = f"{announcement}\n{text}"
        if text:
            # Detach: Claude terminates hook processes when its session exits
            child = subprocess.Popen(
                [sys.executable, "-I", os.path.abspath(__file__), "speak-stdin"],
                stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                start_new_session=True, env={**os.environ, "JARVIS_HOOK": "1"})
            child.stdin.write(text.encode())
            child.stdin.close()
    elif cmd == "speak-stdin":
        speak(sys.stdin.read())
    elif cmd == "say" and len(argv) > 1:
        speak(speakable(" ".join(argv[1:])))
    elif cmd == "stop":
        stop()
    elif cmd in ("on", "off"):
        set_muted(cmd == "off")
    elif cmd == "toggle":
        toggle()
    elif cmd == "speed":
        if len(argv) > 1:
            value = float(argv[1])
            if not 0.5 <= value <= 2.0:
                sys.exit("speed must be between 0.5 and 2.0")
            CONF.mkdir(parents=True, exist_ok=True)
            (CONF / "speed").write_text(f"{value}\n")
        print(scale())
    elif cmd == "text":  # debugging: show what would be spoken
        print(speakable(sys.stdin.read()))
    else:
        print(USAGE)


main(sys.argv[1:])
