"""Themes, accessibility modes and on-screen messages."""
import json, os

from fake_mpv import Player, check, fresh_home
from sample_video import final_cues, sentence, watched_video


def test_looks():
    print("themes and accessibility")
    p = watched_video()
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
    settings = [i for i in q.menus[-1][1]["items"] if i["title"] == "Settings"][0]
    look = [i for i in settings["items"] if i["title"] == "Look"][0]
    colours = [i for i in look["items"] if i["title"] == "Speaker colours"][0]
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
    q.action("save-theme")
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
    check("menu: recent language first, then six entries, then 100+ languages",
          kind == "open-menu" and titles[1] == "Dutch" and titles[2:8] == ["Answer what was just said", "This video", "Speakers", "Accessibility",
          "Settings", "Help"] and len(titles) > 110, titles[:8])
    check("menu: popular languages before rare ones", titles.index("Spanish") < titles.index("Icelandic") < titles.index("Esperanto"))


def test_messages():
    print("messages: position and quiet mode")
    p = Player(fresh_home())
    banner = lambda: p.L.eval("last_overlay")
    p.key("hide-translation")
    check("top left by default, exactly at mpv's own margins", "\\an7\\pos(25,22)" in banner(), banner()[:60])
    p.set_prop("fullscreen", "yes")
    p.key("hide-translation")
    check("in full screen, out of the way of uosc's title bar", "\\an7\\pos(25,86)" in banner(), banner()[:60])
    p.action("message-position", "top-left")
    check("top left means top left when chosen", "\\an7\\pos(25,22)" in banner(), banner()[:60])
    p.set_prop("fullscreen", "no")
    p.action("message-position", "top-right")
    check("top right when chosen", "\\an9\\pos(1255,22)" in banner(), banner()[:60])
    p.action("message-position", "below-title-bar")
    check("below uosc's title bar when chosen", "\\an7\\pos(25,86)" in banner(), banner()[:60])
    p.key("messages")
    check("quiet key says what it did", "Progress messages off" in p.osd()[-1], p.osd()[-1])
    before = len(p.osd())
    p.action("start", "Dutch")
    for i in range(25):
        p.emit(i, sentence(i))
    p.run()
    progress = [o for o in p.osd()[before:] if "Translating" in o or "Downloading" in o or "Making subtitles" in o]
    check("quiet mode hides progress news", progress == [], progress)
    p.action("status")
    check("answers to key presses still show", "lingua-subs " in p.panel(), p.panel())
    p.press("ESC")
    p.fail_models = {"model-a": "network", "model-b": "network", "llama": "network"}
    p.finish_whisper(final_cues(45))
    check("problems still show in quiet mode", any("are you online?" in o for o in p.osd()), p.osd()[-3:])
    q = Player(p.home)
    q.lua('fire("file-loaded")'); q.run()
    check("quiet mode is remembered", not any("Loaded saved" in o for o in q.osd()), q.osd())

    r = Player(fresh_home())
    with open(os.path.join(r.conf_dir, "script-opts", "uosc.conf"), "w") as f:
        f.write("top_bar_size=40\ntop_bar=never\n")
    r.set_prop("fullscreen", "yes")
    r.key("hide-translation")
    check("no title bar in uosc.conf, nothing to move for", "\\an7\\pos(25,22)" in r.L.eval("last_overlay"), r.L.eval("last_overlay")[:60])


def test_box_follows_accessibility():
    print("the box: sections, clicks and accessibility")
    p = watched_video()
    p.action("toggle", "lookup")
    p.lua("time_pos = 0.5")
    p.key("lookup")
    p.action("lookup", "xalpha")
    p.press("e")
    raw = p.L.globals().panels["panel"]
    example = [l for l in raw.split("\n") if l.endswith("}Alpha is good.")]
    check("translations in the box are quieter and in italics by default",
          example and "\\i1" in example[0] and "\\1a&H59&" in example[0], example)
    check("sections are split by a line, headings stand out", raw.count("\\p1}m 0 0 l") >= 3 and "}Dictionary form" in raw)
    p.action("mode", "dyslexia")
    p.action("lookup", "xalpha")
    raw = p.L.globals().panels["panel"]
    example = [l for l in raw.split("\n") if l.endswith("}Alpha is good.")]
    check("dyslexia mode: no italics, wider letter spacing", example and "\\i1" not in example[0] and "\\fsp2" in example[0], example)
    p.action("mode", "high_contrast")
    p.action("lookup", "xalpha")
    raw = p.L.globals().panels["panel"]
    example = [l for l in raw.split("\n") if l.endswith("}Alpha is good.")]
    check("high contrast: nothing dimmed, a black box, yellow headings", example and "\\1a&H00&" in example[0]
          and "\\1c&H000000&\\1a&H00&\\p1" in raw and "\\1c&H00FFFF&" in raw, example)

    buttons = p.lua("""
        local list = {}
        for i, b in ipairs(require('lib.shared').panel_buttons()) do list[i] = b.x0 .. ',' .. b.y0 .. ',' .. b.x1 .. ',' .. b.y1 end
        return table.concat(list, ';')
    """).split(";")
    x0, y0, x1, y1 = map(int, buttons[0].split(","))
    p.lua(f"mouse_pos = {{ x = {(x0 + x1) // 2}, y = {(y0 + y1) // 2} }}")
    before = len(p.anki)
    p.press("MBTN_LEFT")
    check("clicking a button works like pressing its key", len(p.anki) == before + 1, len(p.anki))
    p.lua("mouse_pos = { x = 1, y = 1 }")
    p.press("MBTN_LEFT")
    check("clicking elsewhere does nothing", len(p.anki) == before + 1 and p.panel() != "")
    p.press("b")
    check("B goes back to the list of words", p.panel() == "" and p.menus[-1][1]["title"].startswith("xalpha x0"))


