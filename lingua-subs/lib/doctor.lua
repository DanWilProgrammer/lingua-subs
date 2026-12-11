--[[
    "Check my setup": every part lingua-subs depends on, checked in a
    few seconds, with what to do about anything that is wrong.

    It also runs by itself, quietly, the first time after mpv or
    lingua-subs was updated, and only speaks up when something that
    worked no longer does. That is where breakage from updates usually
    shows first: a program that moved, an option that was renamed.
]]

local mp = require "mp"
local api = require "lib.api"
local S = require "lib.shared"
local P = S.platform
local o = S.o
local actions = S.actions

-- run a program briefly: done(ok, output); a program that hangs counts as failed
local function try(args, done)
    if P.can_run(args[1]) == false then return done(false, "not found") end
    local finished = false
    local handle
    local timer = mp.add_timeout(25, function()
        if finished then return end
        finished = true
        if handle then mp.abort_async_command(handle) end
        done(false, "did not answer within 25 seconds")
    end)
    handle = mp.command_native_async({ name = "subprocess", args = args, playback_only = false,
        capture_stdout = true, capture_stderr = true }, function(ok, res)
        if finished then return end
        finished = true
        timer:kill()
        local out = tostring(res and res.stdout or "") .. tostring(res and res.stderr or "")
        if not ok or not res or res.error_string == "init" then return done(false, "not found") end
        done(res.status == 0 or out:lower():find("usage") ~= nil, out)
    end)
end

local function short(path)
    return (tostring(path):match("[^/\\]+$") or tostring(path))
end

-- Each check calls done(results), a list of { state, text, fix }.
-- state: "ok", "warn" (works, but worth knowing) or "bad".
local CHECKS = {}

