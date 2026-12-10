--[[
    Themes and the look in use.

    The look is built in layers: lingua_subs.conf, then the theme, then
    what was picked in the menu, then the accessibility modes on top.
]]

local utils = require "mp.utils"
local style = require "lib.style"
local S = require "lib.shared"
local P = S.platform
local o = S.o

function S.theme_path(name)
    for _, dir in ipairs({ S.paths.user_themes, S.paths.builtin_themes }) do
        local path = utils.join_path(dir, name .. ".conf")
        if P.exists(path) then return path end
    end
end

function S.theme_names()
    local seen, names = {}, {}
    for _, dir in ipairs({ S.paths.user_themes, S.paths.builtin_themes }) do
        for _, file in ipairs(utils.readdir(dir, "files") or {}) do
            local name = file:match("^(.+)%.conf$")
            if name and not seen[name] then seen[name] = true; names[#names + 1] = name end
        end
    end
    table.sort(names)
    return names
end

function S.active_theme()
    if S.state.theme ~= nil then return S.state.theme end
    return o.theme
end

local function theme()
    local name = S.active_theme()
    local path = name ~= "" and S.theme_path(name)
    return path and style.read_theme(path) or nil
end

function S.look()
    return style.resolve(o, theme(), S.state.overrides, S.state.modes, o.dyslexia_font)
end

-- the speaker colours as the user chose them, before an accessibility
-- mode swaps in its own
function S.own_palette()
    local list = {}
    for hex in style.resolve(o, theme(), S.state.overrides, {}, "").speaker_colors:gmatch("#?%x%x%x%x%x%x") do
        list[#list + 1] = (hex:sub(1, 1) == "#" and hex or ("#" .. hex)):upper()
    end
    if #list == 0 then list[1] = "#FFFFFF" end
    return list
end

-- after any change to the look: remember it and redraw
function S.restyle()
    S.style_messages(S.look())
    S.save_state()
    S.refresh()
    if S.panel_redraw then S.panel_redraw() end
    S.open_menu(true)
end

function S.save_look_as_theme()
    P.make_dir(S.paths.user_themes)
    local path = utils.join_path(S.paths.user_themes, "my-look-" .. os.date("%Y%m%d-%H%M%S") .. ".conf")
    if style.write_theme(path, S.look()) then
        S.say("Saved as " .. path .. "\nShare that file: it holds the look and nothing else.", 8)
    else
        S.say("Could not write " .. path)
    end
end
