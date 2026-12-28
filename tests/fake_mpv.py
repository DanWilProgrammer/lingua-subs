"""A fake mpv to run the plugin in (LuaJIT through lupa).

Player starts one mpv session with the plugin loaded. Everything the
plugin would run (Whisper, curl, yt-dlp, Anki, keyrings) is answered
here in Python, and what it asked for is recorded so tests can check it.
The Lua half of the fake lives in fake_mpv.lua.
"""
import base64, json, os, re, sys, tempfile, zipfile

try:
    if os.environ.get("LINGUA_LUA51"):  # to try the Mac's way on Linux
        raise ImportError
    import lupa.luajit21 as lupa    # what mpv itself uses
except ImportError:
    import lupa.lua51 as lupa       # close enough where lupa has no LuaJIT (Macs with Apple chips)

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
PLUGIN = os.path.join(ROOT, "lingua-subs")
VIDEO = "abc123XYZ_-"
failures = []
checks = 0


def check(name, ok, detail=""):
    """One line per check. A failure also shows where the check is and
    the detail given, which is usually what the plugin did instead."""
    global checks
    checks += 1
    if ok:
        print("  ok   " + name)
        return
    caller = sys._getframe(1)
    where = f"{os.path.basename(caller.f_code.co_filename)}:{caller.f_lineno}"
    print(f"  FAIL {name}\n       at {where}\n       got {str(detail)[:600]}")
    failures.append(f"{name} ({where})")
    annotate("error", name + " - got " + str(detail)[:300], caller.f_code.co_filename, caller.f_lineno)


def annotate(level, text, path=None, line=None):
    """On GitHub, also put the problem on the run's summary page, so
    nobody has to dig through the log to see what went wrong."""
    if not os.environ.get("GITHUB_ACTIONS"):
        return
    text = text.replace("%", "%25").replace("\r", "").replace("\n", "%0A")
    where = f" file={os.path.relpath(path, ROOT)},line={line}" if path else ""
    print(f"::{level}{where}::{text}", flush=True)


