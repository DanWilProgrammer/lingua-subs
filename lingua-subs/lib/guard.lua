--[[
    Keeping one broken part from taking the rest down.

    mpv stops a script for good at the first error in any of its
    callbacks, so a single surprise (a program that changed its output,
    a service that answers in a new format) would switch off everything
    until mpv restarts. Everything lingua-subs hands to mpv - events,
    keys, timers, menu actions, finished programs - goes through here
    instead: an error is logged, shown once, remembered for "Check my
    setup", and the rest keeps working.
]]

local mp = require "mp"
local msg = require "mp.msg"
local S = require "lib.shared"

local unpack = unpack or table.unpack

S.problems = {}             -- the last few errors, newest first
local last_shown = -100

local function report(where, err)
    local text = tostring(err)
    msg.error("Problem in " .. where .. ": " .. text)
    local first = text:match("^[^\n]*") or text
    -- the same error over and over only needs telling once
    if S.problems[1] and S.problems[1].error == first then
        S.problems[1].count = S.problems[1].count + 1
    else
        table.insert(S.problems, 1, { where = where, error = first, at = os.time(), count = 1 })
        S.problems[6] = nil
    end
    if mp.get_time() - last_shown > 10 and S.say then
        last_shown = mp.get_time()
        pcall(S.say, "Something went wrong (" .. where .. ") - everything else keeps working.\n"
            .. (S.key and S.key(S.o.key_menu) or "Alt+G") .. " > Help > Check my setup shows what happened.", 6)
    end
end

-- fn wrapped so an error is reported instead of stopping the script
function S.protect(where, fn)
    if type(fn) ~= "function" then return fn end
    local function finish(ok, ...)
        if not ok then report(where, (...)); return nil end
        return ...
    end
    return function(...)
        local n, args = select("#", ...), { ... }
        return finish(xpcall(function() return fn(unpack(args, 1, n)) end, debug.traceback))
    end
end

-- Wrap mpv's own functions for this script, keeping track of the
-- wrapped copies so unregistering with the original still works.
local wrapped = setmetatable({}, { __mode = "k" })
local function guarded(where, fn)
    if type(fn) ~= "function" then return fn end
    if not wrapped[fn] then wrapped[fn] = S.protect(where, fn) end
    return wrapped[fn]
end

local original = {}
for _, name in ipairs({ "register_event", "unregister_event", "add_key_binding", "add_forced_key_binding",
    "register_script_message", "add_timeout", "add_periodic_timer", "observe_property", "unobserve_property",
    "add_hook", "command_native_async" }) do
    original[name] = mp[name]
end

if original.register_event then
    mp.register_event = function(name, fn) return original.register_event(name, guarded("event " .. name, fn)) end
end
if original.unregister_event then
    mp.unregister_event = function(fn) return original.unregister_event(wrapped[fn] or fn) end
end
for _, name in ipairs({ "add_key_binding", "add_forced_key_binding" }) do
    if original[name] then
        mp[name] = function(key, label, fn, flags)
            return original[name](key, label, guarded("key " .. tostring(label or key), fn), flags)
        end
    end
end
if original.register_script_message then
    mp.register_script_message = function(name, fn)
        return original.register_script_message(name, guarded("message " .. name, fn))
    end
end
for _, name in ipairs({ "add_timeout", "add_periodic_timer" }) do
    if original[name] then
        mp[name] = function(seconds, fn, ...) return original[name](seconds, guarded("timer", fn), ...) end
    end
end
if original.observe_property then
    mp.observe_property = function(name, kind, fn)
        return original.observe_property(name, kind, guarded("watching " .. name, fn))
    end
end
if original.unobserve_property then
    mp.unobserve_property = function(fn) return original.unobserve_property(wrapped[fn] or fn) end
end
if original.add_hook then
    mp.add_hook = function(name, priority, fn) return original.add_hook(name, priority, guarded("hook " .. name, fn)) end
end
if original.command_native_async then
    mp.command_native_async = function(command, fn)
        local what = type(command) == "table" and command.args and tostring(command.args[1]) or "a command"
        -- every finished program gets its own wrapper: callbacks are new each time
        return original.command_native_async(command, fn and S.protect("after " .. what, fn) or nil)
    end
end

-- Load a module; one that is missing or broken only switches off its
-- own feature, and is reported like any other problem.
function S.load(name)
    local ok, err = pcall(require, name)
    if not ok then report("loading " .. name, err) end
    return ok
end
