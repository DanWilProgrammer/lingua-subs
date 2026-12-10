-- Talking to chat models. Any OpenAI-compatible endpoint works, so one
-- code path covers Gemini, OpenRouter, Groq, OpenAI, Claude, local
-- Ollama and the rest. Models are tried in the order they are listed
-- and skipped for the day once their free quota runs out.

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"

local M = {}

local cfg = {}          -- providers_path, exhausted_path, tmp_dir, temperature, local_only
local entries = nil     -- { { id, model, url, key }, ... } best first
local locked = nil      -- encrypted keys waiting to be unlocked
local unlocking = false
local dead = {}         -- id -> true, unusable for this session
local exhausted = {}    -- id -> unix time the daily quota comes back
local no_temperature = {}
local body_n = 0

function M.setup(c)
    cfg = c
    entries = nil
    local file = io.open(cfg.exhausted_path, "r")
    if file then
        for line in file:lines() do
            local id, ts = line:match("^(.-)|(%d+)$")
            if id and tonumber(ts) > os.time() then exhausted[id] = tonumber(ts) end
        end
        file:close()
    end
end

-- providers file, one service per line:
--   name | base url | api key | model, model, ...
local function is_local(url)
    return url:match("^https?://localhost[:/]") or url:match("^https?://127%.") or url:match("^https?://%[::1%]")
end

