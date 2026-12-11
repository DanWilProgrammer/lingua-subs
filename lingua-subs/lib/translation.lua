--[[
    Translating a transcript, a batch of lines at a time.

    Batches start where you are watching, respect the service's rate
    limit and keep going while Whisper is still adding lines. Every
    answer is checked: a line that comes back misaligned or untranslated
    is asked for once more.
]]

local mp = require "mp"
local msg = require "mp.msg"
local srt = require "lib.srt"
local api = require "lib.api"
local S = require "lib.shared"
local o = S.o

local BATCH = 80    -- lines per request
local ROUNDS = 2    -- batches a line can be in before it is shown untranslated

S.job = nil         -- the translation in progress

-- names in this video, so every language spells them the same way
local function names_in(key)
    local seen, list = {}, {}
    for _, name in pairs(S.read_pairs(S.file(key, "speakers.txt"))) do
        if not name:match("^Speaker %d+$") and not seen[name] then seen[name] = true; list[#list + 1] = name end
    end
    table.sort(list)
    return list
end

local function prompt(key, lang)
    local names = names_in(key)
    local people = #names > 0 and (" The people in this video are " .. table.concat(names, ", ")
        .. "; write their names exactly like that.") or ""
    return string.format("You are a professional translation assistant. "
        .. "Translate the following subtitles into natural, fluent %s as a native speaker would actually say it. "
        .. "Each line has the format: timestamp | text. Return exactly the same number of lines in the same order, keep "
        .. "every timestamp, the | separator and any [SPEAKER_xx] label unchanged, and replace each text with two parts: "
        .. "first the original text with corrected punctuation and capitalization (exactly the same words, nothing added "
        .. "or removed), then a double vertical bar ||, then the translation of that same text. Example of one output "
        .. "line: 00:00:01,000 --> 00:00:03,000 | [SPEAKER_00]: Well, I mean, rightfully so. || <the translation of "
        .. "exactly that line> Lines are often fragments of one sentence that continues on the next line, so read the "
        .. "surrounding lines for context and translate the meaning, not word for word. Keep names, brands and product "
        .. "names as they are, translate slang and idioms with natural equivalents, and output only the translated lines "
        .. "with no notes. Write it the way people really talk in subtitles: match the speaker's tone and register "
        .. "(casual stays casual, formal stays formal), use contractions and everyday phrasing where natives would, and "
        .. "use correct, natural punctuation for %s, including its own quotation marks, question and exclamation marks, "
        .. "commas and capitalization. Keep every line aligned with its own source line: each output line must contain "
        .. "the translation of that line only. Never move words or meaning to the previous or next line, even when the "
        .. "sentence continues there; a line may end mid-sentence exactly like the original does. You may reorder words "
        .. "inside a line so it sounds natural, but keep the same content per line so the viewer can compare both "
        .. "languages line by line.%s For context, the video is titled: %s",
        lang, lang, people, mp.get_property("media-title") or "unknown")
end

