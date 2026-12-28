-- The parts of mpv's Lua API the plugin uses, faked for the tests.
-- fake_mpv.py loads this before the plugin; Python sets VIDEO_PATH and
-- answers subprocess calls, and these tables record what the plugin did.

osd, messages, bindings, events, hooks, timers, tracks = {}, {}, {}, {}, {}, {}, {}
keys, binding_flags, panels, paused = {}, {}, {}, false
clock, next_id, sid, time_pos = 0, 1, nil, 0
local function split_path(p) local d, f = p:match("^(.*[/\\])([^/\\]*)$"); if not d then return "", p end; return d, f end
-- PATH is the test's folder of stand-in programs
local real_getenv = os.getenv
os.getenv = function(name)
    if name == "PATH" and FAKE_PATH then return FAKE_PATH end
    return real_getenv(name)
end

-- the wall clock, which tests can move on (see Player.later)
local real_time = os.time
time_shift = 0
os.time = function(t) if t then return real_time(t) end; return real_time() + time_shift end
package.preload["mp"] = function() return mp end
package.preload["mp.msg"] = function() local n = function() end; return { info = n, warn = function(s) warnings = (warnings or "") .. s .. "\n" end, error = n, verbose = n, debug = n } end
package.preload["mp.utils"] = function() return {
    split_path = split_path,
    join_path = function(a, b) if a == "" then return b end; if a:match("[/\\]$") then return a .. b end; return a .. "/" .. b end,
    file_info = function(p) return py.file_info(p) end,
    readdir = function(d, kind) return py.readdir(d, kind or "normal") end,
    format_json = function(t) return py.format_json(t) end,
    parse_json = function(s) return py.parse_json(s) end,
} end
package.preload["mp.options"] = function() return { read_options = function(o, id)
    local f = io.open(CONF .. "/script-opts/" .. id .. ".conf", "r"); if not f then return end
    for line in f:lines() do local k, v = line:match("^([%w_]+)=(.*)$"); if k and o[k] ~= nil then
        if type(o[k]) == "number" then o[k] = tonumber(v) elseif type(o[k]) == "boolean" then o[k] = v == "yes" else o[k] = v end end end
    f:close() end } end
package.preload["mp.input"] = function() return { select = function() end, get = function() end, terminate = function() end } end
props = { path = VIDEO_PATH, ["media-title"] = "Three friends argue about names", ["filename/no-ext"] = (VIDEO_PATH:match("([^/\\]+)%.[^.]+$")),
    ["mpv-version"] = "mpv 0.40.0-test", ["working-directory"] = CONF, ["window-dragging"] = "yes",
    -- Linux, whatever the tests run on, so a Mac runs them the same way
    platform = "linux" }
-- the properties a script may change here; everything else refuses, as
-- clipboard/text does on mpv older than 0.40
settable, observers = { ["window-dragging"] = true }, {}
function set_prop(name, value)
    props[name] = value
    for _, fn in ipairs(observers[name] or {}) do fn(name, value) end
end
mp = {
    get_script_name = function() return "lingua_subs" end,
    get_script_directory = function() return PLUGIN end,
    get_time = function() return clock end,
    command_native = function(t)
        if t[1] == "expand-path" then return (t[2]:gsub("^~~", CONF)) end
        if t[1] == "normalize-path" then return t[2] end
        if t.name == "subprocess" then py.mkdir(t.args[#t.args]); return { status = 0 } end
    end,
    command_native_async = function(t, cb) return py.subprocess(t.args, cb, t) end,
    abort_async_command = function(handle) py.abort(handle) end,
    get_property = function(k) return props[k] end,
    get_property_number = function(k, d) if k == "time-pos" then return time_pos end; return d end,
    get_property_native = function(k)
        if k == "mouse-pos" then return mouse_pos end
        -- what mpv's own scripts publish, like the yt-dlp answer
        if k:find("^user%-data/") then return props[k] end
        if k ~= "track-list" then return nil end
        local list = {}
        for i, t in ipairs(tracks) do list[i] = { id = t.id, type = "sub", ["external-filename"] = t.file, title = t.title, selected = t.id == sid } end
        return list
    end,
    set_property_bool = function(k, v) if k == "pause" then paused = v end end,
    set_property = function(k, v)
        if not settable[k] then return nil, "property not found" end
        set_prop(k, v)
        return true
    end,
    observe_property = function(name, _, fn) observers[name] = observers[name] or {}; table.insert(observers[name], fn) end,
    commandv = function(cmd, a, b, c)
        if cmd == "sub-add" then tracks[#tracks + 1] = { id = next_id, file = a, title = c }; if b == "select" then sid = next_id end; next_id = next_id + 1
        elseif cmd == "sub-remove" then for i, t in ipairs(tracks) do if t.id == a then table.remove(tracks, i); break end end; if sid == a then sid = nil end
        elseif cmd == "script-message-to" and a == "uosc" then py.menu(b, c)
        elseif cmd == "screenshot-to-file" then local f = io.open(a, "wb"); f:write("jpeg"); f:close()
        elseif cmd == "seek" then seeked = a end
    end,
    command = function() end,
    osd_message = function(s) osd[#osd + 1] = s end,
    create_osd_overlay = function()
        local ov = {}
        function ov:update()
            if self.name then panels[self.name] = self.data; return end
            if self.data ~= "" then
                last_overlay = self.data
                osd[#osd + 1] = (self.data:gsub("{[^}]*}", ""):gsub("\\N", "\n"))
            end
        end
        function ov:remove() if self.name then panels[self.name] = nil end end
        return ov
    end,
    add_timeout = function(s, fn) local t = { at = clock + s, fn = fn }; t.kill = function() t.dead = true end; timers[#timers + 1] = t; return t end,
    add_periodic_timer = function() return { kill = function() end, resume = function() end } end,
    add_forced_key_binding = function(key, name, fn, flags) bindings[name] = fn; keys[key] = name; binding_flags[name] = flags end,
    remove_key_binding = function(name)
        bindings[name] = nil
        for k, n in pairs(keys) do if n == name then keys[k] = nil end end
    end,
    register_event = function(n, fn) events[n] = events[n] or {}; table.insert(events[n], fn) end,
    register_script_message = function(n, fn) messages[n] = fn end,
    add_hook = function(n, _, fn) hooks[n] = fn end,
    get_osd_size = function() return 1920, 1080, 1 end,
    enable_messages = function() end,
}
function run_timers(span)
    local stop = clock + span
    while true do
        table.sort(timers, function(a, b) return a.at < b.at end)
        local t = timers[1]
        if not t or t.at > stop then break end
        table.remove(timers, 1); clock = math.max(clock, t.at); if not t.dead then t.fn() end
    end
    clock = stop
end
function fire(n) for _, fn in ipairs(events[n] or {}) do fn() end end
function fire_log(text) for _, fn in ipairs(events["log-message"] or {}) do fn({ prefix = "lingua_subs", text = text }) end end
function track_summary() local r = {}; for _, t in ipairs(tracks) do r[#r + 1] = t.title .. (t.id == sid and "*" or "") end; return table.concat(r, ", ") end
-- a key press as mpv delivers it, to whatever is bound to that key now
function press(key, text)
    local name = keys[key]
    if not name or not bindings[name] then return false end
    local flags = binding_flags[name]
    if flags and flags.complex then bindings[name]({ event = "press", key_name = key, key_text = text })
    else bindings[name]() end
    return true
end
