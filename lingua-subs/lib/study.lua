--[[
    Word lookup and flashcards.

    Pick a word from the line on screen, see what it means there, and
    turn it (or the whole line) into a flashcard: straight into Anki
    through AnkiConnect, or into a tab-separated file that Anki, Quizlet,
    Mochi, RemNote and most other apps can import.
]]

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local json = require "lib.json"
local srt = require "lib.srt"
local api = require "lib.api"
local S = require "lib.shared"
local P = S.platform
local o = S.o
local actions = S.actions

local study = nil       -- the line being looked at

function S.lookup_on()
    if S.state.lookup ~= nil then return S.state.lookup end
    return o.word_lookup
end

function S.examples_on()
    if S.state.examples ~= nil then return S.state.examples end
    return o.lookup_examples
end

function S.card_destination()
    return S.state.flashcards or o.flashcards
end

function S.anki_deck()
    return S.state.anki_deck or o.anki_deck
end

local EDGES = { "¿", "¡", "«", "»", "“", "”", "„", "‘", "’", "…", "—", "–" }

local function split_words(sentence)
    local list, seen = {}, {}
    for word in sentence:gmatch("%S+") do
        for _, mark in ipairs(EDGES) do word = word:gsub(mark, "") end
        word = word:gsub("^%p+", ""):gsub("%p+$", "")
        if word ~= "" and not seen[word:lower()] then seen[word:lower()] = true; list[#list + 1] = word end
    end
    return list
end

---------------------------------------------------------------------
-- flashcards
---------------------------------------------------------------------

local function html(text)
    return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub("\n", "<br>"))
end

local function plain(text)
    return (text:gsub("[\t\r]", " "):gsub("\n+", " · "))
end

function S.cards_path()
    if o.cards_file ~= "" then return P.expand(o.cards_file) end
    return utils.join_path(P.documents(), "lingua-subs cards.tsv")
end

-- Front <tab> Back <tab> Context <tab> Source, one card per line
local function save_card_to_file(card)
    local path = S.cards_path()
    local new = not P.exists(path)
    local f = io.open(path, "ab")
    if not f then S.say("Could not write " .. path, 6); return false end
    if new then f:write("\239\187\191") end
    f:write(plain(card.front), "\t", plain(card.back), "\t", plain(S.card_extras(card)), "\t", plain(card.source or ""), "\r\n")
    f:close()
    return true
end

-- Anki splits deck names at "::", so a video title must not contain it
local function deck_part(text)
    text = tostring(text or ""):gsub("::+", ":"):gsub("[\r\n\t\"]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #text > 80 then text = text:sub(1, 80):gsub("[\192-\255][\128-\191]*$", "") .. "..." end
    return text
end

-- lingua-subs::<video title>::English - Spanish
function S.card_deck(key)
    local deck = S.anki_deck()
    if not S.choice("anki_subdecks") or not key then return deck end
    local title = deck_part(mp.get_property("media-title"))
    if title == "" then title = deck_part((S.about(key) or {}).title) end
    if title == "" then title = deck_part(key) end
    local spoken = S.spoken_language(key) or "Original"
    local target = S.shown_language(key)
    return deck .. "::" .. title .. "::" .. deck_part(target and (spoken .. " - " .. target) or spoken)
end

-- AnkiConnect, on this computer. Several calls go together in one
-- "multi" request; done(results) or done(nil) when Anki does not answer.
local function anki(calls, done)
    -- without a version AnkiConnect answers each call in a different shape
    for _, call in ipairs(calls) do call.version = 6 end
    local body = json.encode({ action = "multi", version = 6, params = { actions = calls } })
    local path = utils.join_path(S.paths.tmp, "anki-" .. math.random(100000, 999999) .. ".json")
    local f = io.open(path, "wb")
    if not f then return done(nil) end
    f:write(body)
    f:close()
    local args = { "curl", "-s", "--max-time", "15", "-X", "POST", o.anki_url,
        "-H", "Content-Type: application/json", "--data-binary", "@" .. path }
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false, capture_stdout = true, capture_stderr = true },
        function(ok, res)
            os.remove(path)
            local reply = ok and res and res.status == 0 and utils.parse_json(res.stdout or "")
            if type(reply) ~= "table" then return done(nil) end
            if type(reply.error) == "string" then return done(nil, reply.error) end
            done(type(reply.result) == "table" and reply.result or {})
        end)
end

-- each answer in a "multi" is { result = ..., error = ... }; a JSON null
-- arrives as nil, so either field may be missing
local function result_of(r)
    if type(r) == "table" and (r.result ~= nil or r.error ~= nil) then return r.result, r.error end
    return r, nil
