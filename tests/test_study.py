"""Word lookup, flashcards and the This video menu."""
import os, re, sys, time

from fake_mpv import Player, VIDEO, check, fresh_home
from sample_video import final_cues, watched_video


def test_lookup_and_anki():
    print("word lookup and Anki")
    p = watched_video()
    # on Windows Anki is looked for in Program Files, which the tests can't fake
    q = Player(p.home, conf="anki_path=anki\n" if sys.platform == "win32" else "")
    q.lua('fire("file-loaded")'); q.run()
    q.lua("time_pos = 0.5")
    q.key("lookup")
    kind, menu = q.menus[-1]
    check("off by default: the key offers to switch it on right there", menu["title"] == "Word lookup is off"
          and [i["title"] for i in menu["items"]][0] == "Switch it on and look up this line" and len(q.requests) == 0, menu["title"])
    q.action("lookup-enable")
    kind, menu = q.menus[-1]
    titles = [i["title"] for i in menu["items"]]
    check("lists the words of the translated line", titles[:5] == ["xalpha", "x0", "xbravo", "xdelta", "xfoxtrot"] and menu["title"].startswith("xalpha x0"), titles)
    q.action("lookup", "xalpha")
    box = q.panel().split("\n")
    check("one request explains the word, shown in a box with its parts apart", q.count("lookup") == 1
          and box[:5] == ["Dutch", "xalpha", "the first letter", "Dictionary form", "xalpha (noun)"]
          and "Show an example sentence" in box, box)
    check("the request carries the sentence for context", "xalpha x0 xbravo" in q.requests[-1][2]["messages"][1]["content"] and "Dutch" in q.requests[-1][2]["messages"][1]["content"])
    q.press("e")
    box = q.panel().split("\n")
    at = box.index("Example") if "Example" in box else -1
    check("E shows the example under its own heading, without another request",
          box[at + 1: at + 3] == ["xalpha xis xgood.", "Alpha is good."] and q.count("lookup") == 1, box)
    q.action("lookup", "xalpha")
    check("looking the same word up again is free", q.count("lookup") == 1)
    q.action("anki-word", "xalpha")
    note = q.anki[-1] if q.anki else {}
    deck = "lingua-subs::Three friends argue about names::Original - Dutch"
    check("Anki: a deck per video and language pair, and the note type, are made when missing",
          deck in q.anki_decks and "lingua-subs" in q.anki_models and note.get("deckName") == deck, (q.anki_decks, q.anki_models, q.osd()[-1]))
    f = note.get("fields", {})
    check("word card: each part in its own field",
          f.get("Front") == "xalpha" and f.get("Back") == "the first letter" and f.get("Form") == "xalpha (noun)"
          and f.get("Sentence") == "xalpha x0 xbravo xdelta xfoxtrot" and f.get("SentenceMeaning") == "Alpha 0 bravo delta foxtrot!"
          and f.get("Example") == "xalpha xis xgood." and f.get("ExampleMeaning") == "Alpha is good." and f.get("Context") == ""
          and note.get("tags") == ["lingua-subs"], note)
    css = q.note_type.get("css", "") if q.note_type else ""
    back = q.note_type["cardTemplates"][0]["Back"] if q.note_type else ""
    check("the card reads like a dictionary entry, every part with its own note", "ls-form" in back
          and "from the video" in back and "{{#Example}}" in back and "serif" in css and ".nightMode" in css, back[:200])
    pic = (note.get("picture") or [{}])[0]
    check("card carries a screenshot of the scene, deleted afterwards", pic.get("existed") and not os.path.exists(pic["path"]) and pic.get("fields") == ["Picture"], pic)
    check("success is reported with the deck", "Added to Anki (" + deck + ")" in q.osd()[-1], q.osd()[-1])
    check("no sound unless switched on", f.get("Audio") == "" and not note.get("audio"), f.get("Audio"))
    q.action("anki-sentence")
    f = q.anki[-1]["fields"]
    check("sentence card: translation on the front, original on the back", f["Front"].startswith("xalpha x0") and f["Back"].startswith("Alpha 0 bravo"), f)
    q.action("anki-sentence")
    check("adding it twice says it is already there", q.osd()[-1] == "Already in Anki", q.osd()[-1])

    q.anki_open = False
    q.anki.clear()      # so the card that waits is not a duplicate later
    before = len(q.menus)
    q.action("anki-word", "xalpha")
    menu = q.menus[-1][1] if len(q.menus) > before else {}
    titles = [i["title"] for i in menu.get("items", [])]
    check("Anki closed: the card waits, and a short guide to connect Anki opens",
          "waits" in q.osd()[-1] and titles[:2] == ["1 card is waiting", "Open Anki"] and "Copy the AnkiConnect code" in titles, (titles, q.osd()[-1]))
    q.action("anki-copy-code")
    check("the AnkiConnect code is copied for pasting into Anki", q.clipboard == "2055492159" and "Tools > Add-ons" in q.osd()[-1], (q.clipboard, q.osd()[-1]))
    waiting = os.listdir(os.path.join(q.cache, "cards"))
    check("the waiting card keeps its screenshot", len(waiting) == 1 and waiting[0].endswith(".jpg"), waiting)
    q.anki_open = True
    q.action("anki-open")
    check("Open Anki starts it, then sends the waiting card", q.launched and "Anki is connected" in q.osd()[-1]
          and "1 waiting card added" in q.osd()[-1] and q.anki[-1]["fields"]["Front"] == "xalpha"
          and q.anki[-1]["fields"]["Form"] == "xalpha (noun)" and q.anki[-1]["picture"][0]["existed"], (q.launched, q.osd()[-1]))
    check("nothing is left waiting", not os.path.exists(os.path.join(q.conf_dir, "script-opts", "lingua_subs_anki_queue.json"))
          and os.listdir(os.path.join(q.cache, "cards")) == [], os.listdir(os.path.join(q.cache, "cards")))

    q.anki_open = False
    q.action("anki-sentence")
    q.action("cards-to", "file")
    cards = os.path.join(q.home, "lingua-subs cards.tsv")
    text = open(cards, encoding="utf-8-sig", newline="").read() if os.path.exists(cards) else ""
    check("choosing the cards file sends waiting cards there", text.startswith("xalpha x0") and "1 waiting card saved to" in q.osd()[-1], (text[:80], q.osd()[-3:]))
    check("cards file is one card per line, tabs between columns", text.count("\r\n") == 1 and text.split("\r\n")[0].count("\t") == 3, repr(text[:200]))
    q.action("anki-word", "xalpha")
    check("file-only mode needs no Anki and takes no screenshot", open(cards, encoding="utf-8-sig", newline="").read().count("\r\n") == 2
          and "Card saved to" in q.osd()[-1] and os.listdir(os.path.join(q.cache, "cards")) == [], q.osd()[-1])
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
    check("chosen deck is used, with the video below it", q.anki[-1]["deckName"].startswith("Spanish::Vocab::Three friends"), q.anki[-1]["deckName"])
    r = Player(p.home)
    r.key("menu")
    video = [i for i in r.menus[-1][1]["items"] if i["title"] == "This video"][0]
    check("the switch is remembered and the menu offers lookup", any(i["title"] == "Look up a word in this line" for i in video["items"]))


