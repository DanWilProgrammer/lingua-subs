"""The plugin inside a real mpv, without a screen or sound.

Everything else is still made up: a tiny Python program stands in for
Whisper, another one for the translation service, and secret-tool is a
stand-in too. Skipped when mpv or ffmpeg is not installed.
"""
import glob, json, os, shutil, socket, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

from fake_mpv import PLUGIN, annotate, check

WHISPER = r'''
import json, os, sys, time
args = sys.argv[1:]
with open(os.environ["E2E_LOG"], "a") as log:
    log.write(json.dumps(args) + "\n")
out = args[args.index("--output_dir") + 1]
stem = os.path.splitext(os.path.basename(args[0]))[0]
said = ["hello there", "how are you today", "i am fine thanks", "what are we watching", "a test video", "goodbye now"] * 4
for i, text in enumerate(said):
    print("[00:%02d.000 --> 00:%02d.000] %s" % (i * 2, i * 2 + 2, text), flush=True)
    time.sleep(0.05)
# wait until the test has seen the live lines, like a long video would
release = os.environ["E2E_RELEASE"]
for _ in range(100):
    if os.path.exists(release):
        break
    time.sleep(0.1)
with open(os.path.join(out, stem + ".srt"), "w") as f:
    for i, text in enumerate(said):
        f.write("%d\n00:00:%02d,000 --> 00:00:%02d,000\n[SPEAKER_0%d]: %s\n\n" % (i + 1, i * 2, i * 2 + 2, i % 2, text))
'''


