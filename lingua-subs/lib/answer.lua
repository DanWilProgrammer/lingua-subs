--[[
    Answering what someone in the video said.

    One key pauses the video and opens a box with the line that was just
    said. Type an answer, or say it: the microphone is recorded with
    ffmpeg and the same Whisper that writes the subtitles turns it into
    text, on this computer. The AI model in use then marks the answer
    out of 10 for grammar, vocabulary, how natural it sounds and whether
    it fits, lists clear mistakes, and shows how a native speaker would
    have said it.
]]

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local srt = require "lib.srt"
local api = require "lib.api"
local S = require "lib.shared"
local P = S.platform
local o = S.o
local actions = S.actions

local session = nil     -- the line being answered and everything about the answer

---------------------------------------------------------------------
-- which line, said by whom, in which language
---------------------------------------------------------------------

-- the line on screen, or the last one that was said before now
local function last_line(list, pos)
    local cue = srt.at(list, pos)
    if cue then return cue end
    for i = #list, 1, -1 do
        if list[i].t0 <= pos then return list[i] end
    end
end

local function speaker_of(key, cue)
    local label = S.read_pairs(S.file(key, "fixes.txt"))[cue.id] or cue.speaker
    if not label then return nil end
    local name = S.read_pairs(S.file(key, "speakers.txt"))[label]
    return name or ("Speaker " .. (tonumber(label:match("%d+$")) or 0) + 1)
end

-- the line in both languages: what was said, and its translation if any
local function both_versions(key, cue)
    local lang = S.shown_language(key)
    local t = lang and S.store(key, lang)[cue.id]
    local said = t and t.fixed or cue.text
    return said, t and t.text ~= "" and t.text or nil
end

---------------------------------------------------------------------
-- the boxes
---------------------------------------------------------------------

local show_question, show_feedback

local function footer()
    local mic = session.recording and "Ctrl+R  stop recording" or "Ctrl+R  speak instead"
    return "Enter  send  ·  " .. mic .. "  ·  Tab  answer in " .. session.other_language .. "  ·  Esc  back to the video"
end

