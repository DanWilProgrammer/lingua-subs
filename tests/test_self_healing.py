"""Staying up when something breaks: errors, updated programs, withdrawn
models, and "Check my setup"."""
import os, sys

from fake_mpv import Player, check, fresh_home
from sample_video import final_cues


def test_errors_do_not_stop_the_plugin():
    print("self-healing: one error never stops the rest")
    p = Player(fresh_home())
    p.lua("""
        local S = require('lib.shared')
        S.actions.boom = function() error('kaboom') end
        mp.register_event('file-loaded', function() error('broken handler') end)
    """)
    p.action("boom")
    shared = "require('lib.shared')"
    check("an error in an action is caught and reported once",
          "Something went wrong (message lingua-subs)" in p.osd()[-1] and "kaboom" in p.lua(f"return {shared}.problems[1].error"), p.osd()[-1])
    p.lua('fire("file-loaded")')
    p.run()
    check("an error in an event handler does not stop the other handlers",
          any("lingua-subs is ready" in m for m in p.osd()) and "broken handler" in p.lua(f"return {shared}.problems[1].error"))
    p.action("status")
    check("everything else keeps working", "lingua-subs " in p.panel() and "tried in this order" in p.panel(), p.panel())
    p.press("ESC")
    p.action("boom"); p.action("boom")
    check("the same error repeated is counted, not listed again", p.lua(f"return {shared}.problems[2].count") == 1
          and p.lua(f"return {shared}.problems[1].count") >= 2, p.lua(f"return {shared}.problems[1].count"))
    check("a missing module only switches off its own feature", p.lua(f"return {shared}.load('lib.not_there')") is False
          and "loading lib.not_there" in p.lua(f"return {shared}.problems[1].where"))


def test_updated_programs():
    print("self-healing: programs that changed")
    p = Player(fresh_home())
    p.ytdl_broken = True
    p.action("start", "Dutch")
    check("a failing download updates yt-dlp and tries again", p.ytdl_updates == 1 and p.whisper is not None, (p.ytdl_updates, p.osd()[-2:]))
    p.finish_whisper(final_cues(6))

    b = Player(fresh_home())
    b.bot_check = True
    b.action("start", "Dutch")
    check("YouTube's bot check is explained, not answered with an update", b.ytdl_updates == 0 and b.whisper is None
          and any("prove it is not a bot" in o for o in b.osd()), (b.ytdl_updates, b.osd()[-1:]))

    q = Player(fresh_home())
    q.whisper_refuses = True
    q.action("start", "none")
    args = q.whisper_args or []
    check("a Whisper that refuses an option is run again with the basic ones",
          args and "--max_line_width" not in args and "--model" in args and "basic options" in "".join(q.osd()), args)
    q.finish_whisper(final_cues(6))
    check("and its transcript is used", len(q.lines()) == 6, len(q.lines()))


