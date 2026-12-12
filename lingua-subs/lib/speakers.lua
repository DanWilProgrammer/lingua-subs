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

-- "Maya, Theo and 2 more without a name": every person once, in label
-- order, and the voices nobody named only counted. A list of "Speaker 4,
-- Speaker 5, Speaker 6" says nothing and fills the screen.
function S.names_summary(names)
    local labels, seen, found, unnamed = {}, {}, {}, 0
    for label in pairs(names) do labels[#labels + 1] = label end
    table.sort(labels)
    for _, label in ipairs(labels) do
        local name = names[label]
        if name:match("^Speaker %d+$") then
            unnamed = unnamed + 1
        elseif not seen[name:lower()] then
            seen[name:lower()] = true
            found[#found + 1] = name
        end
    end
    if #found == 0 then return unnamed == 1 and "one voice, no name found" or (unnamed .. " voices, no names found") end
    local items = {}
    for i = 1, #found > 6 and 5 or #found do items[i] = found[i] end
    local rest = #found - #items
    if rest > 0 then items[#items + 1] = rest .. " more" end
    if unnamed > 0 then items[#items + 1] = unnamed .. (rest > 0 and "" or " more") .. " without a name" end
    if #items == 1 then return items[1] end
    return table.concat(items, ", ", 1, #items - 1) .. " and " .. items[#items]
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

-- Words many names start with. "Miss Pauling" is found by "Pauling" and
-- "The Doctor" by "Doctor"; otherwise every "miss" or "the" would count.
local TITLES = {}
for w in ("the mr mrs ms miss mister sir madam madame dr doctor prof professor lady lord uncle aunt auntie "
    .. "captain agent officer detective sergeant general king queen prince princess saint little big old young "
    .. "señor senor señora senora señorita senorita don doña dona frau herr monsieur mademoiselle signor signora"):gmatch("%S+") do
    TITLES[w] = true
end

-- the word a name is recognised by
local function name_word(name)
    local words = {}
    for _, w in ipairs(tokens(name)) do
        if #w >= 3 then words[#words + 1] = w end
    end
    for _, w in ipairs(words) do
        if not TITLES[w] then return w end
    end
    return words[#words]
end

local function mentions(text, name)
    local word = name_word(name)
    if not word then return false end
    for _, w in ipairs(tokens(text)) do
        if close(w, word) then return true end
    end
    return false
end

-- Who spoke last before line i, and who speaks first after it. Whisper
-- often cuts one person's sentence over two or three lines, so lines in
-- the same voice are looked past.
local REACH = 3

local function around(list, i)
    local who, before, after = list[i].speaker, nil, nil
    for k = i - 1, math.max(1, i - REACH), -1 do
        if list[k].speaker ~= who then before = list[k].speaker; break end
    end
    for k = i + 1, math.min(#list, i + REACH) do
        if list[k].speaker ~= who then after = list[k].speaker; break end
    end
    return before, after
end

-- How often a name is said right before or after each label speaks,
-- by someone else: people are addressed by name, rarely say their own.
local function addressed(list, name)
    local score = {}
    for i, c in ipairs(list) do
        if mentions(c.text, name) then
            local before, after = around(list, i)
            if before then score[before] = (score[before] or 0) + 1 end
            if after then score[after] = (score[after] or 0) + 1 end
        end
    end
    return score
end

-- A quote in letters only, cut where the AI left words out ("...").
-- Models sometimes copy the [SPEAKER_01] label along; that goes too.
local function quote_parts(quote)
    quote = quote:gsub("%[?SPEAKER_%d+%]?:?", " "):gsub("…", "...")
    local parts, total = {}, 0
    for piece in (quote .. "..."):gmatch("(.-)%.%.%.+") do
        local l = letters(piece)
        if #l >= 3 then parts[#parts + 1] = l; total = total + #l end
    end
    return parts, total
end

local function holds_in(text, parts)
    local at = 1
    for _, part in ipairs(parts) do
        local _, e = text:find(part, at, true)
        if not e then return false end
        at = e + 1
    end
    return true
end

-- Where the quote was said: calls fn(first, last) for every place, where
-- first..last are lines in one voice (a quote may run over a few)
local function each_place(list, parts, fn)
    for i, c in ipairs(list) do
        local text, k = letters(c.text), i
        local found = holds_in(text, parts)
        while not found and k < i + REACH - 1 and list[k + 1] and list[k + 1].speaker == c.speaker do
            k = k + 1
            text = text .. letters(list[k].text)
            found = holds_in(text, parts)
        end
        if found and fn(i, k) then return true end
    end
    return false
end

-- the quote is in the transcript and shows this label is that person:
-- they say it themselves, or someone says it to them and they answer
local function quote_holds(list, label, name, quote)
    local parts, total = quote_parts(quote)
    if total < 6 or not mentions(quote, name) then return false end
    return each_place(list, parts, function(first, last)
        if list[first].speaker == label then return true end
        local _, answer = around(list, last)
        return answer == label
    end)
end

-- the quote is something this voice really says, a few words at least
local function said_by(list, label, quote)
    local parts, total = quote_parts(quote)
    if total < 12 then return false end
    return each_place(list, parts, function(first) return list[first].speaker == label end)
end

-- is the name in the title, channel, description or the channel's people?
local function in_about(ctx, name)
    local about = ctx.about
    for _, source in ipairs({ about.title, about.channel, about.description, table.concat(ctx.known, " ") }) do
        if mentions(source, name) then return true end
    end
    return false
end

local function verify(ctx, label, name, proof)
    if proof:lower():match("^%s*role%s*$") then return true end
    local character = proof:match("^%s*[Cc]haracter%s*:%s*(.+)$")
    local named = proof:match("^%s*[Nn]amed%s*:%s*(.+)$")
    proof = character or named or proof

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
    -- A character of a well-known film, series or game, recognised by
    -- what they say (Heavy and his sandvich). The AI knows the story;
    -- the check here is that this voice really says the line.
    if character and said_by(ctx.list, label, proof) then return true end
    -- Someone the title, channel or description names, recognised by how
    -- they speak: the presenter of a reaction channel welcoming viewers,
    -- or the person a video is about telling their own story. The title
    -- has to name them, and this voice has to really say the line.
    if named and in_about(ctx, name) and said_by(ctx.list, label, proof) then return true end
    -- someone talking alone, named in the title, channel or description
    return ctx.count[label] >= 0.6 * #ctx.list and in_about(ctx, name)
end

-- "Man 1", "Man 2", "Woman 3": a guess at someone's sex from what they
-- say, numbered, tells nobody apart. One plain "Woman" may stay.
local VAGUE = {}
for w in ("man woman male female person voice guy girl boy lady gentleman speaker unknown someone"):gmatch("%S+") do
    VAGUE[w] = true
end

local function too_vague(names, roles)
    local seen = {}
    for label in pairs(roles) do
        local base = names[label]:lower():gsub("%s*#?%d+$", "")
        seen[base] = (seen[base] or 0) + 1
    end
    local out = {}
    for label in pairs(roles) do
        local name = names[label]
        local base = name:lower():gsub("%s*#?%d+$", "")
        if VAGUE[base] and (base ~= name:lower() or seen[base] > 1) then out[#out + 1] = label end
    end
    return out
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
- First read the title, channel and description: they say what kind of video this is and who it is about. In a reaction or commentary video a presenter talks before, between or over clips, and the clips have voices of their own. In an interview or podcast the description often names the guests. A documentary has a narrator, and people who are interviewed.
- The best proof of a real name is in the transcript: the person says their own name, or someone says it while talking to them, right before or after their line. Then the proof is that quote.
- Someone named in the title, channel or description can also be recognised by how they speak: as the presenter of this channel talking to its viewers, or as the person the video is about, telling their own story. Then the proof is named: followed by a line this voice says that shows it. Not for someone quoting or reading out another person's words, and not when you can't tell which of two voices it is.
- In a well-known film, series, cartoon or game that you recognise from the title or channel, a character can be recognised by what they say. Then the proof is character: followed by a line this voice says that only that character would say. Never do this for real people.
- When one label does nearly all the talking, the channel or title may name them.
- Without proof, give a short role that says what the person does in this video: Host, Guest, Interviewer, Narrator, Reporter, Caller. Use Man or Woman only for a single voice when nothing better fits and the transcript makes it clear. Never number roles: when two voices would get the same role, leave the less important one out.
- Different people never share a name. Give two labels the same name only when you are confident they are one person split in two (one label only continues the other's sentences, or there are clearly fewer people than labels).
- Use the title, description and people list to spell names correctly, also when a name looks misheard in the transcript.
Reply with one line per label and nothing else, in exactly this format:
SPEAKER_00 = Name | proof
where proof is a short quote copied word for word from the transcript, named: or character: and such a quote, or the word role when you used a role.]]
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

            local names, confirmed, refused, roles = {}, {}, {}, {}
            for label, c in pairs(claimed) do
                if verify(ctx, label, c.name, c.proof) then
                    names[label] = c.name
                    if c.proof:lower():match("^%s*role%s*$") then
                        roles[label] = true
                    else
                        confirmed[#confirmed + 1] = c.name
                    end
                else
                    refused[label] = c
                end
            end
            for _, label in ipairs(too_vague(names, roles)) do
                msg.info("Not using \"" .. names[label] .. "\" for " .. label .. ": it tells nobody apart")
                names[label] = nil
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
                msg.info("Not using \"" .. c.name .. "\" for " .. label .. ": nothing in the transcript backs it up ("
                    .. (c.proof ~= "" and c.proof or "no proof given") .. ")")
                names[label] = "Speaker " .. (tonumber(label:match("%d+$")) + 1)
            end
            for label in pairs(count) do
                names[label] = names[label] or ("Speaker " .. (tonumber(label:match("%d+$")) + 1))
            end

            S.write_pairs(S.file(key, "speakers.txt"), names)
            S.remember_people(about.channel, confirmed)
            msg.info("Speakers: " .. S.names_summary(names))
            -- an answer to a key press always shows; the automatic one is progress news
            S.say("Speakers: " .. S.names_summary(names), 4, (not announce) and "progress" or nil)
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
    S.say(S.state.overrides.speaker_names and ("Speaker names: ON - " .. S.names_summary(S.read_pairs(S.file(key, "speakers.txt"))))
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