show_question = function()
    local rows = {}
    rows[#rows + 1] = { (session.speaker and (session.speaker .. " said:") or "Someone said:"), "label" }
    rows[#rows + 1] = { "\"" .. session.said .. "\"", "quote" }
    if session.translated then rows[#rows + 1] = { session.translated, "dim" } end
    rows[#rows + 1] = { "", "gap" }
    if session.recording then
        rows[#rows + 1] = { "Recording... say your answer, then press Ctrl+R", "bad" }
    elseif session.listening then
        rows[#rows + 1] = { "Turning your recording into text...", "dim" }
    end
    S.panel({
        title = "Answer in " .. session.language,
        rows = rows,
        input = { placeholder = "Type your answer, or press Ctrl+R and say it" },
        footer = footer(),
        keys = {
            ENTER = function(text) S.answer_send(text) end,
            ESC = function() S.panel_close() end,
            TAB = function() S.answer_switch_language() end,
            ["Ctrl+r"] = function() S.answer_record() end,
            ["Ctrl+R"] = function() S.answer_record() end,
        },
        closed = function()
            if session and session.recording then S.answer_record() end
            session = nil
        end,
    })
end

local LABELS = { { "GRAMMAR", "Grammar" }, { "VOCABULARY", "Vocabulary" }, { "NATURALNESS", "Sounds native" },
    { "RELEVANCE", "Fits the moment" } }

show_feedback = function(f)
    local rows = {
        { (session.speaker or "Someone") .. ": \"" .. session.said .. "\"", "quote" },
        { "You: \"" .. session.answer .. "\"", "text" },
        { "", "gap" },
    }
    for _, l in ipairs(LABELS) do rows[#rows + 1] = { l[2], "score", f.scores[l[1]] } end
    rows[#rows + 1] = { "Overall", "score", f.scores.OVERALL }
    if #f.mistakes > 0 then
        rows[#rows + 1] = { "", "gap" }
        rows[#rows + 1] = { "Mistakes", "label" }
        for _, m in ipairs(f.mistakes) do rows[#rows + 1] = { m, "bad" } end
    end
    if f.better and f.better ~= "" then
        rows[#rows + 1] = { "", "gap" }
        rows[#rows + 1] = { "How a native speaker would say it", "label" }
        rows[#rows + 1] = { f.better, "good" }
    end
    if f.tip and f.tip ~= "" then
        rows[#rows + 1] = { "", "gap" }
        rows[#rows + 1] = { f.tip, "dim" }
    end
    rows[#rows + 1] = { "", "rule" }
    if f.better and f.better ~= "" then
        rows[#rows + 1] = { "Make a flashcard of the better version", "button", key = "c", run = function() S.answer_card(f) end }
    end
    rows[#rows + 1] = { "Try again", "button", key = "r", run = function() session.answer = nil; show_question() end }
    rows[#rows + 1] = { "Back to the video", "button", key = "Enter", run = function() S.panel_close() end }
    S.panel({
        title = "Your answer: " .. f.scores.OVERALL .. "/10",
        rows = rows,
        keys = {
            ENTER = function() S.panel_close() end,
            ESC = function() S.panel_close() end,
        },
        closed = function() session = nil end,
    })
end

---------------------------------------------------------------------
-- opening, and the language to answer in
---------------------------------------------------------------------

function S.answer_open()
    if S.panel_open() then return end
    local key = S.video_key()
    local list = key and srt.parse(S.transcript(key))
    local cue = list and last_line(list, mp.get_property_number("time-pos") or 0)
    if not cue then S.say("Nothing has been said yet. Start subtitles from the menu first.", 4); return end
    if not api.available() then S.say("Answering needs a translation service to mark it - run the installer", 6); return end
    mp.set_property_bool("pause", true)
    local learning = S.learning_language(key)
    local spoken = S.spoken_language(key) or "the language of the video"
    local said, translated = both_versions(key, cue)
    session = {
        key = key, cue = cue, speaker = speaker_of(key, cue), said = said, translated = translated,
        language = learning,
        other_language = learning == spoken and (S.shown_language(key) or o.native_language) or spoken,
    }
    show_question()
end

function S.answer_switch_language()
    if not session then return end
    session.language, session.other_language = session.other_language, session.language
    show_question()
end

---------------------------------------------------------------------
-- marking the answer
---------------------------------------------------------------------

-- "GRAMMAR: 7", "**Grammar:** 7/10" and the like
local function parse(reply)
    local f = { scores = {}, mistakes = {} }
    local text = reply:gsub("%*", "")
    for _, l in ipairs(LABELS) do
        local n = text:match(l[1] .. "%s*:%s*(%d+)") or text:lower():match(l[1]:lower() .. "%s*:%s*(%d+)")
        f.scores[l[1]] = n and math.max(0, math.min(10, tonumber(n))) or nil
    end
    local overall = text:match("OVERALL%s*:%s*(%d+)") or text:lower():match("overall%s*:%s*(%d+)")
    f.scores.OVERALL = overall and math.max(0, math.min(10, tonumber(overall))) or nil
    local in_mistakes = false
    for line in text:gmatch("[^\r\n]+") do
        local head, rest = line:match("^%s*([%a ]+)%s*:%s*(.*)$")
        head = head and head:upper():gsub("%s+$", "")
        if head == "MISTAKES" then
            in_mistakes = true
            if rest ~= "" and not rest:lower():match("^%-?%s*none") then f.mistakes[#f.mistakes + 1] = rest end
        elseif head == "BETTER" then in_mistakes = false; f.better = rest
        elseif head == "TIP" then in_mistakes = false; f.tip = rest
        elseif head and f.scores[head] ~= nil then in_mistakes = false
        elseif in_mistakes then
            local item = line:match("^%s*[%-%*•]%s*(.+)$") or line:match("^%s*%d+[.)]%s*(.+)$")
            if item and not item:lower():match("^none") then f.mistakes[#f.mistakes + 1] = item end
        end
    end
    -- without numbers the reply is shown as it came: never lose the answer
    if not f.scores.OVERALL then
        local sum, n = 0, 0
        for _, l in ipairs(LABELS) do
            if f.scores[l[1]] then sum, n = sum + f.scores[l[1]], n + 1 end
        end
        if n == 0 then return nil end
        f.scores.OVERALL = math.floor(sum / n + 0.5)
    end
    for _, l in ipairs(LABELS) do f.scores[l[1]] = f.scores[l[1]] or 0 end
    return f
end
S.parse_feedback = parse

local function prompt()
    return string.format("You are a warm but honest %s teacher. A learner is watching a video and answers "
        .. "something a person in it said. Judge the learner's answer as a native speaker would. Write every "
        .. "explanation in %s. Reply in exactly this format and nothing else:\n"
        .. "GRAMMAR: a whole number from 1 to 10\n"
        .. "VOCABULARY: 1 to 10, for word choice and range\n"
        .. "NATURALNESS: 1 to 10, for how native it sounds\n"
        .. "RELEVANCE: 1 to 10, for whether it makes sense as an answer to what was said\n"
        .. "OVERALL: 1 to 10\n"
        .. "MISTAKES:\n- wrong words -> correct words: a short explanation\n"
        .. "(one line per clear mistake, or \"- none\")\n"
        .. "BETTER: how a native speaker would say what the learner meant, in %s\n"
        .. "TIP: one short, encouraging tip",
        session.language, o.native_language, session.language)
end

function S.answer_send(text)
    if not session then return end
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then S.say("Type an answer first, or press Ctrl+R to say it", 3); return end
    if session.recording then return end
    session.answer = text
    S.panel({ title = "Answer in " .. session.language, rows = {
        { "\"" .. text .. "\"", "quote" }, { "", "gap" }, { "Marking your answer...", "dim" } },
        footer = "Esc  back to the video", closed = function() session = nil end })
    local user = string.format("In the video, %s says: \"%s\"%s\nThe learner answers in %s: \"%s\"",
        session.speaker or "someone", session.said,
        session.translated and (" (in translation: \"" .. session.translated .. "\")") or "", session.language, text)
    local asked = session
    api.chat(prompt(), user, function(reply, why)
        if session ~= asked then return end
        if not reply then
            S.say("Could not mark the answer: " .. (why or "no reply"), 6)
            show_question()
            S.panel_set_text(text)
            return
        end
        local f = parse(reply)
        if not f then
            -- an answer in another shape still beats an error
            S.panel({ title = "Feedback", rows = { { reply, "text" } }, footer = "Enter  back to the video",
                closed = function() session = nil end })
            return
        end
        session.feedback = f
        show_feedback(f)
    end)
end

-- the better version as a card: front in the language being learned
function S.answer_card(f)
    if not session or not f.better or f.better == "" then return end
    local back = "You said: " .. session.answer
    if #f.mistakes > 0 then back = back .. "\n" .. table.concat(f.mistakes, "\n") end
    S.add_card({
        front = f.better, back = back, say = f.better, language = session.language,
        context = (session.speaker or "Someone") .. ": " .. session.said, cue = session.cue, key = session.key,
    })
end

---------------------------------------------------------------------
-- the microphone
---------------------------------------------------------------------

-- Windows names its microphones; ask ffmpeg for the first one
local function windows_microphone(ffmpeg, done)
    mp.command_native_async({ name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
        args = { ffmpeg, "-hide_banner", "-list_devices", "true", "-f", "dshow", "-i", "dummy" } }, function(_, res)
        local text = tostring(res and res.stderr or "")
        local name = text:match('"([^"\r\n]+)"%s*%(audio%)')
        if not name then
            local section = text:match("DirectShow audio devices(.*)")
            name = section and section:match('"([^"\r\n]+)"')
        end
        done(name)
    end)
end

local function input_args(done)
    local ffmpeg = S.ffmpeg()
    if P.windows then
        if o.microphone ~= "" then return done(ffmpeg, { "-f", "dshow", "-i", "audio=" .. o.microphone }) end
        windows_microphone(ffmpeg, function(name)
            if not name then return done(nil) end
            done(ffmpeg, { "-f", "dshow", "-i", "audio=" .. name })
        end)
    elseif P.macos then
        done(ffmpeg, { "-f", "avfoundation", "-i", ":" .. (o.microphone ~= "" and o.microphone or "0") })
    else
        done(ffmpeg, { "-f", "pulse", "-i", o.microphone ~= "" and o.microphone or "default" })
    end
end

-- A recording that is stopped early never gets its WAV sizes written;
-- fill them in, or nothing can read the file.
function S.fix_wav(path)
    local f = io.open(path, "r+b")
    if not f then return false end
    local size = f:seek("end")
    f:seek("set", 0)
    local head = f:read(math.min(size, 512)) or ""
    local at = head:find("data", 13, true)
    if head:sub(1, 4) ~= "RIFF" or not at then f:close(); return false end
    local function le32(n)
        return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256)
    end
    f:seek("set", 4); f:write(le32(size - 8))
    f:seek("set", at + 3); f:write(le32(size - (at + 7)))
    f:close()
    return true
end

local function listen(wav)
    session.listening = true
    show_question()
    local asked = session
    S.transcribe_clip(wav, session.language, function(text, why)
        os.remove(wav)
        if session ~= asked then return end
        session.listening = false
        if not text or text == "" then
            S.say("Could not make out the recording (" .. (why or "silence") .. ") - try again or type it", 5)
            show_question()
            return
        end
        S.panel_set_text(text)
        show_question()
    end)
end

function S.answer_record()
    if not session then return end
    if session.recording then
        local r = session.recording
        session.recording = nil
        mp.abort_async_command(r.handle)
        return
    end
    if session.listening then return end
    input_args(function(ffmpeg, input)
        if not session then return end
        if not ffmpeg then
            S.say("No microphone found. Set microphone= in lingua_subs.conf to the name Windows uses.", 7)
            return
        end
        local wav = utils.join_path(S.paths.tmp, "answer-" .. math.random(100000, 999999) .. ".wav")
        local args = { ffmpeg, "-hide_banner", "-loglevel", "error", "-y" }
        for _, a in ipairs(input) do args[#args + 1] = a end
        for _, a in ipairs({ "-t", "60", "-ac", "1", "-ar", "16000", "-bitexact", wav }) do args[#args + 1] = a end
        local asked, started = session, mp.get_time()
        local record = { wav = wav }
        record.handle = mp.command_native_async({ name = "subprocess", args = args, playback_only = false,
            capture_stdout = true, capture_stderr = true }, function(ok, res)
            if session ~= asked then os.remove(wav); return end
            local stopped_by_us = session.recording == nil
            session.recording = nil
            local info = utils.file_info(wav)
            if not info or info.size <= 44 then
                os.remove(wav)
                local why = tostring(res and res.stderr or ""):match("([^\r\n]+)%s*$") or "it did not start"
                msg.warn("Recording failed: " .. tostring(res and res.stderr))
                S.say("The microphone could not be used: " .. why, 7)
                show_question()
                return
            end
            if stopped_by_us or mp.get_time() - started >= 59 then S.fix_wav(wav) end
            listen(wav)
        end)
        session.recording = record
        show_question()
    end)
end

actions.answer = function() S.answer_open() end
