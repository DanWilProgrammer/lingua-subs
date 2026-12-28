--[[
    Tools for the video that is open: jump to any line, hide the
    translation to test yourself, keep or export the subtitles, or
    delete them.
]]

local mp = require "mp"
local utils = require "mp.utils"
local S = require "lib.shared"
local P = S.platform
local o = S.o
local actions = S.actions

local function clock(t)
    t = math.floor(t)
    if t >= 3600 then return string.format("%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) end
    return string.format("%d:%02d", t / 60, t % 60)
end

-- the whole transcript as a searchable list, opened at the current line
actions.transcript = function()
    local key = S.have_transcript()
    if not key then return end
    local cues = S.build_cues(key, S.shown_language(key))
    local pos = mp.get_property_number("time-pos") or 0
    local items, here = {}, 1
    for i, c in ipairs(cues or {}) do
        if c.t0 <= pos + 0.05 then here = i end
        -- both languages in the title, so either can be searched
        items[i] = { title = c.second and (c.second .. "  |  " .. c.main) or c.main, hint = clock(c.t0), action = { "seek", tostring(c.t0) } }
    end
    S.present({ type = "lingua-subs-transcript", title = "Jump to a line - type to search", items = items, selected_index = here })
end

actions.seek = function(t)
    mp.commandv("seek", t, "absolute+exact")
end

function S.hide_translation()
    S.hidden = not S.hidden
    S.refresh()
    S.open_menu(true)
    S.say(S.hidden and ("Translation hidden. " .. S.key(o.key_hide_translation) .. " shows it again.") or "Translation shown", 3)
end
actions["hide-translation"] = S.hide_translation

-- pinyin, romaji and Latin letters under lines in other scripts
function S.toggle_latin()
    local on = not S.look().romanize
    S.state.overrides.romanize = on and "yes" or "no"
    S.restyle()
    S.say(on and "Latin letters on: pinyin, romaji and the like under lines in other scripts" or "Latin letters off", 3)
end
actions["latin-letters"] = S.toggle_latin

actions.keep = function()
    local key = S.have_transcript()
    if not key then return end
    local pin = S.file(key, "keep")
    if P.exists(pin) then
        os.remove(pin)
        S.say("These subtitles are deleted again after " .. o.keep_days .. " days unused", 4)
    else
        local f = io.open(pin, "w")
        if f then f:close() end
        S.say("These subtitles are kept until you delete them", 4)
    end
    S.open_menu(true)
end

local function export_dir()
    if o.export_dir ~= "" then return P.expand(o.export_dir) end
    return utils.join_path(P.documents(), "lingua-subs")
end

-- a file name every system accepts, at most 80 bytes, cut between characters
local function safe_name(text)
    text = text:gsub('[<>:"/\\|%?%*%c]', ""):gsub("%s+", " "):gsub("^[%s%.]+", ""):gsub("[%s%.]+$", "")
    local out = ""
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if #out + #ch > 80 then break end
        out = out .. ch
    end
    return out ~= "" and out or "subtitles"
end

-- an .srt any player can show, and an .ass that looks exactly like the screen
actions["export-subs"] = function()
    local key = S.have_transcript()
    if not key then return end
    local lang = S.shown_language(key)
    local cues = S.build_cues(key, lang)
    local dir = export_dir()
    P.make_dir(dir)
    local base = utils.join_path(dir, safe_name(mp.get_property("media-title") or key) .. "." .. (lang or "original"))
    local names = S.read_pairs(S.file(key, "speakers.txt"))
    local f = io.open(base .. ".srt", "w")
    if not cues or not f then S.say("Could not write to " .. dir, 6); return end
    for i, c in ipairs(cues) do
        local who = c.speaker and names[c.speaker] and (names[c.speaker] .. ": ") or ""
        local main = c.main .. (c.main_latin and ("\n" .. c.main_latin) or "")
        local second = c.second and ("\n" .. c.second .. (c.second_latin and ("\n" .. c.second_latin) or "")) or ""
        f:write(i, "\n", c.start, " --> ", c.stop, "\n", who, main, second, "\n\n")
    end
    f:close()

    -- always with the translation, whatever is on screen right now
    local styled = S.render(key, lang, false)
    if S.hidden then S.render(key, lang) end
    local src = styled and io.open(styled, "rb")
    local dst = src and io.open(base .. ".ass", "wb")
    if src and dst then dst:write(src:read("*a")) end
    if src then src:close() end
    if dst then dst:close() end
    S.say("Saved to " .. dir .. ":\n" .. select(2, utils.split_path(base)) .. ".srt and .ass", 6)
end

actions["delete-video"] = function()
    local key = S.video_key()
    if not key then return end
    if S.running == key then S.say("Still transcribing - wait until it is done", 4); return end
    if S.job and S.job.key == key then S.job = nil end
    for _, t in ipairs(mp.get_property_native("track-list") or {}) do
        local _, name = utils.split_path(t["external-filename"] or "")
        if t.type == "sub" and S.owner(name) == key then mp.commandv("sub-remove", t.id) end
    end
    for _, path in ipairs(S.files_of(key)) do os.remove(path) end
    S.stores = {}
    S.say("Deleted this video's transcript, translations and speaker names", 4)
end