local function words(text)
    local list = {}
    for w in text:lower():gmatch("[%w']+") do list[#list + 1] = w end
    return list
end

-- share of words two lines have in common, and the size of the first
local function overlap(a, b)
    local wa, wb = words(a), words(b)
    if #wa == 0 or #wb == 0 then return 0, #wa end
    local set, hit = {}, 0
    for _, w in ipairs(wb) do set[w] = true end
    for _, w in ipairs(wa) do if set[w] then hit = hit + 1 end end
    return hit / math.max(#wa, #wb), #wa
end

local function strip_label(text)
    return (text:gsub("^%s*%[SPEAKER_%d+%]%s*:%s*", ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Translate one batch. Lines that come back misaligned or untranslated
-- are asked for once more before giving up on them.
local function translate_batch(j, batch)
    j.flying = j.flying + 1
    for _, c in ipairs(batch) do j.busy[c.id] = true end
    local results, reasked = {}, 0

    local function finish(service_ok)
        local map = S.store(j.key, j.lang)
        local f = io.open(S.file(j.key, j.lang .. ".tr"), "a")
        local good = 0
        for _, c in ipairs(batch) do
            j.busy[c.id] = nil
            local r = results[c.id]
            if r then good = good + 1 end
            -- A line the model got wrong twice goes into a later batch, with
            -- other lines around it, before it is given up on. An empty
            -- translation means "show the original only".
            if not r and service_ok then
                j.rounds[c.id] = (j.rounds[c.id] or 0) + 1
                if j.rounds[c.id] >= ROUNDS then r = { text = "" } end
            end
            if r then
                map[c.id] = r
                if f then f:write(c.id, "\t", r.text, "\t", r.fixed or "", "\n") end
            end
        end
        if f then f:close() end
        j.flying = j.flying - 1
        msg.info(string.format("Translated %d of %d lines, %d asked twice", good, #batch, reasked))
        if j ~= S.job then return end
        S.display(j.key, j.lang, not j.shown)
        j.shown = true
        if not service_ok then
            if not j.stalled then S.pause_translation(j) end
            return
        end
        j.said = nil
        S.pump(j)
    end

    local function ask(list, attempt)
        local lines = {}
        for _, c in ipairs(list) do
            lines[#lines + 1] = c.start .. " --> " .. c.stop .. " | " .. (c.speaker and ("[" .. c.speaker .. "]: ") or "") .. c.text
        end
        api.chat(prompt(j.key, j.lang), table.concat(lines, "\n"), function(reply, why, at)
            if not reply then j.why, j.retry_at = why, at; finish(false); return end
            local by_id = {}
            for line in reply:gmatch("[^\r\n]+") do
                local a, b, body = line:match("(%d+:%d+:%d+[%.,]%d+)%s*%-%->%s*(%d+:%d+:%d+[%.,]%d+)%s*|?%s*(.*)$")
                if a then by_id[srt.id(a, b)] = body end
            end
            local bad = {}
            for _, c in ipairs(list) do
                local body, ok = by_id[c.id], false
                if body and body ~= "" then
                    local fixed, text = body:match("^(.-)%s*||%s*(.-)$")
                    text = strip_label(text or body)
                    fixed = fixed and strip_label(fixed)
                    local aligned = not fixed or fixed == "" or overlap(fixed, c.text) >= 0.5
                    local same, n = overlap(text, c.text)
                    if text ~= "" and aligned and not (same >= 0.8 and n >= 4) then
                        ok = true
                        results[c.id] = { text = text:gsub("\t", " "), fixed = fixed and fixed ~= "" and fixed:gsub("\t", " ") or nil }
                    end
                end
                if not ok then bad[#bad + 1] = c end
            end
            if #bad > 0 and attempt < 2 then
                reasked = reasked + #bad
                ask(bad, attempt + 1)
            else
                finish(true)
            end
        end)
    end
    ask(batch, 1)
end

-- No model can answer. When one is due back (a quota that resets, an
-- overloaded service, the connection), carry on by itself then, as long
-- as the same video and language are still on; otherwise wait for the
-- language to be picked again. The same reason is only said once.
function S.pause_translation(j)
    j.stalled = true
    local why, at = j.why or "no model available", j.retry_at
    if at then
        -- when it comes back is said once, below
        why = why:gsub(" %- the first is back in .*$", ""):gsub(" %- trying again in .*$", "")
        if why ~= j.said then
            S.say("Translation paused: " .. why .. ".\nIt carries on by itself " .. S.from_now(at)
                .. ", if this video is still open.", 8)
        end
        mp.add_timeout(math.max(5, at - os.time() + 5), function()
            if S.job ~= j or not j.stalled or S.video_key() ~= j.key then return end
            j.stalled, j.why, j.retry_at = false, nil, nil
            msg.info("Translation to " .. j.lang .. " carries on")
            S.pump(j)
        end)
    else
        S.say("Translation paused: " .. why .. ".\nPick the language again to carry on where it stopped.", 8)
    end
    j.said = why
end

-- Send out whatever still needs translating, starting with the part of
-- the video being watched, within the rate limit.
function S.pump(j)
    if j ~= S.job or j.stalled then return end
    local list = srt.parse(S.transcript(j.key))
    if not list or #list == 0 then return end
    local map = S.store(j.key, j.lang)
    local pending, done = {}, 0
    for _, c in ipairs(list) do
        if map[c.id] then done = done + 1
        elseif not j.busy[c.id] then pending[#pending + 1] = c end
    end

    local transcribing = S.running == j.key
    if #pending == 0 and j.flying == 0 and not transcribing then
        local f = io.open(S.file(j.key, j.lang .. ".done"), "w")
        if f then f:close() end
        S.say("Translation to " .. j.lang .. " complete!", 5, "progress")
        S.job = nil
        -- after the first, second and third translation, one new thing to try
        S.state.translations = (S.state.translations or 0) + 1
        S.tip(({ "translated", "answer", "lookup" })[S.state.translations] or "none")
        return
    end
    -- No percentage while Whisper is still adding lines: the total keeps
    -- growing, so the number would jump around.
    if transcribing then
        if done > 0 then S.say(string.format("Translating to %s while transcribing: %d lines so far", j.lang, done), 5, "progress") end
    elseif done > 0 then
        j.percent = math.max(j.percent or 0, math.floor(done / #list * 100))
        S.say(string.format("Translating to %s: %d%%", j.lang, j.percent), 5, "progress")
    end

    local pos = (mp.get_property_number("time-pos") or 0) - 5
    local first = 1
    for i, c in ipairs(pending) do
        if c.t0 >= pos then first = i; break end
    end
    local order = {}
    for i = first, #pending do order[#order + 1] = pending[i] end
    for i = 1, first - 1 do order[#order + 1] = pending[i] end

    local parallel = math.max(1, math.min(4, math.floor(o.api_rate)))
    local at = 1
    while at <= #order and j.flying < parallel do
        -- while Whisper is still writing, wait for a full batch instead
        -- of spending a request on a handful of lines
        if transcribing and #order - at + 1 < (j.sent and BATCH or 20) then break end
        local wait = (j.next_at or 0) - mp.get_time()
        if wait > 0 then
            if not j.timer then
                j.timer = true
                mp.add_timeout(wait + 0.05, function() j.timer = nil; S.pump(j) end)
            end
            break
        end
        local batch = {}
        for i = at, math.min(at + BATCH - 1, #order) do batch[#batch + 1] = order[i] end
        at = at + #batch
        j.sent = true
        j.next_at = mp.get_time() + 60 / math.max(1, o.api_rate)
        translate_batch(j, batch)
    end
end

function S.translate(key, lang)
    local j = S.job
    if j and j.key == key and j.lang == lang and not j.stalled then
        S.pump(j)
        return
    end
    os.remove(S.file(key, lang .. ".done"))
    S.job = { key = key, lang = lang, flying = 0, busy = {}, rounds = {} }
    S.display(key, lang, true)
    S.job.shown = true
    S.say("Translating to " .. lang .. "...", 4, "progress")
    S.pump(S.job)
end
