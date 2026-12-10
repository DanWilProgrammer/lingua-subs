-- Reading, tidying and writing SRT transcripts.

local M = {}

local LABEL = "^%[(SPEAKER_%d+)%]%s*:%s*"
local TIMING = "^(%d+:%d+:%d+[,.]%d+)%s*%-%->%s*(%d+:%d+:%d+[,.]%d+)$"

-- "00:01:02,345" -> 62.345
function M.seconds(t)
    local h, m, s, ms = (t or ""):match("(%d+):(%d+):(%d+)[,.](%d+)")
    if not h then return nil end
    return h * 3600 + m * 60 + s + tonumber(ms) / 10 ^ #ms
end

-- one spelling per timing line, so it can be used as a table key
function M.id(start, stop)
    return (start .. "-->" .. stop):gsub("%s", ""):gsub("%.", ",")
end

-- Returns a list of { id, start, stop, t0, t1, speaker, text }.
-- A digits-only line only starts a new cue after a blank line, so a
-- spoken "2024" on its own line is not mistaken for a cue number.
function M.parse(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local list, cur, blank = {}, nil, true
    local function push()
        if cur and cur.start and cur.text then
            cur.speaker = cur.text:match(LABEL)
            cur.text = cur.text:gsub(LABEL, "")
            cur.id = M.id(cur.start, cur.stop)
            cur.t0, cur.t1 = M.seconds(cur.start), M.seconds(cur.stop)
            if cur.text:match("%S") then list[#list + 1] = cur end
        end
        cur = nil
    end
    for line in file:lines() do
        line = line:gsub("[\r\n]+", "")
        local a, b = line:match(TIMING)
        if line:match("^%d+$") and (blank or not (cur and cur.start)) then
            push()
            cur = {}
        elseif a then
            cur = cur or {}
            cur.start, cur.stop = a, b
        elseif line ~= "" and cur and cur.start then
            cur.text = cur.text and (cur.text .. " " .. line) or line
        end
        blank = line == ""
    end
    push()
    file:close()
    return list
end

function M.write(path, list)
    local file = io.open(path, "w")
    if not file then return false end
    for i, c in ipairs(list) do
        local label = c.speaker and ("[" .. c.speaker .. "]: ") or ""
        file:write(i, "\n", c.start, " --> ", c.stop, "\n", label, c.text, "\n\n")
    end
    file:close()
    return true
end

-- Whisper likes to end a cue with the first word or two of the next
-- sentence ("...like that. I'm"). Push those words to the next cue.
local function move_dangling(list)
    local moved = 0
    for i = 1, #list - 1 do
        local cur, nxt = list[i], list[i + 1]
        local head, tail = cur.text:match("^(.*[%.%?!])%s+([^%.%?!,]+)$")
        if head and nxt.t0 - cur.t1 <= 1.0 and (not nxt.speaker or nxt.speaker == cur.speaker) then
            local _, words = tail:gsub("%S+", "")
            if words <= 3 then
                cur.text = head
                nxt.text = tail .. " " .. nxt.text
                moved = moved + 1
            end
        end
    end
    return moved
end

-- Join cues that are obviously one sentence cut in half.
local function join_fragments(list)
    local out, joined = {}, 0
    for _, c in ipairs(list) do
        local last = out[#out]
        if last and not last.text:match("[%.%?!][^%w]*$")
            and c.t0 - last.t1 <= 0.6
            and c.speaker == last.speaker
            and #last.text + #c.text <= 110
            and c.t1 - last.t0 <= 8 then
            last.text = last.text .. " " .. c.text
            last.stop, last.t1 = c.stop, c.t1
            last.id = M.id(last.start, last.stop)
            joined = joined + 1
        else
            out[#out + 1] = c
        end
    end
    return out, joined
end

-- Clean up a finished transcript in place. Returns what was changed.
function M.tidy(path)
    local list = M.parse(path)
    if not list or #list == 0 then return 0, 0 end
    local moved = move_dangling(list)
    local out, joined = join_fragments(list)
    if moved + joined > 0 then M.write(path, out) end
    return moved, joined
end

-- the cue on screen at a given time (or the last one before it)
function M.at(list, pos)
    local found
    for _, c in ipairs(list) do
        if c.t0 <= pos + 0.05 then found = c else break end
    end
    return found
end

return M
