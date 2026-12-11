"""Transcribing, translating and keeping subtitles."""
import os, re, time

from fake_mpv import Player, VIDEO, check, fresh_home
from sample_video import final_cues, sentence, watched_video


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
    check("the key never appears on curl's command line (mpv logs it)", not any(re.search(r"\bk1\b", a) for r in p.requests for a in r[4]), p.requests[0][4])
    check("request and key files are deleted once the request is done", p.seen_files and not any(os.path.exists(f) for f in p.seen_files), [f for f in p.seen_files if os.path.exists(f)][:3])
    return p


def test_youtube_asked_once():
    print("streams: YouTube is asked once, by mpv")
    p = Player(fresh_home())
    p.mpv_asked_youtube({"id": "abc", "title": "Ordering coffee in Madrid", "channel": "Calle Mayor",
                         "description": "", "formats": [{"format_id": "251", "url": "https://example.invalid/a"}]})
    p.action("start", "none")
    check("the audio comes from the links mpv already has", p.whisper is not None and p.asked_youtube() == []
          and any("--load-info-json" in a for a in p.ytdl_calls), p.ytdl_calls)
    about = open(os.path.join(p.cache, VIDEO + ".about.txt")).read()
    check("title and channel come from the same answer", "Ordering coffee in Madrid" in about and "Calle Mayor" in about, about)
    check("the saved answer is cleaned up", not any(f.endswith(".mpv.json") for f in os.listdir(os.path.join(p.cache, "tmp"))), os.listdir(os.path.join(p.cache, "tmp")))

    q = Player(fresh_home())
    q.mpv_asked_youtube({"id": "abc", "title": "Old links", "formats": [{"format_id": "251", "url": "https://example.invalid/a"}]})
    q.links_expired = True
    q.action("start", "none")
    check("links that ran out: YouTube is asked again, once", q.whisper is not None and len(q.asked_youtube()) == 1, q.ytdl_calls)

    r = Player(fresh_home())
    r.action("start", "none")
    check("without mpv's answer (older mpv) yt-dlp asks YouTube itself", r.whisper is not None and len(r.asked_youtube()) == 1, r.ytdl_calls)


def test_saved_and_toggles():
    print("reopening, names toggle, manual fixes")
    p = watched_video()
    q = Player(p.home)
    q.lua('fire("file-loaded")'); q.run()
    check("saved translation loads by itself", q.tracks() == "Dutch + original*" and "Maya:" in q.lines("Dutch")[0], q.tracks())
    q.key("names")
    check("names key hides names without a request", "Maya:" not in q.ass("Dutch") and len(q.requests) == 0, q.osd()[-1])
    q.key("names")
    check("names key shows them again", "Maya:" in q.lines("Dutch")[0] and q.osd()[-1] == "Speaker names: ON - Maya and Theo", q.osd()[-1])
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
    d = [re.sub(r"^[^:]+: ", "", re.sub(r"{[^}]*}", "", x)) for x in p.lines()]
    check("dangling sentence start moves on, fragments join, empty cue dropped",
          d == ["I really like that.", "I'm going home now and then to bed.", "2024"], d)


def test_stubborn_lines():
    print("a line the model keeps leaving out")
    p = Player(fresh_home())
    p.action("start", "none")
    cues = final_cues(10)
    p.finish_whisper(cues)
    missing = cues[4][2].split(": ", 1)[-1]
    p.left_out = {missing: 2}
    p.action("start", "Spanish")
    shown = p.lines("Spanish")
    check("it is tried again in a later batch and gets translated after all",
          any(missing.capitalize() in l and "x" + missing.split()[0] in l for l in shown) and len(shown) == 10, shown)
    q = Player(fresh_home())
    q.action("start", "none")
    q.finish_whisper(cues)
    q.left_out = {missing: 9}
    q.action("start", "Spanish")
    check("one that never comes back is shown untranslated, and translation still finishes",
          os.path.exists(os.path.join(q.cache, VIDEO + ".Spanish.done")) and q.count("translate") == 4, q.count("translate"))
