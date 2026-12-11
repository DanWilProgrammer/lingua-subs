"""Answering what someone in the video said, typed or spoken."""
import os, sys

from fake_mpv import Player, check, fresh_home
from sample_video import watched_video


def answered_line():
    """A session paused on line 3, said by Maya."""
    p = watched_video()
    p.lua("time_pos = 6.5")
    p.key("answer")
    return p


def test_typing_an_answer():
    print("answering: typing, marking, feedback")
    p = answered_line()
    box = p.panel()
    check("the key pauses and shows who said what", p.paused() and "Maya said:" in box and "Delta 3 echo golf alpha!" in box, box)
    check("you answer in the language you learn (the translation here)", "Answer in Dutch" in box, box)
    check("the translation of the line is shown too", "xdelta x3 xecho" in box, box)
    p.type("ik denk dat het goed ix")
    p.press("BS")
    p.type("s")
    p.press("LEFT"); p.press("LEFT"); p.press("LEFT")
    p.press("any_unicode", "!")
    check("typing, backspace and the cursor keys edit the answer",
          p.lua("return require('lib.shared').panel_text()") == "ik denk dat het goed! is", p.lua("return require('lib.shared').panel_text()"))
    p.press("HOME"); p.press("DEL")
    p.press("END"); p.press("Ctrl+BS")
    check("Home, Delete, End and Ctrl+Backspace work too",
          p.lua("return require('lib.shared').panel_text()") == "k denk dat het goed! ", p.lua("return require('lib.shared').panel_text()"))
    p.press("Ctrl+BS"); p.press("Ctrl+BS")
    p.type("goed is")
    p.press("ENTER")
    ask = [r for r in p.requests if r[1] == "answer"]
    body = ask[-1][2]["messages"] if ask else [{}, {}]
    check("one request marks the answer, with the line and who said it",
          len(ask) == 1 and "Dutch teacher" in body[0]["content"] and "Maya says: \"Delta 3 echo golf alpha!\"" in body[1]["content"]
          and "k denk dat goed is" in body[1]["content"], body[1].get("content"))
    check("explanations come in your own language", "Write every explanation in English" in body[0]["content"])
    box = p.panel()
    check("the feedback shows every score as a number, the mistakes and the native version",
          "Your answer: 7/10" in box and "Grammar" in box and "Sounds native" in box and "\n5" in box
          and "es bueno -> está bien" in box and "Creo que está bien." in box, box)
    p.press("c")
    note = p.anki[-1] if p.anki else {}
    check("C makes a flashcard of the better version", note.get("fields", {}).get("Front") == "Creo que está bien."
          and "You said: k denk dat goed is" in note.get("fields", {}).get("Back", ""), note)
    p.press("r")
    check("R goes back to try again, keeping what you wrote", "Answer in Dutch" in p.panel()
          and p.lua("return require('lib.shared').panel_text()") == "k denk dat goed is")
    p.press("ESC")
    check("Esc closes the box and gives the keys back", p.panel() == "" and not p.press("ENTER"))


def test_answer_details():
    print("answering: languages, odd replies, nothing to answer")
    p = answered_line()
    p.press("TAB")
    check("Tab switches to answering in the video's language", "Answer in the language of the video" in p.panel(), p.panel())
    p.press("ESC")

    p.answer_reply = "Nice try! Your sentence is understandable but a bit stiff."
    p.key("answer")
    p.type("hallo")
    p.press("ENTER")
    check("a reply without scores is shown as it is", "Nice try!" in p.panel() and "Feedback" in p.panel(), p.panel())
    p.press("ENTER")

    parse = "return require('lib.shared').parse_feedback(%s)"
    f = p.lua(parse % '"**Grammar:** 8/10\\n**Vocabulary**: 6/10\\nNaturalness: 7\\nRelevance: 9\\nMistakes:\\n1. a -> b: why\\nBetter: Mejor así.\\nTip: practise"')
    check("scores are read from markdown and x/10 too", f and f.scores.GRAMMAR == 8 and f.scores.VOCABULARY == 6
          and f.scores.OVERALL == 8 and f.mistakes[1] == "a -> b: why" and f.better == "Mejor así.", f and dict(f.scores))
    f = p.lua(parse % '"GRAMMAR: 15\\nVOCABULARY: 0\\nNATURALNESS: 3\\nRELEVANCE: 4\\nOVERALL: 5\\nMISTAKES:\\n- none\\nBETTER: Bien."')
    check("scores stay between 0 and 10, and 'none' is not a mistake", f.scores.GRAMMAR == 10 and len(f.mistakes) == 0, f and dict(f.scores))

    q = Player(fresh_home())
    q.lua("time_pos = 0")
    q.key("answer")
    check("before any subtitles there is nothing to answer", q.panel() == "" and "Nothing has been said" in q.osd()[-1], q.osd()[-1])


def test_speaking_an_answer():
    print("answering: speaking into the microphone")
    p = answered_line()
    p.press("Ctrl+r")
    rec = p.recording or []
    # Windows has no "default" microphone for ffmpeg, so the first one it lists is used
    mic = ("dshow" in rec and "audio=Microphone (Test Mic)" in rec) if sys.platform == "win32" else ("pulse" in rec and "default" in rec)
    check("Ctrl+R records the default microphone with ffmpeg", os.path.basename(rec[0] if rec else "") == "ffmpeg" and mic
          and "16000" in rec, rec)
    check("the box says it is recording", "Recording..." in p.panel(), p.panel())
    wav = rec[-1]
    p.press("Ctrl+r")
    clip = getattr(p, "clip_args", None) or []
    check("stopping fixes the file and Whisper turns it into text, in the language answered",
          clip[1:2] == [wav] and "--language" in clip and clip[clip.index("--language") + 1] == "nl", clip)
    check("the words appear in the box to check before sending",
          p.lua("return require('lib.shared').panel_text()") == "yo creo que es bueno", p.panel())
    check("the recording is deleted afterwards", not os.path.exists(wav))

    riff, data_size, total = p.lua("""
        local S = require('lib.shared')
        local path = S.paths.tmp .. '/fix.wav'
        local f = io.open(path, 'wb')
        f:write('RIFF' .. ('\\0'):rep(4) .. 'WAVEfmt ' .. '\\16\\0\\0\\0' .. ('\\0'):rep(16) .. 'data' .. ('\\0'):rep(4) .. ('ab'):rep(50))
        f:close()
        S.fix_wav(path)
        f = io.open(path, 'rb'); local data = f:read('*a'); f:close(); os.remove(path)
        local function le32(at) local a, b, c, d = data:byte(at, at + 3); return a + b * 256 + c * 65536 + d * 16777216 end
        return le32(5), le32(41), #data
    """)
    check("a recording stopped early gets its sizes written", riff == total - 8 and data_size == 100, (riff, data_size, total))

    p.press("ESC")
    p.lua("require('lib.shared').platform.windows = true")
    p.key("answer")
    p.press("Ctrl+r")
    rec = p.recording or []
    check("Windows: the microphone is found by name", "dshow" in rec and "audio=Microphone (Test Mic)" in rec, rec)
    p.press("Ctrl+r")
    p.lua("require('lib.shared').platform.windows = false")
    p.press("ESC")

    p.has_ffmpeg = False
    p.key("answer")
    p.press("Ctrl+r")
    check("without ffmpeg it says so and typing still works", "microphone could not be used" in p.osd()[-1].lower()
          and "Answer in" in p.panel(), p.osd()[-1])
