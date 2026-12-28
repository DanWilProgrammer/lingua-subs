-- How the subtitles look: defaults, themes, accessibility modes and
-- the ASS writer.

local M = {}

-- Every key here can be set in lingua_subs.conf or in a theme file.
M.defaults = {
    font = "sans-serif",
    font_size = 56,
    bold = false,
    italic = false,
    letter_spacing = 0,
    text_scale = 1.0,

    position = "bottom",            -- bottom | top
    margin_v = 45,
    margin_h = 40,

    outline = 2,
    shadow = 1,
    outline_color = "#000000",
    background = false,             -- solid box behind the text
    background_color = "#000000",
    background_opacity = 70,        -- percent

    text_color = "#FFFFFF",
    color_speakers = true,
    speaker_colors = "#FFFFFF,#FFE67F,#7FD2FF,#B4FFB4",
    speaker_names = true,
    label_unknown_speakers = false, -- "Speaker 2:" when no name is known
    name_scale = 80,                -- percent of the text size

    layout = "translation-top",     -- translation-top | original-top | translation-only
    second_font_size = 40,
    second_color = "#C8C8C8",
    romanize = true,                -- pinyin, romaji or Latin letters under lines in other scripts
    roman_font_size = 34,

    auto_shrink = true,             -- long lines get a smaller font instead of a third row
    chars_per_line = 64,
    min_font_size = 36,
    min_duration = 0,               -- seconds a line stays up at least, if the gap allows

    -- the box used for answering a line and for "Check my setup"
    panel_font = "",                -- empty = the subtitle font
    panel_size = 30,
    panel_width = 62,               -- percent of the screen
    panel_position = "center",      -- center | top | bottom
    panel_color = "#1B1D2A",
    panel_opacity = 92,             -- percent
    panel_text_color = "#FFFFFF",
    panel_accent_color = "#7FD2FF",
    panel_corners = 18,
    panel_dim = 65,                 -- percent opacity of secondary text in the box
    panel_italics = true,           -- translations in the box in italics
}

-- Accessibility modes sit on top of whatever theme is active and can
-- be combined.
M.modes = {
    colorblind = {
        title = "Colour-blind friendly",
        hint = "colours everyone can tell apart, names always shown",
        set = {
            color_speakers = true,
            speaker_colors = "#FFFFFF,#F0E442,#56B4E9,#E69F00,#CC79A7,#009E73",
            speaker_names = true,
            label_unknown_speakers = true,
        },
    },
    dyslexia = {
        title = "Dyslexia friendly",
        hint = "open letter shapes, wider spacing, shorter lines",
        set = {
            bold = false, italic = false, letter_spacing = 2, shadow = 0,
            background = true, background_opacity = 75,
            chars_per_line = 44, min_font_size = 44, second_font_size = 44,
            panel_font = "", panel_opacity = 97, panel_italics = false,
        },
    },
    high_contrast = {
        title = "High contrast",
        hint = "bright text on a solid black box",
        set = {
            bold = true, background = true, background_color = "#000000", background_opacity = 100,
            text_color = "#FFFFFF", speaker_colors = "#FFFFFF,#FFFF00,#00FFFF,#00FF00",
            second_color = "#FFFFFF",
            panel_color = "#000000", panel_opacity = 100, panel_text_color = "#FFFFFF", panel_accent_color = "#FFFF00",
            panel_dim = 100,
        },
    },
    large_text = {
        title = "Large text",
        hint = "everything 35% bigger",
        set = {},
    },
    reading_time = {
        title = "Extra reading time",
        hint = "short lines and messages stay on screen longer",
        set = { min_duration = 2 },
    },
}
M.mode_order = { "colorblind", "dyslexia", "high_contrast", "large_text", "reading_time" }

local function coerce(key, value)
    local kind = type(M.defaults[key])
    if kind == "number" then return tonumber(value) end
    if kind == "boolean" then
        if value == true or value == "yes" or value == "true" then return true end
        if value == false or value == "no" or value == "false" then return false end
        return nil
    end
    return tostring(value)