class FakeService(BaseHTTPRequestHandler):
    """Answers like an OpenAI-style chat service: every line comes back
    with "ES " in front of its translation."""
    seen = []
    answers = []

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        FakeService.seen.append((self.headers.get("Authorization"), body["model"]))
        if self.headers.get("Authorization") != "Bearer e2e-secret":
            self.send_response(401); self.end_headers(); return
        text = body["messages"][-1]["content"]
        if "GRAMMAR:" in body["messages"][0]["content"]:
            FakeService.answers.append(text)
            answer = "GRAMMAR: 8\nVOCABULARY: 7\nNATURALNESS: 6\nRELEVANCE: 9\nOVERALL: 8\nMISTAKES:\n- none\nBETTER: Hola, ¿qué tal?\nTIP: Bien."
        elif "speaker label" in body["messages"][0]["content"]:
            answer = "SPEAKER_00 = Narrator | role"
        else:
            lines = [l for l in text.splitlines() if " --> " in l and " | " in l]
            answer = "\n".join(f"{l} || ES {l.split(' | ', 1)[1].split(': ', 1)[-1]}" for l in lines)
        reply = json.dumps({"choices": [{"message": {"content": answer}}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(reply)

    def log_message(self, *args):
        pass


def ipc(sock_path, *command):
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(sock_path)
        s.sendall((json.dumps({"command": list(command)}) + "\n").encode())
        return json.loads(s.makefile().readline())


def test_in_real_mpv():
    print("a real mpv")
    if not (shutil.which("mpv") and shutil.which("ffmpeg")) or os.name == "nt":
        print("  skipped: needs mpv and ffmpeg")
        if sys.platform.startswith("linux"):
            annotate("warning", "The test in a real mpv was skipped: mpv or ffmpeg could not be installed")
        return
    home = tempfile.mkdtemp(prefix="lingua-mpv-")
    conf, cache, bin_dir = (os.path.join(home, d) for d in ("config", "cache", "bin"))
    for d in (os.path.join(conf, "scripts"), os.path.join(conf, "script-opts"), bin_dir):
        os.makedirs(d)
    shutil.copytree(PLUGIN, os.path.join(conf, "scripts", "lingua-subs"))
    # with LINGUA_UOSC pointing at an unpacked uosc release, our menus go through the real uosc
    uosc = os.environ.get("LINGUA_UOSC", "")
    if uosc and os.path.isdir(os.path.join(uosc, "scripts", "uosc")):
        shutil.copytree(os.path.join(uosc, "scripts", "uosc"), os.path.join(conf, "scripts", "uosc"))
        shutil.copytree(os.path.join(uosc, "fonts"), os.path.join(conf, "fonts"))
    video = os.path.join(home, "clip.mkv")
    subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=duration=50:size=160x120:rate=5",
                    "-f", "lavfi", "-i", "sine=duration=50", "-shortest", video], check=True)

    whisper = os.path.join(bin_dir, "whisper-ctranslate2")
    with open(whisper, "w") as f:
        f.write("#!" + sys.executable + "\n" + WHISPER)
    keyring = os.path.join(bin_dir, "secret-tool")
    with open(keyring, "w") as f:
        f.write('#!/bin/sh\ncase "$5" in e2e) echo e2e-secret ;; huggingface) echo hf_e2etoken ;; *) exit 1 ;; esac\n')
    for path in (whisper, keyring):
        os.chmod(path, 0o755)

    server = HTTPServer(("127.0.0.1", 0), FakeService)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    with open(os.path.join(conf, "script-opts", "lingua_subs.conf"), "w") as f:
        f.write(f"whisper_engine=ctranslate2\nwhisper_path={whisper}\ncache_dir={cache}\n"
                "hf_token=keychain:huggingface\nauto_speaker_names=yes\n")
    with open(os.path.join(conf, "script-opts", "lingua_subs_providers.conf"), "w") as f:
        f.write(f"e2e | http://127.0.0.1:{server.server_port}/v1 | keychain:e2e | fake-model\n")

    sock = os.path.join(home, "mpv.sock")
    log = os.path.join(home, "mpv.log")
    release = os.path.join(home, "release")
    env = dict(os.environ, PATH=bin_dir + os.pathsep + os.environ["PATH"], E2E_LOG=os.path.join(home, "whisper.log"),
               E2E_RELEASE=release)
    player = subprocess.Popen(["mpv", f"--config-dir={conf}", "--vo=null", "--ao=null", "--pause", "--keep-open=yes",
                               f"--input-ipc-server={sock}", f"--log-file={log}", video],
                              env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(100):
            if os.path.exists(sock):
                break
            time.sleep(0.1)
        time.sleep(1)
        ipc(sock, "script-message", "lingua-subs", "start", "Spanish")
        live = []
        for _ in range(80):
            live = [t.get("title") for t in ipc(sock, "get_property", "track-list")["data"] if t["type"] == "sub"]
            if live:
                break
            time.sleep(0.1)
        # the key is the file name and a short code from its size
        transcript = lambda: glob.glob(os.path.join(cache, "clip-*.srt"))
        live_before_done = bool(live) and not [t for t in transcript() if not t.endswith(".live.srt")]
        open(release, "w").close()
        deadline = time.time() + 30
        tracks = []
        while time.time() < deadline:
            tracks = [t.get("title") for t in ipc(sock, "get_property", "track-list")["data"] if t["type"] == "sub"]
            if glob.glob(os.path.join(cache, "clip-*.Spanish.done")) and glob.glob(os.path.join(cache, "clip-*.speakers.txt")):
                break
            time.sleep(0.3)
        ass = ""
        drawn = glob.glob(os.path.join(cache, "clip-*.Spanish.ass"))
        if drawn:
            ass = open(drawn[0], encoding="utf-8").read()
        whisper_args = json.loads(open(os.path.join(home, "whisper.log")).readline()) if os.path.exists(os.path.join(home, "whisper.log")) else []

        # answer a line by typing, the way a person would
        ipc(sock, "set_property", "time-pos", 3)
        time.sleep(0.3)
        ipc(sock, "keypress", "Alt+a")
        time.sleep(0.5)
        drag_in_box = ipc(sock, "get_property", "window-dragging")["data"]
        for key in ["h", "o", "l", "a", "SPACE", "x", "BS", "a", "m", "i", "g", "o"]:
            ipc(sock, "keypress", key)
            # at a person's pace: a busy CI machine can drop keys sent all at once
            time.sleep(0.05)
        time.sleep(0.5)
        ipc(sock, "keypress", "ENTER")
        for _ in range(40):
            if FakeService.answers:
                break
            time.sleep(0.1)
        paused = ipc(sock, "get_property", "pause")["data"]
        time.sleep(0.5)
        ipc(sock, "keypress", "ENTER")

        # every menu, as uosc gets it
        drag_in_menu, drag_after = [], []
        for _ in range(2):
            ipc(sock, "keypress", "Alt+g")
            time.sleep(1)
            drag_in_menu.append(ipc(sock, "get_property", "window-dragging")["data"])
            ipc(sock, "keypress", "ESC")
            time.sleep(0.5)
            drag_after.append(ipc(sock, "get_property", "window-dragging")["data"])
        ipc(sock, "script-message", "lingua-subs", "keys")
        time.sleep(0.5)

        # and the setup check, start to finish
        ipc(sock, "script-message", "lingua-subs", "doctor")
        time.sleep(4)
        ipc(sock, "keypress", "ESC")
        time.sleep(0.3)
        ipc(sock, "quit")
        player.wait(10)
    finally:
        if player.poll() is None:
            player.kill()
        server.shutdown()
    text = open(log, encoding="utf-8", errors="replace").read()
    ours = [l for l in text.splitlines() if "lingua_subs" in l]
    errors = [l for l in ours if "[e]" in l.lower() or "stack traceback" in l or "error" in l.lower()]

    check("the plugin loads all its modules", any("lingua_subs" in l for l in ours) and not errors, errors[:5] or text[-800:])
    check("lines show up while Whisper is still working", live_before_done, live)
    check("whisper-ctranslate2 gets the token from the keyring", "--hf_token" in whisper_args
          and whisper_args[whisper_args.index("--hf_token") + 1] == "hf_e2etoken", whisper_args)
    check("the translation service gets the key from the keyring", FakeService.seen
          and all(a == "Bearer e2e-secret" for a, _ in FakeService.seen), FakeService.seen[:3])
    check("translated subtitles are shown with the original underneath",
          "ES Hello there" in ass.replace("es hello", "ES Hello") or "ES hello there" in ass, ass[-600:])
    check("the subtitle track is selected", any(t and "Spanish" in t for t in tracks), tracks)
    check("answering: the key pauses, typing and Enter send the answer to be marked",
          paused and FakeService.answers and 'answers in Spanish: "hola amigo"' in FakeService.answers[-1], (paused, FakeService.answers))
    check("no problems were caught while answering or checking the setup", "Problem in" not in text,
          [l for l in text.splitlines() if "Problem in" in l][:3])
    if uosc:
        uosc_errors = [l for l in text.splitlines() if "[uosc]" in l and ("Lua error" in l or "stack traceback" in l)]
        check("uosc opens every lingua-subs menu without an error", not uosc_errors and "[uosc]" in text, uosc_errors[:3])
        check("window dragging is off while the menu is open, and back after",
              drag_in_menu == [False, False] and drag_after == [True, True], (drag_in_menu, drag_after))
    check("window dragging is off while the answer box is open", drag_in_box is False, drag_in_box)
    check("no key in mpv's log", "e2e-secret" not in text and "hf_e2etoken" not in text)
