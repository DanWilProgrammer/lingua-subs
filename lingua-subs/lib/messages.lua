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

-- uosc draws its title bar in the same corner: in full screen and in
-- windows without a border, unless uosc.conf says otherwise
local uosc_top_bar

local function title_bar_showing()
    if not (S.has_uosc and S.has_uosc()) then return false end
    if not uosc_top_bar then
        uosc_top_bar = "no-border"
        local f = io.open(mp.command_native({ "expand-path", "~~/script-opts/uosc.conf" }) or "", "r")
        if f then
            for line in f:lines() do
                uosc_top_bar = line:match("^%s*top_bar%s*=%s*([%w-]+)") or uosc_top_bar
            end
            f:close()
        end
    end
    if uosc_top_bar == "never" then return false end
    if uosc_top_bar == "always" then return true end
    return mp.get_property("fullscreen") == "yes" or mp.get_property("border") == "no"
        or mp.get_property("title-bar") == "no"
end

-- alignment and position in a 720-pixel-high canvas, like mpv's own OSD
local function place()
    local w, h = mp.get_osd_size()
    local width = (w and h and h > 0) and 720 * w / h or 1280
    local mx = mp.get_property_number("osd-margin-x", 25)
    local my = mp.get_property_number("osd-margin-y", 22)
    local where = S.message_position()
    if where == "top-right" then return 9, width - mx, my end
    if where == "below-title-bar" or where == "auto" and title_bar_showing() then return 7, mx, math.max(my, 86) end
    return 7, mx, my
end

function S.quiet()
    if S.state.quiet ~= nil then return S.state.quiet end
    return o.messages == "important"
end

-- A key the way it is printed on the keyboard: "Alt+G", and "Option+G"
-- on a Mac, where mpv's Alt is the Option key.
local KEY_NAMES = { LEFT = "Left", RIGHT = "Right", UP = "Up", DOWN = "Down", ESC = "Esc", ENTER = "Enter",
    SPACE = "Space", BS = "Backspace", DEL = "Delete", TAB = "Tab", PGUP = "Page Up", PGDWN = "Page Down" }

function S.key(k)
    k = tostring(k or "")
    local mods, last = k:match("^(.-%+)(%+)$")
    if not mods then mods, last = k:match("^(.*%+)([^+]+)$") end
    if not mods then mods, last = "", k end
    if #last == 1 then last = last:upper() else last = KEY_NAMES[last] or last end
    local mac = S.platform and S.platform.macos
    mods = mods:gsub("Alt", mac and "Option" or "Alt"):gsub("Meta", mac and "Cmd" or "Win")
    return mods .. last
end

-- When something happens, counted from now, so it means the same on any
-- clock and in any time zone: "in 45 minutes", "in about 3 hours".
function S.from_now(at)
    local s = at - os.time()
    if s < 90 then return "in a minute" end
    local minutes = math.floor(s / 60 + 0.5)
    if minutes < 55 then return "in " .. minutes .. " minutes" end
    local hours = math.floor(s / 3600 + 0.5)
    if hours <= 1 then return "in about an hour" end
    if hours < 20 then return "in about " .. hours .. " hours" end
    return "in about a day"
end

-- long enough to read: a second and a half, plus about 200 words a
-- minute, and half as long again with extra reading time on
local function reading_time(text, seconds)
    local words = select(2, tostring(text):gsub("%S+", ""))
    local need = 1.5 + words * 0.3
    if S.state and S.state.modes and S.state.modes.reading_time then need = need * 1.5 end
    return math.max(seconds or 4, need)
end

-- kind "progress" is news nobody asked for, which quiet mode hides.
-- Anything else answers a key press or reports a problem and always shows.
function S.say(text, seconds, kind)
    if kind == "progress" and S.quiet() then return end
    seconds = reading_time(text, seconds)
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
    S.say(S.state.quiet and "Progress messages off. Problems still show." or "Progress messages on", 3)
end

---------------------------------------------------------------------
-- tips: one at a time, each once
---------------------------------------------------------------------

-- Features are easier to find when they turn up at the moment they are
-- useful than in a manual. Each tip shows once, a few seconds after what
-- prompted it, and tips=no (or Help > Tips) turns them off.
local K = S.key
local TIPS = {
    translated = function(o) return "Tip: " .. K(o.key_hide_translation) .. " hides the translation, so you can test yourself" end,
    answer = function(o) return "Tip: " .. K(o.key_answer) .. " pauses so you can answer what was just said, by typing or speaking" end,
    lookup = function(o) return "Tip: " .. K(o.key_lookup) .. " looks up a word on screen and can make a flashcard of it" end,
    names = function(o) return "Tip: " .. K(o.key_names) .. " shows or hides names. A wrong one? " .. K(o.key_menu) .. " > Speakers" end,
    card = function(o) return "Tip: flashcards can have sound. " .. K(o.key_menu) .. " > Settings > Word lookup & flashcards" end,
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