CHECKS[#CHECKS + 1] = function(done)
    local version = (mp.get_property("mpv-version") or "mpv"):gsub("^mpv%s*", "")
    local menu = S.has_uosc() and "uosc" or S.input_ok and "mpv's own list" or nil
    done({ menu and { "ok", "mpv " .. version .. ", menu through " .. menu }
        or { "bad", "mpv " .. version .. " can't show the menu", "Install uosc, or update mpv to 0.38 or newer" } })
end

CHECKS[#CHECKS + 1] = function(done)
    local kind, path = S.program()
    local name = kind == "xxl" and "Faster-Whisper-XXL" or "whisper-ctranslate2"
    try({ path, "--help" }, function(ok)
        local list = { ok and { "ok", "Transcription: " .. name .. " (" .. short(path) .. ")" }
            or { "bad", "Transcription: " .. name .. " does not start", "Run the installer again, or set whisper_path in lingua_subs.conf" } }
        if ok and kind == "ctranslate2" and o.hf_token == "" then
            list[#list + 1] = { "warn", "Speakers are not told apart (no Hugging Face token)", "Run the installer again and set up speaker detection" }
        end
        done(list)
    end)
end

CHECKS[#CHECKS + 1] = function(done)
    try({ "curl", "--version" }, function(ok)
        done({ ok and { "ok", "curl" } or { "bad", "curl is missing - nothing can be translated", "Install curl" } })
    end)
end

CHECKS[#CHECKS + 1] = function(done)
    try({ S.ytdl(), "--version" }, function(ok, out)
        if not ok then
            return done({ { "warn", "yt-dlp is missing - streams can't be transcribed", "Run the installer, or set ytdl_path" } })
        end
        local y, m, d = out:match("(20%d%d)%.(%d%d)%.(%d%d)")
        local age = y and math.floor((os.time() - os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })) / 86400)
        if age and age > 90 then
            return done({ { "warn", "yt-dlp is " .. age .. " days old - YouTube may refuse it", "Update it: yt-dlp -U (or your package manager)" } })
        end
        done({ { "ok", "yt-dlp " .. (y and (y .. "." .. m .. "." .. d) or "") } })
    end)
end

CHECKS[#CHECKS + 1] = function(done)
    try({ S.ffmpeg(), "-version" }, function(ok)
        done({ ok and { "ok", "ffmpeg, for spoken answers and clips on flashcards" }
            or { "warn", "No ffmpeg - answers can only be typed, cards get no clips", "Install ffmpeg, or set ffmpeg_path" } })
    end)
end

CHECKS[#CHECKS + 1] = function(done, quiet)
    if quiet then return done({}) end    -- the quiet check after updates sends nothing anywhere
    if not api.available() then
        return done({ { "bad", "No translation service set up", "Run the installer to add one (free ones are on the list)" } })
    end
    api.check(function(results)
        local list = {}
        for _, r in ipairs(results) do
            if r.ok then list[#list + 1] = { "ok", "Translation: " .. r.name .. " (" .. r.models .. " models on offer)" }
            else list[#list + 1] = { r.soft and "warn" or "bad", "Translation: " .. r.name .. " - " .. r.why,
                not r.soft and "Run the installer again to fix or replace it" or nil } end
        end
        done(list)
    end)
end

CHECKS[#CHECKS + 1] = function(done, quiet)
    if quiet or S.card_destination() == "file" then return done({}) end
    local waiting = S.anki_waiting()
    S.anki_ping(function(version)
        if version then return done({ { "ok", "Anki is connected" .. (waiting > 0 and (", " .. waiting .. " cards waiting") or "") } }) end
        done({ { "warn", "Anki isn't answering - only needed for flashcards" .. (waiting > 0 and (" (" .. waiting .. " cards waiting)") or ""),
            "Open Anki with AnkiConnect (code 2055492159), or save cards to a file" } })
    end)
end

CHECKS[#CHECKS + 1] = function(done)
    local probe = S.paths.cache .. "/.write-test"
    local f = io.open(probe, "w")
    if f then f:close(); os.remove(probe) end
    local c = S.cache_summary()
    done({ f and { "ok", "Saved subtitles: " .. S.count(c.videos, "video") .. ", " .. S.describe_size(c.bytes) .. ", kept " .. S.describe_days(S.keep_days()) }
        or { "bad", "Can't write to " .. S.paths.cache, "Set cache_dir in lingua_subs.conf to a folder you own" } })
end

CHECKS[#CHECKS + 1] = function(done, quiet)
    local list = {}
    if quiet then return done(list) end    -- errors while running are not what an update broke
    for _, p in ipairs(S.problems) do
        list[#list + 1] = { "bad", "Went wrong" .. (p.count > 1 and (" " .. p.count .. " times") or "") .. " (" .. p.where .. "): " .. p.error,
            "Copy this report and open an issue, if it keeps happening" }
    end
    done(list)
end

-- run every check in turn; progress(list) after each, done(list) at the end
function S.check_setup(quiet, progress, done)
    local all, i = {}, 0
    local function next_check()
        i = i + 1
        if not CHECKS[i] then return done(all) end
        CHECKS[i](function(list)
            for _, r in ipairs(list) do all[#all + 1] = r end
            if progress then progress(all) end
            next_check()
        end, quiet)
    end
    next_check()
end

local WORD = { ok = "OK", warn = "Note", bad = "Problem" }

local function report_text(list)
    local lines = { "lingua-subs " .. S.VERSION .. " on " .. P.name }
    for _, r in ipairs(list) do
        lines[#lines + 1] = WORD[r[1]] .. ": " .. r[2] .. (r[3] and (" -> " .. r[3]) or "")
    end
    return table.concat(lines, "\n")
end

local function show(list, finished)
    local rows = {}
    for _, r in ipairs(list) do
        rows[#rows + 1] = { WORD[r[1]] .. "   " .. r[2], r[1] == "ok" and "good" or r[1] == "bad" and "bad" or "text" }
        if r[3] then rows[#rows + 1] = { "      " .. r[3], "dim" } end
    end
    if not finished then
        rows[#rows + 1] = { "Checking...", "dim" }
    else
        rows[#rows + 1] = { "", "rule" }
        rows[#rows + 1] = { "Copy this report", "button", key = "c",
            run = function() P.copy(report_text(list), function(ok) S.say(ok and "Report copied" or "Could not copy", 2) end) end }
        rows[#rows + 1] = { "Close", "button", key = "Enter", run = function() S.panel_close() end }
    end
    S.panel({
        title = "Check my setup",
        rows = rows,
        footer = not finished and "Esc  close" or nil,
    })
end

actions.doctor = function()
    local checking = {}
    show(checking, false)
    S.check_setup(false, function(list) if S.panel_open() then show(list, false) end end, function(list)
        if S.panel_open() then show(list, true) end
    end)
end

-- after an update of mpv or lingua-subs: check quietly, speak up only on problems
function S.check_after_update()
    local now = S.VERSION .. " / " .. (mp.get_property("mpv-version") or "")
    if S.state.checked_with == now then return end
    S.check_setup(true, nil, function(list)
        S.state.checked_with = now
        S.save_state()
        for _, r in ipairs(list) do
            if r[1] == "bad" then
                S.say("lingua-subs: " .. r[2] .. ".\n" .. (r[3] or "") .. "  (" .. S.key(o.key_menu) .. " > Help > Check my setup)", 10)
                return
            end
        end
    end)
end
