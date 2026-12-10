--[[
    Who is speaking.

    Speaker detection gives every voice a label (SPEAKER_00, ...). One AI
    request turns labels into names, and every name must come with proof
    that this module checks against the transcript itself. A name without
    proof becomes "Speaker 2" rather than a confident wrong name.

    Names confirmed this way are remembered per channel, so the next
    video of the same show starts out knowing its people.
]]

local mp = require "mp"
local msg = require "mp.msg"
local srt = require "lib.srt"
local api = require "lib.api"
local S = require "lib.shared"
local P = S.platform

local identifying = false

local function speaker_lines(key)
    local list = srt.parse(S.file(key, "srt")) or {}
    local lines, count = {}, {}
    for _, c in ipairs(list) do
        if c.speaker then
            lines[#lines + 1] = "[" .. c.speaker .. "]: " .. c.text
            count[c.speaker] = (count[c.speaker] or 0) + 1
        end
    end
    return lines, count, list
end
S.speaker_lines = speaker_lines

-- "Maya, Theo": every person once, in label order
function S.distinct_names(names)
    local seen, out, labels = {}, {}, {}
    for label in pairs(names) do labels[#labels + 1] = label end
    table.sort(labels)
    for _, label in ipairs(labels) do
        local name = names[label]
        if not seen[name:lower()] then seen[name:lower()] = true; out[#out + 1] = name end
    end
    return table.concat(out, ", ")
end

---------------------------------------------------------------------
-- people remembered per channel
---------------------------------------------------------------------

local function people()
    local all = S.read_json(S.paths.people)
    return type(all) == "table" and all or {}
end

function S.known_people(channel)
    local list = channel and channel ~= "" and people()[channel]
    return type(list) == "table" and list or {}
end

function S.remember_people(channel, names)
    if not channel or channel == "" then return end
    local all = people()
    local list, seen = {}, {}
    for _, name in ipairs(names) do
        if not seen[name:lower()] then seen[name:lower()] = true; list[#list + 1] = name end
    end
    for _, name in ipairs(type(all[channel]) == "table" and all[channel] or {}) do
        if not seen[name:lower()] and #list < 30 then seen[name:lower()] = true; list[#list + 1] = name end
    end
    all[channel] = list
    S.write_json(S.paths.people, all)
end

---------------------------------------------------------------------
-- checking a name against the transcript
---------------------------------------------------------------------

local function tokens(text)
    local list = {}
    for w in (text or ""):lower():gmatch("[%w\128-\255]+") do list[#list + 1] = w end
    return list
end

local function letters(text)
    return ((text or ""):lower():gsub("[^%w\128-\255]", ""))
end

-- Small spelling differences are allowed because Whisper mishears names
-- ("Marika" for "Mariko"), but short names must match exactly or
-- everyday words slip through ("then" is one letter from "Theo").
local function close(a, b)
    if a == b then return true end
    local n = math.max(#a, #b)
    local limit = n >= 7 and 2 or n >= 5 and 1 or 0
    if limit == 0 or math.abs(#a - #b) > limit then return false end
    local prev = {}
    for j = 0, #b do prev[j] = j end
    for i = 1, #a do
        local cur = { [0] = i }
        for j = 1, #b do
            cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a:byte(i) == b:byte(j) and 0 or 1))
        end
        prev = cur
    end
    return prev[#b] <= limit
end

-- does the text mention this name (its first real word)?
local function mentions(text, name)
    local first
    for _, w in ipairs(tokens(name)) do
        if #w >= 3 then first = w; break end
    end
    if not first then return false end
    for _, w in ipairs(tokens(text)) do
        if close(w, first) then return true end
    end
    return false
end

-- How often a name is said right before or after each label speaks,
-- by someone else: people are addressed by name, rarely say their own.
local function addressed(list, name)
    local score = {}
    for i, c in ipairs(list) do
        if mentions(c.text, name) then
            for _, k in ipairs({ i - 1, i + 1 }) do
                local other = list[k]
                if other and other.speaker and other.speaker ~= c.speaker then
                    score[other.speaker] = (score[other.speaker] or 0) + 1
                end
            end
        end
    end
    return score
end

-- the quote is in the transcript and shows this label is that person:
-- they say it themselves, or someone says it to them and they answer
local function quote_holds(list, label, name, quote)
    local q = letters(quote)
    if #q < 6 or not mentions(quote, name) then return false end
    for i, c in ipairs(list) do
        local found = letters(c.text):find(q, 1, true)
        -- a quote may run over two lines, but only when one person said both
        local nxt = list[i + 1]
        if not found and nxt and nxt.speaker == c.speaker then
            found = (letters(c.text) .. letters(nxt.text)):find(q, 1, true)
        end
        if found then
            if c.speaker == label then return true end
            if list[i + 1] and list[i + 1].speaker == label then return true end
        end
    end
    return false
end

local function verify(ctx, label, name, proof)
    local kind = proof:lower():match("^%s*(%a+)%s*$")
    if kind == "role" then return true end

    local score = addressed(ctx.list, name)
    local mine = score[label] or 0
    for other, n in pairs(score) do
        -- the name is clearly used for someone else
        if other ~= label and n >= 2 and n >= 2 * math.max(mine, 1) then return false end
    end
    if quote_holds(ctx.list, label, name, proof) then return true end
    if mine >= 1 then
        -- a tie proves nothing
        local best = true
        for other, n in pairs(score) do
            if other ~= label and n >= mine then best = false end
        end
        if best then return true end
    end
    -- someone talking alone, named in the title, channel or description
    if ctx.count[label] >= 0.6 * #ctx.list then
        local about = ctx.about
        for _, source in ipairs({ about.title, about.channel, about.description, table.concat(ctx.known, " ") }) do
            if mentions(source, name) then return true end
        end
    end
    return false
end

---------------------------------------------------------------------
-- asking the AI
---------------------------------------------------------------------

local function build_prompt(about, known)
    local lines = {
        "You get a video transcript where every line starts with a speaker label like [SPEAKER_00].",
        "Title: " .. (about.title ~= "" and about.title or (mp.get_property("media-title") or "unknown")),
    }
    if about.channel ~= "" then lines[#lines + 1] = "Channel: " .. about.channel end
    if about.description ~= "" then lines[#lines + 1] = "Description: " .. about.description:sub(1, 1500):gsub("%s+", " ") end
    if #known > 0 then lines[#lines + 1] = "People seen in earlier videos of this channel: " .. table.concat(known, ", ") end
    lines[#lines + 1] = [[
For every label, work out who it is.
- Use a real name only with proof from the transcript: the person says their own name, or someone says the name while talking to them, right before or after their line.
- Use the title, description and people list to spell names correctly and to know who might be there, not as proof of which label is whom. Exception: when one label does nearly all the talking, the channel or title may name them.
- Without proof use a short role such as Host, Guest, Interviewer, Narrator or Caller, and add Woman or Man only when the transcript makes it clear.
- Different people never share a name; number repeated roles (Guest 1, Guest 2). Give two labels the same name only when you are confident they are one person split in two (one label only continues the other's sentences, or there are clearly fewer people than labels).
- If a name looks misheard in the transcript, use the spelling from the title, description or people list.
Reply with one line per label and nothing else, in exactly this format:
SPEAKER_00 = Name | proof
where proof is a short quote copied word for word from the transcript, or the word role when you used a role.]]
    return table.concat(lines, "\n")
end

-- title, channel and description: saved with the transcript, fetched
-- for older streams, taken from the file's tags otherwise
local function with_about(key, done)
    local about = S.about(key)
    if about then return done(about) end
    local _, stream = S.video_key()
    if stream and S.video_key() == key then
        S.fetch_about(key, mp.get_property("path"), function() done(S.about(key) or { title = "", channel = "", description = "" }) end)
        return
    end
    S.local_about(key)
    done(S.about(key) or { title = "", channel = "", description = "" })
end

function S.identify(key, announce)
    if identifying or not api.available() then return false end
    local lines, count, list = speaker_lines(key)
    if #lines == 0 then return false end
    identifying = true
    if announce then S.say("Working out who is speaking (1 request)...", 4) end

    with_about(key, function(about)
        local known = S.known_people(about.channel)
        local totals = {}
        for label, n in pairs(count) do totals[#totals + 1] = label .. " has " .. n .. " lines" end
        table.sort(totals)
        local text = "(" .. table.concat(totals, ", ") .. ")\n" .. table.concat(lines, "\n")
        if #text > 100000 then text = text:sub(1, 100000) end

        api.chat(build_prompt(about, known), text, function(reply, why)
            identifying = false
            if not reply then S.say("Speaker names: " .. (why or "the request failed"), 6); return end
            local ctx = { list = list, count = count, about = about, known = known }
            local claimed = {}
            for label, name, proof in reply:gmatch("(SPEAKER_%d+)%s*[=:]%s*([^|\r\n]+)|?([^\r\n]*)") do
                name = name:gsub("[%*%[%]\"]", ""):gsub("^%s+", ""):gsub("%s+$", "")
                proof = proof:gsub("^%s*[\"“”']", ""):gsub("[\"“”']%s*$", "")
                if count[label] and name ~= "" and #name <= 30 then claimed[label] = { name = name, proof = proof } end
            end
            if next(claimed) == nil then
                msg.warn("Unusable answer for speaker names: " .. reply:sub(1, 300))
                S.say("Speaker names: no usable answer", 5)
                return
            end

            local names, confirmed, refused = {}, {}, {}
            for label, c in pairs(claimed) do
                if verify(ctx, label, c.name, c.proof) then
                    names[label] = c.name
                    if not c.proof:lower():match("^%s*role%s*$") then confirmed[#confirmed + 1] = c.name end
                else
                    refused[label] = c
                end
            end
            -- Speaker detection sometimes splits one voice in two. A small
            -- fragment may share the name of a confirmed label.
            for label, c in pairs(refused) do
                for other, good in pairs(names) do
                    local small, big = math.min(count[label], count[other]), math.max(count[label], count[other])
                    if good:lower() == c.name:lower() and small <= 0.25 * big then
                        names[label] = good
                        refused[label] = nil
                        break
                    end
                end
            end
            for label, c in pairs(refused) do
                msg.info("Not using \"" .. c.name .. "\" for " .. label .. ": nothing in the transcript backs it up")
                names[label] = "Speaker " .. (tonumber(label:match("%d+$")) + 1)
            end
            for label in pairs(count) do
                names[label] = names[label] or ("Speaker " .. (tonumber(label:match("%d+$")) + 1))
            end

            S.write_pairs(S.file(key, "speakers.txt"), names)
            S.remember_people(about.channel, confirmed)
            msg.info("Speakers: " .. S.distinct_names(names))
            -- an answer to a key press always shows; the automatic one is progress news
            S.say("Speakers: " .. S.distinct_names(names), 4, (not announce) and "progress" or nil)
            S.tip("names", 12)
            if S.video_key() == key then S.refresh(key) end
        end)
    end)
    return true
end

---------------------------------------------------------------------
-- speaker tools in the menu
---------------------------------------------------------------------

-- why the names cannot be asked for, or nil when they can
local function names_blocked(key)
    if not api.available() then return "No AI service is set up yet - run the installer to add one" end
    if #speaker_lines(key) == 0 then return "No speaker labels in this transcript - speaker detection did not work for this video" end
    if identifying then return "Already asking the AI..." end
end

-- show or hide names; only the first press on a video without names
-- costs a request
function S.toggle_names()
    local key = S.have_transcript()
    if not key then return end
    if not P.exists(S.file(key, "speakers.txt")) then
        local why = names_blocked(key)
        if why then S.say(why, 5) else S.identify(key, true) end
        return
    end
    if S.state.modes.colorblind then S.say("Names stay on in colour-blind mode"); return end
    S.state.overrides.speaker_names = not S.look().speaker_names
    S.save_state()
    S.refresh(key)
    S.say(S.state.overrides.speaker_names and ("Speaker names: ON - " .. S.distinct_names(S.read_pairs(S.file(key, "speakers.txt"))))
        or "Speaker names: OFF", 3)
end

function S.redo_names()
    local key = S.have_transcript()
    if not key then return end
    local why = names_blocked(key)
    if why then S.say(why, 5) else S.identify(key, true) end
end

-- the line on screen was said by someone else
function S.fix_speaker(label)
    local key = S.have_transcript()
    if not key then return end
    local cue = srt.at(srt.parse(S.file(key, "srt")) or {}, mp.get_property_number("time-pos") or 0)
    if not cue then S.say("No subtitle at this position"); return end
    local fixes = S.read_pairs(S.file(key, "fixes.txt"))
    fixes[cue.id] = label
    S.write_pairs(S.file(key, "fixes.txt"), fixes)
    S.refresh(key)
    S.say("This line is now " .. (S.read_pairs(S.file(key, "speakers.txt"))[label] or label), 3)
end

function S.rename_speaker(label, name)
    local key = S.have_transcript()
    name = name and name:gsub("^%s+", ""):gsub("%s+$", "")
    if not key or not name or name == "" then return end
    local names = S.read_pairs(S.file(key, "speakers.txt"))
    names[label] = name
    S.write_pairs(S.file(key, "speakers.txt"), names)
    -- a name typed by hand is the best proof there is
    if not name:match("^Speaker %d+$") then S.remember_people((S.about(key) or {}).channel, { name }) end
    S.refresh(key)
    S.say("Now called " .. name, 3)
end

-- names to offer when renaming: this channel's people, then this video's
function S.name_suggestions(key)
    local seen, list = {}, {}
    local function add(name)
        if name and name ~= "" and not name:match("^Speaker %d+$") and not seen[name:lower()] then
            seen[name:lower()] = true
            list[#list + 1] = name
        end
    end
    for _, name in ipairs(S.known_people((S.about(key) or {}).channel)) do add(name) end
    for _, name in pairs(S.read_pairs(S.file(key, "speakers.txt"))) do add(name) end
    return list
end

-- Let the model reread the conversation and flag lines that were most
-- likely given to the wrong person, which happens when people talk over
-- each other. Careful on purpose: an answer that changes too much is ignored.
function S.review_speakers()
    local key = S.have_transcript()
    if not key then return end
    if not api.available() then S.say("No AI service is set up yet - run the installer to add one", 5); return end
    if identifying then S.say("Already working on it...", 3); return end
    local _, count, list = speaker_lines(key)
    if next(count) == nil then S.say("No speakers are marked in these subtitles", 4); return end
    local names = S.read_pairs(S.file(key, "speakers.txt"))
    local lines, who = {}, {}
    for label in pairs(count) do who[#who + 1] = label .. (names[label] and (" is " .. names[label]) or "") end
    table.sort(who)
    for i, c in ipairs(list) do lines[#lines + 1] = i .. " | [" .. (c.speaker or "?") .. "]: " .. c.text end
    local text = table.concat(lines, "\n")
    if #text > 100000 then text = text:sub(1, 100000) end
    local prompt = "Below is a numbered transcript of a conversation. The speaker labels were assigned automatically "
        .. "and are sometimes wrong, mostly on short lines where people interrupt or answer each other. "
        .. table.concat(who, ", ") .. ". Find lines whose label is very likely wrong judging by the conversation "
        .. "itself: who is being asked, who answers, who talks about themselves. Only report a line when you are "
        .. "confident; when in doubt leave it out. Reply with one line per correction in exactly this format and "
        .. "nothing else: 12 = SPEAKER_01. If nothing needs correcting reply with: none"
    identifying = true
    S.say("Checking who said each line (1 request)...", 4)
    api.chat(prompt, text, function(reply, why)
        identifying = false
        if not reply then S.say("Speaker review: " .. (why or "the request failed"), 6); return end
        local fixes, changed, proposed = S.read_pairs(S.file(key, "fixes.txt")), 0, {}
        for n, label in reply:gmatch("(%d+)%s*=%s*(SPEAKER_%d+)") do
            local cue = list[tonumber(n)]
            if cue and count[label] and cue.speaker ~= label then proposed[cue.id] = label; changed = changed + 1 end
        end
        if changed > #list * 0.15 then
            S.say("Speaker review: the answer changed too many lines to be trusted - nothing applied", 6)
            return
        end
        for id, label in pairs(proposed) do fixes[id] = label end
        if changed > 0 then S.write_pairs(S.file(key, "fixes.txt"), fixes) end
        if S.video_key() == key then S.refresh(key) end
        S.say(changed > 0 and ("Speaker review: corrected " .. changed .. " lines") or "Speaker review: nothing to correct", 5)
    end)
end