end

-- The card type. New fields go at the end, so cards made by older
-- versions keep working; the template shows whatever a card has.
local FIELDS = { "Front", "Back", "Context", "Picture", "Audio", "Source",
    "Form", "Sentence", "SentenceMeaning", "Example", "ExampleMeaning" }
local TEMPLATE_VERSION = 3

local function part(field, label, class, second)
    return "{{#" .. field .. "}}<div class=\"ls-part " .. class .. "\"><div class=\"ls-label\">" .. label .. "</div>"
        .. "<div class=\"ls-said\">{{" .. field .. "}}</div>"
        .. (second and ("{{#" .. second .. "}}<div class=\"ls-trans\">{{" .. second .. "}}</div>{{/" .. second .. "}}") or "")
        .. "</div>{{/" .. field .. "}}"
end

-- Laid out like an entry in a printed dictionary: the headword, its
-- dictionary form in italics, the meaning, then the line from the video
-- and an example, and the scene as a captioned still.
local TEMPLATES = { ["Card 1"] = {
    Front = "<div class=\"ls\"><div class=\"ls-word\">{{Front}}</div>"
        .. "{{#Audio}}<div class=\"ls-audio\">{{Audio}}</div>{{/Audio}}"
        .. "{{#Sentence}}<div class=\"ls-cue\">{{Sentence}}</div>{{/Sentence}}</div>",
    Back = "<div class=\"ls\"><div class=\"ls-word\">{{Front}}</div>"
        .. "{{#Form}}<div class=\"ls-form\">{{Form}}</div>{{/Form}}"
        .. "{{#Audio}}<div class=\"ls-audio\">{{Audio}}</div>{{/Audio}}"
        .. "<hr id=\"answer\"><div class=\"ls-meaning\">{{Back}}</div>"
        .. part("Sentence", "from the video", "ls-video", "SentenceMeaning")
        .. part("Example", "example", "ls-example", "ExampleMeaning")
        .. part("Context", "notes", "ls-notes")
        .. "{{#Picture}}<div class=\"ls-still\">{{Picture}}{{#Source}}<div class=\"ls-caption\">{{Source}}</div>{{/Source}}</div>{{/Picture}}"
        .. "{{^Picture}}{{#Source}}<div class=\"ls-caption\">{{Source}}</div>{{/Source}}{{/Picture}}</div>",
} }