def test_menus_hold_still():
    print("menus and the box: clicks are not taken for window drags")
    p = watched_video()
    check("window dragging starts on", p.prop("window-dragging") == "yes")
    p.set_prop("user-data/uosc/menu/type", "lingua-subs")
    check("off while a uosc menu is open", p.prop("window-dragging") == "no")
    p.set_prop("user-data/uosc/menu/type", None)
    check("back on when it closes", p.prop("window-dragging") == "yes")

    p.set_prop("user-data/uosc/menu/type", "lingua-subs")
    p.action("doctor")
    p.set_prop("user-data/uosc/menu/type", None)
    check("stays off while the box is still open", p.panel() != "" and p.prop("window-dragging") == "no")
    p.press("ENTER")
    check("on again once both are gone", p.panel() == "" and p.prop("window-dragging") == "yes")

    p.set_prop("window-dragging", "no")
    p.set_prop("user-data/uosc/menu/type", "playlist")
    p.set_prop("user-data/uosc/menu/type", None)
    check("someone who turned it off keeps it off", p.prop("window-dragging") == "no")

    p.set_prop("window-dragging", "yes")
    p.set_prop("user-data/uosc/menu/type", "lingua-subs")
    p.set_prop("window-dragging", "yes")      # changed by hand while the menu was open
    p.set_prop("user-data/uosc/menu/type", None)
    check("a change made while the menu was open is left alone", p.prop("window-dragging") == "yes")
    p.set_prop("user-data/uosc/menu/type", "lingua-subs")
    p.lua('fire("shutdown")')
    check("put back when mpv closes", p.prop("window-dragging") == "yes")


def test_cards_follow_accessibility():
    print("flashcards: design follows the accessibility modes")
    p = watched_video()
    os.makedirs(os.path.join(p.conf_dir, "fonts"), exist_ok=True)
    open(os.path.join(p.conf_dir, "fonts", "OpenDyslexic-Regular.otf"), "wb").write(b"OTTO")
    p.action("toggle", "lookup")
    p.lua("time_pos = 0.5")
    p.key("lookup")
    p.action("lookup", "xalpha")
    p.action("anki-word", "xalpha")
    check("a new card type comes with the readable design", p.note_type and ".ls-part" in p.note_type["css"]
          and "OpenDyslexic" not in p.note_type["css"] and p.styling_updates == [], p.styling_updates)
    p.action("mode", "dyslexia")
    p.action("mode", "large_text")
    p.action("anki-sentence")
    css = p.styling_updates[-1] if p.styling_updates else ""
    check("turning on dyslexia and large text restyles the cards once", "OpenDyslexic" in css and "font-size: 27px" in css
          and "font-style: normal" in css and ("_lingua-subs-OpenDyslexic.otf", True) in p.media, (css[-300:], p.media))
    p.action("lookup", "xbravo")
    p.action("anki-word", "xbravo")
    check("and not again until they change", len(p.styling_updates) == 1, len(p.styling_updates))


def test_tips():
    print("tips: one at a time, each once")
    p = Player(fresh_home(), conf="tips=yes\n")
    p.action("start", "Dutch")
    p.finish_whisper(final_cues(6))
    tips = [m for m in p.osd() if m.startswith("Tip:")]
    check("after the first translation: how to test yourself, and after the names: how to fix them",
          tips == ["Tip: Alt+T hides the translation, so you can test yourself",
                   "Tip: Alt+N shows or hides names. A wrong one? Alt+G > Speakers"], tips)
    p.action("start", "Spanish")
    tips = [m for m in p.osd() if m.startswith("Tip:")]
    check("after the second translation: answering", len(tips) == 3 and "Alt+A pauses" in tips[-1], tips)
    p.action("start", "Dutch")
    check("a translation that is only loaded again shows no new tip",
          len([m for m in p.osd() if m.startswith("Tip:")]) == 3, [m for m in p.osd() if m.startswith("Tip:")])
    p.action("switch", "tips")
    q = Player(p.home, conf="tips=yes\n")
    q.action("start", "German")
    check("switched off in Help, no more tips", not any(m.startswith("Tip:") for m in q.osd()), q.osd()[-3:])
