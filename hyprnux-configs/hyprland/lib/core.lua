global <const> *
-- Hyprnux base loader: runs the phase table of hyprland.lua and keeps a status per file.
-- A failing file never stops the load: its error goes to Hyprland's own error list (the banner
-- and `hyprctl configerrors`). Read `hyprctl repl 'return hyprnux.report_text()'` first: it shows
-- every step, and `hyprctl eval` and `repl` clear what `configerrors` lists.

local M = {}

local KINDS = { "pkg", "dir", "data", "gen", "cfg" }   -- order of the kinds inside one phase
local LIBS = { "env", "apps", "rules", "binds" }

local function exists(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end

-- Hyprland's require lists the error of a failing module and returns {}: a module that raises
-- our message is how Lua code adds an entry to that list without stopping the load.
local function list_error(where, msg)
    local id = "hyprnux: " .. where
    package.preload[id] = function() error(msg, 0) end
    pcall(require, id)
    package.preload[id], package.loaded[id] = nil, nil
end

-- A generated data file: text only, run with an empty environment, must return a table.
local function read_data(path)
    local chunk, err = loadfile(path, "t", {})
    if not chunk then return nil, err end
    local ok, value = pcall(chunk)
    if not ok then return nil, tostring(value) end
    if type(value) ~= "table" then return nil, "must return a table, not a " .. type(value) end
    return value
end

-- One line per error; a "module not found" keeps its first line, not the ~20 paths tried.
local function one_line(msg)
    msg = tostring(msg)
    local first = msg:match("^[^\n]*")
    if first:find("module '.-' not found") then msg = first:gsub(":$", "") end
    return (msg:gsub("%s*\n%s*", " "))
end

-- Seeing a package drop-in's repo copy without installing it: a developer's own hyprland.lua sets,
-- before it requires the base,
--   hyprnux_dev = { replace = { ["50-hyprnux-shell.lua"] = "/abs/path/to/hyprnux-shell.lua" } }
-- and the dir phase of the packages folder then loads that file where the installed one of the same
-- name would load. Only that folder: the machine layer is never replaced. Every use shows in
-- report_text. Without the global this does nothing.
-- The packages folder, the only dir the dev replacements apply to. The admin's folder
-- (/etc/hyprnux/hyprland.d) is never bypassed, so no replacement may reach it. The "packages"
-- phase of hyprland.lua names this same folder (a test checks it).
M.PACKAGES_DIR = "/usr/share/hyprnux/hyprland.d"
local PACKAGES_DIR = M.PACKAGES_DIR

local function clip(v)
    v = tostring(v)
    return #v > 60 and v:sub(1, 57) .. "..." or v
end

-- The valid replacements of `dev` as { key, path } in key order, and what is wrong with the rest.
local function dev_replacements(dev)
    local entries, problems = {}, {}
    if dev == nil then return entries, problems end
    if type(dev) ~= "table" then
        problems[1] = "hyprnux_dev must be a table, not a " .. type(dev)
        return entries, problems
    end
    local replace = dev.replace
    if replace == nil then return entries, problems end
    if type(replace) ~= "table" then
        problems[1] = "hyprnux_dev.replace must be a table, not a " .. type(replace)
        return entries, problems
    end
    local keys = {}
    for key in pairs(replace) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, key in ipairs(keys) do
        local path, label = replace[key], ("replace[%q]"):format(clip(key))
        local bad
        if type(key) ~= "string" or not key:find("^%d%d%-[%w._-]+%.lua$") then
            bad = "the key must be a file name like 50-name.lua"
        elseif type(path) ~= "string" then
            bad = "the path must be a string, not a " .. type(path)
        elseif path:sub(1, 1) ~= "/" or path:sub(-4) ~= ".lua" then
            bad = "the path must be absolute and end in .lua (got " .. clip(path) .. ")"
        elseif #path > 4096 then
            bad = "the path is longer than 4096 bytes"
        elseif path:find("/%.%./", 1) then
            bad = "the path must not hold a .. segment (got " .. clip(path) .. ")"
        end
        if bad then
            problems[#problems + 1] = label .. ": " .. bad .. "; the installed file loads"
        else
            entries[#entries + 1] = { key = key, path = path }
        end
    end
    return entries, problems
end

-- Hyprland's own matching of a monitor rule's output (CMonitor::matchesStaticSelector): "desc:" is
-- a prefix of the monitor's description, anything else its name. `m` is a table or, as Hyprland
-- hands it, a userdata whose fields read through a metatable.
function M.monitor_matches(selector, m)
    local t = type(m)
    if type(selector) ~= "string" or (t ~= "table" and t ~= "userdata") then return false end
    if selector:sub(1, 5) == "desc:" then
        local prefix = selector:sub(6):match("^%s*(.-)%s*$")
        return (m.description or ""):sub(1, #prefix) == prefix
    end
    return selector ~= "" and selector == m.name
end

-- What the layers set while run() loads them: every variable set with hl.env (lib/env exports
-- them at session start), in first-set order, and every hl.monitor rule as a copy of its fields,
-- in call order (defaults/monitors reads the ones set after its own, the lid binds replay an
-- output's rule). Calls made later (event callbacks, binds) are not recorded.
local function recorder()
    local env_names, env_seen, monitor_rules = {}, {}, {}
    local rec = {}
    function rec.env_names() return table.move(env_names, 1, #env_names, 1, {}) end
    function rec.monitor_rules() return table.move(monitor_rules, 1, #monitor_rules, 1, {}) end
    -- Runs fn(...) with hl.env and hl.monitor recording, and puts them back even when it raises.
    function rec.during(fn, ...)
        local set_env, set_monitor = hl.env, hl.monitor
        hl.env = function(name, ...)
            if type(name) == "string" and not env_seen[name] then
                env_seen[name], env_names[#env_names + 1] = true, name
            end
            return set_env(name, ...)
        end
        hl.monitor = function(rule, ...)
            if type(rule) == "table" and type(rule.output) == "string" then
                local copy = {}
                for k, v in pairs(rule) do copy[k] = v end
                monitor_rules[#monitor_rules + 1] = copy
            end
            return set_monitor(rule, ...)
        end
        local ok, err = pcall(fn, ...)
        hl.env, hl.monitor = set_env, set_monitor
        if not ok then error(err, 0) end
    end
    return rec
end

function M.new(base)
    local home = os.getenv("HOME") or ""
    local xdg = os.getenv("XDG_CONFIG_HOME")
    if not xdg or xdg:sub(1, 1) ~= "/" then xdg = home .. "/.config" end
    local config = xdg .. "/hypr"
    -- The state folder (what a Hyprnux program generates for this account and nobody edits), found the
    -- way the config folder is: an unset, empty or relative XDG_STATE_HOME gives ~/.local/state.
    local state = os.getenv("XDG_STATE_HOME")
    if not state or state:sub(1, 1) ~= "/" then state = home .. "/.local/state" end

    -- User files do require("custom.x"): resolve it under ~/.config/hypr even when Hyprland
    -- opened /etc/xdg/hypr/hyprland.lua (package.path starts at the opened file's directory).
    local mine = { config .. "/?.lua", config .. "/?/init.lua" }
    local path = { mine[1], mine[2] }
    for entry in package.path:gmatch("[^;]+") do
        if entry ~= mine[1] and entry ~= mine[2] then path[#path + 1] = entry end
    end
    package.path = table.concat(path, ";")

    local api = { base = base, config = config, steps = {}, errors = {}, lib = {} }
    local seen, cache = {}, {}

    local function short(p)
        if p:sub(1, #base + 1) == base .. "/" then return p:sub(#base + 2) end
        if home ~= "" and p:sub(1, #home + 1) == home .. "/" then return "~" .. p:sub(#home + 1) end
        return p
    end

    -- Every problem of api.errors as { where, msg }, for relist_errors.
    local known = {}
    local function record(where, msg)
        known[#known + 1] = { where, msg }
        api.errors[#api.errors + 1] = where .. ": " .. msg
    end

    function api.report(where, msg)
        msg = tostring(msg)
        record(where, msg)
        list_error(where, msg)
    end

    -- `hyprctl eval` and `repl` empty Hyprland's error list: lists every problem of api.errors
    -- again, once each, as report() did (a folder's summary stands for its files' errors, which
    -- only Hyprland knew). Code run by repl calls it first (hyprnux.input.live and rescan).
    function api.relist_errors()
        for _, e in ipairs(known) do list_error(e[1], e[2]) end
    end

    local function note(phase, kind, id, status, detail)
        api.steps[#api.steps + 1] = { phase = phase, kind = kind, id = id, status = status, detail = detail }
    end

    -- Package and user code. Lua's own require (kept by Hyprland as __require) raises, so the
    -- status is exact; nested requires inside the file still go through Hyprland's safe require.
    local function code(phase, kind, file)
        local raw = __require
        local ok, res = pcall(raw or require, file)
        if not ok then
            local msg = one_line(res)
            api.report(short(file), msg)
            return note(phase, kind, file, "failed", msg)
        end
        -- Without __require, Hyprland already listed the file's error and returned {}.
        local failed = not raw and type(res) == "table" and next(res) == nil
        note(phase, kind, file, failed and "failed" or "ok")
    end

    local function optional(phase, kind, p)
        local file = config .. "/" .. p .. ".lua"
        if not exists(file) then return note(phase, kind, file, "absent") end
        code(phase, kind, file)
    end

    -- One data file, read once per load and kept (by its full path). `fresh` (a call while Hyprland
    -- runs) reads the file again, replaces the cached value and leaves a read error to the caller
    -- instead of reporting it.
    local function cached_data(file, fresh)
        local c = cache[file]
        if not c or fresh then
            c = {}
            if exists(file) then
                c.value, c.err = read_data(file)
                if c.err and not fresh then api.report(short(file), c.err) end
            end
            cache[file] = c
        end
        return c.value, c.err
    end

    -- A data file of the config folder, ~/.config/hypr/<p>.lua.
    function api.data(p, fresh)
        return cached_data(config .. "/" .. p .. ".lua", fresh)
    end

    -- A data file of the state folder, $XDG_STATE_HOME/<p>.lua (~/.local/state/<p>.lua): read as api.data
    -- reads its own, with the same cache and the same meaning of `fresh`. `state_file(p)` is its path, for
    -- a report under its short name.
    function api.state_data(p, fresh)
        return cached_data(state .. "/" .. p .. ".lua", fresh)
    end
    function api.state_file(p) return state .. "/" .. p .. ".lua" end
    api.short = short
    api.note = note

    local function dir_files(phase, d)
        local ok, res = pcall(require, d .. "/*.lua")
        if ok then
            -- One entry per file, in sorted order: {} for a file that failed (Hyprland has
            -- listed its error), true or its value otherwise.
            local failed = 0
            for _, v in ipairs(res) do
                if type(v) == "table" and next(v) == nil then failed = failed + 1 end
            end
            if failed == 0 then return note(phase, "dir", d, "ok", #res .. " file(s)") end
            local detail = ("%d file(s), %d failed"):format(#res, failed)
            record(d, detail .. " (see hyprctl repl 'return hyprnux.report_text()', then hyprctl configerrors)")
            return note(phase, "dir", d, failed == #res and "failed" or "warn", detail)
        end
        local msg = tostring(res)
        if msg:find("wildcard found no", 1, true) then return note(phase, "dir", d, "empty") end
        api.report(d, msg)
        note(phase, "dir", d, "failed", one_line(msg))
    end

    -- The replacements of the dev global, validated once per run, and the keys a dir has used.
    local dev_entries, dev_used = {}, {}

    -- The wildcard require of a folder asks `require` for each file by its full path, and a
    -- package.preload loader answers first: the replacement runs at the installed file's rank, its
    -- errors isolated by the wildcard's own pcall. The installed copy does not load, so a
    -- replacement that fails says so in its step.
    local function dir_with_replacements(phase, d)
        if d ~= PACKAGES_DIR then return dir_files(phase, d) end
        local hit = {}
        for _, e in ipairs(dev_entries) do
            package.preload[d .. "/" .. e.key] = function()
                hit[e.key], dev_used[e.key] = {}, true
                local ok, res = pcall(require, e.path)
                if not ok then
                    hit[e.key].failed = one_line(res)
                    error(res, 0)
                end
                -- Hyprland's require lists a failing file's error itself and returns {}.
                if type(res) == "table" and next(res) == nil then
                    hit[e.key].failed = "Hyprland's own error: hyprctl configerrors, before any eval or repl clears it"
                end
                return res
            end
        end
        dir_files(phase, d)
        for _, e in ipairs(dev_entries) do
            package.preload[d .. "/" .. e.key] = nil
            local h = hit[e.key]
            if h and h.failed then
                note(phase, "dir", d .. "/" .. e.key, "failed", ("replaced by %s: failed (%s)"):format(e.path, h.failed))
            elseif h then
                note(phase, "dir", d .. "/" .. e.key, "replaced", "by " .. e.path)
            end
        end
    end

    local consumers = require(base .. "/lib/consumers")
    local kinds = {
        pkg = function(phase, p) code(phase, "pkg", base .. "/" .. p) end,
        gen = function(phase, p) optional(phase, "gen", p) end,
        cfg = function(phase, p) optional(phase, "cfg", p) end,
        data = function(phase, p)
            local file = config .. "/" .. p .. ".lua"
            local value, err = api.data(p)
            if not value then return note(phase, "data", file, err and "failed" or "absent", err) end
            local consume = consumers[(p:match("[^/]+$"):gsub("-", "_"))]   -- special-workspaces: special_workspaces
            if not consume then
                api.report(short(file), "no consumer for this file")
                return note(phase, "data", file, "failed", "no consumer")
            end
            local ok, problems, unknown = pcall(consume, value, api)
            if not ok then
                api.report(short(file), problems)
                return note(phase, "data", file, "failed", one_line(problems))
            end
            for _, problem in ipairs(problems or {}) do api.report(short(file), problem) end
            -- Keys a newer writer added that this base does not know: ignored, and only noted in the
            -- step's detail (hyprnux.report_text), never reported, so no error banner.
            local extra
            if type(unknown) == "table" and #unknown > 0 then
                extra = #unknown .. " key(s) this base does not know, ignored: " .. table.concat(unknown, ", ")
            end
            if problems and #problems > 0 then
                local detail = #problems .. " problem(s)"
                return note(phase, "data", file, "warn", extra and (detail .. "; " .. extra) or detail)
            end
            note(phase, "data", file, "ok", extra)
        end,
        dir = dir_with_replacements,
    }

    -- Functions run once every phase has loaded (in the order given): a check that needs every
    -- layer's binds. A failing one is reported and the others still run.
    local after = {}
    function api.after_load(fn) after[#after + 1] = fn end

    function api.once(id)
        if seen[id] then return false end
        seen[id] = true
        return true
    end

    local rec = recorder()
    api.env_names, api.monitor_rules, api.monitor_matches = rec.env_names, rec.monitor_rules, M.monitor_matches

    local function run_phases(phases)
        local problems
        dev_entries, problems = dev_replacements(hyprnux_dev)
        for _, problem in ipairs(problems) do api.report("hyprnux_dev", problem) end
        local last = #phases   -- the last phase with the packages dir: the replacements not used by then match no file
        for i, phase in ipairs(phases) do
            if phase.dir == PACKAGES_DIR then last = i end
        end
        for i, phase in ipairs(phases) do
            local name = phase[1]
            for key in pairs(phase) do
                if key ~= 1 and not kinds[key] then api.report("hyprland.lua", ("phase %s: unknown kind '%s'"):format(name, key)) end
            end
            for _, kind in ipairs(KINDS) do
                local list = phase[kind]
                if type(list) == "string" then list = { list } end
                for _, p in ipairs(list or {}) do kinds[kind](name, p) end
            end
            if i == last then
                for _, e in ipairs(dev_entries) do
                    if not dev_used[e.key] then
                        api.report("hyprnux_dev", ("replace[%q]: no file of that name in %s; nothing replaced"):format(e.key, PACKAGES_DIR))
                    end
                end
            end
        end
        for _, fn in ipairs(after) do
            local ok, err = pcall(fn)
            if not ok then api.report("after load", one_line(err)) end
        end
    end

    function api.run(phases)
        api.phases = phases
        rec.during(run_phases, phases)
    end

    function api.report_text()
        local lines = { ("Hyprnux base %s, config %s"):format(base, config) }
        for _, s in ipairs(api.steps) do
            lines[#lines + 1] = ("%-9s %-4s %-6s %s%s"):format(s.phase, s.kind, s.status, short(s.id),
                s.detail and ("  (" .. s.detail .. ")") or "")
        end
        for _, name in ipairs(LIBS) do
            local lib = api.lib[name]
            if lib.report_lines then
                for _, line in ipairs(lib.report_lines()) do lines[#lines + 1] = line end
            end
        end
        lines[#lines + 1] = #api.errors .. " error(s) reported by the base"
        for _, e in ipairs(api.errors) do lines[#lines + 1] = "  " .. one_line(e) end
        return table.concat(lines, "\n")
    end

    for _, name in ipairs(LIBS) do api.lib[name] = require(base .. "/lib/" .. name).new(api) end
    -- hyprnux.autostart({ "app", "arg" }): lib/apps' autostart, for session.lua and custom.lua.
    api.autostart = api.lib.apps.autostart

    -- hyprnux.load_plugin({ path = "/usr/lib/<x>/<x>.so", name = "<x>" }): hl.plugin.load after the
    -- check of lib/plugins, so a plugin built for another Hyprland line, or with libraries that are
    -- gone, stays out and says so. The module loads when first used. Without it (missing, failing to
    -- load, or raising) the plugin loads directly, as it did before the check existed: the check
    -- never stops the rest of the config.
    function api.load_plugin(spec)
        if type(spec) ~= "table" or type(spec.path) ~= "string" or spec.path == "" then
            error("hyprnux.load_plugin: expects { path = \"/path/to/plugin.so\", name = ... }", 2)
        end
        local ok, plugins = pcall(require, base .. "/lib/plugins")
        if ok and type(plugins) == "table" and plugins.load then
            local ran, err = pcall(plugins.load, spec, api)
            if ran then return end
            api.report("load_plugin", one_line(err))
        end
        hl.plugin.load(spec.path)
    end
    return api
end

return M
