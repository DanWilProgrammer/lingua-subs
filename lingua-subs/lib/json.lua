-- Turning Lua tables into JSON.
--
-- mpv's own encoder is used first. Very rarely it returns nothing
-- instead of text (seen with mpv 0.37 during testing, and not on demand),
-- which used to stop a save or a request outright. This small encoder
-- takes over then, so it never matters.

local msg = require "mp.msg"
local utils = require "mp.utils"

local M = {}

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function encode(value, out)
    local kind = type(value)
    if kind == "string" then
        out[#out + 1] = '"' .. value:gsub('[%c"\\]', function(c)
            return ESCAPES[c] or string.format("\\u%04x", c:byte())
        end) .. '"'
    elseif kind == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            out[#out + 1] = "null"
        elseif value == math.floor(value) and math.abs(value) < 2 ^ 53 then
            out[#out + 1] = string.format("%d", value)
        else
            out[#out + 1] = string.format("%.14g", value)
        end
    elseif kind == "boolean" then
        out[#out + 1] = tostring(value)
    elseif kind == "table" then
        local n = #value
        local is_array = n > 0 or next(value) == nil
        if is_array then
            for k in pairs(value) do
                if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then is_array = false; break end
            end
        end
        if is_array then
            out[#out + 1] = "["
            for i = 1, n do
                if i > 1 then out[#out + 1] = "," end
                encode(value[i], out)
            end
            out[#out + 1] = "]"
        else
            local keys = {}
            for k in pairs(value) do
                if type(k) == "string" or type(k) == "number" then keys[#keys + 1] = tostring(k) end
            end
            table.sort(keys)
            out[#out + 1] = "{"
            for i, k in ipairs(keys) do
                if i > 1 then out[#out + 1] = "," end
                encode(k, out)
                out[#out + 1] = ":"
                local v = value[k]
                if v == nil then v = value[tonumber(k)] end
                encode(v, out)
            end
            out[#out + 1] = "}"
        end
    else
        out[#out + 1] = "null"      -- functions and the like have no JSON form
    end
end

function M.own(value)
    local out = {}
    encode(value, out)
    return table.concat(out)
end

function M.encode(value)
    local text = utils.format_json(value)
    if text then return text end
    msg.verbose("mpv's JSON encoder gave up; using lingua-subs' own")
    return M.own(value)
end

return M
