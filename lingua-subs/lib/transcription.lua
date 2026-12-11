--[[
    From video to transcript.

    Two transcription programs are supported, picked automatically:

      Faster-Whisper-XXL   Windows and Linux. Fastest with an NVIDIA card,
                           speaker detection works out of the box.
      whisper-ctranslate2  Linux and macOS (pip/pipx). Speaker detection
                           needs pyannote.audio and a Hugging Face token.

    Both print each line as soon as it is ready, so subtitles appear
    while the rest is still being worked on.
]]

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local srt = require "lib.srt"
local api = require "lib.api"
local S = require "lib.shared"
local P = S.platform
local o = S.o

S.running = nil             -- key of the video being transcribed
S.target = nil              -- language picked in the menu, nil = original only
S.speakers_wanted = nil     -- speaker count picked in "Tell the voices apart again"

local live = nil            -- { key, count, path } while Whisper prints lines
local hf_token = nil        -- the Hugging Face token once unlocked, only ever in memory
local basic = false         -- the program refused our options once; use only the basic ones
local ytdl_updated = false  -- yt-dlp was asked to update itself this session
S.stream_audio = {}         -- key -> downloaded audio, kept while the video is open for flashcard clips

---------------------------------------------------------------------
-- which program
---------------------------------------------------------------------

local function program()
    local path = o.whisper_path ~= "" and P.expand(o.whisper_path) or nil
    local kind = o.whisper_engine
    if kind == "auto" and path then
        local _, name = utils.split_path(path)
        kind = name:lower():find("ctranslate2") and "ctranslate2" or "xxl"
    end
    if path then return kind, path end

    local xxl = P.find({ "faster-whisper-xxl" },
        { "~~/Faster-Whisper-XXL/faster-whisper-xxl.exe", "~~/Faster-Whisper-XXL/faster-whisper-xxl" })
    local ct2 = P.find({ "whisper-ctranslate2" })
    if kind ~= "ctranslate2" and xxl then return "xxl", xxl end
    if kind ~= "xxl" and ct2 then return "ctranslate2", ct2 end
    if kind == "ctranslate2" or (kind == "auto" and P.macos) then return "ctranslate2", "whisper-ctranslate2" end
    return "xxl", "faster-whisper-xxl"
end

