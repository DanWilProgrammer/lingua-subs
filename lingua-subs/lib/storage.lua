--[[
    Where everything is kept.

    The cache folder holds one set of files per video, all named after
    the video's key: the YouTube id for YouTube, otherwise the file name
    with a short code from its size, so two "Episode 1.mkv" from different
    series never share subtitles.

        <key>.srt               the transcript, with speaker labels
        <key>.live.srt          lines so far, while Whisper is still working
        <key>.<Language>.tr     translations, one line per subtitle
        <key>.<Language>.done   the translation is complete
        <key>.<Language>.ass    the subtitles as drawn, rebuilt at will
        <key>.speakers.txt      names given to the speaker labels
        <key>.fixes.txt         lines moved to another speaker by hand
        <key>.about.txt         title, channel and description
        <key>.language.txt      the spoken language Whisper heard
        <key>.keep              keep this video past the clean-up

    Next to it, cards/ holds pictures and sound for flashcards that wait
    for Anki. Remembered choices go to script-opts/lingua_subs_state.json.
]]

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local json = require "lib.json"
local S = require "lib.shared"
local P = S.platform
S.languages = require "lib.languages"
local o = S.o

local conf = P.expand("~~/script-opts")
local cache = o.cache_dir ~= "" and P.expand(o.cache_dir)
    or utils.join_path(P.cache_base(), P.windows and "mpv-lingua-subs" or "lingua-subs")

S.paths = {
    conf = conf,
    cache = cache,
    audio = utils.join_path(cache, "audio"),
    tmp = utils.join_path(cache, "tmp"),
    marker = utils.join_path(cache, ".lingua-subs-cache"),
    state = utils.join_path(conf, "lingua_subs_state.json"),
    people = utils.join_path(conf, "lingua_subs_people.json"),
    user_themes = utils.join_path(conf, "lingua-subs-themes"),
    anki_queue = utils.join_path(conf, "lingua_subs_anki_queue.json"),
    retired = utils.join_path(conf, "lingua_subs_retired.txt"),
    cards = utils.join_path(cache, "cards"),
    builtin_themes = utils.join_path(mp.get_script_directory(), "themes"),
}
local paths = S.paths

-- The marker says the folder is ours, so old files in it may be deleted.
-- A folder that already existed is never cleaned by age.
if P.make_dir(cache) then
    local f = io.open(paths.marker, "w")
    if f then f:close() end
end
P.make_dir(paths.audio)
P.make_dir(paths.tmp)
-- if a subfolder could not be made, work in the cache folder itself
if not P.exists(paths.audio) then paths.audio = cache end
if not P.exists(paths.tmp) then paths.tmp = cache end

