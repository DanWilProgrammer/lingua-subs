--[[
    A box on screen for things that need more room than a message:
    answering what someone in the video said, the feedback on that
    answer, and the setup check.

    S.panel(view) shows a box, or redraws the one that is open. A view:

        title    the heading
        rows     { { "text", "kind" }, ... } where kind is one of
                 text, quote, label, good, bad, dim, gap - or a score:
                 { "Grammar", "score", 7 } draws a bar out of 10,
                 { "Close", "button", key = "c", run = fn } a button, and
                 { "this menu", "key", key = "Alt+g" } a key in a list
        input    { placeholder = "..." } when the box takes typed text
        footer   the keys, shown small at the bottom
        keys     { ["Ctrl+r"] = fn, ... } extra keys while it is open;
                 ENTER and ESC can be given here too
        closed   runs when the box goes away

    The look comes from the panel_* settings (so themes and the
    accessibility modes change it too). While a box is open it owns the
    keys it needs, and gives them back to mpv when it closes.
]]

local mp = require "mp"
local style = require "lib.style"
local S = require "lib.shared"
local P = S.platform

local overlay = mp.create_osd_overlay("ass-events")
overlay.name = "panel"          -- only for the tests' benefit; mpv ignores it
overlay.z = 20                  -- above the messages
local view = nil
local typed, cursor = {}, 0     -- typed characters, and how many sit before the cursor
local bound = {}

---------------------------------------------------------------------
-- typed text, one entry per character so the cursor moves by letters
---------------------------------------------------------------------

