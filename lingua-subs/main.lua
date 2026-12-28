--[[
    lingua-subs: AI subtitles for mpv, made for language learners.

    Transcribes any video, translates it with the AI service you choose
    and shows both languages together, with a colour and a name for
    every speaker.

    This file only loads the parts and connects them to mpv: keys,
    events and clean-up. The work happens in lib/, one file per job.
    .github/CONTRIBUTING.md has a map.

    Started as a fork of mpv-sub-fastwhisper by dyphire. MIT licence.
]]

local mp = require "mp"
local utils = require "mp.utils"

package.path = mp.get_script_directory() .. "/?.lua;" .. package.path
math.randomseed(os.time())

local S = require "lib.shared"
-- first, so an error anywhere later is caught instead of stopping everything
require "lib.guard"

-- the core: without these nothing works
require "lib.settings"
require "lib.platform"
require "lib.storage"
require "lib.messages"
require "lib.looks"
require "lib.subtitles"
require "lib.translation"
require "lib.speakers"
require "lib.transcription"

-- features: one that fails to load only switches off itself
S.load "lib.panel"
S.load "lib.study"
S.load "lib.video"
S.load "lib.answer"
S.load "lib.doctor"
S.load "lib.menu"
S.load "lib.update"

local o, P, actions = S.o, S.platform, S.actions

require("lib.api").setup({
    providers_path = utils.join_path(S.paths.conf, "lingua_subs_providers.conf"),
    exhausted_path = utils.join_path(S.paths.conf, "lingua_subs_quota.txt"),
    usage_path = utils.join_path(S.paths.conf, "lingua_subs_usage.txt"),
    retired_path = S.paths.retired,
    tmp_dir = S.paths.tmp,
    temperature = o.api_temperature,
    local_only = o.local_only,
    daily_limit = o.max_requests_per_day,
    platform = P.name,
    notify = function(text, seconds) S.say(text, seconds, "progress") end,
    when = S.from_now,
})

S.style_messages(S.look())

-- uosc menus and other scripts reach every action this way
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

bind(o.key_menu, "menu", function() S.open_menu() end)
bind(o.key_names, "names", function() S.toggle_names() end)
bind(o.key_redo_names, "redo-names", function() S.redo_names() end)
bind(o.key_status, "status", actions.status)
bind(o.key_lookup, "lookup", actions["lookup-open"])
bind(o.key_hide_translation, "hide-translation", function() S.hide_translation() end)
bind(o.key_latin, "latin-letters", function() S.toggle_latin() end)
bind(o.key_messages, "messages", function() S.toggle_messages() end)
bind(o.key_answer, "answer", function() S.answer_open() end)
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
        S.say("Pause after each subtitle: " .. S.check(on), 2)
    end)
    bind(o.key_replay_line, "replay-line", function()
        local from = mp.get_property_number("sub-start")
        if not from then S.say("No subtitle on screen", 1); return end
        mp.commandv("seek", tostring(from), "absolute+exact")
        mp.set_property_bool("pause", false)
        paused_here = false
    end)
end

---------------------------------------------------------------------
-- opening and closing videos
---------------------------------------------------------------------

-- bring back saved subtitles when a video is opened again
mp.register_event("file-loaded", function()
    S.target, S.speakers_wanted = nil, nil
    if not S.state.welcomed then
        S.state.welcomed = true
        S.save_state()
        S.say("lingua-subs is ready: press " .. S.key(o.key_menu) .. " for subtitles and translations", 6)
    end
    local key = S.video_key()
    if key then S.adopt_old_files(key) end
    if not o.auto_load or not key or not P.exists(S.file(key, "srt")) then return end
    local lang = S.state.last and S.is_saved(key, S.state.last) and S.state.last
    if not lang then
        for _, name in ipairs(utils.readdir(S.paths.cache, "files") or {}) do
            local found = S.owner(name) == key and name:sub(#key + 2):match("^(.+)%.done$")
            if found and S.is_saved(key, found) then lang = found; break end
        end
    end
    S.display(key, lang or nil, true)
    S.say("Loaded saved subtitles: " .. (lang and (lang .. " + original") or "Original"), 2, "progress")
end)

mp.add_hook("on_unload", 50, function()
    S.job, S.stores = nil, {}
    if S.panel_open and S.panel_open() then S.panel_close() end
    S.forget_audio()
end)

mp.register_event("shutdown", function()
    S.platform.release_window()
    S.forget_audio()
    S.clean_cache()
end)
S.clean_cache()

-- the first start after an update checks quietly that everything still works
mp.add_timeout(15, function() if S.check_after_update then S.check_after_update() end end)

-- yt-dlp breaks whenever YouTube changes something, so keep it fresh
if o.ytdl_auto_update then
    mp.add_timeout(60, function()
        local stamp = utils.join_path(S.paths.conf, "lingua_subs_ytdl_checked.txt")
        local f = io.open(stamp, "r")
        local last = f and tonumber(f:read("*l") or "") or 0
        if f then f:close() end
        if os.time() - last < 7 * 86400 then return end
        S.update_ytdl(function()
            local w = io.open(stamp, "w")
            if w then w:write(tostring(os.time())); w:close() end
        end)
    end)
end