class Player:
    """One mpv session with the plugin loaded."""

    no_subfolders = False

    def __init__(self, home, conf="", providers=True, path=None):
        self.home = home
        self.conf_dir = os.path.join(home, "config")
        self.cache = os.path.join(home, "cache")
        os.makedirs(os.path.join(self.conf_dir, "script-opts"), exist_ok=True)
        os.makedirs(os.path.join(self.conf_dir, "scripts", "uosc"), exist_ok=True)
        with open(os.path.join(self.conf_dir, "script-opts", "lingua_subs.conf"), "w") as f:
            f.write("cache_dir=" + self.cache + "\ncards_file=" + os.path.join(home, "lingua-subs cards.tsv")
                    + "\nexport_dir=" + os.path.join(home, "export") + "\n"
                    # tips would land between a test's action and the message it checks
                    + ("" if "tips=" in conf else "tips=no\n")
                    + conf)
        ppath = os.path.join(self.conf_dir, "script-opts", "lingua_subs_providers.conf")
        if providers and not os.path.exists(ppath):
            with open(ppath, "w") as f:
                f.write("# name | url | key | models\nfirst | https://one.example/v1 | k1 | model-a, model-b\n"
                        "local | http://localhost:11434/v1 |  | llama\n")
        self.requests = []          # (model, kind)
        self.fail_models = {}       # model -> "daily" | "error" | "network"
        self.names_reply = ("SPEAKER_00 = Maya | maya what do you think\n"
                            "SPEAKER_01 = Theo | theo are you ready for this\nSPEAKER_02 = Theo |")
        self.review_reply = "none"
        # real sentences instead of the made-up ones, for pictures of the plugin
        self.lookup_reply = "MEANING: the first letter\nBASE: xalpha (noun)\nEXAMPLE: xalpha xis xgood.\nTRANSLATION: Alpha is good."
        self.split_reply = "今日\nは\nいい\n天気"
        self.translations = {}      # original line -> its translation
        self.latin = {}             # text -> the same in Latin letters, as the AI writes it
        self.newest = None          # the version GitHub says is newest; None: GitHub can't be reached
        self.update_files = {"lingua-subs/main.lua": "-- new main", "lingua-subs/lib/settings.lua": 'S.VERSION = "9.0.0"'}
        self.left_out = {}          # original line -> how many more answers leave it out
        self.whisper = None         # pending whisper callback
        self.whisper_args = None
        self.menus = []
        self.anki = []              # notes added
        self.anki_open = True
        self.anki_decks = ["Standaard", "Spanish::Vocab"]
        self.anki_models = ["Basis"]
        self.seen_files = []
        self.video_info = None
        self.keyring, self.keyring_calls, self.revealed = {}, [], []
        self.unlocks = 0
        self.ran, self.pending, self.handle = [], {}, 0
        self.launched, self.clipboard, self.ffmpeg_runs = [], None, []
        self.answer_reply = ("GRAMMAR: 7\nVOCABULARY: 6\nNATURALNESS: 5\nRELEVANCE: 9\nOVERALL: 7\n"
                             "MISTAKES:\n- es bueno -> está bien: 'estar' for how something is\n"
                             "BETTER: Creo que está bien.\nTIP: Use estar for states.")
        self.voice_text = "yo creo que es bueno"
        self.models_reply = (200, ["model-a", "model-b"])
        self.model_checks = []
        self.ytdl_version, self.ytdl_broken, self.ytdl_updates = "2099.01.01", False, 0
        # every yt-dlp run; links_expired: the links in mpv's answer no longer
        # work; bot_check: YouTube wants proof the connection is not a bot
        self.ytdl_calls, self.links_expired, self.bot_check = [], False, False
        self.whisper_works, self.whisper_refuses, self.has_ffmpeg, self.no_mp3 = True, False, True, False
        self.recording = None
        self.anki_fields = {}
        self.styling_updates, self.media = [], []
        self.programs = {
            "curl": self.fake_curl, "yt-dlp": self.fake_ytdlp, "secret-tool": self.fake_keyring,
            "security": self.fake_keyring, "xdg-open": self.fake_open, "open": self.fake_open,
            "explorer": self.fake_open, "anki": self.fake_open, "flatpak": self.fake_open,
            "powershell": self.fake_powershell, "faster-whisper*": self.fake_whisper,
            "whisper-ctranslate2": self.fake_whisper, "ffmpeg": self.fake_ffmpeg,
            "clip": self.fake_clipboard, "pbcopy": self.fake_clipboard, "pbpaste": self.fake_clipboard,
            "wl-copy": self.fake_clipboard, "wl-paste": self.fake_clipboard, "xclip": self.fake_clipboard,
            "tar": self.fake_tar,
        }
        # PATH holds a stand-in file for each of them, so the plugin can see
        # they are there before it starts them, as it does on a real system
        self.path_dir = os.path.join(home, "bin")
        os.makedirs(self.path_dir, exist_ok=True)
        for name in list(self.programs) + ["faster-whisper-xxl"]:
            if not name.endswith("*"):
                open(os.path.join(self.path_dir, name), "a").close()
        self.L = lupa.LuaRuntime(unpack_returned_tuples=True)
        g = self.L.globals()
        g.py = self
        g.FAKE_PATH = self.path_dir
        g.PLUGIN, g.CONF = PLUGIN, self.conf_dir
        g.VIDEO_PATH = path or ("https://www.youtube.com/watch?v=" + VIDEO)
        self.L.execute(open(os.path.join(HERE, "fake_mpv.lua"), encoding="utf-8").read())
        with open(os.path.join(PLUGIN, "main.lua"), encoding="utf-8") as f:
            self.L.execute(f.read())

    # ---- helpers called from Lua ----
    def to_py(self, v):
        if lupa.lua_type(v) == "table":
            keys = list(v.keys())
            if keys and all(isinstance(k, int) for k in keys) and sorted(keys) == list(range(1, len(keys) + 1)):
                return [self.to_py(v[i]) for i in range(1, len(keys) + 1)]
            return {str(k): self.to_py(v[k]) for k in keys}
        return v

    def to_lua(self, v):
        if isinstance(v, dict):
            return self.L.table_from({k: self.to_lua(x) for k, x in v.items()})
        if isinstance(v, list):
            return self.L.table_from([self.to_lua(x) for x in v])
        return v

    def format_json(self, v):
        return json.dumps(self.to_py(v), ensure_ascii=False)

    def parse_json(self, s):
        try:
            return self.to_lua(json.loads(s))
        except Exception:
            return None

    def file_info(self, p):
        try:
            st = os.stat(p)
        except OSError:
            return None
        return self.L.table_from({"is_file": os.path.isfile(p), "is_dir": os.path.isdir(p),
                                  "mtime": int(st.st_mtime), "size": st.st_size})

    def readdir(self, d, kind="normal"):
        if not os.path.isdir(d):
            return None
        isdir = lambda n: os.path.isdir(os.path.join(d, n))
        names = sorted(n for n in os.listdir(d) if kind in ("normal", "all") or (kind == "dirs") == isdir(n))
        return self.L.table_from(names)

    def mkdir(self, d):
        if self.no_subfolders and os.path.basename(d) in ("audio", "tmp"):
            return
        os.makedirs(d, exist_ok=True)

    def menu(self, kind, js):
        self.menus.append((kind, json.loads(js)))

    # ---- the programs the plugin starts ----
    # Each fake program gets (args, cb, command) and answers through cb,
    # or keeps cb to answer later (Whisper, a recording). Tests can put
    # their own in self.programs.
    def subprocess(self, args, cb, command=None):
        args = [args[i] for i in range(1, len(args) + 1)]
        if args[:2] == ["sh", "-c"]:
            # the token wrapper: read the file, delete it, run the rest
            with open(args[4]) as f:
                token = f.read()
            os.remove(args[4])
            args = args[5:] + ["--hf_token", token]
            self.wrapped = True
        self.ran.append(args)
        self.handle += 1
        exe = re.sub(r"\.exe$", "", os.path.basename(args[0]))
        if not re.search(r"[/\\]", args[0]) and not os.path.exists(os.path.join(self.path_dir, exe)):
            # not on PATH: the system cannot start it
            cb(True, self.to_lua({"status": -1, "error_string": "init"}))
            return self.handle
        for name, fake in self.programs.items():
            if exe == name or (name.endswith("*") and exe.startswith(name[:-1])):
                fake(args, cb, command, self.handle)
                return self.handle
        raise AssertionError("unexpected program " + exe)

    def answer(self, cb, **result):
        cb(True, self.to_lua(dict({"status": 0, "stdout": "", "stderr": ""}, **result)))

    def abort(self, handle):
        cb = self.pending.pop(handle, None)
        if cb:
            cb(True, self.to_lua({"status": -1, "killed_by_us": True, "stdout": "", "stderr": ""}))

    def fake_curl(self, args, cb, command, handle):
        if any(a.endswith("/main/VERSION") for a in args):
            self.version_checks = getattr(self, "version_checks", 0) + 1
            if self.newest is None:
                return self.answer(cb, status=6, stderr="Could not resolve host")
            return self.answer(cb, stdout=self.newest + "\n")
        if any(a.endswith("/main.zip") for a in args):
            out = args[args.index("-o") + 1]
            with zipfile.ZipFile(out, "w") as z:
                for name, text in self.update_files.items():
                    z.writestr("lingua-subs-main/" + name, text)
            return self.answer(cb)
        if any(a.endswith("/models") for a in args):
            self.model_checks.append(args)
            if self.models_reply is None:
                return self.answer(cb, status=7, stderr="Failed to connect")
            code, models = self.models_reply
            body = json.dumps({"data": [{"id": m} for m in models]}) if models else '{"error":"nope"}'
            return self.answer(cb, stdout=body + "\n" + str(code))
        if "--version" in args:
            return self.answer(cb, stdout="curl 8.0")
        files = [a[1:] for a in args if a.startswith("@")]
        body = json.load(open(files[0], encoding="utf-8"))
        headers = [open(f).read().strip() for f in files[1:]]
        self.seen_files += files
        if "action" in body:
            return cb(True, self.to_lua(self.anki_answer(body)))
        model = body["model"]
        system, user = body["messages"][0]["content"], body["messages"][1]["content"]
        kind = ("latin" if "Write each subtitle line in Latin letters" in system
                else "lookup" if "MEANING:" in system else "split" if "Split the sentence" in system
                else "names" if "SPEAKER_00 = Name" in system else "review" if "numbered transcript" in system
                else "answer" if "GRAMMAR:" in system else "translate")
        self.requests.append((model, kind, body, headers, args))
        mode = self.fail_models.get(model)
        if mode == "network":
            return self.answer(cb, status=6, stderr="could not resolve host")
        if mode == "daily":
            return self.answer(cb, stdout='{"error":{"code":429,"message":"quota exceeded per day"}}')
        if mode == "error":
            return self.answer(cb, stdout='{"error":{"code":400,"message":"Invalid request"}}')
        if mode == "overloaded":
            return self.answer(cb, stdout='{"error":{"code":503,"message":"The model is overloaded. Please try again later.",'
                                          '"status":"UNAVAILABLE"}}')
        if mode == "minute":
            # once, the way Gemini says "not so fast"; fine after that
            self.fail_models.pop(model)
            return self.answer(cb, stdout='{"error":{"code":429,"message":"You exceeded your current quota. Please retry in 3.2s.",'
                                          '"status":"RESOURCE_EXHAUSTED"}}')
        if mode == "gone":
            return self.answer(cb, stdout='{"error":{"code":404,"message":"models/' + model + ' is not found for API version v1beta"}}')
        if kind == "lookup":
            text = self.lookup_reply
        elif kind == "split":
            text = self.split_reply
        elif kind == "names":
            text = self.names_reply
        elif kind == "review":
            text = self.review_reply
        elif kind == "answer":
            text = self.answer_reply
        elif kind == "latin":
            out = []
            for line in user.split("\n"):
                ts, rest = line.split(" | ", 1)
                if rest in self.latin:
                    out.append(f"{ts} | {self.latin[rest]}")
            text = "\n".join(out)
        else:
            latin = "written in Latin letters" in system
            out = []
            for line in user.split("\n"):
                ts, rest = line.split(" | ", 1)
                lab = re.match(r"\[SPEAKER_\d+\]: ", rest)
                lab = lab.group(0) if lab else ""
                txt = rest[len(lab):]
                if self.left_out.get(txt):
                    self.left_out[txt] -= 1
                    continue
                if txt in self.translations:
                    tr = self.translations[txt]
                    extra = ""
                    if latin and (tr in self.latin or txt in self.latin):
                        extra = " || " + self.latin.get(tr, self.latin.get(txt))
                    out.append(f"{ts} | {lab}{txt} || {lab}{tr}{extra}")
                    continue
                out.append(f"{ts} | {lab}{txt[:1].upper()}{txt[1:]}! || {lab}" + " ".join("x" + w for w in txt.split()))
            text = "\n".join(out)
        self.answer(cb, stdout=json.dumps({"choices": [{"message": {"content": text}}]}))

    def fake_ytdlp(self, args, cb, command, handle):
        if "--version" in args:
            return self.answer(cb, stdout=self.ytdl_version + "\n")
        if "-U" in args:
            self.ytdl_updates += 1
            if self.ytdl_broken:
                self.ytdl_broken = False
                return self.answer(cb, stdout="Updated yt-dlp to stable@2099.01.01")
            return self.answer(cb, stdout="yt-dlp is up to date")
        self.ytdl_calls.append(list(args))
        template = [a for a in args if "%(ext)s" in a][0]
        loaded = args[args.index("--load-info-json") + 1] if "--load-info-json" in args else None
        if "--write-info-json" in args and (loaded or self.video_info):
            info = json.load(open(loaded)) if loaded else self.video_info
            json.dump(info, open(template.replace("%(ext)s", "info.json"), "w"))
        if "--skip-download" in args:
            return self.answer(cb)
        if loaded and self.links_expired:
            return self.answer(cb, status=1, stderr="ERROR: unable to download video data: HTTP Error 403: Forbidden")
        if self.bot_check and not loaded:
            return self.answer(cb, status=1, stderr="ERROR: [youtube] abc: Sign in to confirm you\u2019re not a bot. This helps protect our community.")
        if self.ytdl_broken:
            return self.answer(cb, status=1, stderr="ERROR: [youtube] abc: Signature extraction failed")
        out = template.replace("%(ext)s", "webm")
        open(out, "w").write("audio")
        self.answer(cb, stdout=out + "\n")

    def fake_tar(self, args, cb, command, handle):
        with zipfile.ZipFile(args[args.index("-xf") + 1]) as z:
            z.extractall(args[args.index("-C") + 1])
        self.answer(cb)

    def fake_keyring(self, args, cb, command, handle):
        exe = os.path.basename(args[0])
        self.keyring_calls.append(args)
        name = args[-1] if exe == "secret-tool" else args[args.index("-a") + 1]
        self.answer(cb, stdout=self.keyring.get(name, "") + "\n")

    def fake_open(self, args, cb, command, handle):
        if command and command["detach"]:
            self.launched.append(args)
        else:
            self.revealed.append(args)
        self.answer(cb)

    def fake_powershell(self, args, cb, command, handle):
        script = args[-1]
        if "Get-Clipboard" in script:
            return self.answer(cb, stdout=self.clipboard or "")
        self.unlocks += 1
        blobs = re.findall(r"'([A-Za-z0-9+/=]+)'", script.split("@(", 1)[1].split(")", 1)[0])
        out = "\n".join(base64.b64encode(base64.b64decode(b)[4:]).decode() for b in blobs)
        self.answer(cb, stdout=out + "\n")

    def fake_clipboard(self, args, cb, command, handle):
        if "-o" in args or os.path.basename(args[0]) in ("pbpaste", "wl-paste"):
            return self.answer(cb, stdout=self.clipboard or "")
        self.clipboard = command["stdin_data"] if command else None
        self.answer(cb)

    def fake_whisper(self, args, cb, command, handle):
        if "--help" in args:
            return self.answer(cb, status=0 if self.whisper_works else 1, stdout="usage: whisper" if self.whisper_works else "")
        if os.path.basename(args[1]).startswith("answer-"):
            # a spoken answer: a short transcript next to the recording
            self.clip_args = args
            out = re.sub(r"\.\w+$", ".srt", args[1])
            if self.voice_text:
                with open(out, "w", encoding="utf-8") as f:
                    f.write("1\n00:00:00,000 --> 00:00:02,000\n" + self.voice_text + "\n\n")
            return self.answer(cb)
        if self.whisper_refuses and "--max_line_width" in args:
            return self.answer(cb, status=2, stderr="error: unrecognized arguments: --max_line_width")
        self.whisper, self.whisper_args = cb, args

    def fake_ffmpeg(self, args, cb, command, handle):
        self.ffmpeg_runs.append(args)
        if not self.has_ffmpeg:
            return cb(True, self.to_lua({"status": -1, "error_string": "init"}))
        if "-version" in args:
            return self.answer(cb, stdout="ffmpeg version 7")
        if "-list_devices" in args:
            return self.answer(cb, status=1, stderr='[dshow @ 0] "Microphone (Test Mic)" (audio)\n[dshow @ 0] "Camera" (video)')
        out = args[-1]
        if "-ss" in args:
            if self.no_mp3 and "libmp3lame" in args:
                return self.answer(cb, status=1, stderr="Unknown encoder 'libmp3lame'")
            open(out, "wb").write(b"sound")
            return self.answer(cb)
        # a recording: the header says 0 bytes until ffmpeg closes the file
        with open(out, "wb") as f:
            f.write(b"RIFF\0\0\0\0WAVEfmt " + b"\x10\0\0\0" + b"\0" * 16 + b"data\0\0\0\0" + b"\1\2" * 8000)
        self.recording = args
        self.pending[handle] = cb

    def anki_answer(self, body):
        """A small AnkiConnect: decks and note types must exist before adding."""
        if not self.anki_open:
            return {"status": 7, "stderr": "Failed to connect to 127.0.0.1 port 8765"}
        results = []
        for call in body["params"]["actions"]:
            action, params = call["action"], call.get("params", {})
            if action == "createDeck":
                if params["deck"] not in self.anki_decks:
                    self.anki_decks.append(params["deck"])
                results.append({"result": 1, "error": None})
            elif action == "createModel":
                if params["modelName"] in self.anki_models:
                    results.append({"result": None, "error": "Model name already exists"})
                else:
                    self.anki_models.append(params["modelName"])
                    self.anki_fields[params["modelName"]] = list(params["inOrderFields"])
                    self.note_type = params
                    results.append({"result": {}, "error": None})
            elif action == "modelFieldNames":
                results.append({"result": self.anki_fields.get(params["modelName"], []), "error": None})
            elif action == "modelFieldAdd":
                self.anki_fields[params["modelName"]].insert(params["index"], params["fieldName"])
                results.append({"result": None, "error": None})
            elif action == "updateModelTemplates":
                self.templates_updated = params
                results.append({"result": None, "error": None})
            elif action == "updateModelStyling":
                self.styling_updates.append(params["model"]["css"])
                results.append({"result": None, "error": None})
            elif action == "storeMediaFile":
                self.media.append((params["filename"], os.path.exists(params.get("path", ""))))
                results.append({"result": params["filename"], "error": None})
            elif action == "addNote":
                note = params["note"]
                if note["deckName"] not in self.anki_decks:
                    results.append({"result": None, "error": "deck was not found: " + note["deckName"]})
                elif note["modelName"] not in self.anki_models:
                    results.append({"result": None, "error": "model was not found: " + note["modelName"]})
                elif any(n["fields"] == note["fields"] for n in self.anki):
                    results.append({"result": None, "error": "cannot create note because it is a duplicate"})
                else:
                    for media in note.get("picture", []) + note.get("audio", []):
                        media["existed"] = os.path.exists(media["path"])
                    self.anki.append(note)
                    results.append({"result": 1, "error": None})
            elif action == "deckNames":
                results.append({"result": list(self.anki_decks), "error": None})
            elif action == "version":
                results.append({"result": 6, "error": None})
            else:
                results.append({"result": None, "error": "unsupported action"})
        return {"status": 0, "stdout": json.dumps({"result": results, "error": None})}

    # ---- driving the session ----
    def lua(self, code):
        return self.L.execute(code)

    def run(self, seconds=600):
        self.lua(f"run_timers({seconds})")

    def action(self, *args):
        self.L.globals().messages["lingua-subs"](*args)
        self.run()

    def key(self, name):
        self.L.globals().bindings[name]()
        self.run()

    def press(self, key, text=None):
        """A key as mpv would deliver it; False when nothing is bound to it."""
        done = self.L.globals().press(key, text)
        self.run(1)
        return done

    def type(self, text):
        for ch in text:
            if ch == " ":
                self.press("SPACE")
            else:
                self.press("any_unicode", ch)

    def panel(self):
        """The text in the box on screen, one row per line, or "".
        Long lines are wrapped, so compare with " ".join(text.split())."""
        data = self.L.globals().panels["panel"]
        if not data:
            return ""
        rows = []
        for line in data.split("\n"):
            text = re.sub(r"\{[^}]*\}", "", line)
            if text.strip() and not text.startswith("m "):
                rows.append(text)
        return "\n".join(rows)

    def paused(self):
        return self.L.globals().paused

    def later(self, seconds):
        """Move the clock on: the wall clock the plugin reads and mpv's timers."""
        self.lua(f"time_shift = time_shift + {seconds}")
        self.run(seconds)

    def prop(self, name):
        return self.L.globals().props[name]

    def mpv_asked_youtube(self, info):
        """What mpv's yt-dlp hook leaves behind after opening a stream."""
        answer = self.L.table_from({"status": 0, "stdout": json.dumps(info)})
        self.L.globals().set_prop("user-data/mpv/ytdl/json-subprocess-result", answer)

    def asked_youtube(self):
        """yt-dlp runs that went to YouTube itself, not to links it already had."""
        return [a for a in self.ytdl_calls if "--load-info-json" not in a and "-U" not in a and "--version" not in a]

    def set_prop(self, name, value):
        """Change a property the way mpv or another script would, telling
        whoever watches it."""
        self.L.globals().set_prop(name, value)
        self.run(1)

    def emit(self, i, text):
        t = lambda s: "%02d:%02d.000" % (s // 60, s % 60)
        self.lua('fire_log(%s)' % json.dumps(f"[{t(i * 2)} --> {t(i * 2 + 2)}]  {text}\r\n"))

    def finish_whisper(self, cues, ok=True, killed=False):
        if cues is not None:
            # where the real programs write it: the output folder, named after the input file
            out = self.whisper_args[self.whisper_args.index("--output_dir") + 1]
            program = next(i for i, a in enumerate(self.whisper_args)
                           if os.path.basename(a).startswith(("whisper-ctranslate2", "faster-whisper-xxl")))
            stem = os.path.splitext(os.path.basename(self.whisper_args[program + 1]))[0]
            with open(os.path.join(out, stem + ".srt"), "w", encoding="utf-8") as f:
                for n, (a, b, text) in enumerate(cues, 1):
                    f.write(f"{n}\n{stamp(a)} --> {stamp(b)}\n{text}\n\n")
        cb, self.whisper = self.whisper, None
        cb(ok, self.to_lua({"status": 0, "stderr": "", "killed_by_us": killed}))
        self.run()

    def osd(self):
        return [v for v in self.L.globals().osd.values()]

    def tracks(self):
        return self.L.eval("track_summary()")

    def ass(self, lang="original"):
        path = os.path.join(self.cache, f"{VIDEO}.{lang}.ass")
        return open(path, encoding="utf-8").read() if os.path.exists(path) else ""

    def lines(self, lang="original"):
        return [l.split(",,0,0,0,,", 1)[1] for l in self.ass(lang).splitlines() if l.startswith("Dialogue")]

    def count(self, kind):
        return sum(1 for r in self.requests if r[1] == kind)


def stamp(s):
    return "%02d:%02d:%02d,%03d" % (s // 3600, s // 60 % 60, int(s) % 60, round(s % 1 * 1000))



def fresh_home():
    return tempfile.mkdtemp(prefix="lingua-test-")

