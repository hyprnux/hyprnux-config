-- hyprsim: an offline emulator of Hyprland's Lua config runtime (0.56 and 0.57), for tests (not shipped).
-- It runs a config the way Hyprland does, without a compositor (Fn: the numbered Hyprland facts it
-- reproduces):
--   * require is Hyprland's safe require: an error inside a module goes to the error list and
--     {} comes back; only "module not found" is raised; __require is the raw one (F1).
--   * explicit paths ("/", "./", "../", "~/") resolve X, X.lua, X/init.lua (F2).
--   * require("<dir>/*.lua") loads the matches sorted, each isolated; no match raises (F3).
--   * every load builds a fresh Lua environment; the process environment persists (F5, F11).
--   * emergency mode when errors and zero binds (F6); named window/layer rules upsert (F8);
--     tag changes re-check static effects only (F9); hl.monitor merges per output (F10).
--   * hl.gesture keeps Hyprland's list (TrackpadGestures.cpp addGesture/removeGesture): a gesture
--     an earlier one shadows is refused (an axis shadows its directions, any direction every
--     swipe, pinch both pinch directions, and an exact duplicate is refused whatever its scale),
--     "unset" compares fingers, direction, the modifier mask, scale and disable_inhibit, not the
--     action; a refusal or a failed unset is a config error and hl.gesture returns nothing either
--     way; an action may be a function or { start, update, finish } (probed:
--     hyprland-api/gesture-rules and gesture-table-action). From Hyprland's source, no probe:
--     "unset" removes the first match (two gestures it would match cannot both be in the list, the
--     later one is refused, so no probe can tell), and recognition: sim.swipe and sim.pinch run
--     the first gesture of the list that fits, past 5 swipe units or a scale 0.1 away from 1, with
--     the start, update and finish events described there.
--   * monitors and workspaces (hl.get_monitors, hl.get_workspaces, hl.get_active_workspace, the
--     monitor events) reach the config as userdata handles, not tables: type says so, fields read
--     through a metatable, and pairs, next and rawget refuse them (hyprsim.handle). A handle knows
--     the keys of Hyprland's objects only (the installed Hyprland's: KNOWN below): a fixture giving
--     another is refused, and a read of another raises and is recorded (hyprsim.unknown_reads),
--     which tests/unit/run.lua fails a case for even when a pcall swallowed the error.
-- Files come from a virtual filesystem, plus read-only real directories you allow, so tests
-- never write anywhere and never see the machine's real config.
--
--   local hyprsim = dofile("tests/hyprsim.lua")
--   local sim = hyprsim.new({
--       env = { HOME = "/home/u", PATH = "/usr/bin" },          -- persistent process env
--       files = { ["/home/u/.config/hypr/hyprland.lua"] = 'require("/pkg/hyprland/hyprland")' },
--       dirs = { "/etc/hyprnux/hyprland.d" },                   -- empty virtual directories
--       real = { "/path/to/packages/hyprnux-configs/hyprland" }, -- real trees, read-only
--       main = "/home/u/.config/hypr/hyprland.lua",             -- the file Hyprland opened
--       plugins = { "hyprglass" },                              -- loaded plugins (calls recorded)
--   })
--   sim.load(); sim.reload(); sim.emit("hyprland.start")
--   sim.errors(), sim.binds(), sim.map_window({ class = "pavucontrol" }), sim.snapshot()

local M = {}

M.STUBS = "/usr/share/hypr/stubs/hl.meta.lua"
-- M.VERSION: the Hyprland the double answers like, one of KNOWN's (hl.version() says it); set below.
local DEFAULT_LUA_PATH = "/usr/local/share/lua/5.5/?.lua;/usr/local/share/lua/5.5/?/init.lua;"
    .. "/usr/share/lua/5.5/?.lua;/usr/share/lua/5.5/?/init.lua;./?.lua;./?/init.lua"

------------------------------------------------------------------------------
-- Hyprland's monitor and workspace objects
------------------------------------------------------------------------------

-- Hyprland 0.56 and 0.57 hand monitors and workspaces to the config as userdata (LuaMonitor.cpp,
-- LuaWorkspace.cpp): a field reads through __index (nil when the object has no value for it,
-- numbers read as their text), the object is read-only, and pairs, next, rawget and # refuse it.
-- A handle is a proxy table with that metatable; the sandbox's type, next, rawget, rawset, rawlen
-- and setmetatable treat it as the userdata it stands for (build_env). `handles` maps each one to
-- its kind, fields and expiry.
local handles = setmetatable({}, { __mode = "k" })

-- The keys the real objects answer, one entry per Hyprland reviewed, oldest first, written by hand
-- from that Hyprland's source (src/config/lua/objects/; monitorIndex and workspaceIndex are chains of
-- `key ==` tests). Any other key falls through to lua_pushnil, and so does every key of an expired
-- object. A typo reads nil in production without a word, so the double is stricter on purpose: see
-- unknown_key. The lists are never derived from the LuaLS stub (hl.meta.lua) nor merged: the stub
-- carries no version, so it only picks the entry whose lists it equals (M.stub_version), and
-- tests/unit/test_hyprsim.lua fails when it equals none, so a new Hyprland gets its list read from its
-- C++ and added here.
local KNOWN = {
    {
        version = "0.56.2",
        -- Hyprland v0.56.2 (tag commit efb50993780079460b0cbed1363e2166a2de1d9f):
        --   LuaMonitor.cpp monitorIndex: the fields (lines 83-182), then the methods set_workspace and
        --   set_special_workspace (186-189);
        --   LuaWorkspace.cpp workspaceIndex: the fields (105-154), the methods get_windows and get_groups
        --   (155-158), then groups (159-160).
        -- The fall-through is LuaMonitor.cpp 190-191, LuaWorkspace.cpp 161-162; the expired objects' nil
        -- LuaMonitor.cpp 75-79, LuaWorkspace.cpp 97-101.
        -- hl.meta.lua, the LuaLS stub of 0.56.2-4, lists the same names (tests/unit/test_hyprsim.lua).
        monitor = { "id", "name", "description", "serial", "width", "height", "physical_width",
            "physical_height", "refresh_rate", "x", "y", "active_workspace", "active_special_workspace", "position",
            "size", "scale", "transform", "dpms_status", "vrr_active", "is_mirror", "mirrors", "available_modes",
            "focused", "cm", "reserved", "set_workspace", "set_special_workspace" },
        workspace = { "id", "name", "monitor", "windows", "visible", "special", "active", "has_urgent",
            "fullscreen_mode", "has_fullscreen", "is_persistent", "is_empty", "config_name", "tiled_layout",
            "last_window", "fullscreen_window", "get_windows", "get_groups", "groups" },
    },
    {
        version = "0.57.1",
        -- Hyprland v0.57.1, whose src/config/lua/objects/ are v0.57.0's (the same lines):
        --   LuaMonitor.cpp monitorIndex: the fields (lines 102-223), then the methods set_workspace and
        --   set_special_workspace (227-230): 0.56.2's, with enabled, mode and hardware_details added;
        --   LuaWorkspace.cpp workspaceIndex: the fields (110-167), the methods get_windows and get_groups
        --   (168-171), then groups (172-173): 0.56.2's, with config_name gone and addressable_name added.
        -- The fall-through is LuaMonitor.cpp 231-232, LuaWorkspace.cpp 174-175; the expired objects' nil
        -- LuaMonitor.cpp 94-98, LuaWorkspace.cpp 102-106.
        -- hl.meta.lua, the LuaLS stub of 0.57.1, lists the same names (tests/unit/test_hyprsim.lua).
        monitor = { "id", "name", "description", "serial", "width", "height", "physical_width",
            "physical_height", "refresh_rate", "x", "y", "active_workspace", "active_special_workspace", "position",
            "size", "mode", "scale", "transform", "dpms_status", "enabled", "vrr_active", "is_mirror", "mirrors",
            "available_modes", "focused", "cm", "reserved", "hardware_details", "set_workspace",
            "set_special_workspace" },
        workspace = { "name", "addressable_name", "id", "monitor", "windows", "visible", "special", "active",
            "has_urgent", "fullscreen_mode", "has_fullscreen", "is_persistent", "is_empty", "tiled_layout",
            "last_window", "fullscreen_window", "get_windows", "get_groups", "groups" },
        -- String options with a strChoice validator that hl.config enforces (ConfigValues.cpp declares it, 0.56.2
        -- too, but 0.56.2's LuaConfigUtils.cpp never passed it on; 0.57.0's line 41 does, and
        -- LuaConfigString.cpp parse refuses any other string, "" included). A choice ending in * is a prefix
        -- (ConfigValues.hpp strChoice, v0.57.1 commit de4a49c5): accel_profile takes "custom <step> <points>",
        -- which 0.57.0's exact "custom" refused. hl.device's fields have no validator: a device
        -- accel_profile is free text.
        choices = { ["input.accel_profile"] = { "adaptive", "flat", "custom*" } },
    },
}

local function key_set(list)
    local set = {}
    for _, k in ipairs(list) do set[k] = true end
    return set
end
-- The kinds of handle, in the order the checks run and the reasons read.
local KINDS = { "monitor", "workspace" }
local HANDLE_TYPES = {
    monitor = { name = "HL.Monitor", key = "name", source = "LuaMonitor.cpp" },
    workspace = { name = "HL.Workspace", key = "id", source = "LuaWorkspace.cpp" },
}