def test_this_video():
    print("this video: test yourself, transcript, keep, export, delete")
    p = watched_video()
    q = Player(p.home)
    q.lua('fire("file-loaded")'); q.run()
    shown = q.lines("Dutch")
    q.key("hide-translation")
    hidden = q.lines("Dutch")
    check("hide translation: only the original, still with names and colours",
          "xalpha" not in "".join(hidden) and hidden[0].endswith("Alpha 0 bravo delta foxtrot!") and "Maya:" in hidden[0] and "\\N" not in hidden[0], hidden[0])
    check("hide translation costs no request", len(q.requests) == 0)
    q.key("hide-translation")
    check("pressing it again brings the translation back", q.lines("Dutch") == shown)

    q.lua("time_pos = 9")
    q.action("transcript")
    kind, menu = q.menus[-1]
    check("transcript lists every line, opened at the current one", len(menu["items"]) == 45 and menu["selected_index"] == 5
          and menu["items"][4]["hint"] == "0:08" and "xecho" in menu["items"][4]["title"] and "Echo 4" in menu["items"][4]["title"], (len(menu["items"]), menu.get("selected_index"), menu["items"][4]))
    q.action(*menu["items"][9]["value"][3:])
    check("picking a line jumps there", q.L.globals().seeked == "18.0" or str(q.L.globals().seeked) in ("18", "18.0"), q.L.globals().seeked)

    q.action("export-subs")
    out = os.path.join(q.home, "export")
    files = sorted(os.listdir(out)) if os.path.isdir(out) else []
    check("export writes an .srt and an .ass named after the video", files == ["Three friends argue about names.Dutch.ass", "Three friends argue about names.Dutch.srt"], files)
    text = open(os.path.join(out, files[1]), encoding="utf-8").read() if len(files) == 2 else ""
    check("exported srt: name, translation, original underneath", text.startswith("1\n00:00:00,000 --> 00:00:02,000\nMaya: xalpha x0") and "\nAlpha 0 bravo delta foxtrot!\n" in text, text[:160])

    q.key("hide-translation")
    q.action("export-subs")
    check("export always includes the translation, and the screen stays as it was",
          "xalpha" in open(os.path.join(out, files[1]), encoding="utf-8").read() and "xalpha" not in "".join(q.lines("Dutch")))
    q.key("hide-translation")

    old = time.time() - 30 * 86400
    for name in os.listdir(q.cache):
        if name.startswith(VIDEO):
            os.utime(os.path.join(q.cache, name), (old, old))
    q.action("keep")
    Player(p.home)
    check("kept subtitles survive the clean-up", os.path.exists(os.path.join(q.cache, VIDEO + ".srt")) and os.path.exists(os.path.join(q.cache, VIDEO + ".Dutch.tr")))
    q.action("keep")
    Player(p.home)
    check("un-kept old subtitles are cleaned up again", not os.path.exists(os.path.join(q.cache, VIDEO + ".srt")))