function S.read_json(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local value = utils.parse_json(f:read("*a") or "")
    f:close()
    return value
end

function S.write_json(path, value)
    local text = json.encode(value)
    local f = io.open(path, "w")
    if not f then return false end
    f:write(text)
    f:close()
    return true
end

---------------------------------------------------------------------
-- remembered choices: language, theme, accessibility, menu tweaks
---------------------------------------------------------------------

S.state = { recent = {}, modes = {}, overrides = {} }
do
    local saved = S.read_json(paths.state)
    if type(saved) == "table" then
        for key, value in pairs(saved) do S.state[key] = value end
        for _, key in ipairs({ "recent", "modes", "overrides" }) do
            if type(S.state[key]) ~= "table" then S.state[key] = {} end
        end
    end
end

function S.save_state()
    S.write_json(paths.state, S.state)
end

-- a yes/no choice: what was picked in the menu, else the settings file
function S.choice(name, setting)
    if S.state[name] ~= nil then return S.state[name] end
    return o[setting or name]
end

function S.ancient_on() return S.choice("ancient", "ancient_languages") end

-- days saved subtitles stay after their last use; 0 = until deleted
function S.keep_days()
    return tonumber(S.choice("keep_days")) or 5
end

function S.describe_days(days)
    if days <= 0 then return "until you delete them" end
    if days == 1 then return "1 day" end
    if days % 30 == 0 then return days / 30 == 1 and "1 month" or (days / 30 .. " months") end
    if days % 7 == 0 then return days / 7 == 1 and "1 week" or (days / 7 .. " weeks") end
    return days .. " days"
end

---------------------------------------------------------------------
-- which video, which files
---------------------------------------------------------------------

function S.is_url(path)
    return path:find("^%a[%w.+-]-://") ~= nil
end

local function hash(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
    return string.format("%08x", h)
end

-- the name every cached file of the current video starts with, and
-- whether it is a stream
local known = { path = nil, key = nil }
function S.video_key()
    local path = mp.get_property("path")
    if not path or path == "" then return nil end
    if S.is_url(path) then
        local id = path:match("[?&]v=([%w_%-]+)") or path:match("youtu%.be/([%w_%-]+)") or path:match("/shorts/([%w_%-]+)")
        return id or ("stream-" .. hash(path)), true
    end
    if known.path ~= path then
        local info = utils.file_info(P.absolute(path))
        known.path = path
        known.key = (mp.get_property("filename/no-ext") or "video") .. "-" .. hash(tostring(info and info.size or 0))
    end
    return known.key, false
end

function S.file(key, ext)
    return utils.join_path(cache, key .. "." .. ext)
end

-- Which video a cache file belongs to, going by the endings listed at the
-- top. Keys may have dots in them, so this never guesses from the front.
function S.owner(name)
    return name:match("^(.+)%.live%.srt$") or name:match("^(.+)%.srt$") or name:match("^(.+)%.keep$")
        or name:match("^(.+)%.[^.]+%.txt$") or name:match("^(.+)%.[^.]+%.tr$")
        or name:match("^(.+)%.[^.]+%.done$") or name:match("^(.+)%.[^.]+%.ass$") or name:match("^(.+)%.[^.]+%.rom$")
end

-- Until 1.0 a file's key was only its name. Subtitles saved that way go
-- to the first video of that name that is opened, as they did before.
function S.adopt_old_files(key)
    local old = mp.get_property("filename/no-ext")
    if not old or old == key or S.is_url(mp.get_property("path") or "") then return end
    if P.exists(S.file(key, "srt")) or not P.exists(S.file(old, "srt")) then return end
    for _, name in ipairs(utils.readdir(cache, "files") or {}) do
        if S.owner(name) == old then
            os.rename(utils.join_path(cache, name), utils.join_path(cache, key .. name:sub(#old + 1)))
        end
    end
    msg.info("Saved subtitles of " .. old .. " now belong to " .. key)
end

-- while Whisper runs there are only the live lines, without speakers
function S.transcript(key)
    local final = S.file(key, "srt")
    if P.exists(final) then return final end
    if S.running == key then return S.file(key, "live.srt") end
    return final
end

function S.have_transcript()
    local key = S.video_key()
    if key and P.exists(S.file(key, "srt")) then return key end
    S.say("No subtitles for this video yet. Pick a language in the menu first.", 4)
end

-- every cached file of a video
function S.files_of(key)
    local list = {}
    for _, name in ipairs(utils.readdir(cache, "files") or {}) do
        if S.owner(name) == key then list[#list + 1] = utils.join_path(cache, name) end
    end
    return list
end

-- "key = value" files: speaker names, manual fixes
function S.read_pairs(path)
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

function S.write_pairs(path, map)
    local keys = {}
    for k in pairs(map) do keys[#keys + 1] = k end
    table.sort(keys)
    local f = io.open(path, "w")
    if not f then return end
    for _, k in ipairs(keys) do f:write(k, " = ", map[k], "\n") end
    f:close()
end

---------------------------------------------------------------------
-- translations on disk: one tab-separated line per subtitle
--   id <tab> translation <tab> original with fixed punctuation
---------------------------------------------------------------------

S.stores = {}

function S.store(key, lang)
    local name = key .. "\n" .. lang
    if S.stores[name] then return S.stores[name] end
    local map = {}
    local f = io.open(S.file(key, lang .. ".tr"), "r")
    if f then
        for line in f:lines() do
            local id, text, fixed = line:match("^([^\t]+)\t([^\t]*)\t?(.*)$")
            if id then map[id] = { text = text, fixed = fixed ~= "" and fixed or nil } end
        end
        f:close()
    end
    S.stores[name] = map
    return map
end

-- Lines in Latin letters that the AI wrote (pinyin, romaji...), one file
-- per track: "original" for the transcript, else a translation's language.
function S.roman_store(key, track)
    local name = key .. "\n" .. track .. "\nrom"
    if S.stores[name] then return S.stores[name] end
    local map = {}
    local f = io.open(S.file(key, track .. ".rom"), "r")
    if f then
        for line in f:lines() do
            local id, text = line:match("^([^\t]+)\t(.+)$")
            if id then map[id] = text end
        end
        f:close()
    end
    S.stores[name] = map
    return map
end

function S.save_roman(key, track, found)
    local map = S.roman_store(key, track)
    local f = io.open(S.file(key, track .. ".rom"), "a")
    for id, text in pairs(found) do
        text = text:gsub("[\t\r\n]+", " ")
        map[id] = text
        if f then f:write(id, "\t", text, "\n") end
    end
    if f then f:close() end
end

-- the language spoken in the video, as Whisper reported it
function S.spoken_language(key)
    local f = io.open(S.file(key, "language.txt"), "r")
    local name = f and f:read("*l")
    if f then f:close() end
    if name and name ~= "" then return name end
    return o.language ~= "" and S.languages.name(o.language) or nil
end

function S.set_spoken_language(key, text)
    local name = S.languages.name(text)
    if not name or S.spoken_language(key) == name then return end
    local f = io.open(S.file(key, "language.txt"), "w")
    if f then f:write(name, "\n"); f:close() end
end

-- The language being learned: the translation, unless that is your own
-- language - then it is the one spoken in the video. Word lookup,
-- flashcards and answering all follow this.
function S.learning_language(key)
    local target = S.shown_language(key)
    if target and target:lower() ~= o.native_language:lower() then return target, "translation" end
    return S.spoken_language(key) or "the language of the video", "original"
end

function S.is_saved(key, lang)
    return P.exists(S.file(key, lang .. ".done")) and P.exists(S.file(key, lang .. ".tr"))
end

---------------------------------------------------------------------
-- what the video is: title, channel, description
---------------------------------------------------------------------

function S.save_about(key, info)
    local f = io.open(S.file(key, "about.txt"), "w")
    if not f then return end
    local function line(text) return (tostring(text or ""):gsub("[\r\n]+", " ")) end
    f:write("title: ", line(info.title), "\n", "channel: ", line(info.channel), "\n\n", tostring(info.description or ""):sub(1, 4000))
    f:close()
end

function S.about(key)
    local f = io.open(S.file(key, "about.txt"), "r")
    if not f then return nil end
    local text = f:read("*a") or ""
    f:close()
    return {
        title = text:match("^title: ([^\n]*)") or "",
        channel = text:match("\nchannel: ([^\n]*)") or "",
        description = text:match("\n\n(.*)$") or "",
    }
end

---------------------------------------------------------------------
-- clean-up
---------------------------------------------------------------------

-- never worth keeping: request bodies, downloaded audio, half downloads
local TEMPORARY = { json = true, webm = true, m4a = true, opus = true, mp3 = true, wav = true, part = true, ytdl = true, jpg = true }

-- A video's files go together, keep_days after it was last watched: the
-- subtitles on screen are written again every time it is opened, so the
-- newest file of a video says when that was.
function S.clean_cache()
    for _, dir in ipairs({ paths.audio, paths.tmp }) do
        if dir ~= cache then
            for _, name in ipairs(utils.readdir(dir, "files") or {}) do os.remove(utils.join_path(dir, name)) end
        end
    end
    for _, name in ipairs(utils.readdir(cache, "files") or {}) do
        if name:match("^request%-%d+%.%w+$") then os.remove(utils.join_path(cache, name)) end
    end
    if not P.exists(paths.marker) then return end

    local names = utils.readdir(cache, "files") or {}
    local last_used, kept = {}, {}
    for _, name in ipairs(names) do
        local key = S.owner(name)
        if key then
            if name:match("%.keep$") then kept[key] = true end
            local info = utils.file_info(utils.join_path(cache, name))
            if info and info.mtime then last_used[key] = math.max(last_used[key] or 0, info.mtime) end
        end
    end
    local days = S.keep_days()
    for _, name in ipairs(names) do
        local key = S.owner(name)
        local ext = (name:match("%.(%w+)$") or ""):lower()
        local old = key and days > 0 and not kept[key] and last_used[key] and os.time() - last_used[key] > days * 86400
        if name:match("%.live%.srt$") or old or TEMPORARY[ext] then
            os.remove(utils.join_path(cache, name))
        end
    end
end

-- what the cache holds, for the menu: videos, files, bytes
function S.cache_summary()
    local videos, files, bytes = {}, 0, 0
    for _, name in ipairs(utils.readdir(cache, "files") or {}) do
        if name:match("%.srt$") and not name:match("%.live%.srt$") then videos[#videos + 1] = S.owner(name) end
        local info = utils.file_info(utils.join_path(cache, name))
        files, bytes = files + 1, bytes + (info and info.size or 0)
    end
    return { videos = #videos, files = files, bytes = bytes }
end

-- "1 video", "3 videos"
function S.count(n, word)
    return n .. " " .. word .. (n == 1 and "" or "s")
end

function S.describe_size(bytes)
    if bytes >= 1048576 then return string.format("%.1f MB", bytes / 1048576) end
    return math.max(1, math.floor(bytes / 1024 + 0.5)) .. " KB"
end

-- everything except videos you chose to keep and the one that is open
function S.clear_cache()
    local skip, removed = {}, 0
    for _, name in ipairs(utils.readdir(cache, "files") or {}) do
        local key = name:match("^(.+)%.keep$")
        if key then skip[key] = true end
    end
    local open = S.video_key()
    if open then skip[open] = true end
    for _, name in ipairs(utils.readdir(cache, "files") or {}) do
        local key = S.owner(name)
        local keep = name:sub(1, 1) == "." or (key and skip[key])
        if not keep and os.remove(utils.join_path(cache, name)) then removed = removed + 1 end
    end
    return removed
end