-- whisper-ctranslate2 only takes the token on its command line, and mpv
-- writes every command line into its log. So a shell reads the token
-- from a file that is deleted right away, and mpv never sees it.
local function token_wrapper(args)
    if P.windows then
        args[#args + 1] = "--hf_token"
        args[#args + 1] = hf_token
        return args
    end
    local file = utils.join_path(S.paths.tmp, "token-" .. math.random(1e9) .. ".txt")
    local f = io.open(file, "w")
    if not f then return args end
    f:write(hf_token)
    f:close()
    local wrapped = { "sh", "-c", 'token=$(cat "$1"); rm -f "$1"; shift; exec "$@" --hf_token "$token"', "sh", file }
    for _, a in ipairs(args) do wrapped[#wrapped + 1] = a end
    return wrapped
end

S.program = program   -- for flashcard clips and "Check my setup"

function S.ffmpeg()
    local _, whisper = program()
    return P.ffmpeg(o.ffmpeg_path, whisper)
end

local function arguments(kind, path, input, with_speakers)
    local args = { path, input }
    local function add(...) for _, a in ipairs({ ... }) do args[#args + 1] = a end end
    local speakers = S.speakers_wanted or o.num_speakers
    local token = false

    -- after an update renamed or dropped an option: only what every version knows
    if basic then
        add("--model", o.model, "--output_dir", S.paths.tmp)
        if kind == "ctranslate2" then add("--output_format", "srt") end
        if o.language ~= "" then add("--language", o.language) end
        return args
    end

    if kind == "ctranslate2" then
        add("--output_dir", S.paths.tmp, "--output_format", "srt", "--verbose", "True", "--model", o.model,
            "--word_timestamps", "True", "--max_line_width", o.max_line_width)
        if with_speakers and (hf_token or "") ~= "" then
            -- it cannot guess the number of speakers
            add("--speaker_num", tostring(speakers > 0 and speakers or 2))
            token = true
        end
    else
        add("--beep_off", "--standard", "--model", o.model, "--max_line_width", o.max_line_width, "--output_dir", S.paths.tmp)
        if with_speakers then
            add("--diarize", o.diarize_model)
            if speakers > 0 then add("--num_speakers", tostring(speakers)) end
        end
    end
    if o.device ~= "auto" then add("--device", o.device) end
    if o.threads ~= "0" then add("--threads", o.threads) end
    if o.language ~= "" then add("--language", o.language) end
    if o.compute_type ~= "" then add("--compute_type", o.compute_type) end
    for extra in o.whisper_extra_args:gmatch("%S+") do add(extra) end
    return token and token_wrapper(args) or args
end

-- "unrecognized arguments: --beep_off", "no such option" and the like
function S.refused_options(text)
    text = tostring(text or ""):lower()
    return text:find("unrecognized argument", 1, true) or text:find("no such option", 1, true)
        or text:find("unknown option", 1, true) or text:find("invalid choice", 1, true) or false
end

-- Both programs say which language they heard:
-- "Detected language 'English' with probability 0.98"
function S.find_language(key, text)
    local found = tostring(text or ""):match("[Dd]etected language[%s:]*'?([%a%-]+)")
    if found then S.set_spoken_language(key, found) end
end

function S.card_audio()
    return S.state.card_audio or o.card_audio
end

-- what a flashcard clip is cut from: the file, or the stream's kept audio
function S.media_source(key)
    local path = mp.get_property("path") or ""
    if not S.is_url(path) then return P.absolute(path) end
    local kept = S.stream_audio[key]
    return kept and P.exists(kept) and kept or nil
end

function S.forget_audio()
    for key, path in pairs(S.stream_audio) do
        os.remove(path)
        S.stream_audio[key] = nil
    end
end

-- A short recording (a spoken answer) to text, with the same program.
-- done(text) or done(nil, reason)
function S.transcribe_clip(wav, language, done)
    local kind, path = program()
    local model = o.voice_model ~= "" and o.voice_model or o.model
    local code = S.languages.code(language)
    local args = { path, wav, "--model", model, "--output_dir", S.paths.tmp }
    if kind == "ctranslate2" then
        for _, a in ipairs({ "--output_format", "srt" }) do args[#args + 1] = a end
    elseif not basic then
        args[#args + 1] = "--beep_off"
    end
    if code then args[#args + 1] = "--language"; args[#args + 1] = code end
    if o.device ~= "auto" and not basic then args[#args + 1] = "--device"; args[#args + 1] = o.device end
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false,
        capture_stdout = true, capture_stderr = true }, function(ok, res)
        local out = wav:gsub("%.%w+$", "") .. ".srt"
        local list = srt.parse(out)
        os.remove(out)
        if not (ok and list and #list > 0) then
            msg.warn("Could not transcribe the recording: " .. api.scrub(tostring(res and res.stderr or ""):sub(-400)))
            return done(nil, res and res.error_string == "init" and "the transcription program did not start"
                or "nothing was understood")
        end
        local words = {}
        for _, c in ipairs(list) do words[#words + 1] = c.text end
        done((table.concat(words, " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")))
    end)
end

---------------------------------------------------------------------
-- running it
---------------------------------------------------------------------

-- the transcript for this video is ready, new or from the cache
function S.use_transcript(key)
    if S.video_key() ~= key then return end
    local lang = S.target
    if lang and not api.available() then lang = nil end
    if not lang then
        S.display(key, nil, true)
    elseif S.is_saved(key, lang) then
        S.display(key, lang, true)
        S.say("Loaded saved " .. lang .. " subtitles", 4, "progress")
    else
        S.translate(key, lang)
    end
    if o.auto_speaker_names and not P.exists(S.file(key, "speakers.txt")) then S.identify(key) end
end

-- Whisper names its file after the video file, and two videos can share a
-- name, so it writes to tmp and the file is moved to the video's key.
local function whisper_output(input)
    local _, name = utils.split_path(input)
    return utils.join_path(S.paths.tmp, (name:gsub("%.[^.]+$", "")) .. ".srt")
end

local function transcribe(key, input, is_download, with_speakers)
    local kind, path = program()
    -- whisper-ctranslate2 only detects speakers with a token, which may sit in the keyring
    if kind == "ctranslate2" and with_speakers and hf_token == nil and o.hf_token ~= "" then
        return api.secret(o.hf_token, function(plain)
            hf_token = plain or ""
            if not plain then S.say("Could not read the Hugging Face token - transcribing without speakers", 6) end
            transcribe(key, input, is_download, with_speakers)
        end)
    end
    if kind == "ctranslate2" and (hf_token or "") == "" then with_speakers = false end
    S.running = key
    live = { key = key, count = 0, path = S.file(key, "live.srt") }
    os.remove(live.path)
    S.say("Making subtitles. The first lines appear in a moment.", 8, "progress")
    msg.info("Transcribing " .. input .. " with " .. path)

    mp.command_native_async({ name = "subprocess", args = arguments(kind, path, input, with_speakers), capture_stderr = true },
        function(ok, res)
            S.running, live = nil, nil
            os.remove(S.file(key, "live.srt"))
            local final = S.file(key, "srt")
            local written = whisper_output(input)
            if written ~= final and P.exists(written) then
                os.remove(final)
                os.rename(written, final)
            end
            local info = utils.file_info(final)
            -- closing the video stops Whisper; never keep half a transcript
            if not ok or (res and res.killed_by_us) or S.video_key() ~= key then
                if is_download then os.remove(input) end
                return
            end
            if not (info and info.size > 0) then
                os.remove(final)
                local err = tostring(res and res.stderr or "")
                msg.warn("Whisper produced no subtitles: " .. api.scrub(err:sub(-800)))
                if res and res.error_string == "init" then
                    if is_download then os.remove(input) end
                    S.say("Could not start " .. path .. " - run the installer, or set whisper_path in lingua_subs.conf", 8)
                elseif not basic and S.refused_options(err) then
                    -- a newer or older version that no longer knows one of our options
                    basic = true
                    msg.warn("The transcription program refused an option; using only the basic ones from now on")
                    S.say("The transcription program has changed. Trying again with its basic options...", 6)
                    transcribe(key, input, is_download, with_speakers)
                elseif with_speakers then
                    S.say("Telling the speakers apart failed. Trying again without it...", 6)
                    transcribe(key, input, is_download, false)
                else
                    if is_download then os.remove(input) end
                    S.say("Making subtitles failed. " .. S.key(o.key_menu) .. " > Help > Check my setup shows what is wrong.", 8)
                end
                return
            end
            S.find_language(key, res and res.stderr)
            if is_download then
                if S.card_audio() == "clip" then S.stream_audio[key] = input else os.remove(input) end
            end
            local moved, joined = srt.tidy(final)
            msg.info(string.format("Transcript ready (%d sentence starts moved, %d fragments joined)", moved, joined))
            S.say("Subtitles ready", 3, "progress")
            S.use_transcript(key)
        end)
end

-- Both programs print every line as they go: "[00:01.000 --> 00:03.500] text".
-- mpv hands that output to us as log messages.
mp.enable_messages("info")
mp.register_event("log-message", function(e)
    if not live or e.prefix ~= mp.get_script_name() or not e.text then return end
    if e.text:find("etected language", 1, true) then S.find_language(live.key, e.text) end
    local a, b, text = e.text:match("%[([%d:]+%.%d+)%s*%-%->%s*([%d:]+%.%d+)%]%s*(.-)%s*$")
    if not a or text == "" then return end
    local function stamp(t)
        local h, m, s, ms = t:match("^(%d+):(%d+):(%d+)%.(%d+)$")
        if not h then h = 0; m, s, ms = t:match("^(%d+):(%d+)%.(%d+)$") end
        if not m then return nil end
        return string.format("%02d:%02d:%02d,%03d", h, m, s, ms)
    end
    a, b = stamp(a), stamp(b)
    if not a or not b then return end
    local f = io.open(live.path, "a")
    if not f then return end
    live.count = live.count + 1
    f:write(live.count, "\n", a, " --> ", b, "\n", text, "\n\n")
    f:close()
    if live.count % 20 == 0 then
        if S.target and api.available() then
            S.translate(live.key, S.target)
            S.display(live.key, S.target)
        else
            S.display(live.key, nil, live.count == 20)
        end
    end
end)

---------------------------------------------------------------------
-- streams: download the audio, and what the video is about
---------------------------------------------------------------------

function S.ytdl()
    if o.ytdl_path ~= "" then return P.expand(o.ytdl_path) end
    local la, pf = os.getenv("LOCALAPPDATA"), os.getenv("ProgramFiles")
    return P.find({ "yt-dlp" }, {
        la and (la .. "\\Programs\\mpv.net\\yt-dlp.exe") or "",
        pf and (pf .. "\\mpv.net\\yt-dlp.exe") or "",
        "~~/yt-dlp.exe",
    }) or "yt-dlp"
end

-- yt-dlp's .info.json -> <key>.about.txt
local function keep_about(key, json_path)
    local info = S.read_json(json_path)
    os.remove(json_path)
    if type(info) ~= "table" then return end
    S.save_about(key, { title = info.title, channel = info.channel or info.uploader, description = info.description })
end

-- What yt-dlp told mpv about the video playing now, when mpv opened it
-- (mpv 0.38 and newer). Using it saves asking YouTube a second time, and
-- YouTube takes a connection that asks too often for a bot and stops
-- answering it. Returns the answer saved as a file, and the answer itself.
local function mpv_answer(key)
    if S.video_key() ~= key then return nil end
    local res = mp.get_property_native("user-data/mpv/ytdl/json-subprocess-result")
    if type(res) ~= "table" or res.status ~= 0 or type(res.stdout) ~= "string" or res.stdout == "" then return nil end
    local info = utils.parse_json(res.stdout)
    -- a playlist, or a video with nothing in it to download
    if type(info) ~= "table" or (info._type and info._type ~= "video") or type(info.formats) ~= "table" or not info.formats[1] then
        return nil
    end
    local path = utils.join_path(S.paths.tmp, key .. ".mpv.json")
    local f = io.open(path, "wb")
    if not f then return nil end
    f:write(res.stdout)
    f:close()
    return path, info
end

-- YouTube's "Sign in to confirm you're not a bot": no update fixes that
local function bot_check(err)
    err = err:lower()
    return err:find("not a bot", 1, true) ~= nil or err:find("confirm you", 1, true) ~= nil
end

-- for streams transcribed before this was saved
function S.fetch_about(key, url, done)
    local saved, info = mpv_answer(key)
    if saved then
        os.remove(saved)
        S.save_about(key, { title = info.title, channel = info.channel or info.uploader, description = info.description })
        return done()
    end
    local args = { S.ytdl(), "--skip-download", "--no-playlist", "--no-warnings", "--write-info-json",
        "-o", utils.join_path(S.paths.tmp, key .. ".%(ext)s"), "--", url }
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false, capture_stdout = true, capture_stderr = true },
        function()
            keep_about(key, utils.join_path(S.paths.tmp, key .. ".info.json"))
            done()
        end)
end

-- local files: the title and tags mpv read from the file
function S.local_about(key)
    local tags = {}
    for k, v in pairs(mp.get_property_native("metadata") or {}) do tags[tostring(k):lower()] = v end
    S.save_about(key, {
        title = tags.title or mp.get_property("media-title"),
        channel = tags.artist or tags.album_artist or tags.show or "",
        description = tags.comment or tags.description or "",
    })
end

-- yt-dlp updates itself when it is the standalone program; installed with
-- pip, pipx or a package manager it says so and changes nothing.
-- done(true) when a newer version is now in place.
function S.update_ytdl(done)
    mp.command_native_async({ name = "subprocess", args = { S.ytdl(), "-U" }, playback_only = false,
        capture_stdout = true, capture_stderr = true }, function(ok, res)
        local out = tostring(res and res.stdout or "") .. tostring(res and res.stderr or "")
        msg.info("yt-dlp -U: " .. out:gsub("%s+$", ""))
        done(ok and res.status == 0 and out:find("Updated yt%-dlp") ~= nil)
    end)
end

-- Streams are downloaded as audio first: transcribing the whole file
-- gives far better timing than chopping up mpv's cache.
local function download_audio(key, url, ask_youtube)
    S.running = key
    S.say("Downloading audio for subtitles...", 5, "progress")
    -- the links mpv was given work for hours, so the audio comes straight
    -- from them; only when they don't is YouTube asked again
    local saved = not ask_youtube and mpv_answer(key)
    local args = {
        S.ytdl(), "-f", "bestaudio/best", "--no-playlist", "--no-warnings", "--write-info-json",
        "-o", utils.join_path(S.paths.audio, key .. ".%(ext)s"),
        "--print", "after_move:filepath", "--no-simulate",
    }
    if saved then
        args[#args + 1] = "--load-info-json"
        args[#args + 1] = saved
    else
        args[#args + 1] = "--"
        args[#args + 1] = url
    end
    mp.command_native_async({ name = "subprocess", args = args, capture_stdout = true, capture_stderr = true },
        function(ok, res)
            S.running = nil
            if saved then os.remove(saved) end
            keep_about(key, utils.join_path(S.paths.audio, key .. ".info.json"))
            local path = ok and res and res.status == 0 and (res.stdout or ""):match("([^\r\n]+)%s*$")
            if S.video_key() ~= key then
                if path then os.remove(path) end
                return
            end
            if not path or not P.exists(path) then
                local err = tostring(res and res.stderr or "")
                msg.warn("Audio download failed: " .. err)
                if saved and res and res.error_string ~= "init" then
                    msg.info("The links mpv got for this video have run out - asking YouTube again")
                    return download_audio(key, url, true)
                end
                if res and res.error_string == "init" then
                    S.say("yt-dlp is not installed - run the installer, or set ytdl_path in lingua_subs.conf", 8)
                elseif bot_check(err) then
                    S.say("YouTube is refusing this connection for now: it asks yt-dlp to prove it is not a bot.\n"
                        .. "This usually lifts within a day - see Troubleshooting.", 10)
                elseif not ytdl_updated and not err:lower():find("network", 1, true) then
                    -- sites change and old versions stop working: update once, then try again
                    ytdl_updated = true
                    S.say("Could not download the audio - updating yt-dlp and trying again...", 6, "progress")
                    S.update_ytdl(function(updated)
                        if updated and S.video_key() == key then download_audio(key, url, true)
                        else S.say("Could not download the audio. yt-dlp may need updating by hand - see Troubleshooting.", 8) end
                    end)
                else
                    S.say("Could not download the audio. yt-dlp may need updating - see Troubleshooting.", 8)
                end
                return
            end
            transcribe(key, path, true, o.diarize)
        end)
end

---------------------------------------------------------------------
-- starting
---------------------------------------------------------------------

local function remember(lang)
    S.state.last = lang
    local recent = { lang }
    for _, other in ipairs(S.state.recent) do
        if other ~= lang and #recent < 5 then recent[#recent + 1] = other end
    end
    S.state.recent = recent
    S.save_state()
end

-- lang is a language name, or "none" for the original only
function S.start(lang)
    local key, stream = S.video_key()
    if not key then S.say("Open a video first", 3); return end
    S.target = lang ~= "none" and lang or nil
    if S.target then
        remember(S.target)
        if S.languages.is_ancient(S.target) and not (S.state.warned or {})[S.target] then
            S.state.warned = S.state.warned or {}
            S.state.warned[S.target] = true
            S.save_state()
            S.say(S.target .. ": AI translations into ancient languages are much rougher than into\n"
                .. "living ones like Spanish. Treat them as a guide, not as a reference.", 8)
        end
        if not api.available() then
            S.say("No translation service is set up yet - run the installer or edit lingua_subs_providers.conf", 8)
        end
    end
    if S.running then
        S.say(S.target and ("Still transcribing - " .. S.target .. " starts as soon as lines come in") or "Still transcribing...")
        return
    end
    local final = S.file(key, "srt")
    local info = utils.file_info(final)
    if info and info.size == 0 then os.remove(final); info = nil end
    if info then
        S.use_transcript(key)
    elseif stream then
        download_audio(key, mp.get_property("path"))
    else
        if not P.exists(S.file(key, "about.txt")) then S.local_about(key) end
        transcribe(key, P.absolute(mp.get_property("path")), false, o.diarize)
    end
end

-- start over with a fixed number of voices
function S.retranscribe(n)
    local key = S.video_key()
    if not key then return end
    if S.running then S.say("Still transcribing..."); return end
    for _, path in ipairs(S.files_of(key)) do
        -- the people in it stay the same
        if not path:match("%.about%.txt$") then os.remove(path) end
    end
    S.stores, S.job = {}, nil
    S.speakers_wanted = tonumber(n) or 0
    S.start(S.target or "none")
end