def test_delete_and_extras():
    print("delete, keys, status, first run")
    p = Player(fresh_home())
    p.lua('fire("file-loaded")'); p.run()
    check("first run: a hint about the menu key", any("press Alt+G" in o for o in p.osd()), p.osd())
    p.action("start", "Spanish")
    p.finish_whisper(final_cues(12))
    p.action("delete-video")
    left = [n for n in os.listdir(p.cache) if n.startswith(VIDEO)]
    check("delete removes this video's files and tracks", left == [] and p.tracks() == "", (left, p.tracks()))
    q = Player(p.home)
    q.lua('fire("file-loaded")'); q.run()
    check("the first-run hint shows only once", not any("press Alt+G" in o for o in q.osd()), q.osd())
    q.action("keys")
    raw = q.L.globals().panels["panel"]
    check("keys overview: each key as it is printed on the keyboard, with what it does",
          "}Alt+T" in raw and "}hide or show the translation" in raw and "}Alt+G" in raw and "}Ctrl+Left" in raw, q.panel())
    q.press("ESC")
    q.action("status")
    check("status shows the version and today's requests", re.search(r"lingua-subs \d+\.\d+\.\d+", q.panel())
          and "Nothing running" in q.panel() and "Requests to online services today: 2" in q.panel(), q.panel())
    q.press("ESC")


