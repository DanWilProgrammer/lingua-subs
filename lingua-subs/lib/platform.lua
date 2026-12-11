--[[
    Everything that differs between Windows, macOS and Linux.

    The rest of the plugin asks this module for folders, programs and
    file managers, and never checks the operating system itself.
]]

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local S = require "lib.shared"

local P = {}
S.platform = P

-- mpv says which system it runs on since 0.36; before that, a folder only
-- macOS has will do
local reported = mp.get_property("platform")
P.windows = package.config:sub(1, 1) == "\\"
P.macos = not P.windows and (reported == "darwin"
    or not reported and utils.file_info("/System/Library/CoreServices") ~= nil)
P.linux = not P.windows and not P.macos
P.name = P.windows and "windows" or P.macos and "macos" or "linux"

function P.expand(path) return mp.command_native({ "expand-path", path }) end
function P.exists(path) return path ~= nil and utils.file_info(path) ~= nil end

-- the full path of a file mpv was given relative to where it started
function P.absolute(path)
    if path:find("^/") or path:find("^%a:[/\\]") or path:find("^[/\\][/\\]") or path:find("^%a[%w+.-]*://") then
        return path
    end
    return utils.join_path(mp.get_property("working-directory") or "", path)
end

function P.home()
    return os.getenv(P.windows and "USERPROFILE" or "HOME") or P.expand("~~/")
end

-- where people expect their own files: Documents, or home if there is none
function P.documents()
    local docs = utils.join_path(P.home(), "Documents")
    return P.exists(docs) and docs or P.home()
end

-- a folder for files the plugin can always make again
function P.cache_base()
    if P.windows then return os.getenv("TEMP") or os.getenv("TMP") or P.home() end
    if P.macos then return utils.join_path(P.home(), "Library/Caches") end
    return os.getenv("XDG_CACHE_HOME") or utils.join_path(P.home(), ".cache")
end

function P.make_dir(dir)
    if P.exists(dir) then return false end
    -- cmd would run these as commands, so refuse rather than risk it
    if P.windows and dir:find('[&|<>^%%!"]') then
        msg.warn("Not creating a folder with special characters in its name: " .. dir)
        return false
    end
    local args = P.windows and { "cmd", "/c", "mkdir", dir } or { "mkdir", "-p", dir }
    mp.command_native({ name = "subprocess", args = args, playback_only = false,
        capture_stdout = true, capture_stderr = true })
    return true
end

-- mpv started from a desktop menu or Finder often gets a short PATH, so
-- look where package managers put programs before trusting PATH.
local PLACES = {
    windows = {},
    macos = { "/opt/homebrew/bin", "/usr/local/bin", "~/.local/bin", "/usr/bin" },
    linux = { "~/.local/bin", "/usr/local/bin", "/usr/bin", "/bin" },
}

-- first of `extra` (exact paths) or `names` (in the usual folders) that exists
function P.find(names, extra)
    for _, path in ipairs(extra or {}) do
        path = P.expand(path)
        if P.exists(path) then return path end
    end
    for _, name in ipairs(names) do
        for _, dir in ipairs(PLACES[P.name]) do
            local path = utils.join_path(dir:gsub("^~", function() return P.home() end), name)
            if P.exists(path) then return path end
        end
    end
end

