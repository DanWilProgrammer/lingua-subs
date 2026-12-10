--[[
    Turning a transcript and its translation into a subtitle track.

    Every change (a new translation, a name, a colour, a theme) simply
    draws the track again from the files: nothing on screen is kept
    anywhere else.
]]

local mp = require "mp"
local utils = require "mp.utils"
local srt = require "lib.srt"
local style = require "lib.style"
local S = require "lib.shared"

S.hidden = false    -- "test yourself": show only the original

local function letters(text)
    return (text:lower():gsub("[^%w\128-\255]", ""))
end

-- same sentence, give or take punctuation and capitals
function S.same_words(a, b)
    local x, y = letters(a), letters(b)
    return x == y or (math.abs(#x - #y) <= math.max(3, #y * 0.15) and x:sub(1, 6) == y:sub(1, 6))
end

-- the lines of a video, each with its translation when there is one
function S.build_cues(key, lang, hide)
    local list = srt.parse(S.transcript(key))
    if not list or #list == 0 then return nil end
    local fixes = S.read_pairs(S.file(key, "fixes.txt"))
    local map = lang and S.store(key, lang)
    local cues = {}
    for _, c in ipairs(list) do
        local cue = { t0 = c.t0, t1 = c.t1, start = c.start, stop = c.stop, speaker = fixes[c.id] or c.speaker, main = c.text }
        local t = map and map[c.id]
        if t and t.text ~= "" and not S.same_words(t.text, c.text) then
            cue.main = t.text
            cue.second = t.fixed and S.same_words(t.fixed, c.text) and t.fixed or c.text
        end
        if hide and cue.second then cue.main, cue.second = cue.second, nil end
        cues[#cues + 1] = cue
    end
    return cues
end

-- write the .ass file for a video and language; returns its path
function S.render(key, lang, hide)
    if hide == nil then hide = S.hidden end
    local cues = S.build_cues(key, lang, hide)
    if not cues then return nil end
    local path = S.file(key, (lang or "original") .. ".ass")
    local f = io.open(path, "w")
    if not f then return nil end
    f:write(style.render(cues, S.read_pairs(S.file(key, "speakers.txt")), S.look()))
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

-- draw one track again. sub-reload would be simpler but drops the title.
function S.display(key, lang, select)
    local path = S.render(key, lang)
    if not path then return end
    local old = track_of(path)
    if old then mp.commandv("sub-remove", old.id) end
    local choose = select or (old and old.selected)
    mp.commandv("sub-add", path, choose and "select" or "auto", lang and (lang .. " + original") or "Original")
end

-- draw every loaded track of this video again, e.g. after a style change
function S.refresh(key)
    key = key or S.video_key()
    if not key then return end
    local prefix = key .. "."
    for _, t in ipairs(mp.get_property_native("track-list") or {}) do
        local _, name = utils.split_path(t["external-filename"] or "")
        if t.type == "sub" and name:sub(1, #prefix) == prefix and name:match("%.ass$") then
            local lang = name:sub(#prefix + 1, -5)
            S.display(key, lang ~= "original" and lang or nil)
        end
    end
end

-- language of the subtitle track on screen, nil for the original
function S.shown_language(key)
    local prefix = key .. "."
    for _, t in ipairs(mp.get_property_native("track-list") or {}) do
        local _, name = utils.split_path(t["external-filename"] or "")
        if t.type == "sub" and t.selected and name:sub(1, #prefix) == prefix and name:match("%.ass$") then
            local lang = name:sub(#prefix + 1, -5)
            return lang ~= "original" and lang or nil
        end
    end
end
