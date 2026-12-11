"""Small checks of single modules, so a failure points at one file.

The scenario tests watch whole videos; when one of those fails, these
usually say which piece is to blame.
"""
import os

from fake_mpv import Player, check, fresh_home


def lua(p, code):
    return p.lua("local S = require('lib.shared')\n" + code)


def test_srt():
    print("units: srt.lua")
    p = Player(fresh_home())
    path = os.path.join(p.home, "t.srt")
    with open(path, "w", encoding="utf-8") as f:
        f.write("1\n00:00:01,000 --> 00:00:02,500\n[SPEAKER_01]: Hello there\n\n"
                "2\n00:00:03,000 --> 00:00:04,000\nIt was\n2024\n\n3\n00:00:05,000 --> 00:00:06,000\n   \n\n")
    first, count, joined = lua(p, f"""
        local srt = require('lib.srt')
        local list = srt.parse({path!r})
        return list[1].speaker .. '|' .. list[1].text .. '|' .. list[1].t0 .. '|' .. list[1].t1, #list, list[2].text
    """)
    check("parse: speaker label, text and times", first == "SPEAKER_01|Hello there|1|2.5", first)
    check("parse: a number on its own line is text, empty cues are dropped", count == 2 and joined == "It was 2024", (count, joined))
    at = lua(p, f"local srt = require('lib.srt'); local l = srt.parse({path!r}); "
                "return (srt.at(l, 1.2) or {}).text, (srt.at(l, 2.7) or {}).text, srt.at(l, 0.5) == nil")
    check("at: the line on screen, or the one just before; nothing before the first", at == ("Hello there", "Hello there", True), at)
    out = os.path.join(p.home, "back.srt")
    lua(p, f"local srt = require('lib.srt'); srt.write({out!r}, srt.parse({path!r}))")
    again = lua(p, f"local l = require('lib.srt').parse({out!r}); return #l, l[1].speaker")
    check("write and parse again gives the same lines", again == (2, "SPEAKER_01"), again)
    check("seconds: hours, minutes, commas or dots", lua(p, "return require('lib.srt').seconds('01:02:03.5')") == 3723.5)


def test_style():
    print("units: style.lua")
    p = Player(fresh_home())
    look = lua(p, """
        local style = require('lib.style')
        local l = style.resolve({ font_size = 50 }, { font_size = 60, font = 'Georgia' }, { font = 'Arial' },
            { high_contrast = true, large_text = true }, 'OpenDyslexic')
        return l.font_size, l.font, l.background, l.panel_color, l.text_scale
    """)
    check("resolve: settings, then theme, then menu choices, then modes", look[0] == 60 and look[1] == "Arial"
          and look[2] is True and look[3] == "#000000" and abs(look[4] - 1.35) < 0.01, look)
    theme = os.path.join(p.home, "t.conf")
    with open(theme, "w") as f:
        f.write("font_size=70\nkey_menu=x\nanki_url=http://evil\nbold=yes\npanel_size=40\n")
    t = lua(p, f"local t = require('lib.style').read_theme({theme!r}); return t.font_size, t.key_menu, t.anki_url, t.bold, t.panel_size")
    check("themes: only look settings are read, nothing else", t == (70, None, None, True, 40), t)
    check("escape: AI text never becomes formatting", lua(p, "return require('lib.style').escape('a{\\\\b1}b\\\\N')") == "a(/b1)b/N")
    check("colours: #RRGGBB becomes ASS's BBGGRR", lua(p, "return require('lib.style').bgr('#112233')") == "332211")


def test_languages():
    print("units: languages.lua")
    p = Player(fresh_home())
    L = "local L = require('lib.languages')\n"
    check("names from Whisper's codes and spellings", lua(p, L + "return L.name('en'), L.name('english'), L.name(' Spanish '), L.name('pt')")
          == ("English", "English", "Spanish", "Portuguese"))
    check("codes for Whisper", lua(p, L + "return L.code('Brazilian Portuguese'), L.code('Japanese'), L.code('Klingon')") == ("pt", "ja", None))
    check("voices for Anki", lua(p, L + "return L.voice('Latin American Spanish'), L.voice('Dutch'), L.voice('Latin')") == ("es_MX", "nl_NL", None))
    check("ancient languages are known as such", lua(p, L + "return L.is_ancient('Latin'), L.is_ancient('Spanish')") == (True, False))
    dupes = lua(p, L + """
        local seen, d = {}, {}
        for _, list in ipairs({ L.living, L.ancient }) do
            for _, n in ipairs(list) do if seen[n] then d[#d + 1] = n end; seen[n] = true end
        end
        return table.concat(d, ',')
    """)
    check("no language is listed twice", dupes == "", dupes)