-- `set`'s keys, sorted.
local function sorted_names(set)
    local list = {}
    for k in pairs(set) do list[#list + 1] = k end
    table.sort(list)
    return list
end

-- Each entry's lists as sets (the lookups of handles) and sorted (the comparison with a stub, handle_keys).
for _, entry in ipairs(KNOWN) do
    entry.keys, entry.sorted = {}, {}
    for _, kind in ipairs(KINDS) do
        entry.keys[kind] = key_set(entry[kind])
        entry.sorted[kind] = sorted_names(entry.keys[kind])
        assert(#entry.sorted[kind] == #entry[kind],
            "hyprsim: Hyprland " .. entry.version .. ": a key of " .. kind .. " is listed twice")
    end
end

local function known_entry(version)
    for _, entry in ipairs(KNOWN) do
        if entry.version == version then return entry end
    end
end

-- The Hyprland the double follows now: its version, and the keys the handles answer.
local active
local function use(entry)
    active = entry
    M.VERSION = entry.version
    for _, kind in ipairs(KINDS) do HANDLE_TYPES[kind].keys = entry.keys[kind] end
end

-- The versions of the Hyprlands the double knows, oldest first.
function M.known_versions()
    local list = {}
    for i, entry in ipairs(KNOWN) do list[i] = entry.version end
    return list
end

-- `fn()` as the Hyprland of `version` (one of known_versions), whatever the installed one is; its
-- results come back, and the previous version is back even when fn raises.
function M.with_version(version, fn)
    local entry = known_entry(version)
    if not entry then
        error(("hyprsim.with_version: no Hyprland %s is known (%s)"):format(tostring(version),
            table.concat(M.known_versions(), ", ")), 2)
    end
    local before = active
    use(entry)
    local res = table.pack(pcall(fn))
    use(before)
    if not res[1] then error(res[2], 0) end
    return table.unpack(res, 2, res.n)
end

-- The names of the fields of a LuaLS stub's class, sorted (a name once): the class body runs from
-- its `---@class` line to the next `local __`, each `---@field name` is a key. nil when the class is
-- not in the stub.
local function stub_class_names(stub, class)
    local body = stub:match("\n%-%-%-@class " .. class:gsub("%.", "%%.") .. "\n(.-)\nlocal __")
    if not body then return nil end
    local seen, names = {}, {}
    for name in body:gmatch("%-%-%-@field ([%w_]+)") do
        if not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    table.sort(names)
    return names
end

-- The keys a stub's text gives: { monitor = names, workspace = names }, each list sorted. nil and the
-- reason when a class is not in the stub.
function M.parse_stub(stub)
    local out, missing = {}, {}
    for _, kind in ipairs(KINDS) do
        out[kind] = stub_class_names(stub, HANDLE_TYPES[kind].name)
        if not out[kind] then missing[#missing + 1] = HANDLE_TYPES[kind].name end
    end
    if #missing > 0 then
        return nil, table.concat(missing, " and ") .. (#missing > 1 and " are" or " is") .. " not in the stub"
    end
    return out
end

-- The names `stub` has that `known` lacks, then those `known` has that `stub` lacks (sorted lists).
local function list_diff(known, stub)
    local in_known, in_stub = key_set(known), key_set(stub)
    local added, dropped = {}, {}
    for _, k in ipairs(stub) do
        if not in_known[k] then added[#added + 1] = k end
    end
    for _, k in ipairs(known) do
        if not in_stub[k] then dropped[#dropped + 1] = k end
    end
    return added, dropped
end

-- The version of the known Hyprland whose monitor AND workspace lists equal the ones of a stub's text
-- exactly, or nil and why: which class differs, by which keys, against the closest known entry (the
-- fewest differences, the newest on a tie). Two entries with the same lists could not be told apart
-- by a stub without a version: the newest is answered.
function M.stub_version(stub)
    local names, why = M.parse_stub(stub)
    if not names then return nil, why end
    local found, closest, closest_n, closest_diffs
    for _, entry in ipairs(KNOWN) do
        local n, diffs = 0, {}
        for _, kind in ipairs(KINDS) do
            local added, dropped = list_diff(entry.sorted[kind], names[kind])
            diffs[kind] = { added = added, dropped = dropped }
            n = n + #added + #dropped
        end
        if n == 0 then found = entry end
        if not closest or n <= closest_n then closest, closest_n, closest_diffs = entry, n, diffs end
    end
    if found then return found.version end
    local parts = {}
    for _, kind in ipairs(KINDS) do
        local d, what = closest_diffs[kind], {}
        if #d.added > 0 then what[#what + 1] = "adds " .. table.concat(d.added, ", ") end
        if #d.dropped > 0 then what[#what + 1] = "lacks " .. table.concat(d.dropped, ", ") end
        parts[#parts + 1] = HANDLE_TYPES[kind].name .. ": "
            .. (#what > 0 and "the stub " .. table.concat(what, " and ") or "same keys")
    end
    return nil, ("the stub's keys are those of no Hyprland the double knows (%s); against the closest, %s: %s")
        :format(table.concat(M.known_versions(), ", "), closest.version, table.concat(parts, "; "))
end

-- The Hyprland the double follows for a stub's text (nil: no stub installed), and why when the stub is
-- equal to none: the stub's Hyprland; with no stub the oldest, 0.56.2; with a stub equal to none also
-- 0.56.2, and the reason stub_version gives (the double never raises here, so the other tests still run).
function M.followed_version(stub)
    if stub == nil then return KNOWN[1].version end
    local version, why = M.stub_version(stub)
    if version then return version end
    return KNOWN[1].version, why
end

-- At load the double follows the installed stub's Hyprland; M.STUB_MISMATCH is the reason when the stub
-- is equal to none (nil otherwise). The guard test in tests/unit/test_hyprsim.lua fails on that case, by
-- recomputing the reason itself and checking this is the same.
do
    local f = io.open(M.STUBS, "r")
    local stub = f and f:read("a")
    if f then f:close() end
    local version, why = M.followed_version(stub)
    use(known_entry(version))
    M.STUB_MISMATCH = why
end

-- The keys of a kind of handle, sorted.
function M.handle_keys(kind)
    local spec = assert(HANDLE_TYPES[kind], "hyprsim.handle_keys: kind is monitor or workspace")
    return sorted_names(spec.keys)
end

-- Every read of a key the real object does not have, in order: { kind, key, where }. pcall can
-- swallow the error such a read raises (lid.lua reads its handles inside one), so tests/unit/run.lua
-- fails the case from this list (T.run_case); a test that reads one on purpose runs through it too.
M.unknown_reads = {}

-- Records and raises the read of `key` on a handle of `spec`, made under Hyprland `version`; where is
-- the first frames of Lua outside the double that led to it, nearest first.
local function unknown_key(spec, key, version)
    local frames = {}
    for level = 3, 16 do
        local info = debug.getinfo(level, "Sl")
        if not info or #frames == 4 then break end
        if info.what ~= "C" then frames[#frames + 1] = info.short_src .. ":" .. info.currentline end
    end
    M.unknown_reads[#M.unknown_reads + 1] = { kind = spec.name, key = key, where = table.concat(frames, " < ") }
    error(("hyprsim: %s has no key '%s' in Hyprland %s (%s): the real object answers nil, the double refuses it")
        :format(spec.name, key, version, spec.source), 3)
end

-- A fixture gives the real keys only: `what` names the fixture in the refusal.
local function check_fields(spec, fields, what)
    local bad = {}
    for k in pairs(fields) do
        if not spec.keys[k] then bad[#bad + 1] = tostring(k) end
    end
    table.sort(bad)
    if #bad > 0 then
        error(("%s: %s has no key '%s' in Hyprland %s (%s): a fixture gives the real keys only")
            :format(what, spec.name, bad[1], M.VERSION, spec.source), 3)
    end
end

-- A handle of `kind` ("monitor" or "workspace") reading `fields`; two are equal when they are the
-- same monitor (by name) or workspace (by id), like Hyprland's __eq. A key the fields lack reads
-- nil when the real object has it (a listed output knows more than an unlisted one), and raises
-- when it does not. The keys are those of the Hyprland the double follows when the handle is made.
function M.handle(kind, fields)
    local spec = assert(HANDLE_TYPES[kind], "hyprsim.handle: kind is monitor or workspace")
    check_fields(spec, fields, "hyprsim.handle")
    local keys, version = spec.keys, M.VERSION
    local proxy = {}
    local info = { kind = kind, fields = fields, expired = false }
    handles[proxy] = info
    setmetatable(proxy, {
        __name = spec.name,
        __index = function(_, k)
            if type(k) == "number" then k = tostring(k) end
            if type(k) ~= "string" then
                error(("bad argument #2 to '__index' (string expected, got %s)"):format(type(k)), 2)
            end
            if not keys[k] then unknown_key(spec, k, version) end
            if info.expired then return nil end
            return fields[k]
        end,
        __newindex = function() error("attempt to modify read-only hl object", 2) end,
        __pairs = function(h)
            return function() error("bad argument #1 to 'for iterator' (table expected, got " .. spec.name .. ")", 2) end, h, nil
        end,
        __len = function() error("attempt to get length of a " .. spec.name .. " value", 2) end,
        __tostring = function()
            if info.expired then return spec.name .. "(expired)" end
            if kind == "monitor" then return ("HL.Monitor(%s:%s)"):format(tostring(fields.id or 0), tostring(fields.name)) end
            return ("HL.Workspace(%s:%s)"):format(tostring(fields.id), tostring(fields.name))
        end,
        __eq = function(a, b)
            local other = handles[b]
            if not other then return false end
            if other.kind ~= kind then
                error(("bad argument #2 to '__eq' (%s expected, got %s)"):format(spec.name, getmetatable(b).__name), 2)
            end
            return handles[a].fields[spec.key] == other.fields[spec.key]
        end,
    })
    return proxy
end

-- `h` as a handle whose monitor or workspace is gone: every key reads nil, as Hyprland's expired
-- objects do (a key the real one lacks still raises: a typo is a typo whatever the object's state).
function M.expire(h)
    local info = assert(handles[h], "hyprsim.expire: not a handle")
    info.expired = true
    return h
end

-- A handle on a copy of `fields`: what a test's output table becomes when it reaches the config.
local function copy_handle(kind, fields)
    local copy = {}
    for k, v in pairs(fields) do copy[k] = v end
    return M.handle(kind, copy)
end

------------------------------------------------------------------------------
-- Small helpers
------------------------------------------------------------------------------

local function sorted_keys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        if type(a) == type(b) and (type(a) == "number" or type(a) == "string") then return a < b end
        return tostring(a) < tostring(b)
    end)
    return keys
end
M.sorted_keys = sorted_keys

-- Stable text for any Lua value (sorted keys), used for rule specs, dispatcher args, etc.
local function serialize(v)
    local t = type(v)
    if t == "string" then return string.format("%q", v) end
    if t ~= "table" or handles[v] then return tostring(v) end
    local parts, n = {}, #v
    for i = 1, n do parts[#parts + 1] = serialize(v[i]) end
    for _, k in ipairs(sorted_keys(v)) do
        if not (math.type(k) == "integer" and k >= 1 and k <= n) then
            parts[#parts + 1] = (type(k) == "string" and k or "[" .. serialize(k) .. "]") .. "=" .. serialize(v[k])
        end
    end
    return "{" .. table.concat(parts, ",") .. "}"
end
M.serialize = serialize

-- Canonical JSON: object keys sorted, arrays in order, {} is [].
local function to_json(v)
    local t = type(v)
    if t == "nil" then return "null" end
    if t == "boolean" then return tostring(v) end
    if t == "number" then
        if math.type(v) == "integer" or (v == math.floor(v) and math.abs(v) < 1e15) then return string.format("%d", v) end
        return string.format("%.14g", v)
    end
    if t == "string" then
        return '"' .. v:gsub('[%c"\\]', function(c)
            local named = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
            return named[c] or string.format("\\u%04x", c:byte())
        end) .. '"'
    end
    if t ~= "table" or handles[v] then return to_json(tostring(v)) end
    local n = 0
    for _ in pairs(v) do n = n + 1 end
    if n == #v then
        local parts = {}
        for i, x in ipairs(v) do parts[i] = to_json(x) end
        return "[" .. table.concat(parts, ",") .. "]"
    end
    local parts = {}
    for _, k in ipairs(sorted_keys(v)) do parts[#parts + 1] = to_json(tostring(k)) .. ":" .. to_json(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
end
M.to_json = to_json

-- JSON decoder (objects -> tables, arrays -> lists, null -> nil): tools/gen-catalog.lua's.
local TESTS_DIR = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
M.from_json = assert(loadfile(TESTS_DIR .. "/../tools/gen-catalog.lua"))("--module").decode

-- A gesture spec as stable text: a function action is "function", a callback table the names of its
-- callbacks, e.g. "{finish,start,update}".
function M.gesture_text(spec)
    if type(spec) ~= "table" then return serialize(spec) end
    local copy = {}
    for k, v in pairs(spec) do copy[k] = v end
    if type(copy.action) == "function" then
        copy.action = "function"
    elseif type(copy.action) == "table" then
        copy.action = "{" .. table.concat(sorted_keys(copy.action), ",") .. "}"
    end
    return serialize(copy)
end

local function normalize_path(p)
    local abs = p:sub(1, 1) == "/"
    local out = {}
    for part in p:gmatch("[^/]+") do
        if part == ".." then
            if #out > 0 and out[#out] ~= ".." then out[#out] = nil elseif not abs then out[#out + 1] = ".." end
        elseif part ~= "." then
            out[#out + 1] = part
        end
    end
    return (abs and "/" or "") .. table.concat(out, "/")
end
M.normalize_path = normalize_path

local function dirname(p) return p:match("^(.*)/[^/]*$") or "." end

local function truthy(v)
    if type(v) == "boolean" then return v end
    if type(v) == "number" then return v ~= 0 end
    v = tostring(v):lower()
    return v == "1" or v == "true" or v == "yes" or v == "on"
end

------------------------------------------------------------------------------
-- Regular expressions: the RE2 subset rules use, full match (Hyprland uses RE2::FullMatch)
------------------------------------------------------------------------------

local CLASS_ESC = {
    s = function(c) return c:match("%s") ~= nil end, S = function(c) return c:match("%s") == nil end,
    d = function(c) return c:match("%d") ~= nil end, D = function(c) return c:match("%d") == nil end,
    w = function(c) return c:match("[%w_]") ~= nil end, W = function(c) return c:match("[%w_]") == nil end,
}
local CHAR_ESC = { n = "\n", t = "\t", r = "\r", f = "\f", v = "\v" }

local function compile_regex(p)
    local pos = 1
    local function peek(o) return p:sub(pos + (o or 0), pos + (o or 0)) end
    local parse_alt

    local function parse_class()
        local node = { t = "class", items = {}, negate = false }
        if peek() == "^" then node.negate, pos = true, pos + 1 end
        local first = true
        while true do
            local c = peek()
            if c == "" then error("regex: unterminated [ in " .. p) end
            if c == "]" and not first then pos = pos + 1; break end
            first = false
            local lo
            if c == "\\" then
                local e = peek(1)
                pos = pos + 2
                if CLASS_ESC[e] then node.items[#node.items + 1] = { fn = CLASS_ESC[e] } else lo = CHAR_ESC[e] or e end
            elseif c == "[" and peek(1) == ":" then
                local name, rest = p:match("^%[:(%a+):%]()", pos)
                local map = { alpha = "%a", digit = "%d", alnum = "%w", space = "%s", upper = "%u", lower = "%l", punct = "%p", xdigit = "%x" }
                if not name or not map[name] then error("regex: bad class in " .. p) end
                local lp = map[name]
                node.items[#node.items + 1] = { fn = function(ch) return ch:match(lp) ~= nil end }
                pos = rest
            else
                lo, pos = c, pos + 1
            end
            if lo then
                if peek() == "-" and peek(1) ~= "]" and peek(1) ~= "" then
                    local hi = peek(1)
                    pos = pos + 2
                    if hi == "\\" then hi, pos = CHAR_ESC[peek()] or peek(), pos + 1 end
                    node.items[#node.items + 1] = { lo = lo, hi = hi }
                else
                    node.items[#node.items + 1] = { lo = lo, hi = lo }
                end
            end
        end
        return node
    end

    local function parse_atom()
        local c = peek()
        if c == "(" then
            pos = pos + 1
            if peek() == "?" and peek(1) == ":" then pos = pos + 2 end
            local inner = parse_alt()
            if peek() ~= ")" then error("regex: missing ) in " .. p) end
            pos = pos + 1
            return inner
        elseif c == "[" then
            pos = pos + 1
            return parse_class()
        elseif c == "." then
            pos = pos + 1
            return { t = "any" }
        elseif c == "^" then
            pos = pos + 1
            return { t = "bol" }
        elseif c == "$" then
            pos = pos + 1
            return { t = "eol" }
        elseif c == "\\" then
            local e = peek(1)
            pos = pos + 2
            if CLASS_ESC[e] then return { t = "class", items = { { fn = CLASS_ESC[e] } }, negate = false } end
            return { t = "char", c = CHAR_ESC[e] or e }
        end
        pos = pos + 1
        return { t = "char", c = c }
    end

    local function parse_seq()
        local items = {}
        while true do
            local c = peek()
            if c == "" or c == "|" or c == ")" then break end
            local atom = parse_atom()
            local q = peek()
            local min, max
            if q == "*" then min, max = 0, nil
            elseif q == "+" then min, max = 1, nil
            elseif q == "?" then min, max = 0, 1
            elseif q == "{" and p:match("^{%d*,?%d*}", pos) then
                local a, comma, b = p:match("^{(%d*)(,?)(%d*)}", pos)
                min = tonumber(a) or 0
                max = comma == "" and min or tonumber(b)
                pos = pos + #a + #comma + #b + 1
            end
            if min then
                pos = pos + 1
                if peek() == "?" then pos = pos + 1 end
                atom = { t = "rep", node = atom, min = min, max = max }
            end
            items[#items + 1] = atom
        end
        return { t = "seq", items = items }
    end

    parse_alt = function()
        local branches = { parse_seq() }
        while peek() == "|" do
            pos = pos + 1
            branches[#branches + 1] = parse_seq()
        end
        return #branches == 1 and branches[1] or { t = "alt", branches = branches }
    end

    local ast = parse_alt()
    if pos <= #p then error("regex: unexpected " .. peek() .. " in " .. p) end
    return ast
end

local function class_has(node, ch)
    local hit = false
    for _, it in ipairs(node.items) do
        if it.fn then hit = it.fn(ch) else hit = ch >= it.lo and ch <= it.hi end
        if hit then break end
    end
    return hit ~= node.negate
end

local function rmatch(node, s, i, k)
    local t = node.t
    if t == "char" then return s:sub(i, i) == node.c and k(i + 1)
    elseif t == "any" then return i <= #s and s:sub(i, i) ~= "\n" and k(i + 1)
    elseif t == "class" then return i <= #s and class_has(node, s:sub(i, i)) and k(i + 1)
    elseif t == "bol" then return i == 1 and k(i)
    elseif t == "eol" then return i == #s + 1 and k(i)
    elseif t == "seq" then
        local function step(idx, j)
            if idx > #node.items then return k(j) end
            return rmatch(node.items[idx], s, j, function(j2) return step(idx + 1, j2) end)
        end
        return step(1, i)
    elseif t == "alt" then
        for _, b in ipairs(node.branches) do
            if rmatch(b, s, i, k) then return true end
        end
        return false
    elseif t == "rep" then
        local function try(count, j)
            if (not node.max or count < node.max)
                and rmatch(node.node, s, j, function(j2) return j2 ~= j and try(count + 1, j2) end) then
                return true
            end
            return count >= node.min and k(j)
        end
        return try(0, i)
    end
    error("regex: bad node " .. tostring(t))
end

local regex_cache = {}
-- Full match of `s` against the RE2 pattern `pattern` ("negative:<re>" inverts it).
function M.regex_match(pattern, s)
    local negative = false
    if pattern:sub(1, 9) == "negative:" then negative, pattern = true, pattern:sub(10) end
    local ast = regex_cache[pattern]
    if not ast then
        ast = compile_regex(pattern)
        regex_cache[pattern] = ast
    end
    return rmatch(ast, s, 1, function(j) return j == #s + 1 end) ~= negative
end

------------------------------------------------------------------------------
-- Hyprland facts the emulator checks against
------------------------------------------------------------------------------

-- Window rule effects Hyprland applies once, when the window maps (the rest are dynamic).
local STATIC_EFFECTS = {}
for _, e in ipairs({ "float", "tile", "fullscreen", "maximize", "fullscreen_state", "move", "size", "center",
    "pseudo", "monitor", "workspace", "no_initial_focus", "pin", "group", "suppress_event", "content",
    "no_close_for", "scrolling_width" }) do STATIC_EFFECTS[e] = true end
local DYNAMIC_EFFECTS = {}
for _, e in ipairs({ "rounding", "rounding_power", "persistent_size", "animation", "border_color", "idle_inhibit",
    "opacity", "tag", "max_size", "min_size", "border_size", "allows_input", "dim_around", "decorate",
    "focus_on_activate", "keep_aspect_ratio", "nearest_neighbor", "no_anim", "no_blur", "no_dim", "no_focus",
    "no_follow_mouse", "no_max_size", "no_shadow", "no_shortcuts_inhibit", "opaque", "force_rgbx",
    "sync_fullscreen", "immediate", "xray", "render_unfocused", "no_screen_share", "no_vrr", "no_auto_hdr",
    "tonemap", "scroll_mouse", "scroll_touchpad", "stay_focused", "confine_pointer" }) do DYNAMIC_EFFECTS[e] = true end
M.STATIC_EFFECTS, M.DYNAMIC_EFFECTS = STATIC_EFFECTS, DYNAMIC_EFFECTS

local REGEX_PROPS = { class = true, title = true, initial_class = true, initial_title = true, content = true,
    xdg_tag = true, namespace = true }
local BOOL_PROPS = { float = true, xwayland = true, fullscreen = true, pin = true, focus = true, group = true, modal = true }
local WINDOW_PROPS = { tag = true, workspace = true, fullscreen_state_internal = true, fullscreen_state_client = true }
for k in pairs(REGEX_PROPS) do WINDOW_PROPS[k] = k ~= "namespace" or nil end
for k in pairs(BOOL_PROPS) do WINDOW_PROPS[k] = true end

local LAYER_EFFECTS = { above_lock = true, animation = true, blur = true, blur_popups = true, dim_around = true,
    ignore_alpha = true, no_anim = true, no_screen_share = true, order = true, xray = true }
local WORKSPACE_FIELDS = {}
for _, f in ipairs({ "animation", "border_size", "decorate", "default", "default_name", "enabled", "float_gaps",
    "gaps_in", "gaps_out", "layout", "layout_opts", "monitor", "no_border", "no_rounding", "no_shadow",
    "on_created_empty", "persistent", "workspace" }) do WORKSPACE_FIELDS[f] = true end

-- hl.dsp as the stub describes it: a name is a dispatcher, a list is a namespace of them.
M.DISPATCHERS = {
    dpms = true, event = true, exec_cmd = true, exec_raw = true, exit = true, focus = true, force_idle = true,
    force_renderer_reload = true, global = true, layout = true, no_op = true, pass = true,
    release_input_capture = true, send_key_state = true, send_shortcut = true, submap = true,
    cursor = { "move", "move_to_corner" },
    group = { "active", "lock", "lock_active", "move_window", "next", "prev", "toggle" },
    window = { "alter_zorder", "bring_to_top", "center", "clear_tags", "close", "cycle_next", "deny_from_group",
        "drag", "float", "fullscreen", "fullscreen_state", "kill", "move", "pin", "pseudo", "resize", "set_prop",
        "signal", "swap", "tag", "toggle_swallow" },
    workspace = { "change_id", "move", "rename", "swap_monitors", "toggle_special" },
}

M.BIND_FLAGS = { "repeating", "locked", "release", "non_consuming", "auto_consuming", "transparent", "ignore_mods",
    "dont_inhibit", "long_press", "submap_universal", "click", "drag", "allow_input_capture" }
local BIND_OPTS = { description = true, desc = true, device = true }
for _, f in ipairs(M.BIND_FLAGS) do BIND_OPTS[f] = true end

-- hl.gesture (TrackpadGestures.cpp dirForString, addGesture; LuaBindingsConfigRules.cpp hlGesture).
local GESTURE_DIRS = { swipe = "SWIPE", left = "LEFT", l = "LEFT", right = "RIGHT", r = "RIGHT", up = "UP", u = "UP",
    top = "UP", t = "UP", down = "DOWN", d = "DOWN", bottom = "DOWN", b = "DOWN", horizontal = "HORIZONTAL",
    horiz = "HORIZONTAL", vertical = "VERTICAL", vert = "VERTICAL", pinch = "PINCH", pinchin = "PINCH_IN",
    zoomin = "PINCH_IN", pinchout = "PINCH_OUT", zoomout = "PINCH_OUT" }
local GESTURE_AXIS = { UP = "VERTICAL", DOWN = "VERTICAL", VERTICAL = "VERTICAL", LEFT = "HORIZONTAL", RIGHT = "HORIZONTAL",
    HORIZONTAL = "HORIZONTAL", SWIPE = "SWIPE", PINCH = "PINCH", PINCH_IN = "PINCH", PINCH_OUT = "PINCH" }
local GESTURE_ACTIONS = { workspace = true, resize = true, move = true, special = true, close = true, float = true,
    fullscreen = true, cursor_zoom = true, cursorZoom = true, scroll_move = true }
-- KeybindManager::stringToModMask: every modifier name the text contains, anywhere.
local function gesture_mod_mask(text)
    local u, mask = tostring(text):upper(), 0
    local function has(w) return u:find(w, 1, true) ~= nil end
    if has("SHIFT") then mask = mask | 1 end
    if has("CAPS") then mask = mask | 2 end
    if has("CTRL") or has("CONTROL") then mask = mask | 4 end
    if has("ALT") or has("MOD1") then mask = mask | 8 end
    if has("MOD2") then mask = mask | 16 end
    if has("MOD3") then mask = mask | 32 end
    if has("SUPER") or has("WIN") or has("LOGO") or has("MOD4") or has("META") then mask = mask | 64 end
    if has("MOD5") then mask = mask | 128 end
    return mask
end
M.gesture_mod_mask = gesture_mod_mask

local MODS = { { "SUPER", 64, "WIN", "LOGO", "MOD4", "META" }, { "CTRL", 4, "CONTROL" }, { "ALT", 8, "MOD1" },
    { "SHIFT", 1 }, { "CAPS", 2 }, { "MOD2", 16 }, { "MOD3", 32 }, { "MOD5", 128 } }
local MOD_OF = {}
for i, m in ipairs(MODS) do
    MOD_OF[m[1]] = i
    for j = 3, #m do MOD_OF[m[j]] = i end
end

-- Hyprland's bind key parser (LuaBindingsToplevel.cpp parseKeyString): modifiers first, then
-- one or more keys that must all be held (the bind's key is the last one), or one special sym
-- (mouse:N, mouse_up..., switch:...) alone. Returns { modmask, key, keys, text } or nil, error.
local function special_sym(arg)
    return arg == "mouse_down" or arg == "mouse_up" or arg == "mouse_left" or arg == "mouse_right"
        or arg:sub(1, 7) == "switch:" or arg:sub(1, 6) == "mouse:"
end
function M.parse_combo(keys)
    if type(keys) ~= "string" then return nil, "bad argument 1" end
    if keys == "catchall" then return { modmask = 0, key = "catchall", keys = { "catchall" }, text = "catchall" } end
    local mask, mods, list, special, ended = 0, {}, {}, false, false
    for raw in (keys .. "+"):gmatch("([^+]*)%+") do
        local arg = raw:match("^%s*(.-)%s*$")
        local i = MOD_OF[arg:upper()]
        if not i then ended = true end
        if ended and i then return nil, "Modifiers must come first in the list" end
        if i then
            mods[i], mask = true, mask | MODS[i][2]
        else
            if special or (special_sym(arg) and #list > 0) then return nil, "Cannot combine special syms (e.g. mouse_down + Q)" end
            if arg == "" then return nil, "Unknown keysym: \"\"" end
            if arg:find(" ") and not special_sym(arg) then return nil, ("Unknown keysym: \"%s\", did you forget a +?"):format(arg) end
            if arg == "Enter" then return nil, 'Unknown keysym: "Enter", did you mean "Return"?' end
            special = special_sym(arg)
            list[#list + 1] = arg
        end
    end
    if #list == 0 then return nil, "No key in \"" .. keys .. "\"" end
    local parts = {}
    for i, m in ipairs(MODS) do
        if mods[i] then parts[#parts + 1] = m[1] end
    end
    for _, k in ipairs(list) do parts[#parts + 1] = k end
    return { modmask = mask, key = list[#list], keys = list, text = table.concat(parts, " + ") }
end
local function same_keys(a, b, fold)
    if #a ~= #b then return false end
    for i = 1, #a do
        if (fold and a[i]:lower() or a[i]) ~= (fold and b[i]:lower() or b[i]) then return false end
    end
    return true
end

-- Option keys Hyprland knows, read from its LuaLS stub ("---@field ['general.gaps_in'] ...").
local function load_option_keys(path)
    local f = path and io.open(path, "r")
    if not f then return nil end
    local keys, prefixes = {}, {}
    for line in f:lines() do
        local key = line:match("^%-%-%-@field %['([%w%._]+)'%]")
        if key then
            keys[key] = true
            local prefix = key:match("^(.*)%.[^.]+$")
            while prefix do
                prefixes[prefix] = true
                prefix = prefix:match("^(.*)%.[^.]+$")
            end
        end
    end
    f:close()
    return { keys = keys, prefixes = prefixes }
end

------------------------------------------------------------------------------
-- Filesystem: virtual files and directories, plus read-only real trees
------------------------------------------------------------------------------

local function real_kind(p)
    local f = io.open(p, "r")
    if not f then return nil end
    local _, _, code = f:read(0)
    f:close()
    return code == 21 and "dir" or "file"
end

local function shq(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

local function new_fs(files, dirs, real)
    local fs = { files = {}, dirs = {} }
    local function add_dir(d)
        while d and d ~= "" and not fs.dirs[d] do
            fs.dirs[d] = true
            d = d:match("^(.*)/[^/]*$")
        end
    end
    fs.dirs["/"] = true
    for raw, content in pairs(files) do
        local p = normalize_path(raw)
        fs.files[p] = content
        add_dir(dirname(p))
    end
    for _, d in ipairs(dirs) do add_dir(normalize_path(d)) end
    local roots = {}
    for i, r in ipairs(real) do roots[i] = normalize_path(r) end
    local function in_real(p)
        for _, r in ipairs(roots) do
            if p == r or p:sub(1, #r + 1) == r .. "/" then return true end
        end
        return false
    end
    function fs.kind(p)
        p = normalize_path(p)
        if fs.files[p] then return "file" end
        if fs.dirs[p] then return "dir" end
        if in_real(p) then return real_kind(p) end
    end
    function fs.is_file(p) return fs.kind(p) == "file" end
    function fs.is_dir(p) return fs.kind(p) == "dir" end
    function fs.read(p)
        p = normalize_path(p)
        if fs.files[p] then return fs.files[p] end
        if in_real(p) and real_kind(p) == "file" then
            local f = io.open(p, "rb")
            local s = f:read("a")
            f:close()
            return s
        end
    end
    function fs.list(d)
        d = normalize_path(d)
        local seen, out = {}, {}
        local function add(name)
            if not seen[name] then seen[name], out[#out + 1] = true, name end
        end
        local prefix = d == "/" and "/" or d .. "/"
        for p in pairs(fs.files) do
            local rest = p:sub(1, #prefix) == prefix and p:sub(#prefix + 1)
            if rest and rest ~= "" then add(rest:match("^[^/]+")) end
        end
        for p in pairs(fs.dirs) do
            local rest = p:sub(1, #prefix) == prefix and p:sub(#prefix + 1)
            if rest and rest ~= "" then add(rest:match("^[^/]+")) end
        end
        if in_real(d) and real_kind(d) == "dir" then
            local h = io.popen("ls -1A -- " .. shq(d) .. " 2>/dev/null")
            for name in h:lines() do add(name) end
            h:close()
        end
        table.sort(out)
        return out
    end
    -- A file created (or replaced) while Hyprland runs, e.g. a package installed after the load.
    function fs.write(p, content)
        p = normalize_path(p)
        fs.files[p] = content
        add_dir(dirname(p))
    end
    return fs
end

-- A read-only file object over a string.
local function string_file(content)
    local f, pos = {}, 1
    function f:read(fmt, ...)
        fmt = fmt or "l"
        if type(fmt) == "number" then
            if pos > #content then return nil end
            local s = content:sub(pos, pos + fmt - 1)
            pos = pos + fmt
            return s
        end
        fmt = fmt:gsub("^%*", "")
        local r
        if fmt:sub(1, 1) == "a" then
            r, pos = content:sub(pos), #content + 1
        elseif fmt:sub(1, 1) == "l" or fmt:sub(1, 1) == "L" then
            if pos > #content then return nil end
            local e = content:find("\n", pos, true)
            local line = content:sub(pos, e or #content)
            pos = (e or #content) + 1
            r = fmt:sub(1, 1) == "l" and line:gsub("\n$", "") or line
        elseif fmt:sub(1, 1) == "n" then
            local num, rest = content:match("^%s*([%-%+]?[%d%.eExX]+)()", pos)
            if not num then return nil end
            pos = rest
            r = tonumber(num)
        end
        if select("#", ...) > 0 then return r, self:read(...) end
        return r
    end
    function f:lines(fmt) return function() return self:read(fmt or "l") end end
    function f:close() return true end
    function f:seek(whence, off)
        whence, off = whence or "cur", off or 0
        if whence == "set" then pos = off + 1 elseif whence == "end" then pos = #content + off + 1 else pos = pos + off end
        return pos - 1
    end
    function f:write() return nil, "read-only", 9 end
    function f:setvbuf() return true end
    function f:flush() return true end
    return f
end

------------------------------------------------------------------------------
-- The emulator
------------------------------------------------------------------------------

function M.new(opts)
    opts = opts or {}
    local sim = {}
    local fs = new_fs(opts.files or {}, opts.dirs or {}, opts.real or {})
    local penv = {}
    for k, v in pairs(opts.env or {}) do penv[k] = tostring(v) end
    local main = normalize_path(opts.main or ((penv.HOME or "/home/user") .. "/.config/hypr/hyprland.lua"))
    local option_keys = opts.stubs ~= false and load_option_keys(opts.stubs or M.STUBS) or nil
    -- The outputs and workspaces given are checked now, so a fixture's invented key fails the test
    -- that builds the sim, not a config that reads them later.
    for i, o in ipairs(opts.outputs or {}) do check_fields(HANDLE_TYPES.monitor, o, ("hyprsim.new: outputs[%d]"):format(i)) end
    for i, w in ipairs(opts.workspaces or {}) do check_fields(HANDLE_TYPES.workspace, w, ("hyprsim.new: workspaces[%d]"):format(i)) end
    if opts.active_workspace then check_fields(HANDLE_TYPES.workspace, opts.active_workspace, "hyprsim.new: active_workspace") end
    for i, w in ipairs(opts.windows or {}) do
        if w.workspace then check_fields(HANDLE_TYPES.workspace, w.workspace, ("hyprsim.new: windows[%d].workspace"):format(i)) end
    end
    local state, env
    local files_stack, when = {}, "load"
    sim.fs = fs

    local function new_state()
        return {
            errors = {}, binds = {}, window_rules = {}, layer_rules = {}, workspace_rules = {},
            named = { window = {}, layer = {} }, options = {}, option_writes = {}, env_calls = {},
            execs = {}, events = {}, notifications = {}, gestures = {}, gesture_calls = {}, monitors = {}, monitor_order = {},
            calls = {}, violations = {}, globals = {}, tracked = {}, tracked_set = {}, prints = {},
            submaps = {}, stderr = {}, runtime_errors = {}, dispatched = {}, emergency = false,
        }
    end

    local function add_error(msg) state.errors[#state.errors + 1] = tostring(msg) end
    local function owner() return files_stack[#files_stack] or "?" end
    local function violation(kind, detail)
        state.violations[#state.violations + 1] = { kind = kind, detail = detail, owner = owner() }
    end
    local function track(p)
        if not state.tracked_set[p] then state.tracked_set[p], state.tracked[#state.tracked + 1] = true, p end
    end

    local function load_chunk(path, chunk_env, mode)
        local content = fs.read(path)
        if not content then return nil, "cannot open " .. path end
        return load(content, "@" .. path, mode or "bt", chunk_env)
    end

    ------------------------------------------------------------------ require
    local function is_explicit(name)
        return name:sub(1, 1) == "/" or name:sub(1, 2) == "./" or name:sub(1, 3) == "../" or name:sub(1, 2) == "~/"
    end
    local function has_glob(name) return name:find("[%*%?%[]") ~= nil end
    local function absolute(name)
        if name:sub(1, 2) == "~/" then return normalize_path((penv.HOME or "") .. name:sub(2)) end
        if name:sub(1, 1) == "/" then return normalize_path(name) end
        return normalize_path(dirname(main) .. "/" .. name)
    end
    local function resolve_explicit(name)
        local base = absolute(name)
        local candidates = { base }
        if not base:match("%.lua$") then candidates[#candidates + 1] = base .. ".lua" end
        candidates[#candidates + 1] = base .. "/init.lua"
        for _, c in ipairs(candidates) do
            if fs.is_file(c) then return c end
        end
    end
    local function searchpath(name, path)
        local tried = {}
        local rel = name:gsub("%.", "/")
        for template in path:gmatch("[^;]+") do
            local p = template:gsub("%?", (rel:gsub("%%", "%%%%")))
            if fs.is_file(p) then return normalize_path(p) end
            tried[#tried + 1] = "\n\tno file '" .. p .. "'"
        end
        return nil, table.concat(tried)
    end

    local function raw_require(name)
        local loaded = env.package.loaded
        if loaded[name] then return loaded[name] end
        local loader, data
        local pre = env.package.preload[name]
        if pre then
            loader, data = pre, ":preload:"
        else
            local path, tried
            if type(name) == "string" and is_explicit(name) and not has_glob(name) then path = resolve_explicit(name) end
            if not path then path, tried = searchpath(tostring(name), env.package.path) end
            if not path then
                error(("module '%s' not found:\n\tno field package.preload['%s']%s"):format(name, name, tried or ""), 0)
            end
            track(path)
            local chunk, err = load_chunk(path, env)
            if not chunk then error(("error loading module '%s' from file '%s':\n\t%s"):format(name, path, err), 0) end
            loader, data = chunk, path
        end
        files_stack[#files_stack + 1] = data == ":preload:" and ("preload:" .. name) or data
        local ok, res = pcall(loader, name, data)
        files_stack[#files_stack] = nil
        if not ok then error(res, 0) end
        if res ~= nil then loaded[name] = res end
        if loaded[name] == nil then loaded[name] = true end
        return loaded[name], data
    end

    local function glob_match(glob, name)
        if name:sub(1, 1) == "." and glob:sub(1, 1) ~= "." then return false end
        local pat = glob:gsub("[%^%$%(%)%%%.%]%+%-]", "%%%0"):gsub("%*", "[^/]*"):gsub("%?", "[^/]")
        pat = pat:gsub("%[!", "[^")
        return name:match("^" .. pat .. "$") ~= nil
    end

    local function require_wildcard(name)
        local loaded = env.package.loaded
        if loaded[name] then return loaded[name] end
        local pattern = absolute(name)
        local dir, glob = pattern:match("^(.*)/([^/]*)$")
        if has_glob(dir) then error("hyprsim: only the last path component may hold a wildcard: " .. name) end
        if fs.is_dir(dir) then track(dir) end
        local any, paths = false, {}
        for _, n in ipairs(fs.is_dir(dir) and fs.list(dir) or {}) do
            if glob_match(glob, n) then
                any = true
                if fs.is_file(dir .. "/" .. n) then paths[#paths + 1] = normalize_path(dir .. "/" .. n) end
            end
        end
        if not any then error(("module '%s' not found: wildcard found no match"):format(name), 0) end
        if #paths == 0 then error(("module '%s' not found: wildcard found no regular file matches"):format(name), 0) end
        table.sort(paths)
        local result = {}
        for i, p in ipairs(paths) do
            track(p)
            local ok, res = pcall(raw_require, p)
            if ok then
                result[i] = res
            else
                add_error(('require("%s"): %s'):format(p, tostring(res)))
                result[i] = {}
            end
        end
        loaded[name] = result
        return result
    end

    local function safe_require(name, ...)
        if type(name) == "string" and is_explicit(name) and has_glob(name) then return require_wildcard(name) end
        local r = table.pack(pcall(raw_require, name, ...))
        if r[1] then return table.unpack(r, 2, r.n) end
        local err = tostring(r[2])
        local prefix = ("module '%s' not found"):format(tostring(name))
        -- re-raised like Lua's own: with the position of the require() call
        if err:sub(1, #prefix) == prefix then error(err, 2) end
        if type(name) == "string" and name ~= "" then
            add_error(('require("%s"): %s'):format(name, err))
        else
            add_error("require: " .. err)
        end
        local fallback = {}
        if type(name) == "string" and name ~= "" then env.package.loaded[name] = fallback end
        return fallback
    end

    ------------------------------------------------------------------ hl
    local function dispatcher_text(path, args)
        local a = args[1]
        local s = a == nil and "" or (type(a) == "table" and serialize(a) or tostring(a))
        return path .. "{" .. s .. "}"
    end
    local function build_dsp()
        local dsp = {}
        local function leaf(path) return function(...) return { kind = "dispatcher", text = dispatcher_text(path, { ... }) } end end
        for name, sub in pairs(M.DISPATCHERS) do
            if sub == true then
                dsp[name] = leaf(name)
            else
                dsp[name] = {}
                for _, fn in ipairs(sub) do dsp[name][fn] = leaf(name .. "." .. fn) end
            end
        end
        return dsp
    end

    -- Hyprland's message for a string outside the option's choices (LuaBindingsConfigRules.cpp hlConfig,
    -- ConfigValues.hpp strChoice), nil when the value is accepted or the option has no choices here.
    local function bad_choice(key, value)
        local choices = active.choices and active.choices[key]
        if not choices then return nil end
        for _, c in ipairs(choices) do
            if c:sub(-1) == "*" then
                if type(value) == "string" and value:sub(1, #c - 1) == c:sub(1, -2) then return nil end
            elseif value == c then
                return nil
            end
        end
        local quoted = {}
        for i, c in ipairs(choices) do quoted[i] = '"' .. c .. '"' end
        return ("hl.config: error setting '%s': bad value \"%s\", allowed values are: %s")
            :format(key, tostring(value), table.concat(quoted, ", "))
    end

    local function set_option(key, value)
        local why = bad_choice(key, value)
        if why then return add_error(why) end
        state.options[key] = { value = value, owner = owner() }
        local w = state.option_writes[key] or {}
        w[#w + 1] = owner()
        state.option_writes[key] = w
    end

    local function is_map(t)
        for k in pairs(t) do if type(k) ~= "string" then return false end end
        return next(t) ~= nil
    end

    local function flatten(prefix, t)
        for _, k in ipairs(sorted_keys(t)) do
            local v = t[k]
            local key = prefix == "" and tostring(k) or (prefix .. "." .. tostring(k))
            -- Plugins register their options (plugin.<name>.<key>) at run time: the stub lists none of
            -- them, so neither they nor the section "plugin" itself are checked against it.
            if option_keys and key ~= "plugin" and key:sub(1, 7) ~= "plugin." then
                if option_keys.keys[key] then
                    set_option(key, v)
                elseif type(v) == "table" and option_keys.prefixes[key] then
                    flatten(key, v)
                else
                    add_error(("hl.config: unknown config option '%s'"):format(key))
                end
            elseif type(v) == "table" and is_map(v) and v.colors == nil then
                flatten(key, v)
            else
                set_option(key, v)
            end
        end
    end

    local function rule_handle(rule)
        return {
            is_enabled = function() return rule.enabled end,
            set_enabled = function(_, b) rule.enabled = b and true or false end,
        }
    end

    local function add_rule(kind, spec)
        local fname = "hl." .. kind .. "_rule"
        if type(spec) ~= "table" then return add_error(fname .. ": expected a table") end
        local list = kind == "window" and state.window_rules or state.layer_rules
        local named = state.named[kind]
        for k in pairs(spec) do
            local ok = k == "name" or k == "match" or k == "enabled"
                or (kind == "window" and (STATIC_EFFECTS[k] or DYNAMIC_EFFECTS[k]))
                or (kind == "layer" and LAYER_EFFECTS[k])
            if not ok then return add_error(("%s: unknown field '%s'"):format(fname, tostring(k))) end
        end
        for k in pairs(spec.match or {}) do
            local ok = (kind == "window" and WINDOW_PROPS[k]) or (kind == "layer" and k == "namespace")
            if not ok then return add_error(("%s: unknown match '%s'"):format(fname, tostring(k))) end
        end
        local rule = spec.name ~= nil and named[spec.name]
        if not rule then
            rule = { kind = kind, name = spec.name, match = {}, effects = {}, enabled = true, owner = owner() }
            list[#list + 1] = rule
            if spec.name ~= nil then named[spec.name] = rule end
        end
        rule.enabled = spec.enabled == nil or spec.enabled == true
        for k, v in pairs(spec.match or {}) do rule.match[k] = v end
        -- Hyprland appends an upsert's effects to the rule's list (both values stay, applied in order).
        rule.effect_list = rule.effect_list or {}
        for k, v in pairs(spec) do
            if k ~= "name" and k ~= "match" and k ~= "enabled" then
                rule.effects[k] = v
                rule.effect_list[#rule.effect_list + 1] = { key = k, value = v }
            end
        end
        return rule_handle(rule)
    end

    local function build_hl()
        local hl = {}
        local submaps = {}
        local function current_submap() return submaps[#submaps] or "" end

        hl.dsp = build_dsp()

        function hl.bind(keys, action, bopts)
            local parsed, err = M.parse_combo(keys)
            if not parsed then return add_error("hl.bind: " .. err) end
            local text
            if type(action) == "function" then
                text = "function"
            elseif type(action) == "table" and action.kind == "dispatcher" then
                text = action.text
            else
                return add_error("hl.bind: bad argument 2: expected a dispatcher or a function")
            end
            bopts = bopts or {}
            local flags, unknown = {}, {}
            for _, f in ipairs(M.BIND_FLAGS) do flags[f] = bopts[f] == true end
            for k in pairs(bopts) do
                if not BIND_OPTS[k] then unknown[#unknown + 1] = tostring(k) end
            end
            table.sort(unknown)
            if flags.click and flags.drag then return add_error("hl.bind: click and drag are exclusive") end
            if flags.click or flags.drag then flags.release = true end
            if (flags.long_press or flags.release) and flags.repeating then
                return add_error("hl.bind: long_press / release is incompatible with repeat")
            end
            local mouse = text == "window.drag{}" or text == "window.resize{}"
            if mouse and (flags.repeating or flags.release or flags.locked) then return add_error("hl.bind: mouse is exclusive") end
            local desc = bopts.description or bopts.desc
            local b = {
                key = keys, combo = parsed.text, modmask = parsed.modmask, keyname = parsed.key, keys = parsed.keys,
                submap = current_submap(), dispatcher = text, action = action, flags = flags, mouse = mouse,
                description = type(desc) == "string" and desc or "", unknown_opts = unknown, owner = owner(),
            }
            state.binds[#state.binds + 1] = b
            return setmetatable({}, { __index = function(_, k)
                if k == "unbind" or k == "remove" or k == "set_enabled" or k == "is_enabled" then
                    return function() violation("bind handle", k .. " on " .. parsed.text) end
                end
                return b[k]
            end })
        end

        -- Removes every bind, in every submap, whose combo text is `keys`, or the same once spaces
        -- are removed and case is ignored (KeybindManager::removeKeybind(displayKeys)): the
        -- modifier order counts. The text is not parsed.
        function hl.unbind(keys)
            if keys == "all" then state.binds = {}; return end
            if type(keys) ~= "string" and type(keys) ~= "number" then
                return add_error("unbind: bad argument 1: expected a string")
            end
            keys = tostring(keys)
            local function loose(s) return (s:gsub(" ", ""):lower()) end
            local want, keep = loose(keys), {}
            for _, b in ipairs(state.binds) do
                if not (b.key == keys or loose(b.key) == want) then keep[#keep + 1] = b end
            end
            state.binds = keep
        end

        function hl.define_submap(name, a, b)
            local fn = type(a) == "function" and a or b
            if type(fn) ~= "function" then return add_error("define_submap: expected a function") end
            state.submaps[name] = true
            submaps[#submaps + 1] = name
            local ok, err = pcall(fn)
            submaps[#submaps] = nil
            if not ok then add_error(('hl.define_submap: error in submap "%s": %s'):format(name, tostring(err))) end
        end

        function hl.config(t)
            if type(t) ~= "table" then return add_error("hl.config: expected a table") end
            flatten("", t)
        end

        function hl.get_config(key)
            local o = state.options[(tostring(key):gsub(":", "."))]
            if o then return o.value end
        end

        function hl.env(name, value)
            if type(name) ~= "string" or value == nil then return add_error("hl.env: expected a name and a value") end
            penv[name] = tostring(value)
            state.env_calls[#state.env_calls + 1] = { name = name, value = tostring(value), owner = owner() }
        end

        function hl.window_rule(spec) return add_rule("window", spec) end
        function hl.layer_rule(spec) return add_rule("layer", spec) end

        function hl.workspace_rule(spec)
            if type(spec) ~= "table" then return add_error("hl.workspace_rule: expected a table") end
            for k in pairs(spec) do
                if not WORKSPACE_FIELDS[k] then return add_error(("hl.workspace_rule: unknown field '%s'"):format(tostring(k))) end
            end
            local rule = { spec = spec, enabled = spec.enabled ~= false, owner = owner() }
            state.workspace_rules[#state.workspace_rules + 1] = rule
            return rule_handle(rule)
        end

        function hl.monitor(spec)
            if type(spec) ~= "table" or type(spec.output) ~= "string" then return add_error("hl.monitor: expected { output = ... }") end
            local m = state.monitors[spec.output]
            if not m then
                m = {}
                state.monitors[spec.output] = m
                state.monitor_order[#state.monitor_order + 1] = spec.output
            end
            for k, v in pairs(spec) do m[k] = v end
        end

        -- Hyprland's list of gestures (state.gestures) and every call (state.gesture_calls, with its
        -- result: "added", "removed", "refused" or "error"). A refusal is a config error, not a Lua
        -- error, like Hyprland's.
        function hl.gesture(spec)
            local call = { spec = spec, owner = owner() }
            state.gesture_calls[#state.gesture_calls + 1] = call
            local function fail(msg)
                call.result = call.result or "error"
                return add_error("hl.gesture: " .. msg)
            end
            if type(spec) ~= "table" then return fail('expected a table, e.g. { fingers = 3, direction = "horizontal", action = "workspace" }') end
            local fingers = spec.fingers
            if math.type(fingers) ~= "integer" and not (type(fingers) == "number" and fingers == math.floor(fingers)) then
                return fail("fingers: expected an integer")
            end
            if fingers < 2 or fingers > 9 then return fail("fingers: value out of range 2..9") end
            if type(spec.direction) ~= "string" and type(spec.direction) ~= "number" then return fail("direction: expected a string") end
            local dir = GESTURE_DIRS[tostring(spec.direction):lower()]
            if not dir then return fail(('invalid direction "%s"'):format(tostring(spec.direction))) end
            local a, kind = spec.action, nil
            if type(a) == "function" then
                kind = "function"
            elseif type(a) == "table" then
                for _, k in ipairs({ "start", "update", "finish" }) do
                    if a[k] ~= nil and type(a[k]) ~= "function" then return fail("action." .. k .. " must be a function") end
                end
                if a.start == nil and a.update == nil and a.finish == nil then
                    return fail("action callback table must define at least one of start, update, end, or finish")
                end
                kind = "callbacks"
            end
            for _, k in ipairs({ "zoom_level", "workspace_name", "mode", "mods" }) do
                if spec[k] ~= nil and type(spec[k]) ~= "string" and type(spec[k]) ~= "number" then
                    return fail(('field "%s": string type requires a string'):format(k))
                end
            end
            local mask = spec.mods ~= nil and gesture_mod_mask(spec.mods) or 0
            local scale = 1
            if spec.scale ~= nil then
                if type(spec.scale) ~= "number" then return fail('field "scale": expected a number') end
                if spec.scale < 0.1 or spec.scale > 10 then return fail('field "scale": value out of range 0.1..10') end
                scale = spec.scale
            end
            local inhibit = false
            if spec.disable_inhibit ~= nil then
                if type(spec.disable_inhibit) ~= "boolean" then return fail('field "disable_inhibit": expected a boolean') end
                inhibit = spec.disable_inhibit
            end
            if kind == nil then
                if type(a) ~= "string" then return fail("action: expected a string") end
                if a == "unset" then
                    for i, g in ipairs(state.gestures) do
                        if g.fingers == fingers and g.direction == dir and g.modmask == mask and g.scale == scale
                            and g.disable_inhibit == inhibit then
                            table.remove(state.gestures, i)
                            call.result = "removed"
                            return
                        end
                    end
                    return fail("Can't remove a non-existent gesture")
                end
                if not GESTURE_ACTIONS[a] then return fail(('unknown action "%s"'):format(a)) end
                kind = "native"
            end
            local axis = GESTURE_AXIS[dir]
            for _, g in ipairs(state.gestures) do
                if g.fingers == fingers and g.modmask == mask and (g.direction == axis or g.direction == dir
                    or ((axis == "VERTICAL" or axis == "HORIZONTAL") and g.direction == "SWIPE")) then
                    call.result = "refused"
                    return fail(("Gesture will be overshadowed by a previous gesture. Previous %s shadows new %s"):format(g.direction, dir))
                end
            end
            state.gestures[#state.gestures + 1] = { spec = spec, owner = owner(), fingers = math.tointeger(fingers), direction = dir,
                modmask = mask, scale = scale, disable_inhibit = inhibit, kind = kind, action = a }
            call.result = "added"
        end

        function hl.exec_cmd(cmd, rules)
            if type(cmd) ~= "string" or cmd == "" then return add_error("hl.exec_cmd: expected command as first argument") end
            state.execs[#state.execs + 1] = { cmd = cmd, rules = rules, when = when, owner = owner() }
        end

        function hl.on(event, cb)
            local list = state.events[event] or {}
            state.events[event] = list
            local sub = { cb = cb, active = true, owner = owner() }
            list[#list + 1] = sub
            return {
                is_active = function() return sub.active end,
                remove = function() sub.active = false end,
            }
        end

        function hl.timer(_, topts)
            violation("hl.timer", serialize(topts))
            return { set_enabled = function() end, is_enabled = function() return false end, set_timeout = function() end }
        end

        function hl.dispatch(d)
            if type(d) == "function" then return d() end -- Hyprland runs a Lua function it is given
            state.dispatched[#state.dispatched + 1] = type(d) == "table" and d.text or tostring(d)
        end

        hl.notification = {
            create = function(n)
                state.notifications[#state.notifications + 1] = { text = type(n) == "table" and n.text or "", opts = n, owner = owner() }
                return { dismiss = function() end, is_alive = function() return true end, set_text = function() end }
            end,
            get = function() return {} end,
        }
        -- opts.plugins = { "name", ... }: plugins already loaded; hl.plugin.<name>.<fn>(...) is recorded in calls.
        local loaded = {}
        for _, name in ipairs(opts.plugins or {}) do
            loaded[name] = setmetatable({}, { __index = function(_, fn)
                return function(...) state.calls[#state.calls + 1] = { fn = "plugin." .. name .. "." .. fn, args = { ... }, owner = owner() } end
            end })
        end
        hl.plugin = setmetatable({}, { __index = function(_, k)
            if k == "load" then return function(...) state.calls[#state.calls + 1] = { fn = "plugin.load", args = { ... }, owner = owner() } end end
            return loaded[k]
        end })
        hl.layout = { register = function(name) state.calls[#state.calls + 1] = { fn = "layout.register", args = { name }, owner = owner() } end }

        for _, fn in ipairs({ "animation", "curve", "device", "permission", "clear_crashed_lockscreen",
            "exec_scheduled_prop_refresh_immediately" }) do
            hl[fn] = function(...) state.calls[#state.calls + 1] = { fn = fn, args = { ... }, owner = owner() } end
        end

        function hl.version() return M.VERSION end
        function hl.get_current_submap() return current_submap() end
        function hl.get_last_workspace() return nil end
        function hl.get_active_special_workspace() return nil end
        function hl.get_workspace() return nil end
        -- opts.outputs: the outputs already there, as { name, description, physical_width,
        -- physical_height, dpms_status, ... } (any key of hyprsim.handle_keys("monitor")). They reach
        -- the config as monitor handles (a userdata, like Hyprland's), a fresh copy of the fields each call.
        local function output_handle(name)
            for _, o in ipairs(opts.outputs or {}) do
                if o.name == name then return copy_handle("monitor", o) end
            end
            return M.handle("monitor", { name = name }) -- not listed: a handle that knows its name only
        end
        -- opts.workspaces: the workspaces already there, as { id, name, special, monitor = the
        -- output's name }. They reach the config as workspace handles, whose monitor is the handle of
        -- that output, or nil for a workspace on none.
        local function workspace_handle(w)
            local fields = {}
            for k, v in pairs(w) do fields[k] = v end
            fields.monitor = w.monitor and output_handle(w.monitor) or nil
            return M.handle("workspace", fields)
        end
        function hl.get_workspaces()
            local out = {}
            for i, w in ipairs(opts.workspaces or {}) do out[i] = workspace_handle(w) end
            return out
        end
        -- opts.active_workspace: the focused output's active workspace, same fields as opts.workspaces;
        -- workspace 1 without it.
        function hl.get_active_workspace() return workspace_handle(opts.active_workspace or { id = 1, name = "1" }) end
        function hl.get_workspace_windows() return {} end
        function hl.get_active_window() return nil end
        function hl.get_last_window() return nil end
        function hl.get_urgent_window() return nil end
        function hl.get_window() return nil end
        -- opts.windows: the windows already there, as plain tables { address, mapped, class, ... } whose
        -- `workspace` (the fields of an opts.workspaces entry) reaches the config as a workspace handle.
        function hl.get_windows()
            local out = {}
            for i, w in ipairs(opts.windows or {}) do
                local win = {}
                for k, v in pairs(w) do win[k] = v end
                if w.workspace then win.workspace = workspace_handle(w.workspace) end
                out[i] = win
            end
            return out
        end
        function hl.get_active_monitor() return nil end
        function hl.get_monitor() return nil end
        function hl.get_monitor_at() return nil end
        function hl.get_monitor_at_cursor() return nil end
        function hl.get_monitors()
            local out = {}
            for i, o in ipairs(opts.outputs or {}) do out[i] = copy_handle("monitor", o) end
            return out
        end
        function hl.get_layers() return {} end
        function hl.get_loaded_plugins()
            local out = {}
            for _, name in ipairs(opts.plugins or {}) do out[#out + 1] = { name = name } end
            return out
        end
        function hl.get_cursor_pos() return { x = 0, y = 0 } end
        function hl.is_key_down() return false end
        return hl
    end

    ------------------------------------------------------------------ sandbox
    local function refuse(name)
        return function(...)
            violation(name, serialize({ ... }))
            return nil, "hyprsim: " .. name .. " is not allowed while loading the config"
        end
    end

    local function sandbox_open(path, mode)
        mode = mode or "r"
        if not mode:match("^rb?$") then
            violation("write", tostring(path))
            return nil, tostring(path) .. ": hyprsim: writing files is not allowed", 13
        end
        path = normalize_path(tostring(path))
        local kind = fs.kind(path)
        if kind == "file" then return string_file(fs.read(path)) end
        if kind == "dir" then   -- like Lua on Linux: the open succeeds, every read fails with EISDIR
            local d = string_file("")
            function d:read() return nil, path .. ": Is a directory", 21 end
            function d:lines() return function() return nil end end
            return d
        end
        return nil, path .. ": No such file or directory", 2
    end

    local function capture(list)
        return {
            write = function(self, ...)
                for _, s in ipairs({ ... }) do list[#list + 1] = tostring(s) end
                return self
            end,
            close = function() return true end, flush = function() return true end, setvbuf = function() return true end,
        }
    end

    local function build_env()
        local e = {}
        for _, name in ipairs({ "assert", "error", "ipairs", "next", "pairs", "pcall", "rawequal", "rawget", "rawlen",
            "rawset", "select", "setmetatable", "getmetatable", "tonumber", "tostring", "type", "xpcall", "_VERSION",
            "collectgarbage", "warn" }) do e[name] = _G[name] end
        -- A handle is a userdata to the config: type says so, and what takes a table refuses it, as
        -- Lua does on a real one (pairs, # and ipairs go through the handle's own metatable).
        e.type = function(...)
            if handles[(...)] then return "userdata" end
            return type(...)
        end
        for _, name in ipairs({ "next", "rawget", "rawset", "rawlen", "setmetatable" }) do
            local real = _G[name]
            e[name] = function(v, ...)
                if handles[v] then
                    error(("bad argument #1 to '%s' (table expected, got %s)"):format(name, getmetatable(v).__name), 2)
                end
                return real(v, ...)
            end
        end
        for _, lib in ipairs({ "string", "table", "math", "utf8", "coroutine" }) do
            local copy = {}
            for k, v in pairs(_G[lib]) do copy[k] = v end
            e[lib] = copy
        end
        e._G = e
        e.os = {
            getenv = function(n) return penv[n] end, time = os.time, clock = os.clock, date = os.date,
            difftime = os.difftime, execute = refuse("os.execute"), exit = refuse("os.exit"),
            remove = refuse("os.remove"), rename = refuse("os.rename"), tmpname = refuse("os.tmpname"),
            setlocale = function() return "C" end,
        }
        e.io = {
            open = sandbox_open, popen = refuse("io.popen"), type = io.type,
            lines = function(p, ...)
                local f = assert(sandbox_open(p, "r"))
                return f:lines(...)
            end,
            stdout = capture(state.prints), stderr = capture(state.stderr),
            write = function(...) return capture(state.prints):write(...) end,
            read = function() return nil end,
        }
        e.debug = { getinfo = debug.getinfo, traceback = debug.traceback }
        local config_dir = dirname(main)
        e.package = {
            path = config_dir .. "/?.lua;" .. config_dir .. "/?/init.lua;" .. DEFAULT_LUA_PATH,
            cpath = "", config = package.config, preload = {}, searchpath = searchpath,
            loaded = { string = e.string, table = e.table, math = e.math, utf8 = e.utf8, coroutine = e.coroutine,
                os = e.os, io = e.io, debug = e.debug, _G = e },
        }
        e.package.loaded.package = e.package
        e.require, e.__require = safe_require, raw_require
        e.loadfile = function(path, mode, ...)
            local chunk_env = select("#", ...) > 0 and (...) or e
            return load_chunk(normalize_path(tostring(path)), chunk_env, mode or "bt")
        end
        e.load = function(chunk, name, mode, ...)
            local chunk_env = select("#", ...) > 0 and (...) or e
            return load(chunk, name, mode or "bt", chunk_env)
        end
        e.dofile = function(path)
            violation("dofile", tostring(path))
            local chunk = assert(load_chunk(normalize_path(tostring(path)), e))
            return chunk()
        end
        e.print = function(...)
            local parts = {}
            for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
            state.prints[#state.prints + 1] = table.concat(parts, "\t")
        end
        e.hl = build_hl()
        local initial = {}
        for k in pairs(e) do initial[k] = true end
        setmetatable(e, { __newindex = function(t, k, v)
            if not initial[k] then state.globals[k] = owner() end
            rawset(t, k, v)
        end })
        return e
    end

    ------------------------------------------------------------------ load / reload
    -- Starts Hyprland (or reloads it): a syntax error in the main file keeps the previous state;
    -- otherwise everything is reset but the process environment, and the main file runs again.
    function sim.load()
        local content = fs.read(main)
        local check, err
        if content then check, err = load(content, "@" .. main, "t", {}) else err = main .. ": no such file" end
        if not check then
            state = state or new_state()
            state.errors = { tostring(err) }
            return false
        end
        state = new_state()
        env = build_env()
        sim.G = env
        track(main)
        local chunk = load(content, "@" .. main, "t", env)
        files_stack = { main }
        when = "load"
        local ok, run_err = pcall(chunk)
        files_stack = {}
        if not ok then add_error(run_err) end
        state.emergency = #state.errors > 0 and #state.binds == 0
        return ok
    end
    sim.reload = sim.load

    -- Fires an event's callbacks the way Hyprland would (e.g. "hyprland.start", once per start).
    -- The monitor events pass Hyprland's monitor object: a table given for it arrives as a handle.
    local MONITOR_EVENTS = { ["monitor.added"] = true, ["monitor.removed"] = true, ["monitor.focused"] = true }
    function sim.emit(event, ...)
        local args = table.pack(...)
        if MONITOR_EVENTS[event] and type(args[1]) == "table" and not handles[args[1]] then
            args[1] = copy_handle("monitor", args[1])
        end
        local prev_when = when
        when = "event:" .. event
        for _, sub in ipairs(state.events[event] or {}) do
            if sub.active then
                files_stack = { "event:" .. event }
                local ok, err = pcall(sub.cb, table.unpack(args, 1, args.n))
                if not ok then state.runtime_errors[#state.runtime_errors + 1] = tostring(err) end
            end
        end
        files_stack, when = {}, prev_when
    end

    -- Presses a combo: runs the matching binds (functions are called, dispatchers recorded).
    function sim.press(keys, submap)
        local parsed = assert(M.parse_combo(keys))
        local ran = {}
        local prev_when = when
        when = "bind:" .. parsed.text
        for _, b in ipairs(state.binds) do
            if b.modmask == parsed.modmask and same_keys(b.keys, parsed.keys, true) and b.submap == (submap or "") then
                files_stack = { "bind:" .. parsed.text }
                if type(b.action) == "function" then
                    local ok, err = pcall(b.action)
                    if not ok then state.runtime_errors[#state.runtime_errors + 1] = tostring(err) end
                    ran[#ran + 1] = "function"
                else
                    state.dispatched[#state.dispatched + 1] = b.dispatcher
                    ran[#ran + 1] = b.dispatcher
                end
            end
        end
        files_stack, when = {}, prev_when
        return ran
    end

    ------------------------------------------------------------------ gestures
    -- A swipe through Hyprland's recognition (CTrackpadGestures::gestureUpdate): the deltas add up
    -- until one axis passes 5 units, then the first gesture of the list on that axis, direction or
    -- any direction, with these fingers and exactly these modifiers, runs: start and update with
    -- the update that matched, update with each later one, then finish with `cancelled`. o =
    -- { fingers, mods (text, as hl.gesture reads it), updates = { { dx, dy }, ... }, cancelled }.
    -- Returns the gesture that ran (nil: none), and a function gesture runs at the end only.
    local function run_callback(f, ...)
        if type(f) ~= "function" then return end
        local ok, err = pcall(f, ...)
        if not ok then state.runtime_errors[#state.runtime_errors + 1] = tostring(err) end
    end
    local function run_gesture(g, start_event, updates, finish_event)
        local prev_when = when
        when = "gesture"
        files_stack = { "gesture" }
        if g.kind == "callbacks" then
            run_callback(g.action.start, start_event)
            for _, e in ipairs(updates) do run_callback(g.action.update, e) end
            run_callback(g.action.finish, finish_event)
        elseif g.kind == "function" then
            run_callback(g.action)
        end
        files_stack, when = {}, prev_when
        return g
    end
    local function first_match(fits, fingers, mask)
        for _, g in ipairs(state.gestures) do
            if fits(g.direction) and g.fingers == fingers and g.modmask == mask then return g end
        end
    end
    function sim.swipe(o)
        local mask = o.mods and gesture_mod_mask(o.mods) or 0
        local tx, ty, active, dir, current, start_event, updates = 0, 0, nil, nil, nil, nil, {}
        for _, u in ipairs(o.updates or {}) do
            tx, ty = tx + u[1], ty + u[2]
            if not active and (math.abs(tx) >= 5 or math.abs(ty) >= 5) then
                local axis = math.abs(tx) > math.abs(ty) and "HORIZONTAL" or "VERTICAL"
                if axis == "HORIZONTAL" then dir = tx < 0 and "LEFT" or "RIGHT" else dir = ty < 0 and "UP" or "DOWN" end
                active = first_match(function(d) return d == axis or d == dir or d == "SWIPE" end, o.fingers, mask)
                if not active then return nil end
                -- Only the workspace swipe is direction-sensitive: the others get the direction seen.
                current = (active.kind == "native" and active.action == "workspace") and active.direction or dir
                start_event = { phase = "start", direction = dir, type = "swipe", fingers = o.fingers, delta = { x = u[1], y = u[2] } }
            end
            if active then
                updates[#updates + 1] = { phase = "update", direction = current, type = "swipe", fingers = o.fingers, delta = { x = u[1], y = u[2] } }
            end
        end
        if not active then return nil end
        return run_gesture(active, start_event, updates,
            { phase = "end", direction = active.direction, type = "swipe", cancelled = o.cancelled == true })
    end
    -- A pinch the same way (gestureUpdate for pinches): nothing until the scale is 0.1 away from 1,
    -- then pinchout (fingers closing, scale below 1) or pinchin, matched with pinch too. o =
    -- { fingers, mods, scales = { absolute scale of each update }, cancelled }.
    function sim.pinch(o)
        local mask = o.mods and gesture_mod_mask(o.mods) or 0
        local active, dir, start_event, updates = nil, nil, nil, {}
        for _, sc in ipairs(o.scales or {}) do
            if not active and math.abs(sc - 1) >= 0.1 then
                dir = sc < 1 and "PINCH_OUT" or "PINCH_IN"
                active = first_match(function(d) return d == "PINCH" or d == dir end, o.fingers, mask)
                if not active then return nil end
                start_event = { phase = "start", direction = dir, type = "pinch", fingers = o.fingers, scale = sc, delta = { x = 0, y = 0 }, rotation = 0 }
            end
            if active then
                updates[#updates + 1] = { phase = "update", direction = dir, type = "pinch", fingers = o.fingers, scale = sc,
                    delta = { x = 0, y = 0 }, rotation = 0 }
            end
        end
        if not active then return nil end
        return run_gesture(active, start_event, updates,
            { phase = "end", direction = active.direction, type = "pinch", cancelled = o.cancelled == true })
    end

    ------------------------------------------------------------------ rule evaluation
    local function rule_matches(rule, win, tags)
        for k, want in pairs(rule.match) do
            if k == "tag" then
                if not tags[tostring(want)] then return false end
            elseif REGEX_PROPS[k] then
                local v = win[k]
                if v == nil and k == "initial_class" then v = win.class end
                if v == nil and k == "initial_title" then v = win.title end
                if v == nil or not M.regex_match(tostring(want), tostring(v)) then return false end
            elseif BOOL_PROPS[k] then
                if truthy(want) ~= (win[k] == true) then return false end
            elseif tostring(win[k]) ~= tostring(want) then
                return false
            end
        end
        return true
    end

    local function apply_tag(tags, spec)
        for word in tostring(spec):gmatch("%S+") do
            local op, name = word:match("^([%+%-]?)(.+)$")
            if op == "+" then tags[name] = true
            elseif op == "-" then tags[name] = nil
            else tags[name] = not tags[name] or nil end
        end
    end

    -- The effects a window gets when it maps: every enabled rule in registration order (static and
    -- dynamic effects, tags applied as they come), then, if tags changed, the static effects of
    -- the rules matching on a tag again. A tag policy registered before its tagger so gets only
    -- its static effects.
    function sim.map_window(win)
        local tags, static, dynamic, changed = {}, {}, {}, false
        for _, t in ipairs(win.tags or {}) do tags[t] = true end
        for _, r in ipairs(state.window_rules) do
            if r.enabled and rule_matches(r, win, tags) then
                for k, v in pairs(r.effects) do
                    if STATIC_EFFECTS[k] then static[k] = v
                    elseif k == "tag" then apply_tag(tags, v); changed = true
                    else dynamic[k] = v end
                end
            end
        end
        if changed then
            for _, r in ipairs(state.window_rules) do
                if r.enabled and r.match.tag ~= nil and rule_matches(r, win, tags) then
                    for k, v in pairs(r.effects) do
                        if STATIC_EFFECTS[k] then static[k] = v end
                    end
                end
            end
        end
        return { static = static, dynamic = dynamic, tags = sorted_keys(tags) }
    end

    function sim.map_layer(namespace)
        local effects = {}
        for _, r in ipairs(state.layer_rules) do
            if r.enabled and rule_matches(r, { namespace = namespace }, {}) then
                for k, v in pairs(r.effects) do effects[k] = v end
            end
        end
        return effects
    end

    ------------------------------------------------------------------ rule application (Hyprland's applicators)
    -- apply_window, update_window and apply_layer follow desktop/rule/*/…RuleApplicator.cpp and
    -- view/Window.cpp's map sequence, for rule-effect equivalence tests:
    --   map: every enabled rule, in registration order, gets its static and dynamic effects, tags
    --   applied as they come (readStaticRules); the static props are set; if a tag effect ran, the
    --   static effects of every rule matching on a tag are applied again over them
    --   (recheckStaticRules); a pinned tiled window is unpinned; the window moves to a rule's
    --   workspace; then every dynamic value is reset and re-evaluated in order against the window
    --   as it now is (propertiesChanged(ALL)).
    --   update_window: a changed property resets the dynamic values set by rules on it and
    --   re-evaluates the rules on it or setting those values (propertiesChanged(props)).
    -- A "+x" or "-x" tag effect is never undone by a re-evaluation (TagKeeper::removeDynamicTag
    -- looks for "+x*" while the tag is stored as "x*"); a toggle "x" is.
    local PROP_BIT = { class = 1, title = 2, initial_class = 4, initial_title = 8, float = 16, tag = 32,
        xwayland = 64, fullscreen = 128, pin = 256, focus = 512, group = 1024, modal = 2048,
        fullscreen_state_internal = 4096, fullscreen_state_client = 8192, workspace = 16384, content = 32768,
        xdg_tag = 65536, namespace = 131072 }
    local ALL_PROPS = 0xFFFFFFFF
    -- Dynamic effects whose property mask is replaced (not extended) by the last rule setting them.
    local MASK_ASSIGN = { border_color = true, idle_inhibit = true, opacity = true, max_size = true, min_size = true }
    local STATIC_BOOL = { fullscreen = true, maximize = true, pseudo = true, no_initial_focus = true, pin = true }

    local function rule_mask(r)
        local m = 0
        for k in pairs(r.match) do m = m | (PROP_BIT[k] or 0) end
        return m
    end
    local function effect_list(r)
        if r.effect_list then return r.effect_list end
        local list = {}
        for k, v in pairs(r.effects or {}) do list[#list + 1] = { key = k, value = v } end
        return list
    end
    local function match_text(v)                 -- how hl.*_rule turns a match value into text
        if type(v) == "boolean" then return v and "true" or "false" end
        if type(v) == "number" then return tostring(math.tointeger(v) or 0) end
        return tostring(v)
    end
    local function is_tagged(w, tag, strict)     -- CTagKeeper::isTagged
        local neg = tag:sub(1, 8) == "negative"
        local t = neg and tag:sub(10) or tag
        local hit = (w.tags[t] or (not strict and w.tags[t .. "*"])) and true or false
        return hit ~= neg
    end
    local function tag_window(w, tag)            -- CTagKeeper::applyTag(tag, dynamic = true)
        local real = tag:sub(-1) == "*" and tag or (tag .. "*")
        local op = real:sub(1, 1)
        if op == "-" then w.tags[real:sub(2)] = nil
        elseif op == "+" then w.tags[real:sub(2)] = true
        elseif w.tags[real] then w.tags[real] = nil
        else w.tags[real] = true end
    end
    local function workspace_matches(w, selector) -- CWorkspace::matchesStaticSelector: id, name:, special
        local s = selector:match("^%s*(.-)%s*$")
        local name = tostring(w.props.workspace)
        if s == "" then return true end
        if s:match("^%-?%d+$") then return name == s end
        if s:sub(1, 5) == "name:" then return name == s:sub(6) end
        if s:sub(1, 7) == "special" then return name == s end
        return false                             -- r[], w[], m[]… selectors: not emulated
    end
    local STATE_OF = { float = "floating", pin = "pinned" }
    local function window_matches(r, w)          -- CWindowRule::matches (canMatch: enabled, one match at least)
        if not r.enabled or next(r.match) == nil then return false end
        for k, want in pairs(r.match) do
            local v, ok = match_text(want), true
            if k == "tag" then ok = is_tagged(w, v, false)
            elseif k == "workspace" then ok = workspace_matches(w, v)
            elseif k == "fullscreen_state_internal" or k == "fullscreen_state_client" then ok = tonumber(v) == (w.props[k] or 0)
            elseif k == "content" then
                ok = M.regex_match(v, tostring(w.props.content_id or 0)) or M.regex_match(v, tostring(w.props.content or "none"))
            elseif k == "xdg_tag" then ok = w.props.xdg_tag ~= nil and M.regex_match(v, tostring(w.props.xdg_tag))
            elseif REGEX_PROPS[k] then ok = M.regex_match(v, tostring(w.props[k] or ""))
            elseif STATE_OF[k] then ok = truthy(v) == (w[STATE_OF[k]] == true)
            elseif BOOL_PROPS[k] then ok = truthy(v) == (w.props[k] == true) end
            if not ok then return false end
        end
        return true
    end
    local function apply_static(w, r)            -- applyStaticRule, into Hyprland's static_ fields
        local st = w.static
        for _, e in ipairs(effect_list(r)) do
            local k, v = e.key, e.value
            local empty = type(v) == "table" and next(v) == nil
            if k == "float" then st.floating = truthy(v)
            elseif k == "tile" then st.floating = not truthy(v)
            elseif k == "move" then st.center = nil; st.position = (not empty) and v or nil
            elseif k == "size" then st.size = (not empty) and v or nil
            elseif k == "center" then st.position = nil; st.center = truthy(v)
            elseif k == "suppress_event" then
                st.suppress_event = st.suppress_event or {}
                for word in tostring(v):gmatch("[^%s,]+") do st.suppress_event[#st.suppress_event + 1] = word end
            elseif STATIC_BOOL[k] then st[k] = truthy(v)
            elseif STATIC_EFFECTS[k] then st[k] = v end
        end
    end
    local function apply_dynamic(w, r)           -- applyDynamicRule; true when a tag effect ran
        local mask, tagged = rule_mask(r), false
        for _, e in ipairs(effect_list(r)) do
            local k, v = e.key, e.value
            if k == "tag" then
                w.dyn_tags[#w.dyn_tags + 1] = { raw = tostring(v), mask = mask }
                tag_window(w, tostring(v))
                tagged = true
            elseif k == "tonemap" then           -- never reset; its mask lands on no_auto_hdr
                w.values.tonemap = v
                w.masks.no_auto_hdr = (w.masks.no_auto_hdr or 0) | mask
            elseif not STATIC_EFFECTS[k] then
                w.values[k] = v
                w.masks[k] = MASK_ASSIGN[k] and mask or ((w.masks[k] or 0) | mask)
            end
        end
        return tagged
    end
    local function reset_props(w, props)         -- resetProps: the dynamic effects it cleared
        local cleared = {}
        for k, m in pairs(w.masks) do
            if m & props ~= 0 then
                cleared[k] = true
                w.masks[k] = m & ~props
                w.values[k] = nil
            end
        end
        local keep = {}
        for _, t in ipairs(w.dyn_tags) do
            if t.mask & props ~= 0 then w.tags[t.raw .. "*"] = nil else keep[#keep + 1] = t end
        end
        w.dyn_tags = keep
        return cleared
    end
    local function properties_changed(w, props)
        local cleared = reset_props(w, props)
        for _, r in ipairs(state.window_rules) do
            local touches = rule_mask(r) & props ~= 0
            if not touches then
                for _, e in ipairs(effect_list(r)) do
                    if cleared[e.key] then touches = true; break end
                end
            end
            if touches and window_matches(r, w) then apply_dynamic(w, r) end
        end
    end
    local function window_result(w)
        local seen, tags = {}, {}
        for t in pairs(w.tags) do
            local name = t:gsub("%*$", "")
            if not seen[name] then seen[name], tags[#tags + 1] = true, name end
        end
        table.sort(tags)
        local static, dynamic = {}, {}
        for k, v in pairs(w.static) do static[k] = v end
        for k, v in pairs(w.values) do dynamic[k] = v end
        return { static = static, dynamic = dynamic, tags = tags, floating = w.floating, pinned = w.pinned,
            workspace = w.props.workspace }
    end

    -- Maps a window: win = { class, title, initial_class?, initial_title?, float? (floating before
    -- rules, e.g. a dialog), xwayland?, workspace? ("1"), tags? (static tags), ... }. Returns the
    -- result { static (Hyprland's static_ fields: floating, position, size, center, pin, ...),
    -- dynamic, tags, floating, pinned, workspace } and the window, for update_window.
    function sim.apply_window(win)
        win = win or {}
        local props = {}
        for k, v in pairs(win) do props[k] = v end
        props.class, props.title = tostring(win.class or ""), tostring(win.title or "")
        props.initial_class = win.initial_class or props.class
        props.initial_title = win.initial_title or props.title
        props.workspace = tostring(win.workspace or "1")
        local w = { props = props, floating = win.float == true, pinned = win.pin == true, tags = {}, dyn_tags = {},
            values = {}, masks = {}, static = {} }
        for _, t in ipairs(win.tags or {}) do w.tags[t] = true end
        local tagged = false
        for _, r in ipairs(state.window_rules) do
            if window_matches(r, w) then
                apply_static(w, r)
                if apply_dynamic(w, r) then tagged = true end
            end
        end
        local function set_static_props()
            if w.static.floating ~= nil then w.floating = w.static.floating end
            if w.static.pin ~= nil then w.pinned = w.static.pin end
        end
        set_static_props()
        local content = w.static.content
        local recheck = (tagged and PROP_BIT.tag or 0)
            | ((content ~= nil and content ~= "none" and content ~= 0) and PROP_BIT.content or 0)
        if recheck ~= 0 then
            for _, r in ipairs(state.window_rules) do
                if rule_mask(r) & recheck ~= 0 and window_matches(r, w) then apply_static(w, r) end
            end
            set_static_props()
        end
        if w.pinned and not w.floating then w.pinned = false end
        local ws = w.static.workspace
        if type(ws) == "string" and ws ~= "" and ws ~= "unset" then
            w.props.workspace = ws:match("^(%S+)"):gsub("^name:", "")
        end
        properties_changed(w, ALL_PROPS)
        return window_result(w), w
    end

    -- A property of a mapped window changes: changes = { title = ..., class = ..., float = bool,
    -- pin = bool, workspace = ..., focus = bool, fullscreen = bool }. Returns the new result.
    local CHANGED = { title = PROP_BIT.title | PROP_BIT.class, class = PROP_BIT.title | PROP_BIT.class,
        float = PROP_BIT.float, pin = PROP_BIT.pin, workspace = PROP_BIT.workspace, focus = PROP_BIT.focus,
        fullscreen = PROP_BIT.fullscreen | PROP_BIT.fullscreen_state_internal | PROP_BIT.fullscreen_state_client }
    function sim.update_window(w, changes)
        local props = 0
        for k, v in pairs(changes) do
            if k == "float" then w.floating = v == true
            elseif k == "pin" then w.pinned = v == true
            else w.props[k] = v end
            props = props | (CHANGED[k] or 0)
        end
        if props ~= 0 then properties_changed(w, props) end
        return window_result(w)
    end

    -- The effects a layer surface gets when it maps (every layer effect is dynamic; only the
    -- namespace is matched; last matching rule wins per effect).
    function sim.apply_layer(namespace)
        local effects = {}
        for _, r in ipairs(state.layer_rules) do
            local ok = r.enabled and next(r.match) ~= nil
            if ok and r.match.namespace ~= nil then ok = M.regex_match(match_text(r.match.namespace), namespace) end
            if ok then
                for _, e in ipairs(effect_list(r)) do effects[e.key] = e.value end
            end
        end
        return effects
    end

    ------------------------------------------------------------------ accessors
    function sim.errors() return state.errors end
    function sim.binds() return state.binds end
    function sim.window_rules() return state.window_rules end
    function sim.layer_rules() return state.layer_rules end
    function sim.workspace_rules() return state.workspace_rules end
    function sim.rule(kind, name) return state.named[kind][name] end
    function sim.option(key)
        local o = state.options[key]
        return o and o.value, o and o.owner
    end
    function sim.options() return state.options end
    function sim.option_writes() return state.option_writes end
    function sim.getenv(name) return penv[name] end
    function sim.env_calls() return state.env_calls end
    function sim.execs() return state.execs end
    function sim.write_file(path, content) fs.write(path, content) end
    function sim.events() return state.events end
    function sim.notifications() return state.notifications end
    function sim.gestures() return state.gestures end
    function sim.gesture_calls() return state.gesture_calls end
    function sim.monitors() return state.monitors end
    function sim.calls() return state.calls end
    function sim.violations() return state.violations end
    function sim.globals() return state.globals end
    function sim.tracked() return state.tracked end
    function sim.prints() return state.prints end
    function sim.stderr() return state.stderr end
    function sim.runtime_errors() return state.runtime_errors end
    function sim.dispatched() return state.dispatched end
    function sim.submaps() return sorted_keys(state.submaps) end
    function sim.emergency() return state.emergency end
    function sim.main() return main end

    -- Canonical, diffable state (tests/golden/*.json are these, one element per line).
    function sim.snapshot()
        local s = {}
        s.options = {}
        for _, k in ipairs(sorted_keys(state.options)) do s.options[#s.options + 1] = { key = k, value = serialize(state.options[k].value) } end
        local set = {}
        for _, c in ipairs(state.env_calls) do set[c.name] = true end
        s.env = {}
        for _, n in ipairs(sorted_keys(set)) do s.env[#s.env + 1] = { name = n, value = penv[n] } end
        local function rules(list)
            local out = {}
            for _, r in ipairs(list) do
                local spec = { match = r.match, name = r.name, enabled = r.enabled }
                for k, v in pairs(r.effects or r.spec or {}) do spec[k] = v end
                out[#out + 1] = serialize(spec)
            end
            table.sort(out)
            return out
        end
        s.window_rules, s.layer_rules, s.workspace_rules = rules(state.window_rules), rules(state.layer_rules), rules(state.workspace_rules)
        s.execs, s.execs_at_load = {}, {}
        for _, x in ipairs(state.execs) do
            local cmd = x.cmd .. (x.rules and (" " .. serialize(x.rules)) or "")
            if x.when == "load" then s.execs_at_load[#s.execs_at_load + 1] = cmd else s.execs[#s.execs + 1] = cmd end
        end
        local groups, order = {}, {}
        for _, b in ipairs(state.binds) do
            local flags = {}
            for _, f in ipairs(M.BIND_FLAGS) do flags[f] = b.flags[f] end
            flags.mouse = b.mouse
            -- key: the text as bound, which Hyprland keeps and hl.unbind matches
            local sig = table.concat({ b.key, b.submap, b.dispatcher, serialize(flags), b.description }, "\1")
            if not groups[sig] then
                groups[sig] = { key = b.key, submap = b.submap, dispatcher = b.dispatcher, flags = flags, description = b.description, count = 0 }
                order[#order + 1] = sig
            end
            groups[sig].count = groups[sig].count + 1
        end
        table.sort(order)
        s.binds = {}
        for i, sig in ipairs(order) do s.binds[i] = groups[sig] end
        s.submaps = sim.submaps()
        s.gestures = {}
        for i, g in ipairs(state.gestures) do s.gestures[i] = M.gesture_text(g.spec) end
        s.monitors = {}
        for _, o in ipairs(sorted_keys(state.monitors)) do s.monitors[#s.monitors + 1] = serialize(state.monitors[o]) end
        s.calls = {}
        for i, c in ipairs(state.calls) do s.calls[i] = c.fn .. serialize(c.args) end
        s.notifications = {}
        for i, n in ipairs(state.notifications) do s.notifications[i] = n.text end
        s.errors = state.errors
        return s
    end

    return sim
end

return M