-- Whether a program can be started, without starting it: newer mpv logs
-- every program that fails to start as an error. A bare name is looked for
-- on PATH, and on Windows also next to mpv.exe, where Windows looks first.
-- Unsure (nil) on Windows when it is in none of those, since Windows has a
-- few more places of its own.
function P.can_run(program)
    if program:find("[/\\]") then return P.exists(program) end
    local sep = P.windows and ";" or ":"
    local names = P.windows and { program .. ".exe", program .. ".cmd", program .. ".bat", program } or { program }
    local dirs = {}
    for dir in (os.getenv("PATH") or ""):gmatch("[^" .. sep .. "]+") do dirs[#dirs + 1] = dir end
    if P.windows then dirs[#dirs + 1] = P.expand("~~exe_dir/") end
    for _, dir in ipairs(dirs) do
        for _, name in ipairs(names) do
            if P.exists(utils.join_path(dir, name)) then return true end
        end
    end
    if P.windows then return nil end
    return false
end

-- show a file in the system's file manager
function P.reveal(path)
    local args
    if P.windows then args = { "explorer", "/select," .. path }
    elseif P.macos then args = { "open", "-R", path }
    else args = { "xdg-open", (utils.split_path(path)) } end
    mp.command_native_async({ name = "subprocess", playback_only = false, args = args }, function() end)
end

local function run(args, done, stdin)
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false, capture_stdout = true,
        capture_stderr = true, stdin_data = stdin }, function(ok, res)
        if done then done(ok and res and res.status == 0, res and res.stdout or "") end
    end)
end

-- mpv 0.40 and newer reach the clipboard themselves; older ones ask the system
local function wayland() return os.getenv("WAYLAND_DISPLAY") ~= nil end

function P.read_clipboard(done)
    local text = mp.get_property("clipboard/text")
    if text and text ~= "" then return done(text) end
    local args = P.windows and { "powershell", "-NoProfile", "-NonInteractive", "-Command", "Get-Clipboard -Raw" }
        or P.macos and { "pbpaste" }
        or wayland() and { "wl-paste", "-n" }
        or { "xclip", "-o", "-selection", "clipboard" }
    run(args, function(ok, out) done(ok and out ~= "" and out or nil) end)
end

function P.copy(text, done)
    if mp.set_property("clipboard/text", text) then
        if done then done(true) end
        return
    end
    local args = P.windows and { "clip" } or P.macos and { "pbcopy" }
        or wayland() and { "wl-copy" } or { "xclip", "-selection", "clipboard" }
    run(args, done, text)
end

-- start a program and leave it running after mpv closes
function P.launch(args)
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false, detach = true,
        capture_stdout = true, capture_stderr = true }, function() end)
end

-- ffmpeg, for the microphone and flashcard clips: where winget puts it,
-- next to the transcription program, or on the PATH
function P.ffmpeg(configured, whisper)
    if configured and configured ~= "" then return P.expand(configured) end
    local extra = { "~~/Faster-Whisper-XXL/ffmpeg.exe", "~~/Faster-Whisper-XXL/ffmpeg" }
    if P.windows and os.getenv("LOCALAPPDATA") then
        extra[#extra + 1] = os.getenv("LOCALAPPDATA") .. "\\Microsoft\\WinGet\\Links\\ffmpeg.exe"
    end
    if whisper and whisper ~= "" then
        local dir = utils.split_path(whisper)
        extra[#extra + 1] = utils.join_path(dir, P.windows and "ffmpeg.exe" or "ffmpeg")
    end
    return P.find({ "ffmpeg" }, extra) or "ffmpeg"
end

-- mpv.net moves the window when the mouse moves with the left button
-- down anywhere near the middle of it, even by a pixel during a click.
-- Windows then keeps the button's release for itself, so a menu never
-- hears it, thinks the button is still held, and scrolls along with the
-- pointer. While a menu or the box is open, window dragging is off; it
-- goes back to what it was once nothing needs it any more.
local holding, switched_off = {}, false

function P.hold_window(reason, on)
    holding[reason] = on and true or nil
    if next(holding) then
        if not switched_off and mp.get_property("window-dragging") == "yes" then
            switched_off = mp.set_property("window-dragging", "no") and true or false
        end
    elseif switched_off then
        switched_off = false
        -- only if nobody changed it in the meantime
        if mp.get_property("window-dragging") == "no" then mp.set_property("window-dragging", "yes") end
    end
end

function P.release_window()
    for reason in pairs(holding) do holding[reason] = nil end
    P.hold_window("", false)
end
