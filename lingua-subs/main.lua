--[[
    lingua-subs: AI subtitles for mpv, built for language learners.

    Transcribes any video with Faster-Whisper, translates it with the
    chat model of your choice and shows both languages together, with
    a colour and a name for every speaker.

    Started as a fork of mpv-sub-fastwhisper by dyphire (MIT).
    License: MIT
]]

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local options = require "mp.options"

package.path = mp.get_script_directory() .. "/?.lua;" .. package.path
local srt = require "srt"
local api = require "api"
local style = require "style"
local languages = require "languages"

local o = {
    -- transcription
    whisper_path = "faster-whisper-xxl",
    model = "large-v2",
    device = "cuda",                -- cuda | cpu
    compute_type = "",
    language = "",                  -- spoken language, empty = detect
    threads = "0",
    max_line_width = "50",
    whisper_extra_args = "",
    -- speakers
    diarize = true,
    diarize_model = "pyannote_v3.1",
    num_speakers = 0,               -- 0 = let the model decide
    auto_speaker_names = true,
    -- translation
    api_rate = 10,                  -- requests per minute
    api_temperature = 0.3,          -- -1 = let the service decide
    favorite_languages = "",
    extra_languages = "",
    -- files
    cache_dir = "",
    keep_days = 5,
    auto_load = true,
    ytdl_path = "",
    ytdl_auto_update = false,
    local_only = false,             -- only use translation services on this computer
    -- word lookup and flashcards (off until switched on here or in the menu)
    word_lookup = false,
    lookup_examples = false,
    native_language = "English",    -- explanations are written in this language
    flashcards = "anki",            -- anki | file | both. Anki falls back to the file when it is closed.
    cards_file = "",                -- empty = "lingua-subs cards.tsv" in Documents
    card_screenshot = true,
    anki_url = "http://127.0.0.1:8765",
    anki_deck = "lingua-subs",      -- created when missing
    anki_note_type = "",            -- empty = a "lingua-subs" note type, created when missing
    anki_front_field = "Front",     -- only used with your own note type
    anki_back_field = "Back",
    anki_tags = "lingua-subs",
    -- look
    theme = "",
    dyslexia_font = "OpenDyslexic",
    -- keys, empty = not bound
    message_top = 12,               -- where messages appear, % from the top
    key_menu = "Alt+g",
    key_names = "Alt+n",
    key_redo_names = "Ctrl+Alt+n",
    key_status = "Alt+i",
    key_lookup = "Alt+w",
    key_pause_each_line = "Alt+p",
    key_replay_line = "Alt+r",
    key_previous_line = "Ctrl+LEFT",
    key_next_line = "Ctrl+RIGHT",
    key_speed_up = "+",
    key_speed_down = "-",
}
for key, value in pairs(style.defaults) do o[key] = value end
options.read_options(o, "lingua_subs")

local is_windows = package.config:sub(1, 1) == "\\"
math.randomseed(os.time())
local SELF = mp.get_script_name()
local BATCH = 80        -- lines per translation request
local KEPT = { srt = true, ass = true, tr = true, done = true, txt = true }
-- never worth keeping: request bodies, downloaded audio, half downloads
local TEMPORARY = { json = true, webm = true, m4a = true, opus = true, mp3 = true, wav = true, part = true, ytdl = true, jpg = true }

local function expand(path) return mp.command_native({ "expand-path", path }) end
local function exists(path) return path and utils.file_info(path) ~= nil end
-- Messages are drawn a little lower than mpv's own, so uosc's title bar
-- does not cover them.
local banner = mp.create_osd_overlay("ass-events")
local banner_timer = nil
local banner_scale, banner_bold = 1, false
local function osd(text, seconds)
    banner.res_x, banner.res_y = 0, 720
    local safe = tostring(text):gsub("\\", "/"):gsub("{", "("):gsub("}", ")"):gsub("\n", "\\N")
    banner.data = string.format("{\\an7\\pos(24,%d)\\fs%d\\bord%s\\b%d\\shad1\\3c&H000000&}%s",
        math.floor(720 * o.message_top / 100), math.floor(28 * banner_scale + 0.5), banner_bold and "4" or "2",
        banner_bold and 1 or 0, safe)
    banner:update()
    if banner_timer then banner_timer:kill() end
    banner_timer = mp.add_timeout(seconds or 4, function() banner.data = ""; banner:update() end)
end

local conf_dir = expand("~~/script-opts")
local state_path = utils.join_path(conf_dir, "lingua_subs_state.json")
local user_themes = utils.join_path(conf_dir, "lingua-subs-themes")
local builtin_themes = utils.join_path(mp.get_script_directory(), "themes")
local cache = o.cache_dir ~= "" and expand(o.cache_dir)
    or utils.join_path(os.getenv("TEMP") or os.getenv("TMPDIR") or "/tmp", "mpv-lingua-subs")
local audio_dir = utils.join_path(cache, "audio")
local tmp_dir = utils.join_path(cache, "tmp")
local marker = utils.join_path(cache, ".lingua-subs-cache")

local function make_dir(dir)
    if exists(dir) then return false end
    -- cmd would treat these as commands, so refuse rather than risk it
    if is_windows and dir:find('[&|<>^%%!"]') then
        msg.warn("Not creating a folder with special characters in its name: " .. dir)
        return false
    end
    local args = is_windows and { "cmd", "/c", "mkdir", dir } or { "mkdir", "-p", dir }
    mp.command_native({ name = "subprocess", args = args, playback_only = false, capture_stdout = true, capture_stderr = true })
    return true
end

-- The marker says this folder is ours, so old files in it may be
-- deleted. A folder that already existed is never cleaned by age.
if make_dir(cache) then
    local file = io.open(marker, "w")
    if file then file:close() end
end
make_dir(audio_dir)
make_dir(tmp_dir)
-- if a subfolder could not be made, work in the cache folder itself
if not exists(audio_dir) then audio_dir = cache end
if not exists(tmp_dir) then tmp_dir = cache end

api.setup({
    providers_path = utils.join_path(conf_dir, "lingua_subs_providers.conf"),
    exhausted_path = utils.join_path(conf_dir, "lingua_subs_quota.txt"),
    tmp_dir = tmp_dir,
    temperature = o.api_temperature,
    local_only = o.local_only,
})

---------------------------------------------------------------------
-- remembered choices (language, theme, accessibility, menu tweaks)
---------------------------------------------------------------------

local state = { recent = {}, modes = {}, overrides = {} }
do
    local file = io.open(state_path, "r")
    if file then
        local saved = utils.parse_json(file:read("*a") or "")
        file:close()
        if type(saved) == "table" then
            for key, value in pairs(saved) do state[key] = value end
            state.recent = type(state.recent) == "table" and state.recent or {}
            state.modes = type(state.modes) == "table" and state.modes or {}
            state.overrides = type(state.overrides) == "table" and state.overrides or {}
        end
    end
end

local function save_state()
    local file = io.open(state_path, "w")
    if not file then return end
    file:write(utils.format_json(state))
    file:close()
end

local function theme_path(name)
    for _, dir in ipairs({ user_themes, builtin_themes }) do
        local path = utils.join_path(dir, name .. ".conf")
        if exists(path) then return path end
    end
end

