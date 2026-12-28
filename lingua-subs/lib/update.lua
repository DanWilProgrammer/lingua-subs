--[[
    Saying when a newer lingua-subs is out, and putting it in place when
    you ask.

    Only when you switch it on (update_check, or in the menu), and at most
    once a day, a file on GitHub holding only the newest version number is
    fetched. Nothing about you or your videos goes with it. Updating
    downloads the code from GitHub and copies it over this script's own
    folder; settings, keys and subtitles live elsewhere and stay as they are.
]]

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local S = require "lib.shared"
local P = S.platform
local o = S.o

local REPO = "DanWilProgrammer/lingua-subs"
local VERSION_URL = "https://raw.githubusercontent.com/" .. REPO .. "/main/VERSION"
local ZIP_URL = "https://github.com/" .. REPO .. "/archive/refs/heads/main.zip"

local function numbers(v)
    local list = {}
    for n in tostring(v):gmatch("%d+") do list[#list + 1] = tonumber(n) end
    return list
end

-- is version a newer than version b?
function S.newer(a, b)
    local x, y = numbers(a), numbers(b)
    for i = 1, math.max(#x, #y) do
        if (x[i] or 0) ~= (y[i] or 0) then return (x[i] or 0) > (y[i] or 0) end
    end
    return false
end

local function run(args, done)
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false, capture_stdout = true,
        capture_stderr = true }, function(ok, res)
        done(ok and res and res.status == 0, res and res.stdout or "", res and res.stderr or "")
    end)
end

-- the newer version a check found, or nil
function S.update_available()
    local seen = S.state.update_seen
    return seen and S.newer(seen, S.VERSION) and seen or nil
end

function S.check_for_update(by_hand)
    if not by_hand and (not S.choice("update_check") or os.time() - (S.state.update_checked or 0) < 20 * 3600) then return end
    run({ "curl", "-fsSL", "--max-time", "20", VERSION_URL }, function(ok, out)
        local v = ok and out:match("^%s*(%d+%.%d+[%.%d]*)%s*$")
        if not v then
            if by_hand then S.say("Could not reach GitHub to check for a new version", 5) end
            return
        end
        S.state.update_checked, S.state.update_seen = os.time(), v
        if not S.newer(v, S.VERSION) then
            S.save_state()
            if by_hand then S.say("lingua-subs " .. S.VERSION .. " is the newest version", 4) end
            return
        end
        if by_hand or S.state.update_told ~= v then
            S.state.update_told = v
            S.say("lingua-subs " .. v .. " is out (you have " .. S.VERSION .. ").\n"
                .. S.key(o.key_menu) .. " > Settings > Update gets it.", 8)
        end
        S.save_state()
    end)
end

-- every file under a folder, as paths below it
local function files_under(root, below, list)
    list = list or {}
    local here = below and utils.join_path(root, below) or root
    for _, name in ipairs(utils.readdir(here, "files") or {}) do
        list[#list + 1] = below and (below .. "/" .. name) or name
    end
    for _, name in ipairs(utils.readdir(here, "dirs") or {}) do
        files_under(root, below and (below .. "/" .. name) or name, list)
    end
    return list
end

local function copy(from, to)
    local src = io.open(from, "rb")
    if not src then return false end
    local data = src:read("*a")
    src:close()
    -- written next to it first, so a full disk never leaves half a file
    local f = io.open(to .. ".new", "wb")
    if not f then return false end
    f:write(data)
    f:close()
    os.remove(to)
    return os.rename(to .. ".new", to) ~= nil
end

-- Zip files open with tar on Windows 10 and later and on macOS, with
-- unzip or Python elsewhere.
local function unpack(zip, into, done)
    local tries = {
        { "tar", "-xf", zip, "-C", into },
        { "unzip", "-q", "-o", zip, "-d", into },
        { "python3", "-m", "zipfile", "-e", zip, into },
    }
    local function try(i)
        if not tries[i] then return done(false) end
        if P.can_run(tries[i][1]) == false then return try(i + 1) end
        run(tries[i], function(ok)
            if ok and P.exists(utils.join_path(into, "lingua-subs-main/lingua-subs/main.lua")) then return done(true) end
            try(i + 1)
        end)
    end
    try(1)
end

local updating = false

function S.update_now()
    if updating then return end
    local dir = mp.get_script_directory()
    if not dir then
        S.say("Can't tell where lingua-subs is installed. Run the installer again to update.", 6)
        return
    end
    local parent = utils.split_path(dir)
    if P.exists(utils.join_path(dir, ".git")) or P.exists(utils.join_path(parent, ".git")) then
        S.say("This lingua-subs is a git checkout: update it with git pull.", 6)
        return
    end
    updating = true
    S.say("Downloading the newest lingua-subs...", 30)
    local work = utils.join_path(S.paths.tmp, "update")
    P.make_dir(work)
    local zip = utils.join_path(work, "lingua-subs.zip")
    os.remove(zip)
    run({ "curl", "-fsSL", "--max-time", "120", "-o", zip, ZIP_URL }, function(ok, _, err)
        if not ok then
            updating = false
            msg.warn("Update download failed: " .. err)
            S.say("Could not download the update. Check the connection and try again.", 6)
            return
        end
        unpack(zip, work, function(unpacked)
            updating = false
            local src = utils.join_path(work, "lingua-subs-main/lingua-subs")
            if not unpacked then
                S.say("Could not unpack the update. Run the installer again to update.", 6)
                return
            end
            local f = io.open(utils.join_path(src, "lib/settings.lua"), "r")
            local version = f and f:read("*a"):match('S%.VERSION = "([^"]+)"')
            if f then f:close() end
            if not version then
                S.say("The download doesn't look like lingua-subs. Nothing was changed.", 6)
                return
            end
            local failed = 0
            for _, path in ipairs(files_under(src)) do
                local target = utils.join_path(dir, path)
                P.make_dir((utils.split_path(target)))
                if not copy(utils.join_path(src, path), target) then
                    failed = failed + 1
                    msg.warn("Could not update " .. target)
                end
            end
            if failed > 0 then
                S.say("Some files could not be replaced. Run the installer again to finish the update.", 8)
                return
            end
            S.state.update_seen = version
            S.save_state()
            msg.info("Updated to " .. version)
            S.say("lingua-subs is updated to " .. version .. ". Restart mpv to start using it.", 10)
        end)
    end)
end

-- a while after starting, so it never slows down opening a video
mp.add_timeout(20, function() S.check_for_update(false) end)