end

-- theme files are plain "key=value" lines; unknown keys are ignored so
-- a shared theme can never touch anything but the look
function M.read_theme(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local theme = {}
    for line in file:lines() do
        local key, value = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if key and M.defaults[key] ~= nil then
            local v = coerce(key, value)
            if v ~= nil then theme[key] = v end
        end
    end
    file:close()
    return theme
end

function M.write_theme(path, look)
    local file = io.open(path, "w")
    if not file then return false end
    local keys = {}
    for key in pairs(M.defaults) do keys[#keys + 1] = key end
    table.sort(keys)
    file:write("# lingua-subs theme\n")
    for _, key in ipairs(keys) do
        local v = look[key]
        if type(v) == "boolean" then v = v and "yes" or "no" end
        file:write(key, "=", tostring(v), "\n")
    end
    file:close()
    return true
end

-- base settings <- theme <- choices made in the menu <- accessibility modes
function M.resolve(base, theme, overrides, modes, dyslexia_font)
    local look = {}
    for key, default in pairs(M.defaults) do
        look[key] = base[key]
        if look[key] == nil then look[key] = default end
    end
    for _, layer in ipairs({ theme or {}, overrides or {} }) do
        for key, value in pairs(layer) do
            if M.defaults[key] ~= nil then
                local v = coerce(key, value)
                if v ~= nil then look[key] = v end
            end
        end
    end
    for _, name in ipairs(M.mode_order) do
        if modes and modes[name] then
            for key, value in pairs(M.modes[name].set) do look[key] = value end
            if name == "dyslexia" and dyslexia_font ~= "" then look.font = dyslexia_font end
            if name == "large_text" then look.text_scale = look.text_scale * 1.35 end
        end
    end
    return look
end

-- "#RRGGBB" -> ASS "BBGGRR"
local function bgr(hex)
    local r, g, b = tostring(hex):match("^#?(%x%x)(%x%x)(%x%x)$")
    if not r then return "FFFFFF" end
    return (b .. g .. r):upper()
end
M.bgr = bgr

local function ass_time(t)
    local cs = math.floor(t * 100 + 0.5)
    return string.format("%d:%02d:%02d.%02d", math.floor(cs / 360000), math.floor(cs / 6000) % 60,
        math.floor(cs / 100) % 60, cs % 100)
end

-- Text from the AI or a transcript must never act as formatting:
-- braces start style tags and a backslash starts \N-style escapes.
local function clean(text)
    return (text:gsub("[\r\n]+", " "):gsub("{", "("):gsub("}", ")"):gsub("\\", "/"))
end
M.escape = clean

local function char_count(text)
    local _, n = text:gsub("[^\128-\191]", "")
    return n
end

-- cues: { t0, t1, speaker, main, second, main_latin, second_latin } in time order
-- names: SPEAKER_xx -> display name
function M.render(cues, names, look)
    local scale = look.text_scale
    local function px(n) return math.max(1, math.floor(n * scale + 0.5)) end

    local palette = {}
    for hex in look.speaker_colors:gmatch("#?%x%x%x%x%x%x") do palette[#palette + 1] = bgr(hex) end
    if #palette == 0 then palette[1] = bgr(look.text_color) end

    -- Two labels with the same name are one person, so they share the
    -- lower number and with it the colour.
    local function person(label)
        local n = tonumber(label:match("%d+$")) or 0
        local name = names[label]
        if name then
            for other, other_name in pairs(names) do
                local m = tonumber(other:match("%d+$"))
                if m and m < n and other_name:lower() == name:lower() then n = m end
            end
        end
        return n
    end

    local function fitted(text, base, extra)
        local size = px(base)
        if not look.auto_shrink then return size end
        local n = char_count(text) + (extra or 0)
        -- a smaller font fits more characters on a row
        local room = look.chars_per_line * look.font_size / base
        if n <= room then return size end
        local floor_size = px(look.min_font_size * base / look.font_size)
        return math.max(floor_size, math.floor(size * room / n))
    end

    local boxed = look.background
    local alpha = string.format("%02X", math.floor((100 - look.background_opacity) * 255 / 100 + 0.5))
    local out = {
        "[Script Info]", "Title: lingua-subs", "ScriptType: v4.00+", "WrapStyle: 0",
        "ScaledBorderAndShadow: yes", "PlayResX: 1920", "PlayResY: 1080", "",
        "[V4+ Styles]",
        "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, "
            .. "Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, "
            .. "MarginL, MarginR, MarginV, Encoding",
        string.format("Style: Default,%s,%d,&H00%s,&H00FFFFFF,&H%s%s,&H80000000,%d,%d,0,0,100,100,%s,0,%d,%s,%s,%d,%d,%d,%d,1",
            (look.font:gsub("[,\r\n{}\\]", "")), px(look.font_size), bgr(look.text_color),
            boxed and alpha or "00", bgr(boxed and look.background_color or look.outline_color),
            look.bold and -1 or 0, look.italic and -1 or 0, tostring(look.letter_spacing),
            boxed and 3 or 1, tostring(boxed and px(6) or look.outline * scale), tostring(boxed and 0 or look.shadow),
            look.position == "top" and 8 or 2, px(look.margin_h), px(look.margin_h), px(look.margin_v)),
        "",
        "[Events]",
        "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text",
    }

    for i, cue in ipairs(cues) do
        local stop = cue.t1
        if look.min_duration > 0 then
            local limit = cues[i + 1] and cues[i + 1].t0 or math.huge
            stop = math.max(stop, math.min(cue.t0 + look.min_duration, limit))
        end

        local color, tag = "", ""
        if cue.speaker then
            local n = person(cue.speaker)
            if look.color_speakers then color = "\\c&H" .. palette[n % #palette + 1] .. "&" end
            if look.speaker_names then
                local name = names[cue.speaker] or (look.label_unknown_speakers and ("Speaker " .. (n + 1)))
                if name then
                    tag = string.format("{\\b1\\fscx%d\\fscy%d}%s:{\\b%d\\fscx100\\fscy100} ",
                        look.name_scale, look.name_scale, clean(name), look.bold and 1 or 0)
                end
            end
        end

        local main, second = clean(cue.main), cue.second and clean(cue.second)
        if second and look.layout == "translation-only" then second = nil end
        local tag_len = tag ~= "" and char_count(tag:gsub("{[^}]*}", "")) or 0
        local function big(text) return string.format("{\\fs%d%s}%s%s", fitted(text, look.font_size, tag_len), color, tag, text) end
        local function small(text)
            return string.format("{\\r\\fs%d\\c&H%s&}%s", fitted(text, look.second_font_size), bgr(look.second_color), text)
        end

        -- the Latin letters go right under the line they belong to
        local function under(latin)
            if not look.romanize or not latin or latin == "" then return "" end
            latin = clean(latin)
            return string.format("\\N{\\r\\fs%d\\c&H%s&}%s", fitted(latin, look.roman_font_size), bgr(look.second_color), latin)
        end
        local main_latin, second_latin = under(cue.main_latin), second and under(cue.second_latin) or ""

        local text
        if not second then
            text = big(main) .. main_latin
        elseif look.layout == "original-top" then
            text = big(second) .. second_latin .. "\\N" .. small(main) .. main_latin
        else
            text = big(main) .. main_latin .. "\\N" .. small(second) .. second_latin
        end
        out[#out + 1] = string.format("Dialogue: 0,%s,%s,Default,,0,0,0,,%s", ass_time(cue.t0), ass_time(stop), text)
    end
    return table.concat(out, "\n") .. "\n"
end

return M
