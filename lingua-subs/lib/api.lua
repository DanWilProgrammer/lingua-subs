-- Talking to chat models. Any OpenAI-compatible endpoint works, so one
-- code path covers Gemini, OpenRouter, Groq, OpenAI, Claude, local
-- Ollama and the rest. Models are tried in the order they are listed
-- and skipped for the day once their free quota runs out.

local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"
local json = require "lib.json"

local M = {}

local cfg = {}          -- providers_path, exhausted_path, usage_path, retired_path, tmp_dir, temperature, local_only, daily_limit
local entries = nil     -- { { id, model, url, key }, ... } best first
local locked = nil      -- encrypted keys waiting to be unlocked
local unlocking = false
local dead = {}         -- id -> true, unusable for this session
local exhausted = {}    -- id -> unix time the daily quota comes back
local resting = {}      -- id -> unix time a model that was overloaded is tried again
local no_temperature = {}
local body_n = 0
local retired = nil     -- model@service -> the model that replaces it, or "" when none was found

function M.setup(c)
    cfg = c
    cfg.notify = cfg.notify or function(text, seconds) mp.osd_message(text, seconds) end
    cfg.daily_limit = cfg.daily_limit or 0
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

local function read_retired()
    retired = {}
    local file = cfg.retired_path and io.open(cfg.retired_path, "r")
    if not file then return end
    for line in file:lines() do
        local id, successor = line:match("^([^|]+)|(.*)$")
        if id then retired[id] = successor end
    end
    file:close()
end

local function save_retired()
    local file = cfg.retired_path and io.open(cfg.retired_path, "w")
    if not file then return end
    for id, successor in pairs(retired) do file:write(id, "|", successor, "\n") end
    file:close()
end