def test_api_helpers():
    print("units: api.lua")
    p = Player(fresh_home())
    A = "local api = require('lib.api')\n"
    check("scrub: tokens and keys never reach a log line",
          lua(p, A + "return api.scrub('hf_abcDEF123 Bearer xyz sk-proj-123')") == "hf_*** Bearer *** sk-***")
    check("base64 for unlocked keys", lua(p, A + "return api.from_base64('aGVsbG8gd29ybGQ=')") == "hello world")
    check("withdrawn: an unrelated 404 is not a withdrawn model", not lua(p, A + "return api.withdrawn('404 page not found')"))

    # refusals as the services word them
    import json as _json
    now = 1_800_000_000
    replies = {
        "Gemini, too many this minute": ('{"error":{"code":429,"message":"You exceeded your current quota, please check your plan and '
            'billing details. Please retry in 41.6s.","status":"RESOURCE_EXHAUSTED","details":[{"violations":[{"quotaId":'
            '"GenerateRequestsPerMinutePerProjectPerModel-FreeTier"}]},{"retryDelay":"41s"}]}}', "busy", 41.6),
        "Gemini, used up for the day": ('{"error":{"code":429,"message":"You exceeded your current quota. Please retry in 20s.",'
            '"status":"RESOURCE_EXHAUSTED","details":[{"violations":[{"quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]}]}}',
            "quota", 20),
        "Gemini, overloaded": ('{"error":{"code":503,"message":"The model is overloaded. Please try again later.","status":"UNAVAILABLE"}}',
            "down", None),
        "Groq, tokens this minute": ('{"error":{"message":"Rate limit reached for model `m` on tokens per minute (TPM): Limit 12000. '
            'Please try again in 7.5s.","code":"rate_limit_exceeded"}}', "busy", 7.5),
        "Groq, tokens today": ('{"error":{"message":"Rate limit reached for model `m` on tokens per day (TPD): Limit 100000. '
            'Please try again in 7m12.5s.","code":"rate_limit_exceeded"}}', "quota", 432.5),
        "OpenRouter, free models today": ('{"error":{"message":"Rate limit exceeded: free-models-per-day.","code":429,"metadata":'
            '{"headers":{"X-RateLimit-Reset":"' + str((now + 3600) * 1000) + '"}}}}', "quota", 3600),
        "OpenAI, no credit left": ('{"error":{"message":"You exceeded your current quota, please check your plan and billing details.",'
            '"type":"insufficient_quota","code":"insufficient_quota"}}', "broken", None),
        "a wrong key": ('{"error":{"code":401,"message":"Invalid API key"}}', "broken", None),
        "a withdrawn model": ('{"error":{"code":404,"message":"models/gemini-1.0-pro is not found for API version v1beta"}}', "gone", None),
    }
    for name, (body, kind, wait) in replies.items():
        got = lua(p, A + f"return api.judge({_json.dumps(body)}, {now})")
        got_kind, got_wait = got if isinstance(got, tuple) else (got, None)
        ok = got_kind == kind and (wait is None and got_wait is None or got_wait is not None and abs(got_wait - wait) < 0.01)
        check(f"refusal read right: {name}", ok, (got_kind, got_wait))