-- Ink on warm paper, set in a book face. Night mode keeps the same
-- feel in dark. One accent colour, for the small notes; every part has
-- its words as well, so colour is never the only clue.
local CARD_CSS = [[
.card { font-family: "Iowan Old Style", "Charter", "Bitstream Charter", "Sitka Text", Cambria, "Palatino Linotype",
  Palatino, "Book Antiqua", Georgia, serif; font-size: 21px; line-height: 1.5; text-align: left;
  color: #2b2622; background: #f5f0e6; }
.ls { max-width: 32em; margin: 0 auto; padding: 1.4em 1.2em 2em; }
.ls-word { font-size: 2.4em; font-weight: 700; line-height: 1.1; }
.ls-form { margin-top: .25em; font-style: italic; color: #75695d; }
.ls-audio { margin-top: .5em; }
.ls-cue { margin-top: 1em; font-style: italic; color: #75695d; }
hr#answer { border: 0; border-top: 1px solid #d8ccb9; margin: 1.1em 0 1em; }
.ls-meaning { font-size: 1.4em; line-height: 1.3; }
.ls-part { margin-top: 1.3em; }
.ls-label { font-size: .8em; font-style: italic; color: #a5402d; }
.ls-video .ls-said:before { content: "\201C"; }
.ls-video .ls-said:after { content: "\201D"; }
.ls-example .ls-said { font-style: italic; }
.ls-trans { font-size: .92em; color: #75695d; }
.ls-still { margin-top: 1.6em; }
.ls-still img { display: block; box-sizing: border-box; max-width: 100%; height: auto; border: 1px solid #d8ccb9;
  padding: 5px; background: #fffdf8; }
.ls-caption { margin-top: .5em; font-size: .75em; color: #8a7f72; }
.nightMode.card, .night_mode .card { color: #ebe3d5; background: #1c1a17; }
.nightMode .ls-form, .night_mode .ls-form, .nightMode .ls-cue, .night_mode .ls-cue,
.nightMode .ls-trans, .night_mode .ls-trans, .nightMode .ls-caption, .night_mode .ls-caption { color: #a99f90; }
.nightMode .ls-label, .night_mode .ls-label { color: #e08a6d; }
.nightMode hr#answer, .night_mode hr#answer { border-top-color: #3b362f; }
.nightMode .ls-still img, .night_mode .ls-still img { border-color: #3b362f; background: #26231f; }
]]

-- the accessibility modes chosen in lingua-subs carry over to the cards
local MODE_CSS = {
    large_text = ".card { font-size: 27px; }",
    dyslexia = "@font-face { font-family: 'OpenDyslexic'; src: url('_lingua-subs-OpenDyslexic.otf'); }\n"
        .. ".card { font-family: 'OpenDyslexic', Verdana, Tahoma, sans-serif; letter-spacing: .04em; word-spacing: .16em;"
        .. " line-height: 1.8; }\n.ls-form, .ls-cue, .ls-label, .ls-example .ls-said { font-style: normal; }"
        .. " .ls-label { font-weight: 700; } .ls-word { font-weight: 600; }",
    high_contrast = ".card, .nightMode.card, .night_mode .card { color: #ffffff; background: #000000; }\n"
        .. ".ls-form, .ls-cue, .ls-trans, .ls-caption, .nightMode .ls-form, .night_mode .ls-form, .nightMode .ls-cue,"
        .. " .night_mode .ls-cue, .nightMode .ls-trans, .night_mode .ls-trans, .nightMode .ls-caption,"
        .. " .night_mode .ls-caption { color: #ffffff; }\n"
        .. ".ls-label, .nightMode .ls-label, .night_mode .ls-label { color: #ffff00; }\n"
        .. "hr#answer, .nightMode hr#answer, .night_mode hr#answer { border-top: 2px solid #ffffff; }\n"
        .. ".ls-still img, .nightMode .ls-still img, .night_mode .ls-still img { border: 2px solid #ffffff; background: #000000; }",
}

local function active_modes()
    local list = {}
    for _, name in ipairs({ "large_text", "dyslexia", "high_contrast" }) do
        if (S.state.modes or {})[name] then list[#list + 1] = name end
    end
    return list
end

local function dyslexia_font()
    for _, name in ipairs({ "OpenDyslexic-Regular.otf", "OpenDyslexic-Regular.ttf" }) do
        local path = P.expand("~~/fonts/" .. name)
        if P.exists(path) then return path end
    end
end

function S.card_css()
    local css = CARD_CSS
    for _, name in ipairs(active_modes()) do css = css .. MODE_CSS[name] .. "\n" end
    return css
end

local NOTE_TYPE = {
    modelName = "lingua-subs",
    inOrderFields = FIELDS,
    css = CARD_CSS,
    cardTemplates = { { Name = "Card 1", Front = TEMPLATES["Card 1"].Front, Back = TEMPLATES["Card 1"].Back } },
}

-- The card type is made the first time. One made by an older version
-- gets the fields it lacks and the current design, and the design
-- follows the accessibility modes; each happens once per change.
local note_type_ready = nil
local function ready_note_type(done)
    if o.anki_note_type ~= "" then return done(true) end
    local wanted = TEMPLATE_VERSION .. "|" .. table.concat(active_modes(), ",")
    if note_type_ready == wanted then return done(true) end
    NOTE_TYPE.css = S.card_css()
    anki({ { action = "createModel", params = NOTE_TYPE },
        { action = "modelFieldNames", params = { modelName = NOTE_TYPE.modelName } } }, function(results)
        if not results then return done(false) end
        local _, exists = result_of(results[1])
        if not exists then
            -- just made, with the current design
            note_type_ready, S.state.anki_style = wanted, wanted
            S.save_state()
            return done(true)
        end
        local names = result_of(results[2])
        local have, calls = {}, {}
        for _, name in ipairs(type(names) == "table" and names or {}) do have[name] = true end
        local count = type(names) == "table" and #names or 0
        for _, name in ipairs(FIELDS) do
            if not have[name] then
                calls[#calls + 1] = { action = "modelFieldAdd", params = { modelName = NOTE_TYPE.modelName, fieldName = name, index = count } }
                count = count + 1
            end
        end
        if #calls == 0 and S.state.anki_style == wanted then note_type_ready = wanted; return done(true) end
        calls[#calls + 1] = { action = "updateModelTemplates", params = { model = { name = NOTE_TYPE.modelName, templates = TEMPLATES } } }
        calls[#calls + 1] = { action = "updateModelStyling", params = { model = { name = NOTE_TYPE.modelName, css = NOTE_TYPE.css } } }
        local font = (S.state.modes or {}).dyslexia and dyslexia_font()
        if font then
            -- a leading underscore keeps Anki from tidying it away as unused
            calls[#calls + 1] = { action = "storeMediaFile", params = { filename = "_lingua-subs-OpenDyslexic.otf", path = font } }
        end
        anki(calls, function(updated)
            if updated then
                note_type_ready = wanted
                S.state.anki_style = wanted
                S.save_state()
            end
            done(updated ~= nil)
        end)
    end)
end

-- everything beyond the front and back, as plain text: for the cards
-- file and for note types of your own
local function extras(card)
    local parts = {}
    if card.form and card.form ~= "" then parts[#parts + 1] = card.form end
    if card.sentence then parts[#parts + 1] = card.sentence .. (card.sentence_meaning and ("\n" .. card.sentence_meaning) or "") end
    if card.example then parts[#parts + 1] = card.example .. (card.example_meaning and ("\n" .. card.example_meaning) or "") end
    if card.context and card.context ~= "" then parts[#parts + 1] = card.context end
    return table.concat(parts, "\n\n")
end
S.card_extras = extras

local function send_to_anki(card, done)
    local custom = o.anki_note_type ~= ""
    local fields
    if custom then
        local more = extras(card)
        local back = card.back .. (more ~= "" and ("\n\n" .. more) or "") .. (card.source and ("\n" .. card.source) or "")
        fields = { [o.anki_front_field] = html(card.front) .. (card.tts or ""), [o.anki_back_field] = html(back) }
    else
        local function f(v) return v and html(v) or "" end
        fields = { Front = f(card.front), Back = f(card.back), Context = f(card.context), Source = f(card.source),
            Audio = card.tts or "", Form = f(card.form), Sentence = f(card.sentence),
            SentenceMeaning = f(card.sentence_meaning), Example = f(card.example), ExampleMeaning = f(card.example_meaning) }
    end
    local tags = {}
    for tag in o.anki_tags:gmatch("[^,%s]+") do tags[#tags + 1] = tag end
    local note = {
        deckName = card.deck, modelName = custom and o.anki_note_type or NOTE_TYPE.modelName,
        fields = fields, tags = tags, options = { allowDuplicate = false },
    }
    local stamp = os.time() .. "-" .. math.random(1000, 9999)
    if card.picture and P.exists(card.picture) and not custom then
        note.picture = { { path = card.picture, filename = "lingua-subs-" .. stamp .. ".jpg", fields = { "Picture" } } }
    end
    if card.sound and P.exists(card.sound) then
        note.audio = { { path = card.sound, filename = "lingua-subs-" .. stamp .. card.sound:match("%.%w+$"),
            fields = { custom and o.anki_front_field or "Audio" } } }
    end
    ready_note_type(function(ready)
        if not ready then return done(false) end
        anki({ { action = "createDeck", params = { deck = card.deck } }, { action = "addNote", params = { note = note } } },
            function(results, err)
                if not results then return done(false, err) end
                local _, problem = result_of(results[#results])
                if type(problem) == "string" then return done(false, problem) end
                done(true)
            end)
    end)
end

local function forget_media(card)
    if card.picture then os.remove(card.picture) end
    if card.sound then os.remove(card.sound) end
end

---------------------------------------------------------------------
-- cards that wait for Anki
---------------------------------------------------------------------

local function read_queue()
    local list = S.read_json(S.paths.anki_queue)
    return type(list) == "table" and list or {}
end

local function write_queue(list)
    if #list == 0 then os.remove(S.paths.anki_queue) else S.write_json(S.paths.anki_queue, list) end
end

local function queue(card)
    local list = read_queue()
    local keep = {}
    for _, k in ipairs({ "front", "back", "context", "source", "deck", "tts", "picture", "sound", "form", "sentence",
        "sentence_meaning", "example", "example_meaning" }) do keep[k] = card[k] end
    list[#list + 1] = keep
    write_queue(list)
    return #list
end

-- Send the waiting cards, one after another. done(sent, left)
local function flush_queue(done)
    local list, sent = read_queue(), 0
    local function step()
        local card = list[1]
        if not card then write_queue(list); return done(sent, 0) end
        send_to_anki(card, function(ok, err)
            if not ok and not err then write_queue(list); return done(sent, #list) end
            table.remove(list, 1)
            forget_media(card)
            if ok then sent = sent + 1 end
            step()
        end)
    end
    step()
end

local function flushed(sent)
    if sent > 0 then S.say(sent .. " card" .. (sent == 1 and "" or "s") .. " that waited for Anki " .. (sent == 1 and "is" or "are") .. " in Anki now", 5) end
end

function S.anki_waiting() return #read_queue() end

-- done(version) when AnkiConnect answers, done(nil) otherwise
function S.anki_ping(done)
    anki({ { action = "version" } }, function(results)
        local version = results and result_of(results[1])
        done(results and (version or true) or nil)
    end)
end

---------------------------------------------------------------------
-- connecting Anki
---------------------------------------------------------------------

local CODE = "2055492159"

local function anki_program()
    if o.anki_path ~= "" then return { P.expand(o.anki_path) } end
    if P.macos then return { "open", "-a", "Anki" } end
    if P.windows then
        local found = P.find({}, {
            (os.getenv("LOCALAPPDATA") or "") .. "\\Programs\\Anki\\anki.exe",
            (os.getenv("ProgramFiles") or "") .. "\\Anki\\anki.exe",
        })
        return found and { found } or nil
    end
    local found = P.find({ "anki" })
    if found then return { found } end
    for _, dir in ipairs({ "/var/lib/flatpak/app/net.ankiweb.Anki", P.home() .. "/.local/share/flatpak/app/net.ankiweb.Anki" }) do
        if P.exists(dir) then return { "flatpak", "run", "net.ankiweb.Anki" } end
    end
    return { "anki" }
end

-- The short guide shown whenever Anki does not answer. Cards are never
-- lost meanwhile: they wait and go in once Anki is there.
function S.anki_connect_menu(waiting)
    local items = {}
    if waiting and waiting > 0 then
        items[#items + 1] = { title = waiting .. " card" .. (waiting == 1 and " is" or "s are") .. " waiting",
            hint = "they go to Anki as soon as it answers" }
    end
    items[#items + 1] = S.item("Open Anki", "and send the waiting cards", "anki-open")
    items[#items + 1] = S.item("Copy the AnkiConnect code", CODE .. " - Anki: Tools > Add-ons > Get Add-ons, paste, restart", "anki-copy-code")
    items[#items + 1] = S.item("Check again", nil, "anki-check")
    items[#items + 1] = S.item("Save cards to a file instead", "for Quizlet, Mochi, RemNote...", "cards-to", "file")
    S.present({ type = "lingua-subs-anki", title = "Anki isn't answering - connect it in a minute", items = items })
end

actions["anki-copy-code"] = function()
    P.copy(CODE, function(ok)
        S.say(ok and ("Copied " .. CODE .. ".\nIn Anki: Tools > Add-ons > Get Add-ons, paste it, then restart Anki.")
            or ("The code is " .. CODE .. ".\nIn Anki: Tools > Add-ons > Get Add-ons, type it, then restart Anki."), 10)
    end)
end

local waiting_for_anki = false
actions["anki-open"] = function()
    local program = anki_program()
    if not program then
        S.say("Anki was not found. Install it from apps.ankiweb.net, or set anki_path in lingua_subs.conf.", 8)
        return
    end
    P.launch(program)
    if waiting_for_anki then return end
    waiting_for_anki = true
    S.say("Opening Anki...", 4)
    local tries = 0
    local function poll()
        anki({ { action = "version" } }, function(results)
            if results then
                waiting_for_anki = false
                flush_queue(function(sent)
                    S.say("Anki is connected." .. (sent > 0 and (" " .. sent .. " waiting card" .. (sent == 1 and "" or "s") .. " added.") or ""), 5)
                end)
                return
            end
            tries = tries + 1
            if tries < 23 then mp.add_timeout(2, poll); return end
            waiting_for_anki = false
            -- Anki started but nothing answers: the add-on is what is missing
            S.say("Anki is open but AnkiConnect isn't answering.\nAdd it: Tools > Add-ons > Get Add-ons, code " .. CODE .. ", then restart Anki.", 10)
            S.anki_connect_menu(S.anki_waiting())
        end)
    end
    mp.add_timeout(2, poll)
end

---------------------------------------------------------------------
-- making a card
---------------------------------------------------------------------

local function same_language(a, b)
    return a and b and S.languages.name(a) == S.languages.name(b)
end

-- the line itself, cut from the video, in mp3 (or m4a when ffmpeg has no mp3)
local function cut_clip(card, done)
    local source = card.key and S.media_source(card.key)
    if not source or not card.cue then return done(nil) end
    P.make_dir(S.paths.cards)
    local base = utils.join_path(S.paths.cards, "clip-" .. os.time() .. "-" .. math.random(1000, 9999))
    local from = math.max(0, card.cue.t0 - 0.25)
    local length = card.cue.t1 - card.cue.t0 + 0.6
    local function try(ext, codec, next_try)
        local args = { S.ffmpeg(), "-hide_banner", "-loglevel", "error", "-y", "-ss", string.format("%.2f", from),
            "-i", source, "-t", string.format("%.2f", length), "-vn", "-ac", "1" }
        for _, a in ipairs(codec) do args[#args + 1] = a end
        args[#args + 1] = base .. ext
        mp.command_native_async({ name = "subprocess", args = args, playback_only = false, capture_stdout = true,
            capture_stderr = true }, function(ok, res)
            local info = utils.file_info(base .. ext)
            if ok and res and res.status == 0 and info and info.size > 0 then return done(base .. ext) end
            os.remove(base .. ext)
            if next_try then return next_try() end
            msg.warn("Could not cut the clip: " .. tostring(res and res.stderr))
            done(nil)
        end)
    end
    try(".mp3", { "-c:a", "libmp3lame", "-q:a", "4" }, function() try(".m4a", { "-c:a", "aac", "-b:a", "96k" }) end)
end

-- Sound for the card, as chosen under Flashcards > Card audio:
--   voice  Anki reads the text aloud with the computer's own voice
--   clip   the line from the video, in the speaker's own voice
local function add_sound(card, done)
    local mode = S.card_audio()
    if mode == "off" then return done() end
    local function voice()
        local lang = S.languages.voice(card.language)
        if lang and card.say and card.say ~= "" then
            card.tts = "[anki:tts lang=" .. lang .. "]" .. html(card.say) .. "[/anki:tts]"
        end
        done()
    end
    -- a clip is only right for a card in the language that is spoken
    if mode == "clip" and card.cue and same_language(card.language, S.spoken_language(card.key)) then
        cut_clip(card, function(path)
            if path then card.sound = path; return done() end
            voice()
        end)
    else
        voice()
    end
end

-- card = { front, back, context, say, language, key, cue, picture }
function S.add_card(card)
    local where = S.card_destination()
    card.source = card.source or S.source_line()
    if where == "file" then
        if save_card_to_file(card) then S.say("Card saved to " .. S.cards_path(), 4) end
        forget_media(card)
        return
    end
    card.deck = card.deck or S.card_deck(card.key)
    add_sound(card, function()
        send_to_anki(card, function(ok, err)
            if ok then
                if where == "both" then save_card_to_file(card) end
                forget_media(card)
                S.say("Added to Anki (" .. card.deck .. ")", 3)
                if S.card_audio() == "off" then S.tip("card", 4) end
                if S.anki_waiting() > 0 then flush_queue(flushed) end
            elseif err and err:find("duplicate") then
                forget_media(card)
                S.say("Already in Anki", 3)
            elseif err then
                forget_media(card)
                S.say("Anki: " .. err, 6)
            else
                -- Anki is closed or AnkiConnect is missing: the card waits
                if where == "both" then save_card_to_file(card) end
                local waiting = queue(card)
                S.say("Anki isn't answering - the card waits and goes in once Anki is connected", 5)
                S.anki_connect_menu(waiting)
            end
        end)
    end)
end

local function snapshot()
    if not o.card_screenshot or o.anki_note_type ~= "" or S.card_destination() == "file" then return nil end
    P.make_dir(S.paths.cards)
    local path = utils.join_path(S.paths.cards, "card-" .. os.time() .. "-" .. math.random(1000, 9999) .. ".jpg")
    mp.commandv("screenshot-to-file", path, "video")
    return P.exists(path) and path or nil
end

function S.source_line()
    local pos = mp.get_property_number("time-pos") or 0
    return string.format("%s  %d:%02d", mp.get_property("media-title") or "", math.floor(pos / 60), math.floor(pos % 60))
end

-- shortly after start: cards that waited from last time go in if Anki is open
mp.add_timeout(8, function()
    if S.anki_waiting() > 0 and S.card_destination() ~= "file" then
        anki({ { action = "version" } }, function(results) if results then flush_queue(flushed) end end)
    end
end)

---------------------------------------------------------------------
-- the lookup menus
---------------------------------------------------------------------

local function word_menu()
    local items = {}
    for _, word in ipairs(study.words) do
        local known = study.results[word]
        items[#items + 1] = S.item(word, known and known.meaning or nil, "lookup", word)
    end
    if #study.words <= 1 and #study.sentence > 12 then
        items[#items + 1] = S.item("Split this line into words", "1 AI request", "lookup-split")
    end
    items[#items + 1] = S.item("Make a flashcard of the whole sentence", nil, "anki-sentence")
    return { type = "lingua-subs-words", title = study.sentence, items = items }
end

-- The answer to a lookup in the box: the word, what it means here, then
-- its dictionary form and an example, each under its own heading, and
-- buttons to click or keys to press for what comes next.
local function show_result(word)
    local r = study.results[word]
    local rows = {
        { study.language, "heading" },
        { word, "big" },
        { r.meaning, "strong" },
        { "", "rule" },
        { "Dictionary form", "heading" },
        { r.base, "text" },
    }
    local example = r.example ~= "-" and (S.examples_on() or study.show_example)
    if example then
        rows[#rows + 1] = { "", "rule" }
        rows[#rows + 1] = { "Example", "heading" }
        rows[#rows + 1] = { r.example, "text" }
        rows[#rows + 1] = { r.example_meaning, "dim", italic = true }
    end
    rows[#rows + 1] = { "", "rule" }
    local where = S.card_destination() == "file" and "the cards file" or "Anki"
    rows[#rows + 1] = { "Make a flashcard of this word (" .. where .. ")", "button", key = "f",
        run = function() actions["anki-word"](word) end }
    if study.other then
        rows[#rows + 1] = { "Make a flashcard of the whole sentence", "button", key = "s",
            run = function() actions["anki-sentence"]() end }
    end
    if not example and r.example ~= "-" then
        rows[#rows + 1] = { "Show an example sentence", "button", key = "e",
            run = function() actions["lookup-example"](word) end }
    end
    rows[#rows + 1] = { "Back to the words", "button", key = "b", run = function() actions["lookup-back"]() end }
    S.panel({ rows = rows, footer = "Esc  close  ·  Space  play", keys = {
        SPACE = function() S.panel_close(); mp.set_property_bool("pause", false) end,
    } })
end
S.show_lookup = show_result

-- pause and list the words of the line on screen
actions["lookup-open"] = function()
    if not S.lookup_on() then
        -- pressing the key is reason enough to offer it right here
        S.present({ type = "lingua-subs-offer", title = "Word lookup is off", items = {
            S.item("Switch it on and look up this line", "each new word is 1 AI request", "lookup-enable"),
            S.item("Not now", nil, "nothing"),
        } })
        return
    end
    local key = S.video_key()
    local list = key and srt.parse(S.transcript(key))
    local cue = list and srt.at(list, mp.get_property_number("time-pos") or 0)
    if not cue then S.say("No subtitle line here yet"); return end
    local lang = S.shown_language(key)
    local t = lang and S.store(key, lang)[cue.id]
    local translated = t and t.text ~= "" and t.text or nil
    local said = t and t.fixed or cue.text
    local learning, which = S.learning_language(key)
    if which == "translation" and translated then
        study = { sentence = translated, other = said, language = learning }
    else
        study = { sentence = said, other = translated, language = learning }
    end
    study.key, study.cue = key, cue
    study.words, study.results = split_words(study.sentence), {}
    mp.set_property_bool("pause", true)
    S.present(word_menu())
end

actions["lookup-back"] = function()
    if S.panel_open() then S.panel_close() end
    if study then S.present(word_menu()) end
end

-- one request explains the word and brings an example along, so showing
-- the example later costs nothing extra
actions.lookup = function(word)
    if not study then return end
    if study.results[word] then show_result(word); return end
    if not api.available() then S.say("No translation service is set up yet - run the installer to add one", 5); return end
    local prompt = string.format("A language learner is watching a video and wants to understand one word from a subtitle. "
        .. "Explain in %s. Reply with exactly these four lines and nothing else:\n"
        .. "MEANING: what the word means in this sentence, in a few words\n"
        .. "BASE: its dictionary form, with the article or reading if the language uses one, and the word class\n"
        .. "EXAMPLE: a new, short, natural sentence using the word, in the same language as the subtitle\n"
        .. "TRANSLATION: that example sentence in %s", o.native_language, o.native_language)
    S.say("Looking up \"" .. word .. "\"...", 3)
    api.chat(prompt, "Subtitle (" .. study.language .. "): " .. study.sentence .. "\nWord: " .. word, function(reply, why)
        if not study then return end
        if not reply then S.say("The lookup failed: " .. (why or "no answer"), 6); return end
        local function field(name) return reply:match(name .. ":%s*([^\r\n]+)") end
        local meaning = field("MEANING")
        if not meaning then S.say("The lookup came back empty. Try again.", 4); return end
        study.results[word] = {
            meaning = meaning,
            base = field("BASE") or word,
            example = field("EXAMPLE") or "-",
            example_meaning = field("TRANSLATION") or "-",
        }
        show_result(word)
    end)
end

actions["lookup-example"] = function(word)
    if not study or not study.results[word] then return end
    study.show_example = true
    show_result(word)
end

-- for languages written without spaces
actions["lookup-split"] = function()
    if not study or not api.available() then return end
    S.say("Splitting the line into words...", 3)
    api.chat("Split the sentence into its words. Reply with one word per line, in order, without punctuation and "
        .. "without anything else.", study.sentence, function(reply, why)
        if not study then return end
        if not reply then S.say("Could not split the line: " .. (why or "no answer"), 6); return end
        local words = {}
        for word in reply:gmatch("[^\r\n]+") do
            word = word:gsub("^%s+", ""):gsub("%s+$", "")
            if word ~= "" and #words < 60 then words[#words + 1] = word end
        end
        if #words > 1 then study.words = words end
        S.present(word_menu())
    end)
end

actions["anki-word"] = function(word)
    local r = study and study.results[word]
    if not r then return end
    local example = r.example ~= "-" and r.example or nil
    S.add_card({ front = word, back = r.meaning, form = r.base, sentence = study.sentence, sentence_meaning = study.other,
        example = example, example_meaning = example and r.example_meaning ~= "-" and r.example_meaning or nil,
        picture = snapshot(), say = word, language = study.language, key = study.key, cue = study.cue })
end

actions["anki-sentence"] = function()
    if not study then return end
    if not study.other then
        S.say("Pick a translation language first: the card needs both versions of the sentence", 6)
        return
    end
    S.add_card({ front = study.sentence, back = study.other, picture = snapshot(), say = study.sentence,
        language = study.language, key = study.key, cue = study.cue })
end

---------------------------------------------------------------------
-- flashcard settings
---------------------------------------------------------------------

actions["lookup-enable"] = function()
    S.state.lookup = true
    S.save_state()
    S.say("Word lookup is on. Switch it off under Settings > Word lookup & flashcards.", 4)
    actions["lookup-open"]()
end

actions.nothing = function() end

actions.toggle = function(what)
    if what == "lookup" then S.state.lookup = not S.lookup_on() else S.state.examples = not S.examples_on() end
    S.save_state()
    S.open_menu(true)
end

actions["cards-to"] = function(where)
    S.state.flashcards = where
    S.save_state()
    -- cards that were waiting for Anki go to the file instead
    if where == "file" then
        local waiting = read_queue()
        for _, card in ipairs(waiting) do save_card_to_file(card); forget_media(card) end
        write_queue({})
        if #waiting > 0 then S.say(#waiting .. " waiting card" .. (#waiting == 1 and "" or "s") .. " saved to " .. S.cards_path(), 5) end
    end
    S.open_menu(true)
end

actions["anki-deck"] = function(name)
    S.state.anki_deck = name
    S.save_state()
    S.say("Flashcards go to the Anki deck \"" .. name .. "\"", 3)
end

local NOT_ANSWERING = "Anki isn't answering."

-- ask Anki for its decks, then show them
actions["anki-decks"] = function()
    S.say("Asking Anki for its decks...", 3)
    anki({ { action = "deckNames" } }, function(results)
        local names = results and results[1]
        if type(names) == "table" and type(names.result) == "table" then names = names.result end
        if type(names) ~= "table" then S.say(NOT_ANSWERING, 4); S.anki_connect_menu(S.anki_waiting()); return end
        local items = { S.item("lingua-subs", "made for you if it doesn't exist", "anki-deck", "lingua-subs") }
        table.sort(names)
        for _, name in ipairs(names) do
            if name ~= "lingua-subs" then items[#items + 1] = S.item(name, name == S.anki_deck() and "active" or nil, "anki-deck", name) end
        end
        S.present({ type = "lingua-subs-decks", title = "Put new flashcards in...", items = items })
    end)
end

actions["anki-check"] = function()
    anki({ { action = "version" } }, function(results)
        if not results then
            S.say(NOT_ANSWERING, 4)
            S.anki_connect_menu(S.anki_waiting())
            return
        end
        flush_queue(function(sent)
            local where = S.choice("anki_subdecks") and (S.anki_deck() .. ", a subdeck per video") or S.anki_deck()
            S.say("Anki is connected. Cards go to " .. where .. "."
                .. (sent > 0 and ("\n" .. sent .. " waiting card" .. (sent == 1 and "" or "s") .. " added.") or ""), 5)
        end)
    end)
end

actions["card-audio"] = function(mode)
    S.state.card_audio = mode
    S.save_state()
    S.open_menu(true)
    if mode == "clip" then
        S.say("New flashcards get the line from the video.\nFor streams this works for videos transcribed from now on.", 6)
    end
end

actions["cards-file"] = function()
    local path = S.cards_path()
    if P.exists(path) then
        P.reveal(path)
        S.say(path, 5)
    else
        S.say("No cards saved to a file yet. They would go to:\n" .. path, 6)
    end
end
