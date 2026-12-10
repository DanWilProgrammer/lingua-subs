--[[
    Messages on screen.

    They are drawn exactly where mpv draws its own, unless the settings
    say otherwise. Quiet mode hides the progress news ("Translating:
    40%") and keeps problems and answers to key presses.
]]

local mp = require "mp"
local S = require "lib.shared"
local o = S.o

local banner = mp.create_osd_overlay("ass-events")
local timer = nil
local scale, bold = 1, false

function S.message_position()
    return S.state.message_position or o.message_position
end

-- alignment and position in a 720-pixel-high canvas, like mpv's own OSD
local function place()
    local w, h = mp.get_osd_size()
    local width = (w and h and h > 0) and 720 * w / h or 1280
    local mx = mp.get_property_number("osd-margin-x", 25)
    local my = mp.get_property_number("osd-margin-y", 22)
    local where = S.message_position()
    if where == "top-right" then return 9, width - mx, my end
    if where == "below-title-bar" then return 7, mx, 86 end
    return 7, mx, my
end

function S.quiet()
    if S.state.quiet ~= nil then return S.state.quiet end
    return o.messages == "important"
end

-- kind "progress" is news nobody asked for, which quiet mode hides.
-- Anything else answers a key press or reports a problem and always shows.
function S.say(text, seconds, kind)
    if kind == "progress" and S.quiet() then return end
    local align, x, y = place()
    local safe = tostring(text):gsub("\\", "/"):gsub("{", "("):gsub("}", ")"):gsub("\n", "\\N")
    banner.res_x, banner.res_y = 0, 720
    banner.data = string.format("{\\an%d\\pos(%d,%d)\\fs%d\\bord%s\\b%d\\shad1\\3c&H000000&}%s",
        align, x, y, math.floor(o.message_size * scale + 0.5), bold and "4" or "2", bold and 1 or 0, safe)
    banner:update()
    if timer then timer:kill() end
    timer = mp.add_timeout(seconds or 4, function()
        banner.data = ""
        banner:update()
    end)
end

-- messages follow the large text and high contrast modes too
function S.style_messages(look)
    scale, bold = look.text_scale, S.state.modes.high_contrast and true or false
end

function S.toggle_messages()
    S.state.quiet = not S.quiet()
    S.save_state()
    S.say(S.state.quiet and "Progress messages off - only problems are shown" or "Progress messages on", 3)
end

---------------------------------------------------------------------
-- tips: one at a time, each once
---------------------------------------------------------------------

-- Features are easier to find when they turn up at the moment they are
-- useful than in a manual. Each tip shows once, a few seconds after what
-- prompted it, and tips=no (or Help > Tips) turns them off.
local TIPS = {
    translated = function(o) return "Tip: " .. o.key_hide_translation .. " hides the translation, so you can test yourself" end,
    answer = function(o) return "Tip: " .. o.key_answer .. " pauses so you can answer what was just said - typed or spoken" end,
    lookup = function(o) return "Tip: " .. o.key_lookup .. " looks up a word on screen and can make a flashcard of it" end,
    names = function(o) return "Tip: " .. o.key_names .. " shows or hides names. A wrong one? " .. o.key_menu .. " > Speakers" end,
    card = function(o) return "Tip: flashcards can have sound - " .. o.key_menu .. " > Settings > Word lookup & flashcards" end,
}

function S.tip(id, delay)
    local text = TIPS[id]
    if not text or not S.choice("tips") then return end
    S.state.tips_seen = S.state.tips_seen or {}
    if S.state.tips_seen[id] then return end
    S.state.tips_seen[id] = true
    S.save_state()
    mp.add_timeout(delay or 6, function() S.say(text(S.o), 7) end)
end