def test_storage_and_platform():
    print("units: storage.lua and platform.lua")
    p = Player(fresh_home())
    check("days in words", lua(p, "return S.describe_days(1), S.describe_days(14), S.describe_days(30), S.describe_days(0), S.describe_days(5)")
          == ("1 day", "2 weeks", "1 month", "until you delete them", "5 days"))
    owners = lua(p, "local o = {} for _, n in ipairs({'a.srt', 'a.live.srt', 'a.Spanish.tr', 'a.b-12ab.Brazilian Portuguese.done',"
                    " 'a.speakers.txt', 'a.keep', 'a.original.ass', 'notes.md'}) do o[#o + 1] = tostring(S.owner(n)) end"
                    " return table.concat(o, '|')")
    check("which video a cache file belongs to, with dots in names too", owners == "a|a|a|a.b-12ab|a|a|a|nil", owners)
    check("keys as printed on the keyboard", lua(p, "return S.key('Alt+g'), S.key('Ctrl+LEFT'), S.key('+'), S.key('Ctrl+Alt+n'), S.key('ENTER')")
          == ("Alt+G", "Ctrl+Left", "+", "Ctrl+Alt+N", "Enter"))
    check("on a Mac, Alt is the Option key",
          lua(p, "S.platform.macos = true; local k = S.key('Alt+g'); S.platform.macos = false; return k") == "Option+G")
    check("times counted from now, the same on any clock",
          lua(p, "local t = os.time(); return S.from_now(t + 30), S.from_now(t + 44 * 60), S.from_now(t + 3600), S.from_now(t + 3 * 3600), S.from_now(t + 23 * 3600)")
          == ("in a minute", "in 44 minutes", "in about an hour", "in about 3 hours", "in about a day"))
    check("sizes in words", lua(p, "return S.describe_size(500), S.describe_size(3 * 1048576)") == ("1 KB", "3.0 MB"))
    paths = lua(p, "local P = S.platform; return P.absolute('/a/b.mkv'), P.absolute('C:\\\\x.mkv'), P.absolute('https://x.y/z'), P.absolute('clip.mkv')")
    check("absolute paths stay, relative ones get the folder mpv started in",
          paths[:3] == ("/a/b.mkv", "C:\\x.mkv", "https://x.y/z") and os.path.normpath(paths[3]) == os.path.join(p.conf_dir, "clip.mkv"), paths)
    check("Whisper's refusal of an option is recognised", lua(p, "return S.refused_options('error: unrecognized arguments: --beep_off') ~= false"))
    lua(p, "S.find_language('vid', \"Detected language 'japanese' with probability 0.9\")")
    check("the detected language is stored by its proper name", lua(p, "return S.spoken_language('vid')") == "Japanese")


def test_speaker_summary():
    print("units: the speakers message")
    p = Player(fresh_home())
    summary = lambda names: lua(p, "return S.names_summary({" + ", ".join(f"SPEAKER_0{i} = {n!r}" for i, n in enumerate(names)) + "})")
    check("names found, each once", summary(["Maya", "Theo", "maya"]) == "Maya and Theo", summary(["Maya", "Theo", "maya"]))
    check("voices without a name are counted, not listed",
          summary(["Miss Pauling", "Soldier", "Speaker 3", "Speaker 4", "Speaker 5"]) == "Miss Pauling, Soldier and 3 more without a name",
          summary(["Miss Pauling", "Soldier", "Speaker 3", "Speaker 4", "Speaker 5"]))
    check("a long cast is cut short", summary(list("ABCDEFGH")) == "A, B, C, D, E and 3 more", summary(list("ABCDEFGH")))
    check("no names at all", summary(["Speaker 1", "Speaker 2"]) == "2 voices, no names found", summary(["Speaker 1", "Speaker 2"]))
    check("one voice without a name", summary(["Speaker 1"]) == "one voice, no name found", summary(["Speaker 1"]))


def test_json():
    print("units: json.lua")
    p = Player(fresh_home())
    own = lua(p, """
        local j = require('lib.json')
        return j.own({ a = 1, b = { 1, 2.5, 'x"y\\n' }, c = {}, d = true, e = 'é' })
    """)
    check("our own encoder: maps, arrays, numbers, escapes, unicode", own == '{"a":1,"b":[1,2.5,"x\\"y\\n"],"c":[],"d":true,"e":"é"}', own)
    saved = lua(p, """
        local utils = require('mp.utils')
        local real = utils.format_json
        utils.format_json = function() return nil, 'error' end
        local path = S.paths.conf .. '/probe.json'
        S.write_json(path, { welcomed = true, recent = { 'Dutch' } })
        utils.format_json = real
        return S.read_json(path).recent[1]
    """)
    check("when mpv's encoder gives up, the save still happens", saved == "Dutch", saved)