def test_decks_and_card_audio():
    print("flashcards: decks per video and language, sound, older note types")
    p = Player(fresh_home(), conf="word_lookup=yes\nnative_language=Dutch\n")
    p.anki_models.append("lingua-subs")
    p.anki_fields["lingua-subs"] = ["Front", "Back", "Context", "Picture", "Source"]
    p.action("card-audio", "clip")
    p.action("start", "Dutch")
    p.lua('fire_log("Detected language \'English\' with probability 0.98")')
    p.finish_whisper(final_cues(10))
    check("the spoken language Whisper reports is kept", open(os.path.join(p.cache, VIDEO + ".language.txt")).read().strip() == "English")
    p.lua("time_pos = 0.5")
    p.key("lookup")
    kind, menu = p.menus[-1]
    check("translating into your own language, you study the original", menu["title"].startswith("Alpha 0 bravo"), menu["title"])
    p.action("lookup", "bravo")
    p.action("anki-word", "bravo")
    note = p.anki[-1] if p.anki else {}
    check("deck: lingua-subs, then the video, then the language pair",
          note.get("deckName") == "lingua-subs::Three friends argue about names::English - Dutch", note.get("deckName"))
    check("an older lingua-subs note type gets the fields it lacks, after its own",
          p.anki_fields["lingua-subs"] == ["Front", "Back", "Context", "Picture", "Source", "Audio", "Form", "Sentence",
                                           "SentenceMeaning", "Example", "ExampleMeaning"]
          and "Card 1" in p.templates_updated["model"]["templates"] and len(p.styling_updates) == 1, p.anki_fields["lingua-subs"])
    sound = (note.get("audio") or [{}])[0]
    cut = [a for a in p.ffmpeg_runs if "-ss" in a]
    check("clip: the line is cut from the kept stream audio, in mp3", sound.get("existed") and sound.get("fields") == ["Audio"]
          and sound["filename"].endswith(".mp3") and cut and cut[-1][cut[-1].index("-i") + 1].endswith(".webm"), (sound, cut[-1:]))
    check("the clip starts just before the line", cut and cut[-1][cut[-1].index("-ss") + 1] == "0.00"
          and float(cut[-1][cut[-1].index("-t") + 1]) > 2, cut[-1:])
    p.no_mp3 = True
    p.action("anki-sentence")
    sound = (p.anki[-1].get("audio") or [{}])[0]
    check("an ffmpeg without mp3 makes an m4a instead", sound.get("filename", "").endswith(".m4a"), sound)
    p.lua('fire("shutdown")')
    check("the stream audio is deleted when mpv closes", not any(n.endswith(".webm") for n in os.listdir(os.path.join(p.cache, "audio"))))

    q = Player(fresh_home(), conf="word_lookup=yes\n")
    q.action("card-audio", "voice")
    q.action("start", "Spanish")
    q.finish_whisper(final_cues(6))
    q.lua("time_pos = 0.5")
    q.key("lookup")
    q.action("lookup", "xalpha")
    q.action("anki-word", "xalpha")
    f = q.anki[-1]["fields"] if q.anki else {}
    check("voice: Anki reads the word itself in the card's language",
          f.get("Audio") == "[anki:tts lang=es_ES]xalpha[/anki:tts]" and not q.anki[-1].get("audio"), f.get("Audio"))
    check("a clip needs the spoken language, so a translation card falls back to the voice",
          q.ffmpeg_runs == [] or not any("-ss" in a for a in q.ffmpeg_runs))
    q.action("switch", "anki_subdecks")
    q.action("anki-sentence")
    check("subdecks can be switched off", q.anki[-1]["deckName"] == "lingua-subs", q.anki[-1]["deckName"])

    r = Player(q.home)
    r.anki_open = False
    r.lua("time_pos = 0.5")
    r.action("toggle", "lookup")
    r.key("lookup")
    r.action("lookup", "xbravo")
    r.action("anki-word", "xbravo")
    s = Player(q.home)
    s.run(10)
    check("cards that waited are sent when mpv starts and Anki is open",
          s.anki and s.anki[-1]["fields"]["Front"] == "xbravo" and "waited for Anki" in s.osd()[-1], s.osd()[-1:])
