--[[
    The menu (Alt+G) and everything that changes settings from it.

    Menus are plain tables: { title, hint, action = { name, args... },
    items = { ... } }. present() shows them with uosc when it is
    installed, and with mpv's own list (mpv 0.38 and newer) otherwise.
]]

local mp = require "mp"
local utils = require "mp.utils"
local json = require "lib.json"
local style = require "lib.style"
local api = require "lib.api"
local languages = require "lib.languages"
local S = require "lib.shared"
local P = S.platform
local o = S.o
local actions = S.actions

local input_ok, input = pcall(require, "mp.input")
S.input_ok = input_ok and type(input) == "table" and input.select ~= nil

function S.item(title, hint, action, ...)
    return { title = title, hint = hint, action = action and { action, ... } }
end
local item = S.item

local function check(on) return on and "on" or "off" end
S.check = check

---------------------------------------------------------------------
-- showing a menu
---------------------------------------------------------------------

local function has_uosc()
    return P.exists(P.expand("~~/scripts/uosc")) or P.exists(P.expand("~~/scripts/uosc.lua"))
end
S.has_uosc = has_uosc

-- our tables -> what uosc expects. uosc finds submenus by id and breaks
-- when two share one, so each id is the path to it ("settings/look"):
-- the same submenu can then sit in two places, like Accessibility does.
local function for_uosc(node, parent)
    local id = node.id and ((parent and (parent .. "/") or "") .. node.id) or nil
    local out = { title = node.title, hint = node.hint, id = id, keep_open = node.keep_open, type = node.type,
        selected_index = node.selected_index, icon = node.icon, separator = node.separator, muted = node.muted,
        selectable = node.selectable, bold = node.bold }
    if node.action then
        out.value = { "script-message-to", mp.get_script_name(), "lingua-subs" }
        for _, a in ipairs(node.action) do out.value[#out.value + 1] = a end
    end
    if node.items then
        out.items = {}
        for i, child in ipairs(node.items) do out.items[i] = for_uosc(child, id or parent) end
    end
    return out
end

-- uosc says which menu is open here (any menu, its own too), and clears
-- it when the menu closes. See P.hold_window for why that matters.
-- "native", because as a string mpv hands over JSON: "null" when closed.
mp.observe_property("user-data/uosc/menu/type", "native", function(_, kind)
    P.hold_window("menu", type(kind) == "string" and kind ~= "")
end)

-- without uosc: mpv's built-in list
local function select_from(node)
    local titles = {}
    for i, child in ipairs(node.items) do titles[i] = child.title .. (child.hint and ("   (" .. child.hint .. ")") or "") end
    input.select({
        prompt = node.title .. ": ",
        items = titles,
        default_item = node.selected_index,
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

-- update = refresh a menu that is already open (uosc only)
function S.present(menu, update)
    if has_uosc() then
        mp.commandv("script-message-to", "uosc", update and "update-menu" or "open-menu", json.encode(for_uosc(menu)))
    elseif update then
        return
    elseif input_ok and input.select then
        select_from(menu)
    else
        S.say("The menu needs uosc, or mpv 0.38 or newer", 6)
    end
end

---------------------------------------------------------------------
-- the menus
---------------------------------------------------------------------

local function language_list()
    local seen, list = {}, {}
    local function add(name, hint)
        name = name:gsub("^%s+", ""):gsub("%s+$", "")
        if name ~= "" and not seen[name] then seen[name] = true; list[#list + 1] = item(name, hint, "start", name) end
    end
    for _, name in ipairs(S.state.recent) do add(name, "recent") end
    for name in o.favorite_languages:gmatch("[^,]+") do add(name, "favourite") end
    for name in o.extra_languages:gmatch("[^,]+") do add(name) end
    for _, name in ipairs(languages.living) do add(name) end
    if S.ancient_on() then
        for _, name in ipairs(languages.ancient) do add(name, "ancient - rougher translations") end
    end
    return list
end

local COLOURS = {
    { "White", "#FFFFFF" }, { "Yellow", "#FFE67F" }, { "Sky blue", "#7FD2FF" }, { "Mint", "#B4FFB4" },
    { "Pink", "#FFB3D9" }, { "Orange", "#FFB86B" }, { "Lavender", "#C9B3FF" }, { "Cyan", "#7FF5F5" },
    { "Lime", "#C8F56E" }, { "Coral", "#FF8F80" }, { "Gold", "#FFD24D" }, { "Peach", "#FFD1B3" },
    { "Light grey", "#D9D9D9" }, { "Red", "#FF6B6B" },
}

-- One entry per colour slot. Voices take slots in the order they were
-- detected, so each entry shows who has that slot in this video.
local function colour_menu(l)
    local palette = S.own_palette()
    local key = S.video_key()
    local names = key and S.read_pairs(S.file(key, "speakers.txt")) or {}
    local _, count = S.speaker_lines(key or "")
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
    if S.state.modes.colorblind or S.state.modes.high_contrast then
        menu.items[#menu.items + 1] = { title = "An accessibility mode is on and uses its own colours", hint = "your choices apply when it is off" }
    end
    for slot = 1, math.min(8, math.max(#palette, 4)) do
        local current = palette[(slot - 1) % #palette + 1]
        local label = current
        for _, c in ipairs(COLOURS) do if c[2] == current then label = c[1] end end
        local entry = { id = "colour-" .. slot, hint = label, items = {},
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

-- how long saved subtitles stay, and a way to clear them now
local function keep_menu()
    local days = S.keep_days()
    local c = S.cache_summary()
    local menu = { id = "keep", title = "Keep saved subtitles for", hint = S.describe_days(days), icon = "schedule", items = {} }
    for _, d in ipairs({ 1, 3, 5, 14, 30, 90, 0 }) do
        menu.items[#menu.items + 1] = { title = d == 0 and "Until I delete them" or S.describe_days(d),
            hint = d == days and "active" or nil, action = { "keep-days", tostring(d) }, keep_open = true }
    end
    menu.items[#menu.items + 1] = { id = "clear", title = "Delete saved subtitles now",
        hint = S.count(c.videos, "video") .. ", " .. S.describe_size(c.bytes), items = {
            item("Yes, delete them", "except videos you chose to keep and the one that is open", "clear-cache"),
        } }
    return menu
end

-- A list of choices shows the one in use as its hint, in the same words
-- as in the list ("Translation on top, original below", not "translation-top").
local function picked(menu)
    for _, it in ipairs(menu.items) do
        if it.hint and it.hint:find("^active") then menu.hint = it.title; break end
    end
    return menu
end

-- sound on flashcards
local function audio_menu()
    local mode = S.card_audio()
    local function choice(value, title, hint)
        return { title = title, hint = (mode == value and "active - " or "") .. hint, action = { "card-audio", value }, keep_open = true }
    end
    return picked({ id = "audio", title = "Sound on flashcards", items = {
        choice("off", "Off", "no sound"),
        choice("voice", "A computer voice", "Anki reads the word or sentence aloud"),
        choice("clip", "The line from the video", "the speaker's own voice, needs ffmpeg"),
    } })
end

-- Accessibility sits in the main menu as well as in Settings: whoever
-- needs it should find it in one step.
function S.access_menu()
    local access = { id = "access", title = "Accessibility", icon = "accessibility_new",
        hint = "colour blindness, dyslexia, contrast, size, reading time", items = {} }
    for _, name in ipairs(style.mode_order) do
        local m = style.modes[name]
        access.items[#access.items + 1] = { title = m.title, hint = check(S.state.modes[name]) .. " - " .. m.hint,
            action = { "mode", name }, keep_open = true }
    end
    return access
end

local function settings_menu()
    local l = S.look()
    local function choice(key, value, title)
        return { title = title, hint = l[key] == value and "active" or nil, action = { "set", key, tostring(value) }, keep_open = true }
    end

    local access = S.access_menu()

    local active = S.active_theme()
    local themes = { id = "theme", title = "Theme", hint = active ~= "" and active or "None", items = {
        { title = "None (settings from lingua_subs.conf)", action = { "theme", "" }, keep_open = true },
    } }
    for _, name in ipairs(S.theme_names()) do
        themes.items[#themes.items + 1] = { title = name, hint = name == active and "active" or nil, action = { "theme", name }, keep_open = true }
    end

    local where = S.message_position()
    local function spot(value, title)
        return { title = title, hint = where == value and "active" or nil, action = { "message-position", value }, keep_open = true }
    end
    local dest = S.card_destination()

    local look_menu = { id = "look", title = "Look", hint = "theme, layout, size, colours", icon = "palette", items = {
        themes,
        picked({ id = "layout", title = "Layout", items = {
            choice("layout", "translation-top", "Translation on top, original below"),
            choice("layout", "original-top", "Original on top, translation below"),
            choice("layout", "translation-only", "Translation only"),
        } }),
        picked({ id = "position", title = "Subtitle position", items = {
            choice("position", "bottom", "Bottom"), choice("position", "top", "Top"),
        } }),
        { id = "size", title = "Text size", hint = math.floor(l.text_scale * 100 + 0.5) .. "%", items = {
            { title = "Bigger", action = { "scale", "1.1" }, keep_open = true },
            { title = "Smaller", action = { "scale", "0.9" }, keep_open = true },
            { title = "Reset", action = { "scale", "0" }, keep_open = true },
        } },
        colour_menu(l),
        { title = "Latin letters under other scripts", hint = check(l.romanize) .. " - pinyin, romaji, Привет as Privet, " .. S.key(o.key_latin),
            action = { "latin-letters" }, keep_open = true },
        { title = "Background box", hint = check(l.background), action = { "set", "background", l.background and "no" or "yes" }, keep_open = true },
        picked({ id = "box", title = "Where the answer box sits", items = {
            choice("panel_position", "center", "Middle of the screen"),
            choice("panel_position", "top", "Top"),
            choice("panel_position", "bottom", "Bottom"),
        } }),
        item("Save this look as a theme", "to share or reuse", "save-theme"),
        item("Reset the look", "back to your settings file", "reset"),
    } }

    local study_menu = { id = "study", title = "Word lookup & flashcards", hint = S.lookup_on() and "lookup on" or "lookup off",
        icon = "school", items = {
        { title = "Word lookup", hint = check(S.lookup_on()) .. " - " .. S.key(o.key_lookup) .. " explains a word, with flashcards",
            action = { "toggle", "lookup" }, keep_open = true },
        { title = "Example sentences in word lookup", hint = check(S.examples_on()), action = { "toggle", "examples" }, keep_open = true },
        picked({ id = "cards", title = "Where flashcards go", items = {
            { title = "Anki", hint = dest == "anki" and "active - cards wait while Anki is closed" or nil,
                action = { "cards-to", "anki" }, keep_open = true },
            { title = "A file", hint = (dest == "file" and "active - " or "") .. "for Quizlet, Mochi, RemNote...",
                action = { "cards-to", "file" }, keep_open = true },
            { title = "Both", hint = dest == "both" and "active" or nil, action = { "cards-to", "both" }, keep_open = true },
        } }),
        audio_menu(),
        item("Choose the Anki deck", S.anki_deck(), "anki-decks"),
        { title = "A subdeck per video and language", hint = check(S.choice("anki_subdecks")) .. " - " .. S.anki_deck() .. " > video > English - Spanish",
            action = { "switch", "anki_subdecks" }, keep_open = true },
        item("Check the Anki connection", nil, "anki-check"),
        item("Show the cards file", nil, "cards-file"),
    } }

    return { id = "settings", title = "Settings", icon = "settings", items = {
        access,
        look_menu,
        study_menu,
        { id = "messages", title = "Messages", hint = S.quiet() and "only problems" or "all", icon = "chat", items = {
            { title = "Progress messages", hint = check(not S.quiet()) .. " - " .. S.key(o.key_messages),
                action = { "messages" }, keep_open = true },
            spot("auto", "Top left, moving down when the title bar shows"),
            spot("top-left", "Top left, where mpv shows its own"),
            spot("top-right", "Top right"),
            spot("below-title-bar", "Top left, always below the title bar"),
        } },
        keep_menu(),
        { title = "Ancient languages", hint = check(S.ancient_on()) .. " - Latin, Ancient Greek... rougher translations",
            icon = "history_edu", action = { "switch", "ancient", "ancient_languages" }, keep_open = true },
        { id = "updates", title = "Updates", icon = "update",
            hint = S.update_available and S.update_available() and (S.update_available() .. " is out") or ("version " .. S.VERSION), items = {
            S.update_available and S.update_available()
                and item("Update to " .. S.update_available(), "you have " .. S.VERSION .. "; restart mpv afterwards", "update")
                or item("Check for a new version", "asks GitHub once; you have " .. S.VERSION, "check-update"),
            { title = "Tell me when there's a new version", hint = check(S.choice("update_check")) .. " - asks GitHub once a day",
                action = { "switch", "update_check" }, keep_open = true },
        } },
    } }
end

local function speakers_menu()
    local key = S.video_key()
    local names = key and S.read_pairs(S.file(key, "speakers.txt")) or {}
    local _, count = S.speaker_lines(key or "")
    local labels = {}
    for label in pairs(count) do labels[#labels + 1] = label end
    table.sort(labels)

    local fix = { id = "fix", title = "The line on screen was said by...", items = {} }
    local rename = { id = "rename", title = "Rename a speaker", items = {} }
    for _, label in ipairs(labels) do
        local name = names[label] or label
        fix.items[#fix.items + 1] = item(name, count[label] .. " lines", "fix", label)
        rename.items[#rename.items + 1] = item(name, count[label] .. " lines", "rename", label)
    end
    local redo = { id = "redo", title = "Tell the voices apart again", hint = "redoes the subtitles and translations", items = {
        item("Work out how many by itself", nil, "retranscribe", "0"),
    } }
    for n = 1, 8 do redo.items[#redo.items + 1] = item(n .. (n == 1 and " speaker" or " speakers"), nil, "retranscribe", tostring(n)) end

    local menu = { id = "speakers", title = "Speakers", items = {
        item("Show / hide names", S.key(o.key_names), "names"),
        item("Ask the AI for names again", "1 request", "redo-names"),
        item("Let the AI review who said what", "1 request", "review"),
    } }
    if #labels > 0 then
        menu.items[#menu.items + 1] = fix
        menu.items[#menu.items + 1] = rename
    end
    menu.items[#menu.items + 1] = redo
    return menu
end

local function this_video_menu()
    local key = S.video_key()
    local kept = key and P.exists(S.file(key, "keep"))
    local menu = { id = "video", title = "This video", items = {
        item("Jump to a line", "searchable transcript", "transcript"),
        { title = "Hide the translation", hint = check(S.hidden) .. " - test yourself, " .. S.key(o.key_hide_translation),
            action = { "hide-translation" }, keep_open = true },
        { title = "Keep these subtitles", hint = kept and "kept until you delete them"
            or (S.keep_days() > 0 and ("otherwise deleted after " .. S.describe_days(S.keep_days()) .. " unused") or "kept until you delete them"),
            action = { "keep" }, keep_open = true },
        item("Save the subtitles as files", "for other players, or to read", "export-subs"),
        { id = "delete", title = "Delete this video's subtitles", hint = "transcript, translations and names", items = {
            item("Yes, delete them", nil, "delete-video"),
        } },
    } }
    if S.lookup_on() then table.insert(menu.items, 2, item("Look up a word in this line", S.key(o.key_lookup), "lookup-open")) end
    return menu
end

local function main_menu()
    local items = { item("Original language only", "no translation", "start", "none") }
    local langs = language_list()
    local quick = math.min(#langs, #S.state.recent)
    for i = 1, quick do items[#items + 1] = langs[i] end
    -- a short list first; every language follows below, and typing searches
    if #items > 0 then items[#items].separator = true end
    local answer = item("Answer what was just said", S.key(o.key_answer) .. " - type or speak, get marked", "answer")
    answer.icon = "record_voice_over"
    items[#items + 1] = answer
    local video = this_video_menu()
    video.icon = "movie"
    items[#items + 1] = video
    local people = speakers_menu()
    people.icon = "groups"
    items[#items + 1] = people
    items[#items + 1] = S.access_menu()
    items[#items + 1] = settings_menu()
    items[#items + 1] = { id = "help", title = "Help", icon = "help", separator = true, items = {
        item("Keys", "every shortcut", "keys"),
        item("Status", S.key(o.key_status) .. " - what is running, which models are free", "status"),
        item("Check my setup", "finds what is missing or broken", "doctor"),
        { title = "Tips while you watch", hint = check(S.choice("tips")) .. " - one at a time, each once",
            action = { "switch", "tips" }, keep_open = true },
    } }
    for i = quick + 1, #langs do items[#items + 1] = langs[i] end
    return { type = "lingua-subs", title = "Subtitles - type to search a language", items = items }
end

function S.open_menu(update)
    S.present(main_menu(), update)
end

---------------------------------------------------------------------
-- what the menu items do
---------------------------------------------------------------------

actions.start = function(lang) S.start(lang) end
actions.names = function() S.toggle_names() end
actions["redo-names"] = function() S.redo_names() end
actions.review = function() S.review_speakers() end
actions.fix = function(label) S.fix_speaker(label) end
actions.retranscribe = function(n) S.retranscribe(n) end
actions.messages = function() S.toggle_messages(); S.open_menu(true) end
actions["save-theme"] = function() S.save_look_as_theme() end

-- who is this? the people this channel is known for, or type a name
actions.rename = function(label)
    local key = S.have_transcript()
    if not key then return end
    local current = S.read_pairs(S.file(key, "speakers.txt"))[label] or label
    local items = {}
    for _, name in ipairs(S.name_suggestions(key)) do
        if name ~= current then items[#items + 1] = item(name, nil, "rename-to", label, name) end
    end
    if input_ok and input.get then items[#items + 1] = item("Type a name...", nil, "rename-type", label) end
    if #items == 0 then S.say("Typing a name needs mpv 0.38 or newer"); return end
    S.present({ type = "lingua-subs-rename", title = "Who is " .. current .. "?", items = items })
end

actions["rename-to"] = function(label, name) S.rename_speaker(label, name) end

actions["rename-type"] = function(label)
    input.get({ prompt = "Name: ", submit = function(name)
        input.terminate()
        S.rename_speaker(label, name)
    end })
end

actions["keep-days"] = function(days)
    S.state.keep_days = tonumber(days) or 5
    S.save_state()
    S.open_menu(true)
    S.say("Saved subtitles are kept " .. S.describe_days(S.state.keep_days) .. (S.state.keep_days > 0 and " after their last use" or ""), 3)
end

actions["clear-cache"] = function()
    local removed = S.clear_cache()
    S.say("Deleted " .. removed .. " saved file" .. (removed == 1 and "" or "s"), 3)
    S.open_menu(true)
end

-- a yes/no setting that the menu can flip and remember
actions.switch = function(name, setting)
    S.state[name] = not S.choice(name, setting)
    S.save_state()
    S.open_menu(true)
end

actions["message-position"] = function(where)
    S.state.message_position = where
    S.save_state()
    S.open_menu(true)
    S.say("Messages appear here now", 3)
end

actions.mode = function(name)
    S.state.modes[name] = not S.state.modes[name] or nil
    S.restyle()
    local text = style.modes[name].title .. ": " .. check(S.state.modes[name])
    -- the font may also be installed system-wide, so this is only a hint
    if name == "dyslexia" and S.state.modes[name] and o.dyslexia_font == "OpenDyslexic"
        and not P.exists(P.expand("~~/fonts/OpenDyslexic-Regular.otf")) then
        S.say(text .. "\nIf the letters look unchanged, run the installer again to add the OpenDyslexic font.", 6)
        return
    end
    S.say(text, 2)
end

actions.theme = function(name)
    S.state.theme = name
    S.state.overrides = {}
    S.restyle()
end

actions.update = function() S.update_now() end
actions["check-update"] = function() S.check_for_update(true) end

actions.set = function(key, value)
    S.state.overrides[key] = value
    S.restyle()
end

actions.scale = function(factor)
    factor = tonumber(factor)
    if factor == 0 then
        S.state.overrides.text_scale = nil
    else
        local now = tonumber(S.state.overrides.text_scale) or S.look().text_scale / (S.state.modes.large_text and 1.35 or 1)
        S.state.overrides.text_scale = math.max(0.5, math.min(2.5, math.floor(now * factor * 100 + 0.5) / 100))
    end
    S.restyle()
end

-- slot 0 clears the choices
actions["speaker-colour"] = function(slot, hex)
    slot = tonumber(slot) or 0
    if slot == 0 then
        S.state.overrides.speaker_colors = nil
    else
        local palette = S.own_palette()
        local size = #palette
        for i = size + 1, slot do palette[i] = palette[(i - 1) % size + 1] end
        palette[slot] = hex
        S.state.overrides.speaker_colors = table.concat(palette, ",")
    end
    S.restyle()
end

actions.reset = function()
    S.state.theme, S.state.overrides, S.state.modes = nil, {}, {}
    S.restyle()
    S.say("Look reset")
end

-- what is going on, in the box: what runs, what is saved, and which
-- translation models can answer right now
actions.status = function()
    local doing = S.running and "Making subtitles" or (S.job and ("Translating to " .. S.job.lang)) or "Nothing running"
    local c = S.cache_summary()
    local waiting = S.anki_waiting and S.anki_waiting() or 0
    local rows = {
        { doing, "strong" },
        { "Last language: " .. (S.state.last or "none yet") },
        { "Requests to online services today: " .. api.requests_today()
            .. (o.max_requests_per_day > 0 and (" of " .. o.max_requests_per_day) or "") },
        { "Saved subtitles: " .. S.count(c.videos, "video") .. ", " .. S.describe_size(c.bytes)
            .. ", kept " .. S.describe_days(S.keep_days()) },
    }
    if waiting > 0 then rows[#rows + 1] = { S.count(waiting, "flashcard") .. " waiting for Anki" } end
    rows[#rows + 1] = { "", "rule" }
    rows[#rows + 1] = { "Translation models, tried in this order", "heading" }
    local models = api.status()
    for _, m in ipairs(models) do
        if m.back then rows[#rows + 1] = { m.id .. " - free limit reached, back " .. S.from_now(m.back), "bad" }
        elseif m.resting then rows[#rows + 1] = { m.id .. " - overloaded, tried again " .. S.from_now(m.resting), "bad" }
        elseif m.failed then rows[#rows + 1] = { m.id .. " - failed, tried again when mpv restarts", "bad" }
        else rows[#rows + 1] = { m.id .. (m.active and " - in use" or " - ready"), m.active and "good" or "text" } end
    end
    if #models == 0 then rows[#rows + 1] = { "None set up yet. Run the installer to add one; there are free ones.", "dim" } end
    S.panel({ title = "lingua-subs " .. S.VERSION, rows = rows, footer = "Esc  close" })
end

actions.keys = function()
    local list = {
        { o.key_menu, "this menu" }, { o.key_hide_translation, "hide or show the translation" },
        { o.key_latin, "Latin letters (pinyin, romaji...) on or off" },
        { o.key_answer, "answer what was just said" }, { o.key_lookup, "look up a word (when switched on)" },
        { o.key_replay_line, "hear the line again" }, { o.key_previous_line, "previous line" },
        { o.key_next_line, "next line" }, { o.key_pause_each_line, "pause after every line" },
        { o.key_speed_down, "slower" }, { o.key_speed_up, "faster" },
        { o.key_names, "show or hide speaker names" }, { o.key_redo_names, "ask for the names again" },
        { o.key_messages, "progress messages on or off" }, { o.key_status, "status" },
    }
    local rows = {}
    for _, k in ipairs(list) do
        if k[1] ~= "" then rows[#rows + 1] = { k[2], "key", key = k[1] } end
    end
    S.panel({ title = "Keys", rows = rows, footer = "Change them in lingua_subs.conf  ·  Esc  close" })
end