local function theme_names()
    local seen, names = {}, {}
    for _, dir in ipairs({ user_themes, builtin_themes }) do
        for _, file in ipairs(utils.readdir(dir, "files") or {}) do
            local name = file:match("^(.+)%.conf$")
            if name and not seen[name] then seen[name] = true; names[#names + 1] = name end
        end
    end
    table.sort(names)
    return names
end

local function active_theme()
    if state.theme ~= nil then return state.theme end
    return o.theme
end

local function look()
    local name = active_theme()
    local theme = name ~= "" and theme_path(name) and style.read_theme(theme_path(name)) or nil
    return style.resolve(o, theme, state.overrides, state.modes, o.dyslexia_font)
end

-- messages follow the large text and high contrast modes too
local function style_messages()
    local l = look()
    banner_scale, banner_bold = l.text_scale, state.modes.high_contrast and true or false
end
style_messages()

---------------------------------------------------------------------
-- which video, which files
---------------------------------------------------------------------

local function is_url(path)
    return path:find("^%a[%w.+-]-://") ~= nil
end

local function hash(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
    return string.format("%08x", h)
end

-- name used for every cached file of the current video
local function video_key()
    local path = mp.get_property("path")
    if not path or path == "" then return nil end
    if is_url(path) then
        local id = path:match("[?&]v=([%w_%-]+)") or path:match("youtu%.be/([%w_%-]+)") or path:match("/shorts/([%w_%-]+)")
        return id or ("stream-" .. hash(path)), true
    end
    return mp.get_property("filename/no-ext"), false
end

local function file(key, ext) return utils.join_path(cache, key .. "." .. ext) end

local running = nil     -- key of the video Whisper is working on
local target = nil      -- language picked in the menu, nil = original only
local speakers_wanted = nil

-- while Whisper runs we only have the live lines, without speakers
local function transcript(key)
    local final = file(key, "srt")
    if exists(final) then return final end
    if running == key then return file(key, "live.srt") end
    return final
end

local function read_pairs(path)
    local map = {}
    local f = io.open(path, "r")
    if not f then return map end
    for line in f:lines() do
        local k, v = line:match("^%s*(.-)%s*=%s*(.-)%s*$")
        if k and k ~= "" and v ~= "" then map[k] = v end
    end
    f:close()
    return map
end

local function write_pairs(path, map)
    local keys = {}
    for k in pairs(map) do keys[#keys + 1] = k end
    table.sort(keys)
    local f = io.open(path, "w")
    if not f then return end
    for _, k in ipairs(keys) do f:write(k, " = ", map[k], "\n") end
    f:close()
end

---------------------------------------------------------------------
-- translations on disk: one tab-separated line per cue
--   id <tab> translation <tab> original with fixed punctuation
---------------------------------------------------------------------

local stores = {}

local function store(key, lang)
    local name = key .. "\n" .. lang
    if stores[name] then return stores[name] end
    local map = {}
    local f = io.open(file(key, lang .. ".tr"), "r")
    if f then
        for line in f:lines() do
            local id, text, fixed = line:match("^([^\t]+)\t([^\t]*)\t?(.*)$")
            if id then map[id] = { text = text, fixed = fixed ~= "" and fixed or nil } end
        end
        f:close()
    end
    stores[name] = map
    return map
end

local function is_saved(key, lang)
    return exists(file(key, lang .. ".done")) and exists(file(key, lang .. ".tr"))
end

---------------------------------------------------------------------
-- drawing the subtitle track
---------------------------------------------------------------------

local function letters(text)
    return (text:lower():gsub("[^%w\128-\255]", ""))
end

-- same sentence, give or take punctuation
local function same_words(a, b)
    local x, y = letters(a), letters(b)
    return x == y or (math.abs(#x - #y) <= math.max(3, #y * 0.15) and x:sub(1, 6) == y:sub(1, 6))
end

local function render(key, lang)
    local list = srt.parse(transcript(key))
    if not list or #list == 0 then return nil end
    local names = read_pairs(file(key, "speakers.txt"))
    local fixes = read_pairs(file(key, "fixes.txt"))
    local map = lang and store(key, lang)
    local cues = {}
    for _, c in ipairs(list) do
        local cue = { t0 = c.t0, t1 = c.t1, speaker = fixes[c.id] or c.speaker, main = c.text }
        local t = map and map[c.id]
        if t and t.text ~= "" and not same_words(t.text, c.text) then
            cue.main = t.text
            cue.second = t.fixed and same_words(t.fixed, c.text) and t.fixed or c.text
        end
        cues[#cues + 1] = cue
    end
    local path = file(key, (lang or "original") .. ".ass")
    local f = io.open(path, "w")
    if not f then return nil end
    f:write(style.render(cues, names, look()))
    f:close()
    return path
end

local function track_of(path)
    local _, name = utils.split_path(path)
    for _, t in ipairs(mp.get_property_native("track-list") or {}) do
        if t.type == "sub" and t["external-filename"] then
            local _, other = utils.split_path(t["external-filename"])
            if other == name then return t end
        end
    end
end

-- (re)draw one track. sub-reload would be simpler but drops the title.
local function display(key, lang, select)
    local path = render(key, lang)
    if not path then return end
    local old = track_of(path)
    if old then mp.commandv("sub-remove", old.id) end
    local choose = select or (old and old.selected)
    mp.commandv("sub-add", path, choose and "select" or "auto", lang and (lang .. " + original") or "Original")
end

-- redraw every track of this video that is loaded, e.g. after a style change
local function refresh(key)
    key = key or video_key()
    if not key then return end
    local prefix = key .. "."
    for _, t in ipairs(mp.get_property_native("track-list") or {}) do
        local _, name = utils.split_path(t["external-filename"] or "")
        if t.type == "sub" and name:sub(1, #prefix) == prefix and name:match("%.ass$") then
            local lang = name:sub(#prefix + 1, -5)
            display(key, lang ~= "original" and lang or nil)
        end
    end
end

---------------------------------------------------------------------
-- speaker names
---------------------------------------------------------------------

local identifying = false

local function speaker_lines(key)
    local list = srt.parse(file(key, "srt")) or {}
    local lines, count = {}, {}
    for _, c in ipairs(list) do
        if c.speaker then
            lines[#lines + 1] = "[" .. c.speaker .. "]: " .. c.text
            count[c.speaker] = (count[c.speaker] or 0) + 1
        end
    end
    return lines, count, list
end

local function distinct(names)
    local seen, out, labels = {}, {}, {}
    for label in pairs(names) do labels[#labels + 1] = label end
    table.sort(labels)
    for _, label in ipairs(labels) do
        local name = names[label]
        if not seen[name:lower()] then seen[name:lower()] = true; out[#out + 1] = name end
    end
    return table.concat(out, ", ")
end

-- One request: the model reads the labelled transcript and tells us
-- who is who. Labels it gives the same name are treated as one person.
local function identify(key, announce)
    if identifying or not api.available() then return false end
    local lines, count = speaker_lines(key)
    if #lines == 0 then return false end
    local totals = {}
    for label, n in pairs(count) do totals[#totals + 1] = label .. " has " .. n .. " lines" end
    table.sort(totals)
    local text = "(" .. table.concat(totals, ", ") .. ")\n" .. table.concat(lines, "\n")
    if #text > 100000 then text = text:sub(1, 100000) end

    local prompt = "You get a video transcript. Every line starts with a speaker label like [SPEAKER_00]. "
        .. "The video title is: " .. (mp.get_property("media-title") or "unknown") .. ". Identify every speaker label. "
        .. "Use the real first name (or the name they go by) only if it is clearly stated or obvious from the transcript "
        .. "or title, for example when someone introduces themselves or is addressed by name. Otherwise use a short role "
        .. "such as Host, Guest, Interviewer or Caller, and add Woman or Man only when the transcript makes it clear. "
        .. "Different people must always get different names, so number repeated roles (Guest 1, Guest 2). "
        .. "The labels come from automatic voice separation, which sometimes splits one person into two labels. "
        .. "Give two labels exactly the same name only when you are confident they are the same person, for example "
        .. "when both are called by the same name, one label only continues the other's sentences, or the conversation "
        .. "clearly has fewer people than labels. If unsure, keep them separate. If a name looks misheard in the "
        .. "transcript, use the most likely correct spelling (the title can help). Reply with one line per label in "
        .. "exactly this format and nothing else: SPEAKER_00 = Name"

    identifying = true
    if announce then osd("Identifying speakers (1 AI request)...") end
    api.chat(prompt, text, function(reply)
        identifying = false
        if not reply then osd("Speaker names: request failed - see the console"); return end
        local names, found = {}, 0
        for label, name in reply:gmatch("(SPEAKER_%d+)%s*[=:]%s*([^\r\n]+)") do
            name = name:gsub("[%*%[%]\"]", ""):gsub("^%s+", ""):gsub("%s+$", "")
            if name ~= "" and #name <= 30 then names[label] = name; found = found + 1 end
        end
        if found == 0 then
            msg.warn("Unusable answer for speaker names: " .. reply:sub(1, 300))
            osd("Speaker names: no usable answer")
            return
        end
        write_pairs(file(key, "speakers.txt"), names)
        msg.info("Speakers: " .. distinct(names))
        osd("Speakers: " .. distinct(names))
        if video_key() == key then refresh(key) end
    end)
    return true
end

---------------------------------------------------------------------
-- translation
---------------------------------------------------------------------

local job = nil

local function translation_prompt(lang)
    return string.format("You are a professional translation assistant. "
        .. "Translate the following subtitles into natural, fluent %s as a native speaker would actually say it. "
        .. "Each line has the format: timestamp | text. Return exactly the same number of lines in the same order, keep "
        .. "every timestamp, the | separator and any [SPEAKER_xx] label unchanged, and replace each text with two parts: "
        .. "first the original text with corrected punctuation and capitalization (exactly the same words, nothing added "
        .. "or removed), then a double vertical bar ||, then the translation of that same text. Example of one output "
        .. "line: 00:00:01,000 --> 00:00:03,000 | [SPEAKER_00]: Well, I mean, rightfully so. || <the translation of "
        .. "exactly that line> Lines are often fragments of one sentence that continues on the next line, so read the "
        .. "surrounding lines for context and translate the meaning, not word for word. Keep names, brands and product "
        .. "names as they are, translate slang and idioms with natural equivalents, and output only the translated lines "
        .. "with no notes. Write it the way people really talk in subtitles: match the speaker's tone and register "
        .. "(casual stays casual, formal stays formal), use contractions and everyday phrasing where natives would, and "
        .. "use correct, natural punctuation for %s, including its own quotation marks, question and exclamation marks, "
        .. "commas and capitalization. Keep every line aligned with its own source line: each output line must contain "
        .. "the translation of that line only. Never move words or meaning to the previous or next line, even when the "
        .. "sentence continues there; a line may end mid-sentence exactly like the original does. You may reorder words "
        .. "inside a line so it sounds natural, but keep the same content per line so the viewer can compare both "
        .. "languages line by line. For context, the video is titled: %s",
        lang, lang, mp.get_property("media-title") or "unknown")
end

local function words(text)
    local list = {}
    for w in text:lower():gmatch("[%w']+") do list[#list + 1] = w end
    return list
end

-- share of words two lines have in common, and the size of the first
local function overlap(a, b)
    local wa, wb = words(a), words(b)
    if #wa == 0 or #wb == 0 then return 0, #wa end
    local set, hit = {}, 0
    for _, w in ipairs(wb) do set[w] = true end
    for _, w in ipairs(wa) do if set[w] then hit = hit + 1 end end
    return hit / math.max(#wa, #wb), #wa
end

local function strip_label(text)
    return (text:gsub("^%s*%[SPEAKER_%d+%]%s*:%s*", ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local pump

-- Translate one batch. Lines that come back misaligned or untranslated
-- are asked for once more before we give up on them.
local function translate_batch(j, batch)
    j.flying = j.flying + 1
    for _, c in ipairs(batch) do j.busy[c.id] = true end
    local results, reasked = {}, 0

    local function finish(service_ok)
        local map = store(j.key, j.lang)
        local f = io.open(file(j.key, j.lang .. ".tr"), "a")
        local good = 0
        for _, c in ipairs(batch) do
            j.busy[c.id] = nil
            local r = results[c.id]
            if r then good = good + 1 end
            -- an empty translation means "show the original only"
            if r or service_ok then
                r = r or { text = "" }
                map[c.id] = r
                if f then f:write(c.id, "\t", r.text, "\t", r.fixed or "", "\n") end
            end
        end
        if f then f:close() end
        j.flying = j.flying - 1
        msg.info(string.format("Translated %d of %d lines, %d asked twice", good, #batch, reasked))
        if j ~= job then return end
        display(j.key, j.lang, not j.shown)
        j.shown = true
        if not service_ok then
            j.stalled = true
            osd("Translation paused: no model available. Pick the language again later to continue.", 8)
            return
        end
        pump(j)
    end

    local function ask(list, attempt)
        local lines = {}
        for _, c in ipairs(list) do
            lines[#lines + 1] = c.start .. " --> " .. c.stop .. " | " .. (c.speaker and ("[" .. c.speaker .. "]: ") or "") .. c.text
        end
        api.chat(translation_prompt(j.lang), table.concat(lines, "\n"), function(reply)
            if not reply then finish(false); return end
            local by_id = {}
            for line in reply:gmatch("[^\r\n]+") do
                local a, b, body = line:match("(%d+:%d+:%d+[%.,]%d+)%s*%-%->%s*(%d+:%d+:%d+[%.,]%d+)%s*|?%s*(.*)$")
                if a then by_id[srt.id(a, b)] = body end
            end
            local bad = {}
            for _, c in ipairs(list) do
                local body, ok = by_id[c.id], false
                if body and body ~= "" then
                    local fixed, text = body:match("^(.-)%s*||%s*(.-)$")
                    text = strip_label(text or body)
                    fixed = fixed and strip_label(fixed)
                    local aligned = not fixed or fixed == "" or overlap(fixed, c.text) >= 0.5
                    local same, n = overlap(text, c.text)
                    if text ~= "" and aligned and not (same >= 0.8 and n >= 4) then
                        ok = true
                        results[c.id] = { text = text:gsub("\t", " "), fixed = fixed and fixed ~= "" and fixed:gsub("\t", " ") or nil }
                    end
                end
                if not ok then bad[#bad + 1] = c end
            end
            if #bad > 0 and attempt < 2 then
                reasked = reasked + #bad
                ask(bad, attempt + 1)
            else
                finish(true)
            end
        end)
    end
    ask(batch, 1)
end

-- Send out whatever still needs translating, starting with the part of
-- the video being watched, within the rate limit.
pump = function(j)
    if j ~= job or j.stalled then return end
    local list = srt.parse(transcript(j.key))
    if not list or #list == 0 then return end
    local map = store(j.key, j.lang)
    local pending, done = {}, 0
    for _, c in ipairs(list) do
        if map[c.id] then done = done + 1
        elseif not j.busy[c.id] then pending[#pending + 1] = c end
    end

    if #pending == 0 and j.flying == 0 and running ~= j.key then
        local f = io.open(file(j.key, j.lang .. ".done"), "w")
        if f then f:close() end
        osd("Translation to " .. j.lang .. " complete!", 5)
        job = nil
        return
    end
    -- No percentage while Whisper is still adding lines: the total keeps
    -- growing, so the number would jump around.
    if running == j.key then
        if done > 0 then osd(string.format("Translating to %s while transcribing: %d lines so far", j.lang, done), 5) end
    elseif done > 0 then
        j.percent = math.max(j.percent or 0, math.floor(done / #list * 100))
        osd(string.format("Translating to %s: %d%%", j.lang, j.percent), 5)
    end

    local pos = (mp.get_property_number("time-pos") or 0) - 5
    local first = 1
    for i, c in ipairs(pending) do
        if c.t0 >= pos then first = i; break end
    end
    local order = {}
    for i = first, #pending do order[#order + 1] = pending[i] end
    for i = 1, first - 1 do order[#order + 1] = pending[i] end

    local parallel = math.max(1, math.min(4, math.floor(o.api_rate)))
    local at = 1
    while at <= #order and j.flying < parallel do
        local left = #order - at + 1
        -- While Whisper is still writing, wait for a full batch instead
        -- of spending a request on a handful of lines.
        if running == j.key and left < (j.sent and BATCH or 20) then break end
        local wait = (j.next_at or 0) - mp.get_time()
        if wait > 0 then
            if not j.timer then
                j.timer = true
                mp.add_timeout(wait + 0.05, function() j.timer = nil; pump(j) end)
            end
            break
        end
        local batch = {}
        for i = at, math.min(at + BATCH - 1, #order) do batch[#batch + 1] = order[i] end
        at = at + #batch
        j.sent = true
        j.next_at = mp.get_time() + 60 / math.max(1, o.api_rate)
        translate_batch(j, batch)
    end
end

local function translate(key, lang)
    if job and job.key == key and job.lang == lang and not job.stalled then
        pump(job)
        return
    end
    os.remove(file(key, lang .. ".done"))
    job = { key = key, lang = lang, flying = 0, busy = {} }
    display(key, lang, true)
    job.shown = true
    osd("Translating to " .. lang .. "...")
    pump(job)
end

---------------------------------------------------------------------
-- transcription
---------------------------------------------------------------------

local live = nil    -- { key, count, file } while Whisper prints lines

-- the transcript for this video is ready (new or from the cache)
local function use_transcript(key)
    if video_key() ~= key then return end
    local lang = target
    if lang and not api.available() then lang = nil end
    if not lang then
        display(key, nil, true)
    elseif is_saved(key, lang) then
        display(key, lang, true)
        osd("Loaded saved " .. lang .. " subtitles")
    else
        translate(key, lang)
    end
    if o.auto_speaker_names and not exists(file(key, "speakers.txt")) then identify(key) end
end

local function whisper_args(input, with_speakers)
    local args = {
        expand(o.whisper_path), input,
        "--beep_off", "--standard",
        "--model", o.model,
        "--device", o.device,
        "--max_line_width", o.max_line_width,
        "--threads", o.threads,
        "--output_dir", cache,
    }
    local function add(...) for _, a in ipairs({ ... }) do args[#args + 1] = a end end
    if with_speakers then
        add("--diarize", o.diarize_model)
        local n = speakers_wanted or o.num_speakers
        if n and n > 0 then add("--num_speakers", tostring(n)) end
    end
    if o.language ~= "" then add("--language", o.language) end
    if o.compute_type ~= "" then add("--compute_type", o.compute_type) end
    for extra in o.whisper_extra_args:gmatch("%S+") do add(extra) end
    return args
end

local function transcribe(key, input, is_download, with_speakers)
    running = key
    live = { key = key, count = 0, path = file(key, "live.srt") }
    os.remove(live.path)
    osd("Generating subtitles - the first lines appear in a moment", 8)
    msg.info("Transcribing " .. input)

    mp.command_native_async({ name = "subprocess", args = whisper_args(input, with_speakers), capture_stderr = true },
        function(ok, res)
            running, live = nil, nil
            os.remove(file(key, "live.srt"))
            local final = file(key, "srt")
            local info = utils.file_info(final)
            -- closing the video kills Whisper; never keep half a transcript
            if not ok or (res and res.killed_by_us) or video_key() ~= key then
                if is_download then os.remove(input) end
                return
            end
            if not (info and info.size > 0) then
                os.remove(final)
                msg.warn("Whisper produced no subtitles: " .. tostring(res and res.stderr or ""):sub(-800))
                if with_speakers then
                    osd("Speaker detection failed - retrying without it...", 6)
                    transcribe(key, input, is_download, false)
                else
                    if is_download then os.remove(input) end
                    osd("Subtitle generation failed - open the console for details", 8)
                end
                return
            end
            if is_download then os.remove(input) end
            local moved, joined = srt.tidy(final)
            msg.info(string.format("Transcript ready (%d sentence starts moved, %d fragments joined)", moved, joined))
            osd("Subtitles ready")
            use_transcript(key)
        end)
end

-- Whisper prints every line as it goes: "[00:01.000 --> 00:03.500] text".
-- Show those right away instead of waiting for the whole file.
mp.enable_messages("info")
mp.register_event("log-message", function(e)
    if not live or e.prefix ~= SELF or not e.text then return end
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
        if target and api.available() then
            translate(live.key, target)
            display(live.key, target)
        else
            display(live.key, nil, live.count == 20)
        end
    end
end)

local function ytdl()
    if o.ytdl_path ~= "" then return expand(o.ytdl_path) end
    local places = {
        os.getenv("LOCALAPPDATA") and (os.getenv("LOCALAPPDATA") .. "\\Programs\\mpv.net\\yt-dlp.exe"),
        os.getenv("ProgramFiles") and (os.getenv("ProgramFiles") .. "\\mpv.net\\yt-dlp.exe"),
        expand("~~/yt-dlp.exe"),
    }
    for _, path in pairs(places) do
        if path and exists(path) then return path end
    end
    return "yt-dlp"
end

-- Streams are downloaded as audio first: transcribing the whole file
-- gives far better timing than chopping up mpv's cache.
local function download_audio(key, url)
    running = key
    osd("Downloading audio for subtitles...", 5)
    local args = {
        ytdl(), "-f", "bestaudio/best", "--no-playlist", "--no-warnings",
        "-o", utils.join_path(audio_dir, key .. ".%(ext)s"),
        "--print", "after_move:filepath", "--no-simulate", "--", url,
    }
    mp.command_native_async({ name = "subprocess", args = args, capture_stdout = true, capture_stderr = true },
        function(ok, res)
            running = nil
            local path = ok and res and res.status == 0 and (res.stdout or ""):match("([^\r\n]+)%s*$")
            if video_key() ~= key then
                if path then os.remove(path) end
                return
            end
            if not path or not exists(path) then
                msg.warn("Audio download failed: " .. tostring(res and res.stderr))
                osd("Could not download the audio - is yt-dlp installed and up to date?", 8)
                return
            end
            transcribe(key, path, true, o.diarize)
        end)
end

local function remember(lang)
    state.last = lang
    local recent = { lang }
    for _, other in ipairs(state.recent) do
        if other ~= lang and #recent < 5 then recent[#recent + 1] = other end
    end
    state.recent = recent
    save_state()
end

-- entry point: lang is a language name, or "none" for original only
local function start(lang)
    local key, stream = video_key()
    if not key then osd("Open a video first"); return end
    target = lang ~= "none" and lang or nil
    if target then
        remember(target)
        if not api.available() then
            osd("No translation service is set up yet - run the installer or edit lingua_subs_providers.conf", 8)
        end
    end
    if running then
        osd(target and ("Still transcribing - " .. target .. " starts as soon as lines come in") or "Still transcribing...")
        return
    end
    local final = file(key, "srt")
    local info = utils.file_info(final)
    if info and info.size == 0 then os.remove(final); info = nil end
    if info then
        use_transcript(key)
    elseif stream then
        download_audio(key, mp.get_property("path"))
    else
        transcribe(key, mp.command_native({ "normalize-path", mp.get_property("path") }) or mp.get_property("path"), false, o.diarize)
    end
end

---------------------------------------------------------------------
-- speaker tools
---------------------------------------------------------------------

local function have_transcript()
    local key = video_key()
    if key and exists(file(key, "srt")) then return key end
    osd("No subtitles for this video yet - generate them first")
end

-- show or hide names. Only the very first press on a video without
-- names costs a request.
local function toggle_names()
    local key = have_transcript()
    if not key then return end
    if not exists(file(key, "speakers.txt")) then
        if not identify(key, true) then osd("No speaker labels in this transcript, or no AI service set up", 5) end
        return
    end
    if state.modes.colorblind then osd("Names stay on in colour-blind mode"); return end
    state.overrides.speaker_names = not look().speaker_names
    save_state()
    refresh(key)
    osd(state.overrides.speaker_names and ("Speaker names: ON - " .. distinct(read_pairs(file(key, "speakers.txt")))) or "Speaker names: OFF", 3)
end

local function redo_names()
    local key = have_transcript()
    if key and not identify(key, true) then osd("No speaker labels in this transcript, or no AI service set up", 5) end
end

-- the line on screen was said by someone else
local function fix_speaker(label)
    local key = have_transcript()
    if not key then return end
    local cue = srt.at(srt.parse(file(key, "srt")) or {}, mp.get_property_number("time-pos") or 0)
    if not cue then osd("No subtitle at this position"); return end
    local fixes = read_pairs(file(key, "fixes.txt"))
    fixes[cue.id] = label
    write_pairs(file(key, "fixes.txt"), fixes)
    refresh(key)
    local names = read_pairs(file(key, "speakers.txt"))
    osd("This line is now " .. (names[label] or label), 3)
end

local function rename_speaker(label, name)
    local key = have_transcript()
    if not key or not name or name == "" then return end
    local names = read_pairs(file(key, "speakers.txt"))
    names[label] = name
    write_pairs(file(key, "speakers.txt"), names)
    refresh(key)
end

-- Let the model reread the conversation and flag lines that were most
-- likely pinned on the wrong person, which happens when people talk
-- over each other. Conservative on purpose: a wild answer is ignored.
local function review_speakers()
    local key = have_transcript()
    if not key then return end
    if identifying or not api.available() then osd("No AI service available"); return end
    local _, count, list = speaker_lines(key)
    if next(count) == nil then osd("No speaker labels in this transcript"); return end
    local names = read_pairs(file(key, "speakers.txt"))
    local lines, who = {}, {}
    for label in pairs(count) do who[#who + 1] = label .. (names[label] and (" is " .. names[label]) or "") end
    table.sort(who)
    for i, c in ipairs(list) do lines[#lines + 1] = i .. " | [" .. (c.speaker or "?") .. "]: " .. c.text end
    local text = table.concat(lines, "\n")
    if #text > 100000 then text = text:sub(1, 100000) end
    local prompt = "Below is a numbered transcript of a conversation. The speaker labels were assigned automatically "
        .. "and are sometimes wrong, mostly on short lines where people interrupt or answer each other. "
        .. table.concat(who, ", ") .. ". Find lines whose label is very likely wrong judging by the conversation "
        .. "itself: who is being asked, who answers, who talks about themselves. Only report a line when you are "
        .. "confident; when in doubt leave it out. Reply with one line per correction in exactly this format and "
        .. "nothing else: 12 = SPEAKER_01. If nothing needs correcting reply with: none"
    identifying = true
    osd("Reviewing speaker labels (1 AI request)...")
    api.chat(prompt, text, function(reply)
        identifying = false
        if not reply then osd("Speaker review: request failed"); return end
        local fixes, changed = read_pairs(file(key, "fixes.txt")), 0
        local proposed = {}
        for n, label in reply:gmatch("(%d+)%s*=%s*(SPEAKER_%d+)") do
            local cue = list[tonumber(n)]
            if cue and count[label] and cue.speaker ~= label then proposed[cue.id] = label; changed = changed + 1 end
        end
        if changed > #list * 0.15 then
            osd("Speaker review: the answer changed too many lines to be trusted - nothing applied", 6)
            return
        end
        for id, label in pairs(proposed) do fixes[id] = label end
        if changed > 0 then write_pairs(file(key, "fixes.txt"), fixes) end
        if video_key() == key then refresh(key) end
        osd(changed > 0 and ("Speaker review: corrected " .. changed .. " lines") or "Speaker review: nothing to correct", 5)
    end)
end

-- start over with a fixed number of voices
local function retranscribe(n)
    local key = video_key()
    if not key then return end
    if running then osd("Still transcribing..."); return end
    local prefix = key .. "."
    for _, name in ipairs(utils.readdir(cache, "files") or {}) do
        if name:sub(1, #prefix) == prefix then os.remove(utils.join_path(cache, name)) end
    end
    stores, job = {}, nil
    speakers_wanted = tonumber(n) or 0
    start(target or "none")
end

---------------------------------------------------------------------
-- menus
---------------------------------------------------------------------

local actions = {}
local open_menu

local function has_uosc() return exists(expand("~~/scripts/uosc")) or exists(expand("~~/scripts/uosc.lua")) end
local input_ok, input = pcall(require, "mp.input")

local function item(title, hint, action, ...)
    return { title = title, hint = hint, action = action and { action, ... } }
end

local function check(on) return on and "on" or "off" end

local function language_list()
    local seen, list = {}, {}
    local function add(name, hint)
        name = name:gsub("^%s+", ""):gsub("%s+$", "")
        if name ~= "" and not seen[name] then seen[name] = true; list[#list + 1] = item(name, hint, "start", name) end
    end
    for _, name in ipairs(state.recent) do add(name, "recent") end
    for name in o.favorite_languages:gmatch("[^,]+") do add(name, "favourite") end
    for name in o.extra_languages:gmatch("[^,]+") do add(name) end
    for _, name in ipairs(languages) do add(name) end
    return list
end

local function lookup_on()
    if state.lookup ~= nil then return state.lookup end
    return o.word_lookup
end

local function destination()
    return state.flashcards or o.flashcards
end

local function deck()
    return state.anki_deck or o.anki_deck
end

local function examples_on()
    if state.examples ~= nil then return state.examples end
    return o.lookup_examples
end

local COLOURS = {
    { "White", "#FFFFFF" }, { "Yellow", "#FFE67F" }, { "Sky blue", "#7FD2FF" }, { "Mint", "#B4FFB4" },
    { "Pink", "#FFB3D9" }, { "Orange", "#FFB86B" }, { "Lavender", "#C9B3FF" }, { "Cyan", "#7FF5F5" },
    { "Lime", "#C8F56E" }, { "Coral", "#FF8F80" }, { "Gold", "#FFD24D" }, { "Peach", "#FFD1B3" },
    { "Light grey", "#D9D9D9" }, { "Red", "#FF6B6B" },
}

-- the palette as chosen by the user, before accessibility modes replace it
local function own_palette()
    local name = active_theme()
    local theme = name ~= "" and theme_path(name) and style.read_theme(theme_path(name)) or nil
    local list = {}
    for hex in style.resolve(o, theme, state.overrides, {}, "").speaker_colors:gmatch("#?%x%x%x%x%x%x") do
        list[#list + 1] = (hex:sub(1, 1) == "#" and hex or ("#" .. hex)):upper()
    end
    if #list == 0 then list[1] = "#FFFFFF" end
    return list
end

-- One entry per colour slot. Voices take slots in the order they were
-- detected, so the entry shows who has that slot in the current video.
local function speaker_colour_menu(l)
    local palette = own_palette()
    local key = video_key()
    local names = key and read_pairs(file(key, "speakers.txt")) or {}
    local _, count = speaker_lines(key or "")
    local who = {}
    for label in pairs(count) do
        local n = tonumber(label:match("%d+$")) or 0
        for other, other_name in pairs(names) do
            local m = tonumber(other:match("%d+$"))
            if names[label] and m and m < n and other_name:lower() == names[label]:lower() then n = m end
        end
        local slot = n % #palette + 1
        local name = names[label] or ("Speaker " .. (n + 1))
        who[slot] = who[slot] or {}
        local seen = false
        for _, have in ipairs(who[slot]) do seen = seen or have == name end
        if not seen then table.insert(who[slot], name) end
    end

    local menu = { id = "colours", title = "Speaker colours", hint = check(l.color_speakers), items = {
        { title = "Use a colour per speaker", hint = check(l.color_speakers),
            action = { "set", "color_speakers", l.color_speakers and "no" or "yes" }, keep_open = true },
    } }
    if state.modes.colorblind or state.modes.high_contrast then
        menu.items[#menu.items + 1] = { title = "An accessibility mode is on and uses its own colours", hint = "your choices apply when it is off" }
    end
    for slot = 1, math.min(8, math.max(#palette, 4)) do
        local current = palette[(slot - 1) % #palette + 1]
        local label = "?"
        for _, c in ipairs(COLOURS) do if c[2] == current then label = c[1] end end
        local entry = { id = "colour-" .. slot, hint = label ~= "?" and label or current, items = {},
            title = who[slot] and table.concat(who[slot], ", ") or ("Speaker " .. slot) }
        for _, c in ipairs(COLOURS) do
            entry.items[#entry.items + 1] = { title = c[1], hint = c[2] == current and "active" or nil,
                action = { "speaker-colour", tostring(slot), c[2] }, keep_open = true }
        end
        menu.items[#menu.items + 1] = entry
    end
    menu.items[#menu.items + 1] = { title = "Back to the original colours", action = { "speaker-colour", "0", "" }, keep_open = true }
    return menu
end

local function settings_menu()
    local l = look()
    local access = { id = "access", title = "Accessibility", items = {} }
    for _, name in ipairs(style.mode_order) do
        local m = style.modes[name]
        access.items[#access.items + 1] = { title = m.title, hint = check(state.modes[name]) .. " - " .. m.hint, action = { "mode", name }, keep_open = true }
    end

    local themes = { id = "theme", title = "Theme", hint = active_theme() ~= "" and active_theme() or "none", items = {
        { title = "None (settings from lingua_subs.conf)", action = { "theme", "" }, keep_open = true },
    } }
    for _, name in ipairs(theme_names()) do
        themes.items[#themes.items + 1] = { title = name, hint = name == active_theme() and "active" or nil, action = { "theme", name }, keep_open = true }
    end

    local function choice(key, value, title)
        return { title = title, hint = l[key] == value and "active" or nil, action = { "set", key, tostring(value) }, keep_open = true }
    end
    return { id = "settings", title = "Settings & accessibility", items = {
        access,
        themes,
        { id = "layout", title = "Layout", hint = l.layout, items = {
            choice("layout", "translation-top", "Translation on top, original below"),
            choice("layout", "original-top", "Original on top, translation below"),
            choice("layout", "translation-only", "Translation only"),
        } },
        { id = "position", title = "Position", hint = l.position, items = {
            choice("position", "bottom", "Bottom"), choice("position", "top", "Top"),
        } },
        { id = "size", title = "Text size", hint = math.floor(l.text_scale * 100 + 0.5) .. "%", items = {
            { title = "Bigger", action = { "scale", "1.1" }, keep_open = true },
            { title = "Smaller", action = { "scale", "0.9" }, keep_open = true },
            { title = "Reset", action = { "scale", "0" }, keep_open = true },
        } },
        speaker_colour_menu(l),
        { title = "Background box", hint = check(l.background), action = { "set", "background", l.background and "no" or "yes" }, keep_open = true },
        { title = "Word lookup", hint = check(lookup_on()) .. " - " .. o.key_lookup .. " explains a word, with Anki export",
            action = { "toggle", "lookup" }, keep_open = true },
        { title = "Example sentences in word lookup", hint = check(examples_on()), action = { "toggle", "examples" }, keep_open = true },
        { id = "cards", title = "Flashcards", hint = destination(), items = {
            { title = "Send cards to Anki", hint = destination() == "anki" and "active - saved to a file while Anki is closed" or nil,
                action = { "cards-to", "anki" }, keep_open = true },
            { title = "Save cards to a file", hint = destination() == "file" and "active - for Quizlet, Mochi, RemNote..." or "for Quizlet, Mochi, RemNote...",
                action = { "cards-to", "file" }, keep_open = true },
            { title = "Both", hint = destination() == "both" and "active" or nil, action = { "cards-to", "both" }, keep_open = true },
            item("Choose the Anki deck", deck(), "anki-decks"),
            item("Check the Anki connection", nil, "anki-check"),
            item("Show the cards file", nil, "cards-file"),
        } },
        item("Save this look as a theme", "to share or reuse", "export"),
        item("Reset the look", "back to your config file", "reset"),
    } }
end

local function speakers_menu()
    local key = video_key()
    local names = key and read_pairs(file(key, "speakers.txt")) or {}
    local _, count = speaker_lines(key or "")
    local labels = {}
    for label in pairs(count) do labels[#labels + 1] = label end
    table.sort(labels)

    local fix = { id = "fix", title = "The line on screen was said by...", items = {} }
    local rename = { id = "rename", title = "Rename a speaker", items = {} }
    for _, label in ipairs(labels) do
        local name = names[label] or label
        fix.items[#fix.items + 1] = item(name, count[label] .. " lines", "fix", label)
        rename.items[#rename.items + 1] = item(name, nil, "rename", label)
    end
    local redo = { id = "redo", title = "Detect voices again", hint = "redoes transcript and translations", items = {
        item("Let the model decide", nil, "retranscribe", "0"),
    } }
    for n = 1, 8 do redo.items[#redo.items + 1] = item(n .. (n == 1 and " speaker" or " speakers"), nil, "retranscribe", tostring(n)) end

    local menu = { id = "speakers", title = "Speakers", items = {
        item("Show / hide names", o.key_names, "names"),
        item("Ask the AI for names again", "1 request", "redo-names"),
        item("Let the AI review who said what", "1 request", "review"),
    } }
    if #labels > 0 then
        menu.items[#menu.items + 1] = fix
        if input_ok then menu.items[#menu.items + 1] = rename end
    end
    menu.items[#menu.items + 1] = redo
    return menu
end

local function main_menu()
    local items = { item("Original language only", "no translation", "start", "none") }
    local langs = language_list()
    local quick = math.min(#langs, #state.recent)
    for i = 1, quick do items[#items + 1] = langs[i] end
    items[#items + 1] = settings_menu()
    items[#items + 1] = speakers_menu()
    if lookup_on() then items[#items + 1] = item("Look up a word in this line", o.key_lookup, "lookup-open") end
    items[#items + 1] = item("Status", o.key_status, "status")
    for i = quick + 1, #langs do items[#items + 1] = langs[i] end
    return { type = "lingua-subs", title = "Subtitles - type to search a language", items = items }
end

-- our item tables -> what uosc expects
local function for_uosc(node)
    local out = { title = node.title, hint = node.hint, id = node.id, keep_open = node.keep_open, type = node.type }
    if node.action then
        out.value = { "script-message-to", SELF, "lingua-subs" }
        for _, a in ipairs(node.action) do out.value[#out.value + 1] = a end
    end
    if node.items then
        out.items = {}
        for i, child in ipairs(node.items) do out.items[i] = for_uosc(child) end
    end
    return out
end

-- without uosc, fall back to mpv's built-in selector (mpv 0.38+)
local function select_from(node)
    local titles = {}
    for i, child in ipairs(node.items) do titles[i] = child.title .. (child.hint and ("   (" .. child.hint .. ")") or "") end
    input.select({
        prompt = node.title .. ": ",
        items = titles,
        submit = function(i)
            local child = node.items[i]
            if child.items then
                mp.add_timeout(0.05, function() select_from(child) end)
            elseif child.action then
                actions[child.action[1]]((unpack or table.unpack)(child.action, 2))
            end
        end,
    })
end

local function present(menu, update)
    if has_uosc() then
        mp.commandv("script-message-to", "uosc", update and "update-menu" or "open-menu", utils.format_json(for_uosc(menu)))
    elseif update then
        return
    elseif input_ok and input.select then
        select_from(menu)
    else
        osd("The menu needs uosc, or mpv 0.38 or newer", 6)
    end
end

open_menu = function(update) present(main_menu(), update) end

local function restyle()
    style_messages()
    save_state()
    refresh()
    open_menu(true)
end

actions.start = start
actions.names = toggle_names
actions["redo-names"] = redo_names
actions.review = review_speakers
actions.fix = fix_speaker
actions.retranscribe = retranscribe

actions.rename = function(label)
    input.get({ prompt = "New name for " .. label .. ": ", submit = function(name)
        input.terminate()
        rename_speaker(label, name)
    end })
end

actions.mode = function(name)
    state.modes[name] = not state.modes[name] or nil
    restyle()
    local text = style.modes[name].title .. ": " .. check(state.modes[name])
    -- the font may also be installed in Windows itself, so this is only a hint
    if name == "dyslexia" and state.modes[name] and o.dyslexia_font == "OpenDyslexic"
        and not exists(expand("~~/fonts/OpenDyslexic-Regular.otf")) then
        osd(text .. "\nIf the letters look unchanged, run the installer again to add the OpenDyslexic font.", 6)
        return
    end
    osd(text, 2)
end

actions.theme = function(name)
    state.theme = name
    state.overrides = {}
    restyle()
end

actions.set = function(key, value)
    state.overrides[key] = value
    restyle()
end

actions.scale = function(factor)
    factor = tonumber(factor)
    if factor == 0 then
        state.overrides.text_scale = nil
    else
        local now = tonumber(state.overrides.text_scale) or look().text_scale / (state.modes.large_text and 1.35 or 1)
        state.overrides.text_scale = math.max(0.5, math.min(2.5, math.floor(now * factor * 100 + 0.5) / 100))
    end
    restyle()
end

-- slot 0 clears the choices
actions["speaker-colour"] = function(slot, hex)
    slot = tonumber(slot) or 0
    if slot == 0 then
        state.overrides.speaker_colors = nil
    else
        local palette = own_palette()
        local size = #palette
        for i = size + 1, slot do palette[i] = palette[(i - 1) % size + 1] end
        palette[slot] = hex
        state.overrides.speaker_colors = table.concat(palette, ",")
    end
    restyle()
end

actions.reset = function()
    state.theme, state.overrides, state.modes = nil, {}, {}
    restyle()
    osd("Look reset")
end

actions.export = function()
    make_dir(user_themes)
    local name = "my-look-" .. os.date("%Y%m%d-%H%M%S")
    local path = utils.join_path(user_themes, name .. ".conf")
    if style.write_theme(path, look()) then
        osd("Saved as " .. path .. "\nShare that file: it holds the look and nothing else.", 8)
    else
        osd("Could not write " .. path)
    end
end

actions.status = function()
    local lines = {}
    for _, m in ipairs(api.status()) do
        if m.back then lines[#lines + 1] = "   x " .. m.id .. "  (back at " .. os.date("%H:%M", m.back) .. ")"
        elseif m.failed then lines[#lines + 1] = "   x " .. m.id .. "  (failed, retried after a restart)"
        else lines[#lines + 1] = (m.active and "  > " or "     ") .. m.id end
    end
    if #lines == 0 then lines[1] = "   no translation service set up" end
    local doing = running and "Transcribing" or (job and ("Translating to " .. job.lang)) or "Idle"
    osd(doing .. "\nLast language: " .. (state.last or "-") .. "\n\nModels, best first:\n" .. table.concat(lines, "\n"), 8)
end

---------------------------------------------------------------------
-- word lookup and Anki
---------------------------------------------------------------------

local study = nil       -- the line being looked at

actions.toggle = function(what)
    if what == "lookup" then state.lookup = not lookup_on() else state.examples = not examples_on() end
    save_state()
    open_menu(true)
end

-- language of the subtitle track that is showing, nil for the original
local function shown_language(key)
    local prefix = key .. "."
    for _, t in ipairs(mp.get_property_native("track-list") or {}) do
        local _, name = utils.split_path(t["external-filename"] or "")
        if t.type == "sub" and t.selected and name:sub(1, #prefix) == prefix and name:match("%.ass$") then
            local lang = name:sub(#prefix + 1, -5)
            return lang ~= "original" and lang or nil
        end
    end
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

local function html(text)
    return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub("\n", "<br>"))
end

local function plain(text)
    return (text:gsub("[\t\r]", " "):gsub("\n+", " · "))
end

local function cards_path()
    if o.cards_file ~= "" then return expand(o.cards_file) end
    local docs = is_windows and os.getenv("USERPROFILE") and (os.getenv("USERPROFILE") .. "\\Documents")
        or os.getenv("HOME") or conf_dir
    return utils.join_path(docs, "lingua-subs cards.tsv")
end

-- Front <tab> Back <tab> Context <tab> Source: Anki, Quizlet, Mochi,
-- RemNote and most other apps can import this as it is.
local function save_card_to_file(card)
    local path = cards_path()
    local new = not exists(path)
    local f = io.open(path, "ab")
    if not f then osd("Could not write " .. path, 6); return false end
    if new then f:write("\239\187\191") end
    f:write(plain(card.front), "\t", plain(card.back), "\t", plain(card.context or ""), "\t", plain(card.source or ""), "\r\n")
    f:close()
    return true
end

-- AnkiConnect, http://127.0.0.1:8765 by default. Everything goes in one
-- "multi" call: make the deck and note type if they are missing, then
-- add the note.
local function anki(calls, done)
    local path = utils.join_path(tmp_dir, "anki-" .. math.random(100000, 999999) .. ".json")
    local f = io.open(path, "wb")
    if not f then return done(nil) end
    -- without a version AnkiConnect answers each call in a different shape
    for _, call in ipairs(calls) do call.version = 6 end
    f:write(utils.format_json({ action = "multi", version = 6, params = { actions = calls } }))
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

local NOTE_TYPE = {
    modelName = "lingua-subs",
    inOrderFields = { "Front", "Back", "Context", "Picture", "Source" },
    css = ".card{font-family:sans-serif;font-size:26px;text-align:center;line-height:1.4}"
        .. ".back{font-size:24px}.context{font-size:18px;opacity:.75;margin-top:14px}"
        .. ".source{font-size:13px;opacity:.5;margin-top:10px}img{max-width:100%;margin-top:12px;border-radius:6px}",
    cardTemplates = { {
        Name = "Card 1",
        Front = "<div class=front>{{Front}}</div>",
        Back = "{{FrontSide}}<hr id=answer><div class=back>{{Back}}</div><div class=context>{{Context}}</div>"
            .. "{{Picture}}<div class=source>{{Source}}</div>",
    } },
}

local function send_to_anki(card, done)
    local custom = o.anki_note_type ~= ""
    local fields
    if custom then
        local back = card.back .. (card.context and ("\n\n" .. card.context) or "") .. (card.source and ("\n" .. card.source) or "")
        fields = { [o.anki_front_field] = html(card.front), [o.anki_back_field] = html(back) }
    else
        fields = { Front = html(card.front), Back = html(card.back), Context = html(card.context or ""), Source = html(card.source or "") }
    end
    local tags = {}
    for tag in o.anki_tags:gmatch("[^,%s]+") do tags[#tags + 1] = tag end
    local note = {
        deckName = deck(), modelName = custom and o.anki_note_type or NOTE_TYPE.modelName,
        fields = fields, tags = tags, options = { allowDuplicate = false },
    }
    local shot = nil
    if o.card_screenshot and not custom and card.picture then
        shot = card.picture
        note.picture = { { path = shot, filename = "lingua-subs-" .. os.time() .. "-" .. math.random(1000, 9999) .. ".jpg", fields = { "Picture" } } }
    end
    local calls = { { action = "createDeck", params = { deck = deck() } } }
    if not custom then calls[#calls + 1] = { action = "createModel", params = NOTE_TYPE } end
    calls[#calls + 1] = { action = "addNote", params = { note = note } }
    anki(calls, function(results, err)
        if shot then os.remove(shot) end
        if not results then return done(false, err) end
        local last = results[#results]
        local problem = type(last) == "table" and type(last.error) == "string" and last.error
        if problem then return done(false, problem) end
        done(true)
    end)
end

-- card = { front, back, context, source, picture }
local function add_card(card)
    local where = destination()
    if where == "file" then
        if save_card_to_file(card) then osd("Card saved to " .. cards_path(), 4) end
        if card.picture then os.remove(card.picture) end
        return
    end
    send_to_anki(card, function(ok, err)
        if ok then
            if where == "both" then save_card_to_file(card) end
            osd("Added to Anki (" .. deck() .. ")", 3)
        elseif err and err:find("duplicate") then
            osd("Already in Anki", 3)
        elseif err then
            osd("Anki: " .. err, 6)
        elseif save_card_to_file(card) then
            -- Anki is closed or AnkiConnect is missing: never lose the card
            osd("Anki isn't open - card saved to " .. cards_path() .. " instead.\nOpen Anki with AnkiConnect to send cards straight there.", 7)
        end
    end)
end

local function snapshot()
    if not o.card_screenshot or o.anki_note_type ~= "" or destination() == "file" then return nil end
    local path = utils.join_path(tmp_dir, "card-" .. os.time() .. "-" .. math.random(1000, 9999) .. ".jpg")
    mp.commandv("screenshot-to-file", path, "video")
    return exists(path) and path or nil
end

local function word_menu()
    local items = {}
    for _, word in ipairs(study.words) do
        local known = study.results[word]
        items[#items + 1] = item(word, known and known.meaning or nil, "lookup", word)
    end
    if #study.words <= 1 and #study.sentence > 12 then
        items[#items + 1] = item("Split this line into words", "1 AI request", "lookup-split")
    end
    items[#items + 1] = item("Make a flashcard of the whole sentence", nil, "anki-sentence")
    return { type = "lingua-subs-words", title = study.sentence, items = items }
end

local function result_menu(word)
    local r = study.results[word]
    local items = {
        { title = r.meaning, hint = "meaning here" },
        { title = r.base, hint = "dictionary form" },
    }
    if examples_on() or study.show_example then
        items[#items + 1] = { title = r.example, hint = "example" }
        items[#items + 1] = { title = r.example_meaning, hint = "its meaning" }
    else
        items[#items + 1] = { title = "Show an example sentence", action = { "lookup-example", word }, keep_open = true }
    end
    items[#items + 1] = item("Make a flashcard of this word", destination() == "file" and "to the cards file" or deck(), "anki-word", word)
    items[#items + 1] = item("Make a flashcard of the whole sentence", nil, "anki-sentence")
    items[#items + 1] = item("Back to the words", nil, "lookup-back")
    return { type = "lingua-subs-words", title = word, items = items }
end

-- pause and list the words of the line on screen
actions["lookup-open"] = function()
    if not lookup_on() then
        osd("Word lookup is off - switch it on under Settings & accessibility", 5)
        return
    end
    local key = video_key()
    local list = key and srt.parse(transcript(key))
    local cue = list and srt.at(list, mp.get_property_number("time-pos") or 0)
    if not cue then osd("No subtitle line here yet"); return end
    local lang = shown_language(key)
    local t = lang and store(key, lang)[cue.id]
    if t and t.text ~= "" then
        study = { sentence = t.text, other = t.fixed or cue.text, language = lang }
    else
        study = { sentence = cue.text, language = "the language of the sentence" }
    end
    study.words, study.results = split_words(study.sentence), {}
    mp.set_property_bool("pause", true)
    present(word_menu())
end

actions["lookup-back"] = function() if study then present(word_menu()) end end

-- one request explains the word and brings an example along, so
-- showing the example later costs nothing extra
actions.lookup = function(word)
    if not study then return end
    if study.results[word] then present(result_menu(word)); return end
    if not api.available() then osd("No AI service set up for lookups"); return end
    local prompt = string.format("A language learner is watching a video and wants to understand one word from a subtitle. "
        .. "Explain in %s. Reply with exactly these four lines and nothing else:\n"
        .. "MEANING: what the word means in this sentence, in a few words\n"
        .. "BASE: its dictionary form, with the article or reading if the language uses one, and the word class\n"
        .. "EXAMPLE: a new, short, natural sentence using the word, in the same language as the subtitle\n"
        .. "TRANSLATION: that example sentence in %s", o.native_language, o.native_language)
    osd("Looking up \"" .. word .. "\"...", 3)
    api.chat(prompt, "Subtitle (" .. study.language .. "): " .. study.sentence .. "\nWord: " .. word, function(reply)
        if not study then return end
        local function field(name) return reply and reply:match(name .. ":%s*([^\r\n]+)") end
        local meaning = field("MEANING")
        if not meaning then osd("Lookup failed - no usable answer"); return end
        study.results[word] = {
            meaning = meaning,
            base = field("BASE") or word,
            example = field("EXAMPLE") or "-",
            example_meaning = field("TRANSLATION") or "-",
        }
        present(result_menu(word))
    end)
end

actions["lookup-example"] = function(word)
    if not study or not study.results[word] then return end
    study.show_example = true
    present(result_menu(word), true)
end

-- for languages written without spaces
actions["lookup-split"] = function()
    if not study or not api.available() then return end
    osd("Splitting the line into words...", 3)
    api.chat("Split the sentence into its words. Reply with one word per line, in order, without punctuation and "
        .. "without anything else.", study.sentence, function(reply)
        if not study or not reply then osd("Could not split the line"); return end
        local words = {}
        for word in reply:gmatch("[^\r\n]+") do
            word = word:gsub("^%s+", ""):gsub("%s+$", "")
            if word ~= "" and #words < 60 then words[#words + 1] = word end
        end
        if #words > 1 then study.words = words end
        present(word_menu())
    end)
end

local function source_line()
    local title = mp.get_property("media-title") or ""
    local pos = mp.get_property_number("time-pos") or 0
    return string.format("%s  %d:%02d", title, math.floor(pos / 60), math.floor(pos % 60))
end

actions["anki-word"] = function(word)
    local r = study and study.results[word]
    if not r then return end
    local context = study.sentence .. (study.other and ("\n" .. study.other) or "")
    if r.example ~= "-" then context = context .. "\n\n" .. r.example .. "\n" .. r.example_meaning end
    add_card({ front = r.base, back = r.meaning, context = context, source = source_line(), picture = snapshot() })
end

actions["anki-sentence"] = function()
    if not study then return end
    if not study.other then
        osd("Pick a translation language first: the card needs both versions of the sentence", 6)
        return
    end
    add_card({ front = study.sentence, back = study.other, source = source_line(), picture = snapshot() })
end

actions["cards-to"] = function(where)
    state.flashcards = where
    save_state()
    open_menu(true)
end

actions["anki-deck"] = function(name)
    state.anki_deck = name
    save_state()
    osd("Flashcards go to the Anki deck \"" .. name .. "\"", 3)
end

-- ask Anki for its decks, then show them
actions["anki-decks"] = function()
    osd("Asking Anki for its decks...", 3)
    anki({ { action = "deckNames" } }, function(results)
        local names = results and results[1]
        if type(names) == "table" and type(names.result) == "table" then names = names.result end
        if type(names) ~= "table" then
            osd("Anki isn't answering. Open Anki, and install AnkiConnect (code 2055492159) if you haven't.", 7)
            return
        end
        local items = { item("lingua-subs", "made for you if it doesn't exist", "anki-deck", "lingua-subs") }
        table.sort(names)
        for _, name in ipairs(names) do
            if name ~= "lingua-subs" then items[#items + 1] = item(name, name == deck() and "active" or nil, "anki-deck", name) end
        end
        present({ type = "lingua-subs-decks", title = "Put new flashcards in...", items = items })
    end)
end

actions["anki-check"] = function()
    anki({ { action = "version" } }, function(results)
        if results then osd("Anki is connected. Cards go to \"" .. deck() .. "\".", 4)
        else osd("Anki isn't answering. Open Anki, and install AnkiConnect (code 2055492159) if you haven't.", 7) end
    end)
end

actions["cards-file"] = function()
    local path = cards_path()
    if is_windows and exists(path) then
        mp.command_native_async({ name = "subprocess", playback_only = false, args = { "explorer", "/select," .. path } }, function() end)
    else
        osd(exists(path) and path or ("No cards saved to a file yet. They would go to:\n" .. path), 6)
    end
end

mp.register_script_message("lingua-subs", function(name, ...)
    if actions[name] then actions[name](...) end
end)

---------------------------------------------------------------------
-- keys
---------------------------------------------------------------------

local function bind(key, name, fn)
    if key == "" then return end
    mp.add_forced_key_binding(key, name, fn)
    -- Caps Lock or Shift turns "Alt+g" into "Alt+G", which mpv sees as another key
    local head, last = key:match("^(.*)(%a)$")
    if head and (head == "" or head:sub(-1) == "+") and last:upper() ~= last then
        mp.add_forced_key_binding(head .. last:upper(), name .. "-caps", fn)
    end
end

bind(o.key_menu, "menu", function() open_menu() end)
bind(o.key_names, "names", toggle_names)
bind(o.key_redo_names, "redo-names", redo_names)
bind(o.key_status, "status", actions.status)
bind(o.key_lookup, "lookup", actions["lookup-open"])
bind(o.key_speed_up, "speed-up", function() mp.command("osd-msg add speed 0.25") end)
bind(o.key_speed_down, "speed-down", function() mp.command("osd-msg add speed -0.25") end)
bind(o.key_previous_line, "previous-line", function() mp.command("no-osd sub-seek -1") end)
bind(o.key_next_line, "next-line", function() mp.command("no-osd sub-seek 1") end)

-- pause at the end of every line, for shadowing and note taking
do
    local line_end, paused_here = nil, false
    mp.observe_property("sub-end", "number", function(_, value)
        if value and value ~= line_end then line_end, paused_here = value, false end
    end)
    local timer = mp.add_periodic_timer(0.05, function()
        if not line_end or paused_here then return end
        local pos = mp.get_property_number("time-pos")
        if pos and pos >= line_end - 0.08 and pos < line_end + 0.5 then
            paused_here = true
            mp.set_property_bool("pause", true)
        end
    end)
    timer:kill()
    local on = false
    bind(o.key_pause_each_line, "pause-each-line", function()
        on = not on
        if on then paused_here = true; timer:resume() else timer:kill() end
        osd("Pause after each subtitle: " .. check(on), 2)
    end)
    bind(o.key_replay_line, "replay-line", function()
        local from = mp.get_property_number("sub-start")
        if not from then osd("No subtitle on screen", 1); return end
        mp.commandv("seek", tostring(from), "absolute+exact")
        mp.set_property_bool("pause", false)
        paused_here = false
    end)
end

---------------------------------------------------------------------
-- housekeeping
---------------------------------------------------------------------

local function clean_cache()
    for _, dir in ipairs({ audio_dir, tmp_dir }) do
        if dir ~= cache then
            for _, name in ipairs(utils.readdir(dir, "files") or {}) do os.remove(utils.join_path(dir, name)) end
        end
    end
    for _, name in ipairs(utils.readdir(cache, "files") or {}) do
        if name:match("^request%-%d+%.json$") then os.remove(utils.join_path(cache, name)) end
    end
    if not exists(marker) then return end
    for _, name in ipairs(utils.readdir(cache, "files") or {}) do
        local path = utils.join_path(cache, name)
        local info = utils.file_info(path)
        local old = info and info.mtime and os.time() - info.mtime > o.keep_days * 86400
        local ext = (name:match("%.(%w+)$") or ""):lower()
        if name:match("%.live%.srt$") or (old and KEPT[ext]) or TEMPORARY[ext] then os.remove(path) end
    end
end

-- bring back saved subtitles when a video is opened again
mp.register_event("file-loaded", function()
    target, speakers_wanted = nil, nil
    local key = video_key()
    if not o.auto_load or not key or not exists(file(key, "srt")) then return end
    local lang = state.last and is_saved(key, state.last) and state.last
    if not lang then
        local prefix = key .. "."
        for _, name in ipairs(utils.readdir(cache, "files") or {}) do
            local found = name:sub(1, #prefix) == prefix and name:sub(#prefix + 1):match("^(.+)%.done$")
            if found and is_saved(key, found) then lang = found; break end
        end
    end
    display(key, lang or nil, true)
    osd("Loaded saved subtitles: " .. (lang and (lang .. " + original") or "Original"), 2)
end)

mp.add_hook("on_unload", 50, function()
    job, live, stores = nil, nil, {}
end)

mp.register_event("shutdown", clean_cache)
clean_cache()

-- yt-dlp breaks whenever YouTube changes something, so keep it fresh
if o.ytdl_auto_update then
    mp.add_timeout(60, function()
        local stamp = utils.join_path(conf_dir, "lingua_subs_ytdl_checked.txt")
        local f = io.open(stamp, "r")
        local last = f and tonumber(f:read("*l") or "") or 0
        if f then f:close() end
        if os.time() - last < 7 * 86400 then return end
        mp.command_native_async({ name = "subprocess", args = { ytdl(), "-U" }, playback_only = false,
            capture_stdout = true, capture_stderr = true }, function()
            local w = io.open(stamp, "w")
            if w then w:write(tostring(os.time())); w:close() end
        end)
    end)
end