local function load_entries()
    if not retired then read_retired() end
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
                if key:find("^dpapi:") or key:find("^keychain:") then
                    locked = locked or {}
                    locked[#locked + 1] = key
                end
                if not cfg.local_only or is_local(url) then
                    local listed = {}
                    for model in models:gmatch("[^,%s]+") do listed[model] = true end
                    for model in models:gmatch("[^,%s]+") do
                        -- a model the service has withdrawn makes way for its successor
                        local id = model .. "@" .. name
                        local successor = retired[id]
                        if successor then model, id = successor, successor .. "@" .. name end
                        if model ~= "" and not (successor and listed[model]) then
                            entries[#entries + 1] = { id = id, model = model, url = url, key = key, service = name }
                        end
                    end
                end
            end
        end
    end
    file:close()
end

local function usable(e)
    local now = os.time()
    if exhausted[e.id] and exhausted[e.id] <= now then exhausted[e.id] = nil end
    if resting[e.id] and resting[e.id] <= now then resting[e.id] = nil end
    return not exhausted[e.id] and not resting[e.id] and not dead[e.id]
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

-- Why nothing can be asked right now, in words for the screen, and when
-- it is worth asking again (nil when only you can fix it).
local function nothing_left()
    if not entries or #entries == 0 then
        return cfg.local_only and "no service on this computer is set up (local_only is on)"
            or "no translation service is set up yet - run the installer to add one"
    end
    local quota, busy, failed, at = 0, 0, 0, nil
    for _, e in ipairs(entries) do
        local back = exhausted[e.id] or resting[e.id]
        if back and (not at or back < at) then at = back end
        if exhausted[e.id] then quota = quota + 1
        elseif resting[e.id] then busy = busy + 1
        elseif dead[e.id] then failed = failed + 1 end
    end
    if not at then return "none of your translation models work - check your keys and internet connection (Status shows which)" end
    local when = cfg.when and cfg.when(at) or ("at " .. os.date("%H:%M", at))
    if busy == 0 and failed == 0 then
        return "all your translation models have reached their free limit - the first is back " .. when, at
    end
    local parts = {}
    if quota > 0 then parts[#parts + 1] = quota .. " at their free limit" end
    if busy > 0 then parts[#parts + 1] = busy .. " overloaded" end
    if failed > 0 then parts[#parts + 1] = failed .. " not working" end
    return "no translation model can answer right now (" .. table.concat(parts, ", ") .. ") - trying again " .. when, at
end

function M.status()
    if not entries then load_entries() end
    local list, active = {}, current()
    for _, e in ipairs(entries) do
        list[#list + 1] = { id = e.id, active = e == active, back = exhausted[e.id], resting = resting[e.id],
            failed = dead[e.id] }
    end
    return list
end

-- Requests to online services today, for the optional daily limit that
-- keeps a paid key from running up a bill. Local models are not counted.
local usage = { day = "", count = 0 }

local function read_usage()
    local today = os.date("%Y-%m-%d")
    if usage.day == today then return end
    usage = { day = today, count = 0 }
    local file = cfg.usage_path and io.open(cfg.usage_path, "r")
    if not file then return end
    local day, count = (file:read("*l") or ""):match("^(%S+)|(%d+)$")
    file:close()
    if day == today then usage.count = tonumber(count) end
end

local function count_request()
    read_usage()
    usage.count = usage.count + 1
    local file = cfg.usage_path and io.open(cfg.usage_path, "w")
    if file then file:write(usage.day, "|", usage.count, "\n"); file:close() end
end

function M.requests_today()
    read_usage()
    return usage.count
end

-- whether a day falls in US summer time: the second Sunday of March
-- to the first Sunday of November
local function us_summer(year, month, day)
    if month < 3 or month > 11 then return false end
    if month > 3 and month < 11 then return true end
    local first = os.date("*t", os.time({ year = year, month = month, day = 1, hour = 12 })).wday
    local sunday = 1 + (8 - first) % 7
    if month == 3 then return day >= sunday + 7 end
    return day < sunday
end

-- Gemini's free quota resets at midnight Pacific time (08:00 UTC, 07:00 in
-- US summer); assume midnight UTC elsewhere.
local function next_reset(e)
    local now = os.time()
    local utc = os.date("!*t", now)
    local offset = os.difftime(now, os.time(utc))
    local hour = 0
    if e.url:find("googleapis", 1, true) then hour = us_summer(utc.year, utc.month, utc.day) and 7 or 8 end
    local at = os.time({ year = utc.year, month = utc.month, day = utc.day, hour = hour, min = 5, sec = 0 }) + offset
    if at <= now then at = at + 86400 end
    return at
end

-- told = when the service said to come back, if it did
local function mark_exhausted(e, told)
    local reset = next_reset(e)
    -- Gemini's hint is about the minute, not the day, so only its reset counts
    if told and not e.url:find("googleapis", 1, true) then reset = math.min(reset, told) end
    exhausted[e.id] = reset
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

-- "41.6s", "7m12.5s", "1h2m3s", "250ms" -> seconds
local function seconds_in(text)
    local total, found = 0, false
    for number, unit in text:gmatch("([%d%.]+)(%a+)") do
        local n = tonumber(number)
        local scale = ({ h = 3600, m = 60, s = 1, ms = 0.001 })[unit]
        if n and scale then total, found = total + n * scale, true end
    end
    return found and total or nil
end

-- How long a service asked us to wait, when it said so in the reply.
-- Gemini: "Please retry in 41.6s", Groq and OpenAI: "try again in 7m12s",
-- OpenRouter: the reset time of its limit, in milliseconds.
function M.wait_hint(text, now)
    text = tostring(text or ""):lower()
    local span = text:match("retry in ([%d%.hms]+)") or text:match("try again in ([%d%.hms]+)")
        or text:match('"retrydelay"%s*:%s*"([%d%.]+s)"')
    if span then return seconds_in(span) end
    local reset = text:match('x%-ratelimit%-reset"%s*:%s*"?(%d+)')
    if reset then
        local at = tonumber(reset)
        if #reset >= 13 then at = at / 1000 end
        local wait = at - (now or os.time())
        if wait > 0 and wait < 7 * 86400 then return wait end
    end
end

-- What a refusal means, from the text a service sent back:
--   "busy"   a short rate limit - wait and ask the same model again
--   "quota"  the free quota is used up - skip the model until it comes back
--   "down"   overloaded or a passing server error - try again soon
--   "gone"   the model was withdrawn
--   "broken" anything else (a wrong key, no credit left) - skip it until mpv restarts
-- and how many seconds the service said to wait, if it did.
function M.judge(text, now)
    text = tostring(text or ""):lower()
    local wait = M.wait_hint(text, now)
    -- not "billing": Gemini's everyday per-minute refusal mentions it too
    if has(text, "insufficient_quota", "insufficient credits", "insufficient balance") then
        return "broken", wait
    end
    if has(text, "resource_exhausted", "429", "rate limit", "rate_limit", "ratelimit", "too many requests", "quota") then
        if has(text, "day", "daily", "tpd", "rpd", "month") or (wait and wait > 600) then return "quota", wait end
        return "busy", wait
    end
    if has(text, "overloaded", "unavailable", "internal error", "server error", "bad gateway", "gateway timeout",
        "timed out", "try again later", "temporarily") or text:find('"code"%s*:%s*50[0234]') then
        return "down", wait
    end
    if M.withdrawn(text) then return "gone", wait end
    return "broken", wait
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

-- The installer never leaves keys readable in the providers file:
--   dpapi:<blob>        Windows, encrypted for this user on this computer
--   keychain:<name>     macOS Keychain or the Linux keyring (secret-tool)
-- They are unlocked once, in the background, the first time a request
-- is made, and only ever kept in memory.

local function run(args, done)
    mp.command_native_async({ name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
        args = args }, function(ok, res)
        done(ok and res and res.status == 0 and res.stdout or nil, res and res.stderr)
    end)
end

local function unlock_dpapi(keys, done)
    if #keys == 0 then return done({}) end
    local blobs = {}
    for i, key in ipairs(keys) do blobs[i] = "'" .. key:sub(7):gsub("[^%w+/=]", "") .. "'" end
    local script = "Add-Type -AssemblyName System.Security; foreach($b in @(" .. table.concat(blobs, ",") .. ")){ "
        .. "[Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Unprotect("
        .. "[Convert]::FromBase64String($b), $null, 'CurrentUser')) }"
    run({ "powershell", "-NoProfile", "-NonInteractive", "-Command", script }, function(out, err)
        local plain, map = {}, {}
        for line in (out or ""):gmatch("[^\r\n]+") do plain[#plain + 1] = line end
        if #plain ~= #keys then msg.warn("Could not unlock the API keys: " .. tostring(err)); return done(nil) end
        for i, key in ipairs(keys) do map[key] = M.from_base64(plain[i]) end
        done(map)
    end)
end

local function unlock_keychain(keys, done, map, i)
    map, i = map or {}, i or 1
    local key = keys[i]
    if not key then return done(map) end
    local name = key:sub(10)
    local args = cfg.platform == "macos" and { "security", "find-generic-password", "-s", "lingua-subs", "-a", name, "-w" }
        or { "secret-tool", "lookup", "service", "lingua-subs", "account", name }
    run(args, function(out, err)
        local plain = out and out:gsub("[\r\n]+$", "")
        if not plain or plain == "" then msg.warn("Could not read the key for " .. name .. ": " .. tostring(err)); return done(nil) end
        map[key] = plain
        unlock_keychain(keys, done, map, i + 1)
    end)
end

local function unlock(done)
    if not locked then return done(true) end
    if unlocking then
        mp.add_timeout(0.2, function() unlock(done) end)
        return
    end
    unlocking = true
    local dpapi, keychain = {}, {}
    for _, key in ipairs(locked) do
        if key:find("^dpapi:") then dpapi[#dpapi + 1] = key else keychain[#keychain + 1] = key end
    end
    unlock_dpapi(dpapi, function(first)
        if not first then unlocking = false; return done(false) end
        unlock_keychain(keychain, function(second)
            unlocking = false
            if not second then return done(false) end
            for _, e in ipairs(entries) do
                e.key = first[e.key] or second[e.key] or e.key
            end
            locked = nil
            done(true)
        end)
    end)
end

-- one stored secret that is not an API key (the Hugging Face token):
-- done(plain text), or done(nil) when it cannot be unlocked
function M.secret(value, done)
    local box = value:find("^dpapi:") and unlock_dpapi or value:find("^keychain:") and unlock_keychain
    if not box then return done(value) end
    box({ value }, function(map) done(map and map[value]) end)
end

-- keys and tokens never belong in a log line
function M.scrub(text)
    return (tostring(text):gsub("hf_%w+", "hf_***"):gsub("[Bb]earer%s+%S+", "Bearer ***"):gsub("sk%-[%w%-_]+", "sk-***"))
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
-- and a short reason when nothing could answer.
function M.chat(system, user, callback, tries, downs)
    tries, downs = tries or 0, downs or 0
    if not entries then load_entries() end
    if locked then
        unlock(function(ok)
            if ok then M.chat(system, user, callback, tries)
            else callback(nil, "your saved keys could not be opened - run the installer again") end
        end)
        return
    end
    local e = current()
    if not e then return callback(nil, nothing_left()) end
    if cfg.daily_limit > 0 and not is_local(e.url) and M.requests_today() >= cfg.daily_limit then
        return callback(nil, "you set a limit of " .. cfg.daily_limit .. " requests a day, and it is reached "
            .. "(max_requests_per_day in lingua_subs.conf)")
    end

    local body = {
        model = e.model,
        messages = { { role = "system", content = system }, { role = "user", content = user } },
    }
    if cfg.temperature >= 0 and not no_temperature[e.id] then body.temperature = cfg.temperature end
    -- keeps Gemini's thinking short; other services reject the field
    if e.model:find("^gemini") then body.reasoning_effort = "low" end

    local path = temp_file("json", json.encode(body))
    local header = e.key ~= "" and temp_file("txt", "Authorization: Bearer " .. e.key .. "\n")
    if not path or (e.key ~= "" and not header) then
        if path then os.remove(path) end
        msg.warn("Could not write the request file in " .. tostring(cfg.tmp_dir))
        return callback(nil, "cannot write to " .. tostring(cfg.tmp_dir))
    end
    local args = { "curl", "-s", "--max-time", "180", "-X", "POST", e.url, "-H", "Content-Type: application/json",
        "--data-binary", "@" .. path }
    if header then
        args[#args + 1] = "-H"
        args[#args + 1] = "@" .. header
    end
    if not is_local(e.url) then count_request() end

    local function again(delay, down)
        mp.add_timeout(delay, function() M.chat(system, user, callback, tries + 1, downs + (down and 1 or 0)) end)
    end

    mp.command_native_async({ name = "subprocess", args = args, capture_stdout = true, capture_stderr = true },
        function(ok, res)
            os.remove(path)
            if header then os.remove(header) end
            if not ok or not res or res.status ~= 0 then
                msg.warn("Request to " .. e.id .. " failed: " .. tostring(res and res.stderr or "could not start curl"))
                local code = res and res.status
                local why = (code == 6 or code == 7) and ("no connection to " .. e.url:match("^%a+://([^/]+)") .. " - are you online?")
                    or code == 28 and (e.id .. " did not answer in time")
                    or ("curl could not send the request (error " .. tostring(code) .. ")")
                -- worth another go in a minute, unless curl itself is the problem
                return callback(nil, why, (code == 6 or code == 7 or code == 28) and os.time() + 60 or nil)
            end
            local reply = utils.parse_json(res.stdout or "")
            local text = reply and reply.choices and reply.choices[1] and reply.choices[1].message
                and reply.choices[1].message.content
            if type(text) == "string" and text ~= "" then
                callback(text)
                return
            end
            -- A proper answer with nothing in it (a filter, or a model that
            -- thought too long) is not a broken model: let the caller decide.
            if reply and type(reply.choices) == "table" and reply.choices[1] then
                msg.warn(e.id .. " gave an empty answer (" .. tostring(reply.choices[1].finish_reason or "no reason") .. ")")
                callback("")
                return
            end

            local raw = (res.stdout or ""):lower()
            if tries >= 30 then return callback(nil, "the translation services kept saying no", os.time() + 600) end
            if has(raw, "temperature") and not no_temperature[e.id] then
                no_temperature[e.id] = true
                again(0.5)
                return
            end
            local kind, wait = M.judge(raw)
            if kind == "busy" then
                wait = math.floor(math.max(2, math.min(wait or 20, 120)) + 0.5)
                msg.info(e.id .. " is busy, retrying in " .. wait .. "s")
                cfg.notify("The translation service is busy - trying again in " .. wait .. " seconds", 5)
                again(wait)
                return
            end
            if kind == "down" and downs < 2 then
                msg.info(e.id .. " is overloaded, trying again in 5s")
                again(5, true)
                return
            end
            local said = (res.stdout or ""):sub(1, 300)
            if e.key ~= "" then said = said:gsub(e.key:gsub("%p", "%%%0"), "[key]") end
            if kind == "quota" then
                mark_exhausted(e, wait and wait >= 60 and os.time() + math.ceil(wait) + 60 or nil)
                msg.warn("Free quota used up for " .. e.id .. " until " .. os.date("%H:%M", exhausted[e.id]) .. ": " .. said)
            elseif kind == "down" then
                resting[e.id] = os.time() + 600
                msg.warn(e.id .. " keeps failing on the service's side, trying it again at "
                    .. os.date("%H:%M", resting[e.id]) .. ": " .. said)
            else
                dead[e.id] = true
                if kind == "gone" then M.retire(e) end
                msg.warn("Error from " .. e.id .. ": " .. said)
            end
            local nxt = current()
            if not nxt then return callback(nil, nothing_left()) end
            cfg.notify("Trying the next translation model: " .. nxt.model, 4)
            mp.add_timeout(1, function() M.chat(system, user, callback, tries + 1, 0) end)
        end)
end

---------------------------------------------------------------------
-- models that were withdrawn, and what replaces them
---------------------------------------------------------------------

-- the error services give for a model that is gone for good
function M.withdrawn(text)
    text = tostring(text or ""):lower()
    if not text:find("model", 1, true) then return false end
    return has(text, "model_not_found", "not found", "does not exist", "decommissioned", "deprecated",
        "no longer available", "no longer supported", "is not supported", "unknown model", "invalid model")
end

local NOT_FOR_CHAT = { "embed", "tts", "whisper", "image", "audio", "rerank", "moderation", "guard", "veo",
    "imagen", "aqa", "dall", "sora", "realtime", "transcri", "search", "vision" }
local NOT_A_NAME = { latest = true, preview = true, exp = true, experimental = true, beta = true, alpha = true }

local function name_words(model)
    local words = {}
    for w in model:lower():gsub("^models/", ""):gmatch("%a+") do
        if #w > 1 and not NOT_A_NAME[w] then words[#words + 1] = w end
    end
    return words
end

-- The closest newer relative of a withdrawn model among what the
-- service offers now: same family words ("gemini", "flash"), as few
-- extra words as possible ("lite", "preview"), then the newest name.
function M.successor(old, offered)
    local family, best, best_extra, best_name = name_words(old), nil, math.huge, ""
    for _, model in ipairs(offered) do
        model = tostring(model):gsub("^models/", "")
        local lower, ok = model:lower(), model ~= old
        for _, junk in ipairs(NOT_FOR_CHAT) do ok = ok and not lower:find(junk, 1, true) end
        local have = {}
        for _, w in ipairs(name_words(model)) do have[w] = true end
        for _, w in ipairs(family) do ok = ok and have[w] end
        if ok and #family > 0 then
            local extra = 0
            for w in pairs(have) do
                local known = false
                for _, f in ipairs(family) do known = known or f == w end
                if not known then extra = extra + 1 end
            end
            if lower:find("preview", 1, true) or lower:find("exp", 1, true) then extra = extra + 1 end
            if extra < best_extra or (extra == best_extra and model > best_name) then
                best, best_extra, best_name = model, extra, model
            end
        end
    end
    return best
end

-- the models a service offers: done(list) or done(nil, http status, curl status)
function M.models(url, key, done)
    local base = url:gsub("/chat/completions$", "")
    local header = key ~= "" and temp_file("txt", "Authorization: Bearer " .. key .. "\n")
    local args = { "curl", "-s", "--max-time", "20", "-w", "\n%{http_code}", base .. "/models" }
    if header then args[#args + 1] = "-H"; args[#args + 1] = "@" .. header end
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false,
        capture_stdout = true, capture_stderr = true }, function(ok, res)
        if header then os.remove(header) end
        local out = ok and res and res.status == 0 and res.stdout or ""
        local body, code = out:match("^(.*)\n(%d+)%s*$")
        local reply = body and utils.parse_json(body)
        local list = {}
        if type(reply) == "table" and type(reply.data) == "table" then
            for _, m in ipairs(reply.data) do
                if type(m) == "table" and m.id then list[#list + 1] = tostring(m.id):gsub("^models/", "") end
            end
        end
        if #list > 0 then return done(list) end
        done(nil, tonumber(code), res and res.status)
    end)
end

function M.retire(e)
    if not retired then read_retired() end
    retired[e.id] = ""
    save_retired()
    msg.warn(e.model .. " was withdrawn by " .. e.service .. "; looking for its successor")
    M.models(e.url, e.key, function(list)
        local next_model = list and M.successor(e.model, list)
        if not next_model then
            cfg.notify(e.model .. " is no longer offered - run the installer to pick a newer model", 7)
            return
        end
        retired[e.id] = next_model
        save_retired()
        local new = { id = next_model .. "@" .. e.service, model = next_model, url = e.url, key = e.key, service = e.service }
        for i, other in ipairs(entries or {}) do
            if other == e then table.insert(entries, i + 1, new); break end
        end
        cfg.notify(e.model .. " is no longer offered - using " .. next_model .. " instead", 6)
    end)
end

-- One check per service for "Check my setup": does it answer, does it
-- take the key. done({ { name, ok, why, models } ... })
function M.check(done)
    if not entries then load_entries() end
    local services, seen = {}, {}
    for _, e in ipairs(entries) do
        if not seen[e.service] then seen[e.service] = true; services[#services + 1] = e end
    end
    local results = {}
    local function step(i)
        local e = services[i]
        if not e then return done(results) end
        M.models(e.url, e.key, function(list, http, curl)
            local why
            if not list then
                why = (curl == 6 or curl == 7) and "no connection - are you online, is it running?"
                    or curl == 28 and "did not answer in time"
                    or (http == 401 or http == 403) and "the key was refused - add it again with the installer"
                    or http and http >= 400 and ("it answered with error " .. http)
                    or "no list of models (some services have none; translation may still work)"
            end
            results[#results + 1] = { name = e.service, ok = list ~= nil, why = why, models = list and #list or 0,
                soft = not list and not curl and not (http and http >= 400) }
            step(i + 1)
        end)
    end
    local function go() step(1) end
    if locked then
        unlock(function(ok)
            if not ok then
                results[1] = { name = "keys", ok = false, why = "your saved keys could not be opened - run the installer again" }
                return done(results)
            end
            go()
        end)
    else
        go()
    end
end

return M