def test_withdrawn_models():
    print("self-healing: a model the service withdrew")
    home = fresh_home()
    os.makedirs(os.path.join(home, "config", "script-opts"))
    with open(os.path.join(home, "config", "script-opts", "lingua_subs_providers.conf"), "w") as f:
        f.write("gemini | https://g.example/v1beta/openai | k1 | gemini-1.5-flash\n")
    p = Player(home)
    p.fail_models = {"gemini-1.5-flash": "gone"}
    p.models_reply = (200, ["models/gemini-2.5-flash", "models/gemini-2.5-flash-lite", "models/gemini-2.5-pro",
                            "models/text-embedding-004", "models/gemini-2.0-flash-exp"])
    p.action("start", "Dutch")
    p.finish_whisper(final_cues(10))
    used = [r[0] for r in p.requests]
    check("its closest successor takes over", "gemini-2.5-flash" in used and "xalpha" in p.ass("Dutch"), used)
    check("you are told which model replaced it", any("using gemini-2.5-flash instead" in m for m in p.osd()), p.osd()[-4:])
    retired = open(os.path.join(home, "config", "script-opts", "lingua_subs_retired.txt")).read()
    check("the swap is remembered", "gemini-1.5-flash@gemini|gemini-2.5-flash" in retired, retired)
    q = Player(home)
    q.action("start", "Spanish")
    check("after a restart the old model is not tried again", [r[0] for r in q.requests][:1] == ["gemini-2.5-flash"], [r[0] for r in q.requests])

    pick = "return require('lib.api').successor(%r, {%s})"
    def successor(old, offered):
        return p.lua(pick % (old, ", ".join(repr(m) for m in offered)))
    check("successor: same family, fewest extra words, newest", successor("gpt-4o-mini", ["gpt-4o-mini-tts", "gpt-4.1-mini", "gpt-5-mini",
          "gpt-4o-mini-search-preview", "gpt-5"]) == "gpt-5-mini")
    check("successor: groq style names", successor("llama-3.1-70b-versatile", ["llama-3.3-70b-versatile", "llama-guard-4-12b",
          "whisper-large-v3"]) == "llama-3.3-70b-versatile")
    check("successor: none when nothing fits", successor("mixtral-8x7b-32768", ["llama-3.3-70b", "gemma2-9b-it"]) is None)
    withdrawn = "return require('lib.api').withdrawn(%r)"
    check("withdrawn: recognised in the usual wordings",
          p.lua(withdrawn % '{"error":{"code":"model_not_found","message":"The model `gpt-4` does not exist"}}')
          and p.lua(withdrawn % "The model llama3-70b has been decommissioned")
          and not p.lua(withdrawn % '{"error":{"code":429,"message":"rate limit"}}'))


def test_check_my_setup():
    print("self-healing: Check my setup")
    p = Player(fresh_home())
    p.action("doctor")
    box = " ".join(p.panel().split())
    check("everything working shows as OK", box.count("OK ") >= 7 and "Problem" not in box and "Check my setup" in box, box)
    check("it names the services and how many models they offer", "Translation: first (2 models on offer)" in box, box)
    check("the services are asked once each", len(p.model_checks) == 2, len(p.model_checks))
    p.press("ESC")

    p.whisper_works, p.has_ffmpeg, p.ytdl_version = False, False, "2020.01.01"
    p.models_reply = (401, [])
    p.anki_open = False
    p.action("doctor")
    box = " ".join(p.panel().split())
    check("broken parts are named with what to do", "Problem Transcription: Faster-Whisper-XXL does not start" in box
          and "Run the installer again" in box and "the key was refused" in box, box)
    check("old yt-dlp, missing ffmpeg and a closed Anki are notes", "Note yt-dlp is" in box and "days old" in box
          and "Note No ffmpeg" in box and "Note Anki isn't answering" in box, box)
    p.press("c")
    check("C copies the report", p.clipboard and p.clipboard.startswith("lingua-subs ") and "Problem: Transcription" in p.clipboard, p.clipboard)
    p.press("ENTER")
    check("Enter closes it", p.panel() == "")

    os.remove(os.path.join(p.path_dir, "yt-dlp"))
    p.ran.clear()
    p.action("doctor")
    box = " ".join(p.panel().split())
    # Windows looks in more places than PATH, so there it is still started to be sure
    started = any(os.path.basename(a[0]) == "yt-dlp" for a in p.ran)
    check("a program that is not installed is reported without being started (mpv would log an error)",
          "yt-dlp is missing" in box and (sys.platform == "win32" or not started), [a[0] for a in p.ran])
    p.press("ENTER")

    q = Player(fresh_home())
    q.whisper_works = False
    q.run(20)
    check("after an update it checks quietly and speaks up about real problems",
          any("Transcription" in m and "does not start" in m for m in q.osd()) and q.model_checks == [], q.osd()[-2:])
    r = Player(q.home)
    r.whisper_works = False
    r.run(20)
    check("it does not repeat that check until the next update", not any("does not start" in m for m in r.osd()), r.osd()[-2:])