local function characters(text)
    local list = {}
    for ch in tostring(text or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do list[#list + 1] = ch end
    return list
end

function S.panel_text() return table.concat(typed) end

function S.panel_set_text(text)
    typed = characters(text)
    cursor = #typed
    if view then S.panel(view) end
end

local function insert(text)
    for _, ch in ipairs(characters(text)) do
        if ch:byte() >= 32 then
            table.insert(typed, cursor + 1, ch)
            cursor = cursor + 1
        end
    end
end

---------------------------------------------------------------------
-- drawing
---------------------------------------------------------------------

local function alpha(opacity)
    return string.format("%02X", math.floor(255 * (1 - math.max(0, math.min(100, opacity)) / 100) + 0.5))
end

local function rounded(w, h, r)
    r = math.max(0, math.min(r, w / 2, h / 2))
    return string.format("m %d 0 l %d 0 b %d 0 %d 0 %d %d l %d %d b %d %d %d %d %d %d l %d %d b %d %d %d %d %d %d "
        .. "l 0 %d b 0 %d 0 %d %d 0",
        r, w - r, w, w, w, r, w, h - r, w, h, w, h, w - r, h, r, h, 0, h, 0, h, 0, h - r, r, 0, 0, r)
end

-- rough width of a line, in characters: wide scripts count double
local function width_of(text)
    local n = 0
    for _, ch in ipairs(characters(text)) do n = n + (#ch >= 3 and 2 or 1) end
    return n
end

-- split text into rows that fit `limit` characters
local function wrap(text, limit)
    local rows, row = {}, ""
    for word in tostring(text):gmatch("%S+") do
        local try = row == "" and word or (row .. " " .. word)
        if width_of(try) <= limit or row == "" then
            row = try
        else
            rows[#rows + 1] = row
            row = word
        end
        -- a single word longer than the row
        while width_of(row) > limit do
            local chars = characters(row)
            rows[#rows + 1] = table.concat(chars, "", 1, limit)
            row = table.concat(chars, "", limit + 1)
        end
    end
    if row ~= "" or #rows == 0 then rows[#rows + 1] = row end
    return rows
end

local function score_colour(value)
    if value >= 8 then return "#7BD88F" end
    if value >= 5 then return "#F2C14E" end
    return "#F07167"
end

local buttons = {}             -- where the buttons were drawn, for mouse clicks

local function draw()
    buttons = {}
    if not view then overlay:remove(); return end
    local look = S.look()
    local w, h = mp.get_osd_size()
    if not w or w <= 0 or not h or h <= 0 then w, h = 1280, 720 end
    overlay.res_x, overlay.res_y = w, h

    local k = h / 720
    local wanted = math.floor(look.panel_size * look.text_scale * k + 0.5)
    local font = (look.panel_font ~= "" and look.panel_font or look.font):gsub("[,{}\\]", "")
    local bw = math.floor(w * math.max(30, math.min(96, look.panel_width)) / 100)
    local size, pad, inner, per_row
    local function measure(s)
        size, pad = s, math.floor(s * 1.1)
        inner = bw - 2 * pad
        -- average letter width: wide fonts such as OpenDyslexic need more room
        local em = font:lower():find("dyslexic") and 0.62 or 0.49
        per_row = math.max(10, math.floor(inner / (s * (em + 0.02 * look.letter_spacing))))
    end
    measure(wanted)
    local text_c, accent = style.bgr(look.panel_text_color), style.bgr(look.panel_accent_color)
    -- secondary text is quieter, except in high contrast where everything stays bright
    local quiet = string.format("%02X", math.floor(255 * (1 - math.max(30, math.min(100, look.panel_dim)) / 100) + 0.5))
    local italics = look.panel_italics
    local esc = style.escape
    local line_h = function(s) return math.floor(s * 1.32) end

    -- lay out every row first, to know how tall the box is; when it would
    -- not fit on the screen, lay it out again with smaller text
    local lines, rules, pills, bars, field, bh, y
    local function layout()
        lines, rules, pills, bars, field, y = {}, {}, {}, {}, nil, pad
        local function add(text, opts)
            opts = opts or {}
            local scale = opts.scale or 1
            local s = math.floor(size * scale + 0.5)
            local rows = wrap(text, math.floor((per_row - (opts.indent or 0)) / scale))
            for _, row in ipairs(rows) do
                lines[#lines + 1] = { y = y, text = row, size = s, colour = opts.colour or text_c, bold = opts.bold,
                    italic = opts.italic and italics, alpha = opts.quiet and quiet or "00", x = opts.x or 0,
                    spacing = opts.spacing }
                y = y + line_h(s)
            end
        end

        if view.title then add(view.title, { bold = true, colour = accent, scale = 1.1 }); y = y + math.floor(size * 0.3) end
        for _, row in ipairs(view.rows or {}) do
            local text, kind = row[1] or "", row[2] or "text"
            if kind == "gap" then
                y = y + math.floor(size * 0.45)
            elseif kind == "rule" then
                y = y + math.floor(size * 0.35)
                rules[#rules + 1] = y
                y = y + math.floor(size * 0.55)
            elseif kind == "score" then
                local value = math.max(0, math.min(10, tonumber(row[3]) or 0))
                bars[#bars + 1] = { y = y, value = value, label = text }
                y = y + line_h(size)
            elseif kind == "button" or kind == "key" then
                -- a button to click, or ("key") just a key and what it does
                local plain = kind == "key"
                local bh = math.floor(size * (plain and 1.3 or 1.55))
                pills[#pills + 1] = { y = y, h = bh, key = S.key(row.key or ""), text = text, run = row.run, plain = plain }
                y = y + bh + math.floor(size * (plain and 0.12 or 0.3))
            elseif kind == "big" then add(text, { bold = true, scale = 1.6 })
            elseif kind == "heading" then add(text, { italic = true, bold = not italics, colour = accent, scale = 0.85 })
            elseif kind == "quote" then add(text, { italic = true, scale = 0.92 })
            elseif kind == "label" then add(text, { bold = true, colour = accent })
            elseif kind == "strong" then add(text, { bold = true, scale = 1.1 })
            elseif kind == "good" then add(text, { colour = style.bgr("#7BD88F") })
            elseif kind == "bad" then add(text, { colour = style.bgr("#F07167") })
            elseif kind == "dim" then add(text, { scale = 0.88, quiet = true, italic = row.italic })
            else add(text) end
        end

        if view.input then
            y = y + math.floor(size * 0.3)
            local before = table.concat(typed, "", 1, cursor)
            local after = table.concat(typed, "", cursor + 1)
            local rows = wrap(before .. "\1" .. after, per_row - 2)
            field = { y = y, rows = rows, height = #rows * line_h(size) + math.floor(size * 0.6) }
            y = y + field.height
        end
        if view.footer then
            y = y + math.floor(size * 0.5)
            add(view.footer, { scale = 0.75, quiet = true })
        end
        bh = y + pad - math.floor(size * 0.3)
    end
    layout()
    for _ = 1, 3 do
        if bh <= h * 0.94 or size <= 12 then break end
        measure(math.max(12, math.floor(size * h * 0.92 / bh)))
        layout()
    end

    local x0 = math.floor((w - bw) / 2)
    local y0 = look.panel_position == "top" and math.floor(h * 0.07)
        or look.panel_position == "bottom" and math.floor(h - bh - h * 0.1)
        or math.floor((h - bh) / 2)
    y0 = math.max(0, y0)

    local out = {}
    local function event(text) out[#out + 1] = text end
    local base = "{\\an7\\bord0\\shad0\\blur0"
    local function shape(x, yy, colour, alpha_hex, path)
        event(string.format("%s\\pos(%d,%d)\\1c&H%s&\\1a&H%s&\\p1}%s{\\p0}", base, x, yy, colour, alpha_hex, path))
    end
    shape(x0, y0, style.bgr(look.panel_color), alpha(look.panel_opacity), rounded(bw, bh, math.floor(look.panel_corners * k)))

    for _, ry in ipairs(rules) do
        shape(x0 + pad, y0 + ry, text_c, "B0", rounded(inner, math.max(1, math.floor(k * 1.5)), 0))
    end

    for _, l in ipairs(lines) do
        event(string.format("%s\\pos(%d,%d)\\fn%s\\fs%d\\fsp%s\\1c&H%s&\\1a&H%s&%s%s}%s", base, x0 + pad + l.x, y0 + l.y,
            font, l.size, tostring(l.spacing or look.letter_spacing), l.colour, l.alpha, l.bold and "\\b1" or "",
            l.italic and "\\i1" or "", esc(l.text)))
    end

    local function badge_width(b)
        local badge_h = math.floor(b.h * 0.8)
        return math.max(badge_h, math.floor(size * (#b.key > 1 and 0.5 or 0.62) * #b.key + size * 0.6))
    end
    -- in a list of keys, what they do starts in one column
    local widest = 0
    for _, b in ipairs(pills) do if b.plain then widest = math.max(widest, badge_width(b)) end end
    for _, b in ipairs(pills) do
        local py = y0 + b.y
        if not b.plain then shape(x0 + pad, py, accent, "C8", rounded(inner, b.h, math.floor(b.h / 2))) end
        local badge_h = math.floor(b.h * 0.8)
        local badge_w = badge_width(b)
        local by = py + math.floor((b.h - badge_h) / 2)
        local bx = x0 + pad + math.floor(b.h * 0.12)
        shape(bx, by, accent, "00", rounded(badge_w, badge_h, math.floor(badge_h / 2)))
        -- both texts are centred on the row's middle line: the first
        -- alignment tag in an event is the one that counts
        local mid = py + math.floor(b.h / 2)
        event(string.format("%s\\pos(%d,%d)\\fn%s\\fs%d\\1c&H%s&\\b1}%s", base:gsub("an7", "an5"), bx + math.floor(badge_w / 2),
            mid, font, math.floor(size * (#b.key > 1 and 0.8 or 1)), style.bgr(look.panel_color), esc(b.key)))
        event(string.format("%s\\pos(%d,%d)\\fn%s\\fs%d\\fsp%s\\1c&H%s&}%s", base:gsub("an7", "an4"),
            bx + (b.plain and widest or badge_w) + math.floor(size * 0.5), mid,
            font, size, tostring(look.letter_spacing), text_c, esc(b.text)))
        if b.run then buttons[#buttons + 1] = { x0 = x0 + pad, y0 = py, x1 = x0 + pad + inner, y1 = py + b.h, run = b.run } end
    end

    local longest = 0
    for _, b in ipairs(bars) do longest = math.max(longest, width_of(b.label)) end
    for _, b in ipairs(bars) do
        local label_w = math.floor(size * (0.56 + 0.025 * look.letter_spacing) * longest + size * 0.8)
        local bar_w = math.max(40, inner - label_w - math.floor(size * 2.2))
        local bar_h = math.floor(size * 0.45)
        local by = y0 + b.y + math.floor((size - bar_h) / 2) + math.floor(size * 0.1)
        local bx = x0 + pad + label_w
        event(string.format("%s\\pos(%d,%d)\\fn%s\\fs%d\\1c&H%s&}%s", base, x0 + pad, y0 + b.y, font, size, text_c, esc(b.label)))
        shape(bx, by, text_c, "A0", rounded(bar_w, bar_h, bar_h / 2))
        if b.value > 0 then
            shape(bx, by, style.bgr(score_colour(b.value)), "00", rounded(math.max(bar_h, math.floor(bar_w * b.value / 10)), bar_h, bar_h / 2))
        end
        -- the number too, so colour is never the only clue
        event(string.format("%s\\pos(%d,%d)\\fn%s\\fs%d\\1c&H%s&\\b1}%d", base, bx + bar_w + math.floor(size * 0.5), y0 + b.y,
            font, size, text_c, b.value))
    end

    if field then
        local fy = y0 + field.y
        shape(x0 + pad - math.floor(size * 0.3), fy, text_c, "D8",
            rounded(inner + math.floor(size * 0.6), field.height, math.floor(size * 0.4)))
        local empty = #typed == 0
        for i, row in ipairs(field.rows) do
            local ty = fy + math.floor(size * 0.3) + (i - 1) * line_h(size)
            local text
            if empty and view.input.placeholder then
                text = "{\\1c&H" .. accent .. "&}|{\\1c&H" .. text_c .. "&\\1a&H70&}" .. esc(view.input.placeholder)
            else
                text = esc(row):gsub("\1", "{\\1c&H" .. accent .. "&\\b1}|{\\b0\\1c&H" .. text_c .. "&}")
            end
            event(string.format("%s\\pos(%d,%d)\\fn%s\\fs%d\\1c&H%s&}%s", base, x0 + pad, ty, font, size, text_c, text))
        end
    end

    overlay.data = table.concat(out, "\n")
    overlay:update()
end

---------------------------------------------------------------------
-- keys while a box is open
---------------------------------------------------------------------

local function unbind()
    for _, name in ipairs(bound) do mp.remove_key_binding(name) end
    bound = {}
end

local function bind(key, fn, flags)
    local name = "lingua-panel-" .. (#bound + 1)
    mp.add_forced_key_binding(key, name, fn, flags)
    bound[#bound + 1] = name
end

local function edit(fn)
    return function()
        fn()
        draw()
    end
end

local function bind_keys()
    unbind()
    local keys = view.keys or {}
    bind("ESC", function()
        if keys.ESC then keys.ESC() else S.panel_close() end
    end)
    for _, enter in ipairs({ "ENTER", "KP_ENTER" }) do
        bind(enter, function()
            if keys.ENTER then keys.ENTER(S.panel_text()) else S.panel_close() end
        end)
    end
    for key, fn in pairs(keys) do
        if key ~= "ESC" and key ~= "ENTER" then bind(key, function() fn(S.panel_text()) end) end
    end
    local has_buttons = false
    for _, row in ipairs(view.rows or {}) do
        if row[2] == "button" and row.run then
            has_buttons = true
            if row.key and not keys[row.key] then
                bind(row.key, row.run)
                if row.key:upper() ~= row.key then bind(row.key:upper(), row.run) end
            end
        end
    end
    if has_buttons then
        bind("MBTN_LEFT", function()
            local pos = mp.get_property_native("mouse-pos") or {}
            for _, b in ipairs(buttons) do
                if pos.x and pos.x >= b.x0 and pos.x <= b.x1 and pos.y >= b.y0 and pos.y <= b.y1 then return b.run() end
            end
        end)
    end
    if not view.input then return end

    bind("any_unicode", function(info)
        if info.event == "up" then return end
        local text = info.key_text
        -- older mpv versions only pass the key's name
        if not text and info.key_name and #characters(info.key_name) == 1 then text = info.key_name end
        if text and text ~= "" then insert(text); draw() end
    end, { repeatable = true, complex = true })
    bind("SPACE", edit(function() insert(" ") end), { repeatable = true })
    bind("BS", edit(function()
        if cursor > 0 then table.remove(typed, cursor); cursor = cursor - 1 end
    end), { repeatable = true })
    bind("DEL", edit(function()
        if cursor < #typed then table.remove(typed, cursor + 1) end
    end), { repeatable = true })
    bind("Ctrl+BS", edit(function()
        while cursor > 0 and typed[cursor] == " " do table.remove(typed, cursor); cursor = cursor - 1 end
        while cursor > 0 and typed[cursor] ~= " " do table.remove(typed, cursor); cursor = cursor - 1 end
    end), { repeatable = true })
    bind("LEFT", edit(function() cursor = math.max(0, cursor - 1) end), { repeatable = true })
    bind("RIGHT", edit(function() cursor = math.min(#typed, cursor + 1) end), { repeatable = true })
    bind("HOME", edit(function() cursor = 0 end))
    bind("END", edit(function() cursor = #typed end))
    bind("Ctrl+v", function()
        P.read_clipboard(function(text)
            if text and view and view.input then insert(text:gsub("[\r\n]+", " ")); draw() end
        end)
    end)
end

---------------------------------------------------------------------
-- opening and closing
---------------------------------------------------------------------

function S.panel(new_view)
    local fresh = view ~= new_view
    if not view and new_view.input then typed, cursor = {}, 0 end
    view = new_view
    if fresh then bind_keys() end
    P.hold_window("box", true)
    draw()
end

function S.panel_close()
    local was = view
    view = nil
    unbind()
    overlay:remove()
    P.hold_window("box", false)
    if was and was.closed then was.closed() end
end

function S.panel_open() return view ~= nil end

-- where the buttons are on screen, for clicks (and for tests)
function S.panel_buttons() return buttons end

-- redraw when the window changes size or the look changes
mp.observe_property("osd-dimensions", "native", function() if view then draw() end end)
S.panel_redraw = function() if view then draw() end end
