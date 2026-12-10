-- Talking to chat models. Any OpenAI-compatible endpoint works, so one
-- code path covers Gemini, OpenRouter, Groq, OpenAI, Claude, local
-- Ollama and the rest. Models are tried in the order they are listed
-- and skipped for the day once their free quota runs out.

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"

local M = {}

local cfg = {}          -- providers_path, exhausted_path, tmp_dir, temperature
local entries = nil     -- { { id, model, url, key }, ... } best first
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
local function load_entries()
    entries = {}
    local file = io.open(cfg.providers_path, "r")
    if not file then return end
    for line in file:lines() do
        if not line:match("^%s*#") then
            local name, url, key, models = line:match("^%s*([^|]-)%s*|%s*([^|]-)%s*|%s*([^|]-)%s*|%s*(.-)%s*$")
            if name and url ~= "" then
                url = url:gsub("/+$", "")
                if not url:match("/chat/completions$") then url = url .. "/chat/completions" end
                for model in models:gmatch("[^,%s]+") do
                    entries[#entries + 1] = { id = model .. "@" .. name, model = model, url = url, key = key }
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

-- The request body goes through a file: Windows refuses command lines
-- over ~32k characters and a full transcript is longer than that.
local function write_body(json)
    body_n = body_n % 40 + 1
    local path = utils.join_path(cfg.tmp_dir, "request-" .. body_n .. ".json")
    local file = io.open(path, "wb")
    if not file then return nil end
    file:write(json)
    file:close()
    return path
end

-- chat(system, user, callback): callback gets the reply text, or nil
-- when every model has failed.
function M.chat(system, user, callback, tries)
    tries = tries or 0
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

    local path = write_body(utils.format_json(body))
    if not path then callback(nil); return end
    local args = { "curl", "-s", "--max-time", "180", "-X", "POST", e.url, "-H", "Content-Type: application/json" }
    if e.key ~= "" then
        args[#args + 1] = "-H"
        args[#args + 1] = "Authorization: Bearer " .. e.key
    end
    args[#args + 1] = "--data-binary"
    args[#args + 1] = "@" .. path

    local function again(delay)
        mp.add_timeout(delay, function() M.chat(system, user, callback, tries + 1) end)
    end

    mp.command_native_async({ name = "subprocess", args = args, capture_stdout = true, capture_stderr = true },
        function(ok, res)
            if not ok or not res or res.status ~= 0 then
                msg.warn("Request to " .. e.id .. " failed: " .. tostring(res and res.stderr or "could not start curl"))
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
            msg.warn((daily and "Daily limit reached for " or "Error from ") .. e.id .. ": " .. (res.stdout or ""):sub(1, 300))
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
