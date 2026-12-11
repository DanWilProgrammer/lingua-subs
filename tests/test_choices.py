"""How long subtitles are kept, and ancient languages."""
import os, time

from fake_mpv import Player, VIDEO, check, fresh_home
from sample_video import final_cues, watched_video


def age(path, days):
    then = time.time() - days * 86400
    os.utime(path, (then, then))


def test_keeping_subtitles():
    print("keeping saved subtitles")
    p = watched_video()
    p.key("menu")
    settings = [i for i in p.menus[-1][1]["items"] if i["title"] == "Settings"][0]
    keep = [i for i in settings["items"] if i["title"] == "Keep saved subtitles for"][0]
    titles = [i["title"] for i in keep["items"]]
    check("the menu offers clear choices, 5 days by default", keep["hint"] == "5 days"
          and titles[:7] == ["1 day", "3 days", "5 days", "2 weeks", "1 month", "3 months", "Until I delete them"], (keep["hint"], titles))
    p.action("keep-days", "1")
    check("the choice is confirmed and remembered", "kept 1 day" in p.osd()[-1] and Player(p.home).lua(
        "return require('lib.shared').keep_days()") == 1, p.osd()[-1])

    for name in os.listdir(p.cache):
        if name.startswith(VIDEO) and os.path.isfile(os.path.join(p.cache, name)):
            age(os.path.join(p.cache, name), 2)
    open(os.path.join(p.cache, "other.srt"), "w").write("1\n00:00:00,000 --> 00:00:01,000\nhi\n")
    Player(p.home)
    left = os.listdir(p.cache)
    check("after the chosen time unused subtitles are deleted, newer ones stay",
          VIDEO + ".srt" not in left and "other.srt" in left, left)

    q = watched_video()
    q.action("keep-days", "0")
    for name in os.listdir(q.cache):
        if os.path.isfile(os.path.join(q.cache, name)):
            age(os.path.join(q.cache, name), 400)
    Player(q.home)
    check("'until I delete them' keeps even very old subtitles", VIDEO + ".srt" in os.listdir(q.cache))
    q.action("status")
    check("the status shows what is kept and for how long", "kept until you delete them" in " ".join(q.panel().split()), q.panel())
    q.press("ESC")

    w = watched_video()
    w.action("keep-days", "1")
    age(os.path.join(w.cache, VIDEO + ".srt"), 30)
    Player(w.home)
    check("a video watched lately keeps all its files, even ones written long ago",
          VIDEO + ".srt" in os.listdir(w.cache), os.listdir(w.cache))

    r = watched_video()
    open(os.path.join(r.cache, "pinned.srt"), "w").write("x")
    open(os.path.join(r.cache, "pinned.keep"), "w").write("")
    open(os.path.join(r.cache, "gone.srt"), "w").write("x")
    open(os.path.join(r.cache, "gone.Dutch.tr"), "w").write("x")
    r.action("clear-cache")
    left = os.listdir(r.cache)
    check("deleting now keeps pinned videos and the open one", "pinned.srt" in left and VIDEO + ".srt" in left
          and "gone.srt" not in left and "gone.Dutch.tr" not in left and "Deleted 2 saved files" in r.osd()[-1], (left, r.osd()[-3:]))


def test_ancient_languages():
    print("ancient languages")
    p = Player(fresh_home())
    p.key("menu")
    titles = [i["title"] for i in p.menus[-1][1]["items"]]
    check("not offered unless switched on", "Latin" not in titles and "Ancient Greek" not in titles)
    p.action("switch", "ancient", "ancient_languages")
    p.key("menu")
    items = {i["title"]: i for i in p.menus[-1][1]["items"]}
    check("switched on: Latin and others appear, marked as rougher", "Latin" in items and "Classical Chinese" in items
          and "rougher" in items["Latin"]["hint"], list(items)[-5:])
    p.action("start", "Latin")
    check("picking one the first time says what to expect", "much rougher" in "".join(p.osd()), p.osd()[-2:])
    p.finish_whisper(final_cues(6))
    count = sum("much rougher" in m for m in p.osd())
    p.action("start", "Latin")
    check("only the first time", sum("much rougher" in m for m in p.osd()) == count)
    q = Player(fresh_home(), conf="ancient_languages=yes\n")
    q.key("menu")
    check("ancient_languages=yes in the settings file works too", any(i["title"] == "Sanskrit" for i in q.menus[-1][1]["items"]))


def test_videos_with_the_same_name():
    print("two videos with the same file name")
    home = fresh_home()
    for show, size in (("Show A", 1000), ("Show B", 2000)):
        os.makedirs(os.path.join(home, show))
        with open(os.path.join(home, show, "Episode 1.mkv"), "wb") as f:
            f.write(b"x" * size)
    a = Player(home, path=os.path.join(home, "Show A", "Episode 1.mkv"))
    a.action("start", "none")
    a.finish_whisper(final_cues(5))
    key_a = a.lua("return (require('lib.shared').video_key())")
    b = Player(home, path=os.path.join(home, "Show B", "Episode 1.mkv"))
    b.lua('fire("file-loaded")'); b.run()
    key_b = b.lua("return (require('lib.shared').video_key())")
    check("each gets its own key, named after the file", key_a != key_b and key_a.startswith("Episode 1-"), (key_a, key_b))
    check("the second does not get the first one's subtitles", not b.tracks() and os.path.exists(os.path.join(home, "cache", key_a + ".srt")),
          (b.tracks(), os.listdir(os.path.join(home, "cache"))))

    # saved before keys had the code in them
    old = fresh_home()
    os.makedirs(os.path.join(old, "cache"))
    with open(os.path.join(old, "clip.mkv"), "wb") as f:
        f.write(b"x" * 10)
    for name, text in (("clip.srt", "1\n00:00:01,000 --> 00:00:02,000\nhola\n\n"), ("clip.Spanish.tr", "x\tx\n"),
                       ("clip.Spanish.done", ""), ("clip.part2.srt", "1\n00:00:01,000 --> 00:00:02,000\nother\n\n")):
        with open(os.path.join(old, "cache", name), "w") as f:
            f.write(text)
    c = Player(old, path=os.path.join(old, "clip.mkv"))
    c.lua('fire("file-loaded")'); c.run()
    key = c.lua("return (require('lib.shared').video_key())")
    left = sorted(os.listdir(os.path.join(old, "cache")))
    check("subtitles saved the old way are kept and shown, another video's are left alone",
          key + ".srt" in left and key + ".Spanish.done" in left and "clip.srt" not in left and "clip.part2.srt" in left
          and c.tracks() != [], (left, c.tracks()))