local function load_entries()
    entries = {}
    locked = nil
    local file = io.open(cfg.providers_path, "r")
    if not file then return end
    for line in file:lines() do
        if not line:match("^%s*#") then
            local name, url, key, models = line:match("^%s*([^|]-)%s*|%s*([^|]-)%s*|%s*([^|]-)%s*|%s*(.-)%s*$")
            if name and url ~= "" then
                url = url:gsub("/+$", "")
                if not url:match("/chat/completions$") then url = url .. "/chat/completions" end
                if key:find("^dpapi:") then
                    locked = locked or {}
                    locked[#locked + 1] = key
                end
                if not cfg.local_only or is_local(url) then
                    for model in models:gmatch("[^,%s]+") do
                        entries[#entries + 1] = { id = model .. "@" .. name, model = model, url = url, key = key }
                    end
                end
            end
        end
    end
    file:close()
end

local function usable(e)
    local back = exhausted[e.id]
    if back and back <= os.time() then exhausted[e.id] = nil; back = nil end
    return not back and not dead[e.id]
end

local function current()
    if not entries then load_entries() end
    for _, e in ipairs(entries) do
        if usable(e) then return e end
    end
end

function M.available()
    if not entries then load_entries() end
    return #entries > 0
end

function M.reload() entries = nil; dead = {} end

-- for the status screen
function M.status()
    if not entries then load_entries() end
    local list, active = {}, current()
    for _, e in ipairs(entries) do
        list[#list + 1] = { id = e.id, active = e == active, back = exhausted[e.id], failed = dead[e.id] }
    end
    return list
end

-- Gemini's free quota resets at midnight Pacific; assume midnight UTC elsewhere.
local function next_reset(e)
    local now = os.time()
    local utc = os.date("!*t", now)
    local offset = os.difftime(now, os.time(utc))
    local hour = e.url:find("googleapis", 1, true) and 8 or 0
    local at = os.time({ year = utc.year, month = utc.month, day = utc.day, hour = hour, min = 5, sec = 0 }) + offset
    if at <= now then at = at + 86400 end
    return at
end

local function mark_exhausted(e)
    exhausted[e.id] = next_reset(e)
    local file = io.open(cfg.exhausted_path, "w")
    if not file then return end
    for id, ts in pairs(exhausted) do
        if ts > os.time() then file:write(id, "|", ts, "\n") end
    end
    file:close()
end

local function has(text, ...)
    for _, word in ipairs({ ... }) do
        if text:find(word, 1, true) then return true end
    end
    return false
end

-- Body and key go to curl through files that are deleted as soon as
-- the request is done. On the command line the key would end up in
-- mpv's log, and Windows refuses command lines over ~32k characters.
local function temp_file(ext, content)
    body_n = body_n % 1000 + 1
    local path = utils.join_path(cfg.tmp_dir, "request-" .. body_n .. "." .. ext)
    local file = io.open(path, "wb")
    if not file then return nil end
    file:write(content)
    file:close()
    return path
end

-- Keys saved by the installer are encrypted with Windows' DPAPI, so the
-- providers file is useless on any other account or computer. They are
-- unlocked once, in the background, the first time a request is made.
local function unlock(done)
    if not locked then return done(true) end
    if unlocking then
        mp.add_timeout(0.2, function() unlock(done) end)
        return
    end
    unlocking = true
    local blobs = {}
    for i, key in ipairs(locked) do blobs[i] = "'" .. key:sub(7):gsub("[^%w+/=]", "") .. "'" end
    local script = "Add-Type -AssemblyName System.Security; foreach($b in @(" .. table.concat(blobs, ",") .. ")){ "
        .. "[Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Unprotect("
        .. "[Convert]::FromBase64String($b), $null, 'CurrentUser')) }"
    mp.command_native_async({ name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
        args = { "powershell", "-NoProfile", "-NonInteractive", "-Command", script } }, function(ok, res)
        unlocking = false
        local plain = {}
        for line in ((ok and res and res.stdout) or ""):gmatch("[^\r\n]+") do plain[#plain + 1] = line end
        if #plain ~= #locked then
            msg.warn("Could not unlock the API keys: " .. tostring(res and res.stderr))
            mp.osd_message("Could not unlock your API keys. Run the installer again to re-enter them.", 8)
            return done(false)
        end
        local map = {}
        for i, key in ipairs(locked) do map[key] = M.from_base64(plain[i]) end
        for _, e in ipairs(entries) do
            if map[e.key] then e.key = map[e.key] end
        end
        locked = nil
        done(true)
    end)
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
function M.from_base64(text)
    text = text:gsub("[^%w+/]", "")
    local out, bits, value = {}, 0, 0
    for i = 1, #text do
        value = value * 64 + (B64:find(text:sub(i, i), 1, true) - 1)
        bits = bits + 6
        if bits >= 8 then
            bits = bits - 8
            out[#out + 1] = string.char(math.floor(value / 2 ^ bits) % 256)
            value = value % 2 ^ bits
        end
    end
    return table.concat(out)
end

-- chat(system, user, callback): callback gets the reply text, or nil
-- when every model has failed.
function M.chat(system, user, callback, tries)
    tries = tries or 0
    if not entries then load_entries() end
    if locked then
        unlock(function(ok)
            if ok then M.chat(system, user, callback, tries) else callback(nil) end
        end)
        return
    end
    local e = current()
    if not e then
        mp.osd_message("No translation model available right now - see the status screen", 6)
        callback(nil)
        return
    end

    local body = {
        model = e.model,
        messages = { { role = "system", content = system }, { role = "user", content = user } },
    }
    if cfg.temperature >= 0 and not no_temperature[e.id] then body.temperature = cfg.temperature end
    -- keeps Gemini's thinking short; other services reject the field
    if e.model:find("^gemini") then body.reasoning_effort = "low" end

    local path = temp_file("json", utils.format_json(body))
    local header = e.key ~= "" and temp_file("txt", "Authorization: Bearer " .. e.key .. "\n")
    if not path or (e.key ~= "" and not header) then
        msg.warn("Could not write the request file in " .. tostring(cfg.tmp_dir))
        mp.osd_message("Translation failed: cannot write to " .. tostring(cfg.tmp_dir), 8)
        callback(nil)
        return
    end
    local args = { "curl", "-s", "--max-time", "180", "-X", "POST", e.url, "-H", "Content-Type: application/json",
        "--data-binary", "@" .. path }
    if header then
        args[#args + 1] = "-H"
        args[#args + 1] = "@" .. header
    end

    local function again(delay)
        mp.add_timeout(delay, function() M.chat(system, user, callback, tries + 1) end)
    end

    mp.command_native_async({ name = "subprocess", args = args, capture_stdout = true, capture_stderr = true },
        function(ok, res)
            os.remove(path)
            if header then os.remove(header) end
            if not ok or not res or res.status ~= 0 then
                msg.warn("Request to " .. e.id .. " failed: " .. tostring(res and res.stderr or "could not start curl"))
                mp.osd_message("Translation request could not be sent (curl error " .. tostring(res and res.status) .. ") - see the console", 8)
                callback(nil)
                return
            end
            local reply = utils.parse_json(res.stdout or "")
            local text = reply and reply.choices and reply.choices[1] and reply.choices[1].message
                and reply.choices[1].message.content
            if type(text) == "string" and text ~= "" then
                callback(text)
                return
            end

            local raw = (res.stdout or ""):lower()
            if tries >= 30 then callback(nil); return end
            if has(raw, "temperature") and not no_temperature[e.id] then
                no_temperature[e.id] = true
                again(0.5)
                return
            end
            local limited = has(raw, "resource_exhausted", "429", "rate limit", "rate_limit", "ratelimit", "too many requests")
            local daily = has(raw, "day", "tpd", "rpd", "monthly")
            if limited and not daily then
                msg.info(e.id .. " is busy, retrying in 20s")
                mp.osd_message("Translation service busy - retrying in 20s", 5)
                again(20)
                return
            end
            dead[e.id] = true
            if daily then mark_exhausted(e) end
            local nxt = current()
            local said = (res.stdout or ""):sub(1, 300)
            if e.key ~= "" then said = said:gsub(e.key:gsub("%p", "%%%0"), "[key]") end
            msg.warn((daily and "Daily limit reached for " or "Error from ") .. e.id .. ": " .. said)
            if not nxt then
                mp.osd_message("All translation models are used up or unavailable for now", 8)
                callback(nil)
                return
            end
            mp.osd_message("Switching translation model: " .. nxt.id, 4)
            again(1)
        end)
end

return M
