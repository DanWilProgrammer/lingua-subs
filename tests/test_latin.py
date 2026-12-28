"""Pinyin, romaji and Latin letters under lines in other scripts."""
import os

from fake_mpv import Player, VIDEO, check, fresh_home
from test_units import lua


def said(lines):
    return [(i * 2, i * 2 + 2, f"[SPEAKER_0{i % 2}]: " + text) for i, text in enumerate(lines)]


def test_written_out_here():
    print("Latin letters: alphabets written out without asking anyone")
    p = Player(fresh_home())
    latin = lambda text: lua(p, 'return require("lib.roman").latin(' + repr(text).replace("'", '"') + ') or ""')
    check("Russian", latin("Привет, как дела?") == "Privet, kak dela?", latin("Привет, как дела?"))
    check("capitals, also for whole words", latin("ЖУК и Щука") == "ZHUK i Shchuka", latin("ЖУК и Щука"))
    check("Ukrainian, with its own way of saying some letters", latin("Привіт, як справи? Георгій") == "Pryvit, yak spravy? Heorhiy",
          latin("Привіт, як справи? Георгій"))
    check("Greek, with its letter pairs", latin("Καλημέρα! Ευχαριστώ, μπορώ;") == "Kalimera! Evcharisto, boro;",
          latin("Καλημέρα! Ευχαριστώ, μπορώ;"))
    check("Korean, with sounds that change between syllables", latin("감사합니다 한국어") == "gamsahamnida hangugeo",
          latin("감사합니다 한국어"))
    check("Latin text is left alone", latin("Hello there") == "")
    needs = lambda text: lua(p, 'return require("lib.roman").needs(' + repr(text).replace("'", '"') + ') or "none"')
    check("Chinese and Japanese go to the AI", needs("你好") == "ai" and needs("こんにちは") == "ai", (needs("你好"), needs("こんにちは")))
    check("punctuation and emoji are not another script", needs("Hi… “ok” — 👍") == "none", needs("Hi… “ok” — 👍"))

    p.action("start", "Russian")
    p.translations = {"good morning everyone": "Доброе утро всем"}
    p.finish_whisper(said(["good morning everyone"]))
    line = p.lines("Russian")[0]
    check("a Russian translation shows its Latin letters under it", "Dobroe utro vsem" in line, line)
    check("no request was spent on it", p.count("latin") == 0 and "Latin letters" not in p.requests[-1][2]["messages"][0]["content"])


def test_pinyin_with_the_translation():
    print("Latin letters: pinyin comes with a Chinese translation")
    p = Player(fresh_home())
    p.translations = {"because I am not going to lie to myself": "因为我不会骗自己"}
    p.latin = {"因为我不会骗自己": "Yīnwèi wǒ bú huì piàn zìjǐ"}
    p.action("start", "Chinese (Simplified)")
    p.finish_whisper(said(["because I am not going to lie to myself"]))
    line = p.lines("Chinese (Simplified)")[0]
    check("pinyin sits right under the Chinese line", line.index("因为") < line.index("Yīnwèi") < line.index("because"), line)
    check("asked for in the same request as the translation", p.count("latin") == 0 and p.count("translate") == 1, p.count("latin"))

    p.key("latin-letters")
    check("Alt+L hides them", "Yīnwèi" not in p.lines("Chinese (Simplified)")[0] and any("Latin letters off" in o for o in p.osd()))
    p.key("latin-letters")
    check("and shows them again", "Yīnwèi" in p.lines("Chinese (Simplified)")[0])


def test_pinyin_for_the_original():
    print("Latin letters: a video in Chinese, without a translation")
    p = Player(fresh_home())
    p.latin = {"今天天气很好。": "Jīntiān tiānqì hěn hǎo."}
    p.action("start", "none")
    p.finish_whisper(said(["今天天气很好。"]))
    p.run()
    check("the AI is asked once for the lines it has to write", p.count("latin") == 1, p.count("latin"))
    check("and the pinyin shows under the line", "Jīntiān tiānqì hěn hǎo." in p.lines()[0], p.lines()[0])
    check("kept for next time", "Jīntiān" in open(os.path.join(p.cache, VIDEO + ".original.rom"), encoding="utf-8").read())

    q = Player(p.home)
    q.lua('fire("file-loaded")'); q.run()
    check("opening the video again asks nothing", q.count("latin") == 0, q.count("latin"))

    r = Player(fresh_home(), conf="romanize=no\n")
    r.latin = p.latin
    r.action("start", "none")
    r.finish_whisper(said(["今天天气很好。"]))
    r.run()
    check("switched off, nothing is asked or shown", r.count("latin") == 0 and "Jīntiān" not in r.lines()[0])


def test_updates():
    print("updates: told once, put in place on request")
    p = Player(fresh_home(), conf="update_check=yes\n")
    p.newest = "9.0.0"
    p.run()
    check("a newer version is mentioned", any("9.0.0 is out" in o for o in p.osd()), p.osd()[-2:])
    q = Player(p.home, conf="update_check=yes\n")
    q.newest = "9.0.0"
    q.run()
    check("GitHub is asked at most once a day", getattr(q, "version_checks", 0) == 0, getattr(q, "version_checks", 0))

    target = os.path.join(p.home, "installed")
    os.makedirs(os.path.join(target, "lib"))
    open(os.path.join(target, "main.lua"), "w").write("-- old main")
    p.lua('mp.get_script_directory = function() return %s end' % repr(target).replace("'", '"'))
    p.action("update")
    p.run()
    check("the new files replace the old ones", open(os.path.join(target, "main.lua")).read() == "-- new main"
          and os.path.exists(os.path.join(target, "lib", "settings.lua")), os.listdir(target))
    check("and it says to restart mpv", any("updated to 9.0.0" in o for o in p.osd()), p.osd()[-1:])

    os.makedirs(os.path.join(p.home, ".git"))
    checkout = os.path.join(p.home, "lingua-subs")
    os.makedirs(checkout)
    open(os.path.join(checkout, "main.lua"), "w").write("-- mine")
    p.lua('mp.get_script_directory = function() return %s end' % repr(checkout).replace("'", '"'))
    p.action("update")
    p.run()
    check("a git checkout is left to git", open(os.path.join(checkout, "main.lua")).read() == "-- mine"
          and any("git pull" in o for o in p.osd()), p.osd()[-1:])

    r = Player(fresh_home(), conf="")
    r.newest = "9.0.0"
    r.run()
    check("off unless switched on: nothing is asked", getattr(r, "version_checks", 0) == 0)
    r.action("check-update")
    check("asking by hand checks once", r.version_checks == 1 and any("9.0.0 is out" in o for o in r.osd()), r.osd()[-1:])
