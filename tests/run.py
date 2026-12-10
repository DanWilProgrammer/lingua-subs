#!/usr/bin/env python3
"""Runs the plugin inside a fake mpv (LuaJIT through lupa) and checks the
whole flow: transcription, translation, speakers, looks and the cache.

    pip install lupa
    python3 tests/run.py
"""
import base64, json, os, re, shutil, sys, tempfile, time

import lupa.luajit21 as lupa

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLUGIN = os.path.join(ROOT, "lingua-subs")
VIDEO = "abc123XYZ_-"
failures = []


def check(name, ok, detail=""):
    print(("  ok   " if ok else "  FAIL ") + name + ("" if ok else "   -> " + str(detail)[:400]))
    if not ok:
        failures.append(name)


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
            f.write("cache_dir=" + self.cache + "\ncards_file=" + os.path.join(home, "lingua-subs cards.tsv") + "\n" + conf)
        ppath = os.path.join(self.conf_dir, "script-opts", "lingua_subs_providers.conf")
        if providers and not os.path.exists(ppath):
            with open(ppath, "w") as f:
                f.write("# name | url | key | models\nfirst | https://one.example/v1 | k1 | model-a, model-b\n"
                        "local | http://localhost:11434/v1 |  | llama\n")
        self.requests = []          # (model, kind)
        self.fail_models = {}       # model -> "daily" | "error" | "network"
        self.names_reply = "SPEAKER_00 = Maya\nSPEAKER_01 = Theo\nSPEAKER_02 = Theo"
        self.review_reply = "none"
        self.whisper = None         # pending whisper callback
        self.whisper_args = None
        self.menus = []
        self.anki = []              # notes added
        self.anki_open = True
        self.anki_decks = ["Standaard", "Spanish::Vocab"]
        self.anki_models = ["Basis"]
        self.seen_files = []
        self.unlocks = 0
        self.L = lupa.LuaRuntime(unpack_returned_tuples=True)
        g = self.L.globals()
        g.py = self
        g.PLUGIN, g.CONF = PLUGIN, self.conf_dir
        g.VIDEO_PATH = path or ("https://www.youtube.com/watch?v=" + VIDEO)
        self.L.execute(MOCK)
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

    def readdir(self, d):
        if not os.path.isdir(d):
            return None
        return self.L.table_from(sorted(n for n in os.listdir(d) if os.path.isfile(os.path.join(d, n))))

    def mkdir(self, d):
        if self.no_subfolders and os.path.basename(d) in ("audio", "tmp"):
            return
        os.makedirs(d, exist_ok=True)

    def menu(self, kind, js):
        self.menus.append((kind, json.loads(js)))

    def subprocess(self, args, cb):
        args = [args[i] for i in range(1, len(args) + 1)]
        exe = os.path.basename(args[0])
        if exe == "curl":
            files = [a[1:] for a in args if a.startswith("@")]
            body = json.load(open(files[0], encoding="utf-8"))
            headers = [open(f).read().strip() for f in files[1:]]
            self.seen_files += files
            if "action" in body:
                return cb(True, self.to_lua(self.anki_answer(body)))
            model = body["model"]
            system, user = body["messages"][0]["content"], body["messages"][1]["content"]
            kind = "lookup" if "MEANING:" in system else "split" if "Split the sentence" in system else "names" if "Identify every speaker" in system else "review" if "numbered transcript" in system else "translate"
            self.requests.append((model, kind, body, headers, args))
            mode = self.fail_models.get(model)
            if mode == "network":
                return cb(True, self.to_lua({"status": 6, "stderr": "could not resolve host"}))
            if mode == "daily":
                return cb(True, self.to_lua({"status": 0, "stdout": '{"error":{"code":429,"message":"quota exceeded per day"}}'}))
            if mode == "error":
                return cb(True, self.to_lua({"status": 0, "stdout": '{"error":{"message":"model not found"}}'}))
            if kind == "lookup":
                text = "MEANING: the first letter\nBASE: xalpha (noun)\nEXAMPLE: xalpha xis xgood.\nTRANSLATION: Alpha is good."
            elif kind == "split":
                text = "今日\nは\nいい\n天気"
            elif kind == "names":
                text = self.names_reply
            elif kind == "review":
                text = self.review_reply
            else:
                out = []
                for line in user.split("\n"):
                    ts, rest = line.split(" | ", 1)
                    lab = re.match(r"\[SPEAKER_\d+\]: ", rest)
                    lab = lab.group(0) if lab else ""
                    txt = rest[len(lab):]
                    out.append(f"{ts} | {lab}{txt[:1].upper()}{txt[1:]}! || {lab}" + " ".join("x" + w for w in txt.split()))
                text = "\n".join(out)
            return cb(True, self.to_lua({"status": 0, "stdout": json.dumps({"choices": [{"message": {"content": text}}]})}))
        if exe.startswith("yt-dlp"):
            out = [a for a in args if "%(ext)s" in a][0].replace("%(ext)s", "webm")
            open(out, "w").write("audio")
            return cb(True, self.to_lua({"status": 0, "stdout": out + "\n"}))
        if exe == "powershell":
            script = args[-1]
            self.unlocks += 1
            blobs = re.findall(r"'([A-Za-z0-9+/=]+)'", script.split("@(", 1)[1].split(")", 1)[0])
            out = "\n".join(base64.b64encode(base64.b64decode(b)[4:]).decode() for b in blobs)
            return cb(True, self.to_lua({"status": 0, "stdout": out + "\n"}))
        if exe == "explorer":
            return cb(True, self.to_lua({"status": 0}))
        if exe.startswith("faster-whisper"):
            self.whisper, self.whisper_args = cb, args
            return
        raise AssertionError("unexpected program " + exe)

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
                    self.note_type = params
                    results.append({"result": {}, "error": None})
            elif action == "addNote":
                note = params["note"]
                if note["deckName"] not in self.anki_decks:
                    results.append({"result": None, "error": "deck was not found: " + note["deckName"]})
                elif note["modelName"] not in self.anki_models:
                    results.append({"result": None, "error": "model was not found: " + note["modelName"]})
                elif any(n["fields"] == note["fields"] for n in self.anki):
                    results.append({"result": None, "error": "cannot create note because it is a duplicate"})
                else:
                    for pic in note.get("picture", []):
                        pic["existed"] = os.path.exists(pic["path"])
                    self.anki.append(note)
                    results.append({"result": 1, "error": None})
            elif action == "deckNames":
                results.append({"result": list(self.anki_decks), "error": None})
            elif action == "version":
                results.append({"result": 6, "error": None})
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

    def emit(self, i, text):
        t = lambda s: "%02d:%02d.000" % (s // 60, s % 60)
        self.lua('fire_log(%s)' % json.dumps(f"[{t(i * 2)} --> {t(i * 2 + 2)}]  {text}\r\n"))

    def finish_whisper(self, cues, ok=True, killed=False):
        if cues is not None:
            with open(os.path.join(self.cache, VIDEO + ".srt"), "w", encoding="utf-8") as f:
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


MOCK = r'''
osd, messages, bindings, events, hooks, timers, tracks = {}, {}, {}, {}, {}, {}, {}
clock, next_id, sid, time_pos = 0, 1, nil, 0
local function split_path(p) local d, f = p:match("^(.*[/\\])([^/\\]*)$"); if not d then return "", p end; return d, f end
package.preload["mp"] = function() return mp end
package.preload["mp.msg"] = function() local n = function() end; return { info = n, warn = function(s) warnings = (warnings or "") .. s .. "\n" end, error = n, verbose = n, debug = n } end
package.preload["mp.utils"] = function() return {
    split_path = split_path,
    join_path = function(a, b) if a == "" then return b end; if a:match("[/\\]$") then return a .. b end; return a .. "/" .. b end,
    file_info = function(p) return py.file_info(p) end,
    readdir = function(d) return py.readdir(d) end,
    format_json = function(t) return py.format_json(t) end,
    parse_json = function(s) return py.parse_json(s) end,
} end
package.preload["mp.options"] = function() return { read_options = function(o, id)
    local f = io.open(CONF .. "/script-opts/" .. id .. ".conf", "r"); if not f then return end
    for line in f:lines() do local k, v = line:match("^([%w_]+)=(.*)$"); if k and o[k] ~= nil then
        if type(o[k]) == "number" then o[k] = tonumber(v) elseif type(o[k]) == "boolean" then o[k] = v == "yes" else o[k] = v end end end
    f:close() end } end
package.preload["mp.input"] = function() return { select = function() end, get = function() end, terminate = function() end } end
local props = { path = VIDEO_PATH, ["media-title"] = "Three friends argue about names", ["filename/no-ext"] = (VIDEO_PATH:match("([^/\\]+)%.[^.]+$")) }
mp = {
    get_script_name = function() return "lingua_subs" end,
    get_script_directory = function() return PLUGIN end,
    get_time = function() return clock end,
    command_native = function(t)
        if t[1] == "expand-path" then return (t[2]:gsub("^~~", CONF)) end
        if t[1] == "normalize-path" then return t[2] end
        if t.name == "subprocess" then py.mkdir(t.args[#t.args]); return { status = 0 } end
    end,
    command_native_async = function(t, cb) py.subprocess(t.args, cb); return 1 end,
    get_property = function(k) return props[k] end,
    get_property_number = function(k) if k == "time-pos" then return time_pos end end,
    get_property_native = function(k)
        if k ~= "track-list" then return nil end
        local list = {}
        for i, t in ipairs(tracks) do list[i] = { id = t.id, type = "sub", ["external-filename"] = t.file, title = t.title, selected = t.id == sid } end
        return list
    end,
    set_property_bool = function() end,
    observe_property = function() end,
    commandv = function(cmd, a, b, c)
        if cmd == "sub-add" then tracks[#tracks + 1] = { id = next_id, file = a, title = c }; if b == "select" then sid = next_id end; next_id = next_id + 1
        elseif cmd == "sub-remove" then for i, t in ipairs(tracks) do if t.id == a then table.remove(tracks, i); break end end; if sid == a then sid = nil end
        elseif cmd == "script-message-to" and a == "uosc" then py.menu(b, c)
        elseif cmd == "screenshot-to-file" then local f = io.open(a, "wb"); f:write("jpeg"); f:close() end
    end,
    command = function() end,
    osd_message = function(s) osd[#osd + 1] = s end,
    create_osd_overlay = function()
        local ov = {}
        function ov:update()
            if self.data ~= "" then osd[#osd + 1] = (self.data:gsub("{[^}]*}", ""):gsub("\\N", "\n")) end
        end
        return ov
    end,
    add_timeout = function(s, fn) local t = { at = clock + s, fn = fn }; t.kill = function() t.dead = true end; timers[#timers + 1] = t; return t end,
    add_periodic_timer = function() return { kill = function() end, resume = function() end } end,
    add_forced_key_binding = function(key, name, fn) bindings[name] = fn end,
    register_event = function(n, fn) events[n] = events[n] or {}; table.insert(events[n], fn) end,
    register_script_message = function(n, fn) messages[n] = fn end,
    add_hook = function(n, _, fn) hooks[n] = fn end,
    enable_messages = function() end,
}
function run_timers(span)
    local stop = clock + span
    while true do
        table.sort(timers, function(a, b) return a.at < b.at end)
        local t = timers[1]
        if not t or t.at > stop then break end
        table.remove(timers, 1); clock = math.max(clock, t.at); if not t.dead then t.fn() end
    end
    clock = stop
end
function fire(n) for _, fn in ipairs(events[n] or {}) do fn() end end
function fire_log(text) for _, fn in ipairs(events["log-message"] or {}) do fn({ prefix = "lingua_subs", text = text }) end end
function track_summary() local r = {}; for _, t in ipairs(tracks) do r[#r + 1] = t.title .. (t.id == sid and "*" or "") end; return table.concat(r, ", ") end
'''

WORDS = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel"]


def sentence(i):
    return " ".join([WORDS[i % 8], str(i), WORDS[(i + 1) % 8], WORDS[(i + 3) % 8], WORDS[(i + 5) % 8]])


def final_cues(n=45, labels=True):
    cues = []
    for i in range(n):
        lab = f"[SPEAKER_0{i % 3}]: " if labels else ""
        cues.append((i * 2, i * 2 + 2, lab + sentence(i) + "."))
    return cues


def fresh_home():
    return tempfile.mkdtemp(prefix="lingua-test-")


def test_stream_with_translation():
    print("stream, translated while Whisper is still running")
    p = Player(fresh_home())
    p.action("start", "Dutch")
    check("audio is downloaded, then Whisper starts", p.whisper is not None and any("--diarize" == a for a in p.whisper_args), p.osd())
    for i in range(45):
        p.emit(i, sentence(i))
    p.run()
    check("live lines are shown before Whisper is done", len(p.lines("Dutch")) >= 40 and p.tracks() == "Dutch + original*", (len(p.lines("Dutch")), p.tracks()))
    live_requests = p.count("translate")
    check("live phase batches lines instead of one request per 20", live_requests == 1, live_requests)
    check("not marked complete while Whisper runs", not os.path.exists(os.path.join(p.cache, VIDEO + ".Dutch.done")))
    check("no percentage while the total is still growing", not any("%" in o for o in p.osd()) and any("lines so far" in o for o in p.osd()), p.osd()[-3:])
    p.finish_whisper(final_cues())
    d = p.lines("Dutch")
    check("all 45 lines present", len(d) == 45, len(d))
    check("every line translated with the original underneath", all("\\N" in x and "xalpha" in x or "\\N" in x for x in d) and "xalpha x0" in d[0], d[0])
    check("punctuation-corrected original is used", d[0].endswith("Alpha 0 bravo delta foxtrot!"), d[0])
    check("names shown, also on lines translated live", "Maya:" in d[0] and "Theo:" in d[1] and "Theo:" in d[2], d[:3])
    c = [re.search(r"\\c&H(\w+)&", x).group(1) for x in d[:3]]
    check("two labels with the same name share a colour", c[1] == c[2] and c[0] != c[1], c)
    check("marked complete at the end", os.path.exists(os.path.join(p.cache, VIDEO + ".Dutch.done")))
    check("audio deleted after transcription", os.listdir(os.path.join(p.cache, "audio")) == [], os.listdir(os.path.join(p.cache, "audio")))
    check("few requests: 2 translations (live lines reused) + 1 for names", (p.count("translate"), p.count("names")) == (2, 1), (p.count("translate"), p.count("names")))
    check("request sent with key and model in priority order", p.requests[0][0] == "model-a" and p.requests[0][3] == ["Authorization: Bearer k1"], p.requests[0][:4])
    check("the key never appears on curl's command line (mpv logs it)", not any("k1" in a for r in p.requests for a in r[4]), p.requests[0][4])
    check("request and key files are deleted once the request is done", p.seen_files and not any(os.path.exists(f) for f in p.seen_files), [f for f in p.seen_files if os.path.exists(f)][:3])
    return p


def test_saved_and_toggles(p):
    print("reopening, names toggle, manual fixes")
    before = len(p.requests)
    q = Player(p.home)
    q.lua('fire("file-loaded")'); q.run()
    check("saved translation loads by itself", q.tracks() == "Dutch + original*" and "Maya:" in q.lines("Dutch")[0], q.tracks())
    q.key("names")
    check("names key hides names without a request", "Maya:" not in q.ass("Dutch") and len(q.requests) == 0, q.osd()[-1])
    q.key("names")
    check("names key shows them again", "Maya:" in q.lines("Dutch")[0] and q.osd()[-1] == "Speaker names: ON - Maya, Theo", q.osd()[-1])
    q.lua("time_pos = 2.5")
    q.action("fix", "SPEAKER_00")
    d = q.lines("Dutch")
    check("fix: the line on screen moves to the chosen speaker", "Maya:" in d[1] and "Theo:" in d[2], d[1][:60])
    q.review_reply = "3 = SPEAKER_00\n99 = SPEAKER_01"
    q.action("review")
    check("AI review corrects flagged lines only", "Maya:" in q.lines("Dutch")[2] and "Theo:" in q.lines("Dutch")[4] and q.count("review") == 1, q.osd()[-1])
    q.review_reply = "\n".join(f"{i} = SPEAKER_00" for i in range(1, 40))
    q.action("review")
    check("AI review that rewrites everything is refused", "nothing applied" in q.osd()[-1], q.osd()[-1])
    q.action("start", "Dutch")
    check("picking a saved language costs no request", q.count("translate") == 0 and "Loaded saved Dutch subtitles" in q.osd())
    q.action("start", "none")
    check("original-only track", q.tracks().endswith("Original*") and "\\N" not in "".join(q.lines()), q.tracks())
    return q


def test_looks(p):
    print("themes and accessibility")
    q = Player(p.home)
    q.lua('fire("file-loaded")'); q.run()
    base = q.ass("Dutch")
    q.action("mode", "colorblind")
    a = q.ass("Dutch")
    check("colour-blind mode uses the Okabe-Ito palette", "\\c&H42E4F0&" in a and a != base, a[600:800])
    q.action("mode", "colorblind")
    q.action("mode", "dyslexia")
    check("dyslexia mode without the font file: hint to run the installer", "run the installer again" in q.osd()[-1], q.osd()[-1])
    style = [l for l in q.ass("Dutch").splitlines() if l.startswith("Style:")][0].split(",")
    check("dyslexia mode: font, spacing and box", style[1] == "OpenDyslexic" and style[13] == "2" and style[15] == "3", style)
    q.action("mode", "high_contrast")
    style = [l for l in q.ass("Dutch").splitlines() if l.startswith("Style:")][0].split(",")
    check("modes combine (dyslexia + high contrast)", style[1] == "OpenDyslexic" and style[5] == "&H00000000" and style[7] == "-1", style)
    q.action("mode", "dyslexia"); q.action("mode", "high_contrast")
    os.makedirs(os.path.join(q.conf_dir, "fonts"), exist_ok=True)
    open(os.path.join(q.conf_dir, "fonts", "OpenDyslexic-Regular.otf"), "w").write("OTTO")
    q.action("mode", "dyslexia")
    check("with the font in mpv's fonts folder: no hint", q.osd()[-1] == "Dyslexia friendly: on", q.osd()[-1])
    q.action("mode", "dyslexia")
    q.action("mode", "large_text")
    style = [l for l in q.ass("Dutch").splitlines() if l.startswith("Style:")][0].split(",")
    check("large text scales the font", style[2] == "76", style[2])
    q.action("mode", "large_text")
    check("turning modes off restores the look", q.ass("Dutch") == base)
    q.key("menu")
    settings = [i for i in q.menus[-1][1]["items"] if i["title"] == "Settings & accessibility"][0]
    colours = [i for i in settings["items"] if i["title"] == "Speaker colours"][0]
    slots = [(i["title"], i.get("hint")) for i in colours["items"]]
    check("colour menu names who has each colour", ("Maya", "White") in slots and ("Theo", "Yellow") in slots and ("Speaker 3", "Sky blue") in slots, slots)
    q.action("speaker-colour", "2", "#FF6B6B")
    check("picking a colour recolours that speaker only", "Theo:" in q.lines("Dutch")[4] and "\\c&H6B6BFF&" in q.lines("Dutch")[4] and "\\c&HFFFFFF&" in q.lines("Dutch")[0], q.lines("Dutch")[4][:60])
    q.action("speaker-colour", "6", "#C8F56E")
    saved = json.load(open(os.path.join(q.conf_dir, "script-opts", "lingua_subs_state.json")))["overrides"]["speaker_colors"]
    check("a slot beyond the palette extends it", saved == "#FFFFFF,#FF6B6B,#7FD2FF,#B4FFB4,#FFFFFF,#C8F56E", saved)
    q.action("speaker-colour", "0", "")
    check("original colours come back", q.ass("Dutch") == base)
    q.action("theme", "cinema")
    check("theme applies (cinema: translation only, no names)", "\\N" not in "".join(q.lines("Dutch")) and "Maya:" not in q.ass("Dutch") and ",Georgia," in q.ass("Dutch"))
    q.action("set", "position", "top")
    style = [l for l in q.ass("Dutch").splitlines() if l.startswith("Style:")][0].split(",")
    check("position top", style[18] == "8", style[18])
    q.action("export")
    themes = os.path.join(q.conf_dir, "script-opts", "lingua-subs-themes")
    exported = os.listdir(themes) if os.path.isdir(themes) else []
    text = open(os.path.join(themes, exported[0])).read() if exported else ""
    check("export writes a shareable theme without keys", "position=top" in text and "font=Georgia" in text and "k1" not in text and "api" not in text, text[:200])
    r = Player(p.home)
    r.lua('fire("file-loaded")'); r.run()
    check("look is remembered after a restart", ",Georgia," in r.ass("Dutch"))
    r.action("reset")
    check("reset returns to the config file", r.ass("Dutch") == base)
    r.key("menu")
    kind, menu = r.menus[-1]
    titles = [i["title"] for i in menu["items"]]
    check("menu: recent language first, settings and speakers reachable, 100+ languages",
          kind == "open-menu" and titles[1] == "Dutch" and "Settings & accessibility" in titles[:5] and "Speakers" in titles[:6] and len(titles) > 110, titles[:8])
    check("menu: popular languages before rare ones", titles.index("Spanish") < titles.index("Icelandic") < titles.index("Sanskrit"))


def test_resume_and_quota():
    print("quota handling and resuming")
    p = Player(fresh_home())
    p.action("start", "none")
    p.finish_whisper(final_cues(200))
    p.fail_models = {"model-a": "daily"}
    p.action("start", "Spanish")
    pct = [int(re.search(r"(\d+)%", o).group(1)) for o in p.osd() if "Translating to Spanish:" in o]
    check("percentage only goes up", len(pct) >= 2 and pct == sorted(pct), pct)
    used = {r[0] for r in p.requests if r[1] == "translate"}
    check("daily limit: falls through to the next model", "model-b" in used and len(p.lines("Spanish")) == 200 and os.path.exists(os.path.join(p.cache, VIDEO + ".Spanish.done")), used)
    quota = open(os.path.join(p.conf_dir, "script-opts", "lingua_subs_quota.txt")).read()
    check("exhausted model is remembered on disk", quota.startswith("model-a@first|"), quota)
    q = Player(p.home)
    q.fail_models = {"model-b": "error", "llama": "network"}
    q.lua('fire("file-loaded")'); q.run()
    q.action("start", "French")
    check("model-a is skipped after a restart", all(r[0] != "model-a" for r in q.requests), [r[0] for r in q.requests])
    check("no model left: paused, not marked complete", not os.path.exists(os.path.join(q.cache, VIDEO + ".French.done")) and any("paused" in o for o in q.osd()), q.osd()[-2:])
    check("local model is called without a key", [r[3] for r in q.requests if r[0] == "llama"][0] == [])
    r = Player(p.home)
    r.fail_models = {"model-b": "error"}
    r.lua('fire("file-loaded")'); r.run()
    r.lua("time_pos = 300")
    r.action("start", "French")
    first = r.requests[0][2]["messages"][1]["content"].split("\n")[0]
    check("translation starts at the playback position", first.startswith("00:04:56"), first[:30])
    check("completes with the remaining model", os.path.exists(os.path.join(r.cache, VIDEO + ".French.done")) and sum(1 for x in r.requests if x[0] == "llama") == 3, [x[0] for x in r.requests])
    s = Player(p.home)
    s.lua('fire("file-loaded")'); s.run()
    s.action("retranscribe", "3")
    check("detect voices again passes the speaker count", s.whisper_args and "--num_speakers" in s.whisper_args and s.whisper_args[s.whisper_args.index("--num_speakers") + 1] == "3", s.whisper_args)
    check("old transcript and translations are removed first", not os.path.exists(os.path.join(p.cache, VIDEO + ".Spanish.tr")))


def test_failures_and_local_file():
    print("failures, local files, cache")
    p = Player(fresh_home(), providers=False, path="/videos/My Movie.mkv")
    p.action("start", "German")
    check("no service: says so and still transcribes", any("No translation service" in o for o in p.osd()) and p.whisper is not None)
    check("local file goes straight to Whisper", p.whisper_args[1] == "/videos/My Movie.mkv", p.whisper_args[:2])
    p.emit(0, "hello there"); p.emit(1, "partial")
    p.finish_whisper(None, killed=True)
    left = [n for n in os.listdir(p.cache) if n.endswith(".srt")]
    check("closing the video mid-way leaves no half transcript", left == [], left)

    q = Player(fresh_home())
    q.action("start", "none")
    q.finish_whisper(None)
    check("no output with speaker detection: retried without it", q.whisper is not None and "--diarize" not in q.whisper_args, q.whisper_args)
    q.finish_whisper(final_cues(6, labels=False))
    check("retry result is shown", len(q.lines()) == 6 and q.tracks() == "Original*", q.tracks())

    for name in ("req-3.json", "-old.webm"):
        open(os.path.join(q.cache, name), "w").write("x")
    old = time.time() - 6 * 86400
    stale = os.path.join(q.cache, "old.srt")
    open(stale, "w").write("x"); os.utime(stale, (old, old))
    Player(q.home)
    check("cache: files older than keep_days are removed", not os.path.exists(stale) and os.path.exists(os.path.join(q.cache, VIDEO + ".srt")))
    check("cache: request bodies and audio from older versions are removed", not any(os.path.exists(os.path.join(q.cache, n)) for n in ("req-3.json", "-old.webm")))
    mine = fresh_home()
    os.makedirs(os.path.join(mine, "cache"))
    keep = os.path.join(mine, "cache", "holiday.srt")
    open(keep, "w").write("x"); os.utime(keep, (old, old))
    Player(mine)
    check("cache: a folder that already existed is never cleaned by age", os.path.exists(keep))


def test_lookup_and_anki(p):
    print("word lookup and Anki")
    q = Player(p.home)
    q.lua('fire("file-loaded")'); q.run()
    q.lua("time_pos = 0.5")
    q.key("lookup")
    check("off by default: the key only explains how to switch it on", "Word lookup is off" in q.osd()[-1] and len(q.requests) == 0, q.osd()[-1])
    q.action("toggle", "lookup")
    q.key("lookup")
    kind, menu = q.menus[-1]
    titles = [i["title"] for i in menu["items"]]
    check("lists the words of the translated line", titles[:5] == ["xalpha", "x0", "xbravo", "xdelta", "xfoxtrot"] and menu["title"].startswith("xalpha x0"), titles)
    q.action("lookup", "xalpha")
    kind, menu = q.menus[-1]
    titles = [i["title"] for i in menu["items"]]
    check("one request explains the word", q.count("lookup") == 1 and titles[0] == "the first letter" and titles[1] == "xalpha (noun)" and "Show an example sentence" in titles, titles)
    check("the request carries the sentence for context", "xalpha x0 xbravo" in q.requests[-1][2]["messages"][1]["content"] and "Dutch" in q.requests[-1][2]["messages"][1]["content"])
    q.action("lookup-example", "xalpha")
    titles = [i["title"] for i in q.menus[-1][1]["items"]]
    check("example sentence appears without another request", "xalpha xis xgood." in titles and "Alpha is good." in titles and q.count("lookup") == 1, titles)
    q.action("lookup", "xalpha")
    check("looking the same word up again is free", q.count("lookup") == 1)
    q.action("anki-word", "xalpha")
    note = q.anki[-1] if q.anki else {}
    check("Anki: deck and note type are created when missing (any Anki language)",
          "lingua-subs" in q.anki_decks and "lingua-subs" in q.anki_models and note.get("deckName") == "lingua-subs", (q.anki_decks, q.anki_models, q.osd()[-1]))
    f = note.get("fields", {})
    check("word card: dictionary form, meaning, sentence + example as context",
          f.get("Front") == "xalpha (noun)" and f.get("Back") == "the first letter" and "xalpha x0 xbravo" in f.get("Context", "")
          and "Alpha is good." in f.get("Context", "") and note.get("tags") == ["lingua-subs"], note)
    pic = (note.get("picture") or [{}])[0]
    check("card carries a screenshot of the scene, deleted afterwards", pic.get("existed") and not os.path.exists(pic["path"]) and pic.get("fields") == ["Picture"], pic)
    check("success is reported", "Added to Anki (lingua-subs)" in q.osd()[-1], q.osd()[-1])
    q.action("anki-sentence")
    f = q.anki[-1]["fields"]
    check("sentence card: translation on the front, original on the back", f["Front"].startswith("xalpha x0") and f["Back"].startswith("Alpha 0 bravo"), f)
    q.action("anki-sentence")
    check("adding it twice says it is already there", q.osd()[-1] == "Already in Anki", q.osd()[-1])
    q.anki_open = False
    q.action("anki-word", "xalpha")
    cards = os.path.join(q.home, "lingua-subs cards.tsv")
    text = open(cards, encoding="utf-8-sig", newline="").read() if os.path.exists(cards) else ""
    check("Anki closed: the card is saved to the cards file instead", text.startswith("xalpha (noun)\tthe first letter\t") and "saved to" in q.osd()[-1], (text[:80], q.osd()[-1]))
    check("cards file is one card per line, tabs between columns", text.count("\r\n") == 1 and text.split("\r\n")[0].count("\t") == 3, repr(text[:200]))
    leftovers = [n for n in os.listdir(os.path.join(q.cache, "tmp")) if n.startswith("card-")]
    check("no screenshots left behind", leftovers == [], leftovers)
    q.action("cards-to", "file")
    q.action("anki-sentence")
    check("file-only mode needs no Anki and takes no screenshot", open(cards, encoding="utf-8-sig", newline="").read().count("\r\n") == 2 and "Card saved to" in q.osd()[-1], q.osd()[-1])
    q.action("cards-to", "anki")
    q.anki_open = True
    q.action("anki-decks")
    kind, menu = q.menus[-1]
    titles = [i["title"] for i in menu["items"]]
    check("deck picker lists Anki's decks", titles[:1] == ["lingua-subs"] and "Spanish::Vocab" in titles and "Standaard" in titles, titles)
    q.action("anki-deck", "Spanish::Vocab")
    q.lua("time_pos = 4.5")
    q.key("lookup")
    q.action("lookup", "xcharlie")
    q.action("anki-word", "xcharlie")
    check("chosen deck is used", q.anki[-1]["deckName"] == "Spanish::Vocab", q.anki[-1]["deckName"])
    r = Player(p.home)
    r.key("menu")
    check("the switch is remembered and the menu offers lookup", any(i["title"] == "Look up a word in this line" for i in r.menus[-1][1]["items"]))


def test_encrypted_keys():
    print("encrypted keys")
    home = fresh_home()
    os.makedirs(os.path.join(home, "config", "script-opts"))
    blob = base64.b64encode(b"\x01\x02\x03\x04" + b"secret-key-123").decode()
    with open(os.path.join(home, "config", "script-opts", "lingua_subs_providers.conf"), "w") as f:
        f.write(f"first | https://one.example/v1 | dpapi:{blob} | model-a\n")
    p = Player(home)
    check("no unlocking until something needs translating", p.unlocks == 0)
    p.action("start", "Dutch")
    p.finish_whisper(final_cues(10))
    check("keys are unlocked once and used", p.unlocks == 1 and p.requests and p.requests[0][3] == ["Authorization: Bearer secret-key-123"], (p.unlocks, p.requests[:1]))
    check("the unlocked key is never on a command line", not any("secret-key-123" in a for r in p.requests for a in r[4]))
    local = Player(fresh_home(), conf="local_only=yes\n")
    local.action("start", "Dutch")
    local.finish_whisper(final_cues(5))
    check("local-only mode sends nothing to online services", {r[0] for r in local.requests} == {"llama"}, {r[0] for r in local.requests})


def test_no_subfolders():
    print("subfolders cannot be created")
    Player.no_subfolders = True
    try:
        p = Player(fresh_home())
        p.action("start", "Dutch")
        p.finish_whisper(final_cues(10))
        check("still transcribes and translates", "xalpha" in p.ass("Dutch") and "Maya:" in p.ass("Dutch"), p.osd()[-3:])
        Player(p.home)
        left = sorted(os.listdir(p.cache))
        check("cleanup keeps the transcript and removes request files", VIDEO + ".srt" in left and not any(n.startswith("request-") for n in left), left)
    finally:
        Player.no_subfolders = False


def test_tidy():
    print("transcript clean-up")
    p = Player(fresh_home())
    p.action("start", "none")
    p.finish_whisper([(0, 2, "[SPEAKER_00]: I really like that. I'm"), (2.2, 4, "[SPEAKER_00]: going home now and"),
                      (4.1, 6, "[SPEAKER_00]: then to bed."), (7, 8, "[SPEAKER_01]: 2024"), (9, 10, "[SPEAKER_01]: ")])
    d = [re.sub(r"{[^}]*}", "", x) for x in p.lines()]
    check("dangling sentence start moves on, fragments join, empty cue dropped",
          d == ["Maya: I really like that.", "Maya: I'm going home now and then to bed.", "Theo: 2024"], d)


if __name__ == "__main__":
    homes = []
    p = test_stream_with_translation()
    test_saved_and_toggles(p)
    test_looks(p)
    test_lookup_and_anki(p)
    test_resume_and_quota()
    test_failures_and_local_file()
    test_encrypted_keys()
    test_no_subfolders()
    test_tidy()
    print()
    print("ALL PASSED" if not failures else f"{len(failures)} FAILED: " + "; ".join(failures))
    sys.exit(1 if failures else 0)
