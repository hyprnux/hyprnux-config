-- tests/hyprsim.lua itself: the Hyprland behaviours the other tests rely on.
return function(T)
    local H = T.hyprsim
    local MAIN = "/home/u/.config/hypr/hyprland.lua"

    local function run(src, files, opts)
        files = files or {}
        files[MAIN] = src
        local sim = H.new({ env = { HOME = "/home/u" }, files = files, dirs = opts and opts.dirs,
            outputs = opts and opts.outputs, workspaces = opts and opts.workspaces })
        sim.load()
        return sim
    end

    T.test("safe require: an error inside a module is listed and {} comes back", function()
        local sim = run('local m = require("bad")\nhl.env("TYPE", type(m) .. tostring(next(m)))', {
            ["/home/u/.config/hypr/bad.lua"] = 'error("boom")',
        })
        T.eq(sim.getenv("TYPE"), "tablenil")
        T.eq(sim.errors(), { 'require("bad"): /home/u/.config/hypr/bad.lua:1: boom' })
    end)

    T.test("safe require: 'module not found' is raised, so pcall can catch it", function()
        local sim = run('local ok, err = pcall(require, "nope")\nhl.env("R", tostring(ok) .. " " .. err:match("^[^\\n]*"))')
        T.eq(sim.getenv("R"), "false module 'nope' not found:")
        T.eq(sim.errors(), {})
    end)

    T.test("explicit paths resolve X, X.lua and X/init.lua; __require raises", function()
        local sim = run([[
require("/m/a"); require("./rel"); require("/m/dir")
local ok = pcall(__require, "/m/bad")
hl.env("RAW", tostring(ok))]], {
            ["/m/a.lua"] = 'hl.env("A", "1")',
            ["/home/u/.config/hypr/rel.lua"] = 'hl.env("REL", "1")',
            ["/m/dir/init.lua"] = 'hl.env("DIR", "1")',
            ["/m/bad.lua"] = 'error("x")',
        })
        T.eq({ sim.getenv("A"), sim.getenv("REL"), sim.getenv("DIR"), sim.getenv("RAW") }, { "1", "1", "1", "false" })
        T.eq(sim.errors(), {})
    end)

    T.test("wildcards: sorted, isolated, exact 'no match' text", function()
        local sim = run([[
local r = require("/d/*.lua")
hl.env("N", tostring(#r))
local ok, err = pcall(require, "/none/*.lua")
hl.env("E", err)
local ok2, err2 = pcall(require, "/empty/*.lua")
hl.env("E2", err2)]], {
            ["/d/b.lua"] = 'hl.env("O", (os.getenv("O") or "") .. "b")\nerror("b")',
            ["/d/a.lua"] = 'hl.env("O", (os.getenv("O") or "") .. "a")',
        }, { dirs = { "/empty" } })
        T.eq(sim.getenv("O"), "ab")
        T.eq(sim.getenv("N"), "2")
        T.eq(sim.getenv("E"), "module '/none/*.lua' not found: wildcard found no match")
        T.eq(sim.getenv("E2"), "module '/empty/*.lua' not found: wildcard found no match")
        T.eq(sim.errors(), { 'require("/d/b.lua"): /d/b.lua:2: b' })
    end)

    T.test("reload: fresh globals, persistent env; a syntax error keeps the previous state", function()
        local sim = run('n = (n or 0) + 1\nhl.env("N", (os.getenv("N") or "") .. n)\nhl.bind("SUPER + Q", hl.dsp.window.close(), {})')
        sim.reload()
        T.eq(sim.getenv("N"), "11")
        T.eq(#sim.binds(), 1)
        sim.fs.files[MAIN] = "hl.env("
        T.eq(sim.load(), false)
        T.eq(#sim.binds(), 1, "old binds kept")
        T.eq(#sim.errors(), 1)
    end)

    T.test("emergency mode: errors and zero binds", function()
        T.eq(run('error("x")').emergency(), true)
        T.eq(run('hl.bind("SUPER + Q", hl.dsp.window.close(), {})\nerror("x")').emergency(), false)
        T.eq(run('hl.env("A", "1")').emergency(), false)
    end)

    T.test("named rules upsert: same name, same rule; enabled = false turns it off", function()
        local sim = run([[
hl.window_rule({ name = "p:a", match = { class = "^(x)$" }, float = true })
hl.window_rule({ name = "p:a", enabled = false })
hl.layer_rule({ name = "p:l", match = { namespace = "bar" }, blur = true })
hl.layer_rule({ name = "p:l", enabled = false })
hl.window_rule({ match = { class = "^(y)$" }, float = true })
hl.window_rule({ match = { class = "^(y)$" }, float = true })]])
        T.eq(#sim.window_rules(), 3)
        T.eq(sim.rule("window", "p:a").enabled, false)
        T.eq(sim.map_window({ class = "x" }).static, {})
        T.eq(sim.map_layer("bar"), {})
        T.eq(sim.map_window({ class = "y" }).static, { float = true })
        T.eq(sim.errors(), {})
    end)

    T.test("tags: a policy after its tagger gets static and dynamic effects, one before gets static only", function()
        local sim = run([[
hl.window_rule({ name = "p:before", match = { tag = "early" }, float = true, no_blur = true })
hl.window_rule({ name = "p:tagger", match = { class = "^(app)$" }, tag = "+early" })
hl.window_rule({ name = "p:tagger2", match = { class = "^(app)$" }, tag = "+late" })
hl.window_rule({ name = "p:after", match = { tag = "late" }, center = true, opacity = "0.9" })]])
        local fx = sim.map_window({ class = "app" })
        T.eq(fx.static, { float = true, center = true })
        T.eq(fx.dynamic, { opacity = "0.9" })
        T.eq(fx.tags, { "early", "late" })
    end)

    T.test("regex: RE2 full match, alternation, classes, negative:", function()
        local cases = {
            { "^(Open File)(.*)$", "Open File - x", true },
            { "pavucontrol", "org.pulseaudio.pavucontrol", false },
            { "^(org.pulseaudio.pavucontrol|pavucontrol)$", "pavucontrol", true },
            { ".*is sharing (a window|your screen).*", "Firefox is sharing your screen.", true },
            { "^([Pp]icture[-\\s]?[Ii]n[-\\s]?[Pp]icture)(.*)$", "Picture in picture", true },
            { "^([Pp]icture[-\\s]?[Ii]n[-\\s]?[Pp]icture)(.*)$", "Picture-in-Picture", true },
            { ".*\\.exe", "game.exe", true },
            { ".*\\.exe", "gameXexe", false },
            { "^(steam_app).*", "steam_app_42", true },
            { "^()$", "", true },
            { "a{2,3}", "aaa", true },
            { "a{2,3}", "aaaa", false },
            { "negative:^(foo)$", "bar", true },
            { "negative:^(foo)$", "foo", false },
        }
        for _, c in ipairs(cases) do T.eq(H.regex_match(c[1], c[2]), c[3], c[1] .. " ~ " .. c[2]) end
    end)

    T.test("binds: Hyprland's parser, unknown options recorded, bad combos listed", function()
        local sim = run([[
local h = hl.bind("shift + SUPER + q", hl.dsp.window.close(), { description = "Window: Close", mouse = true })
hl.env("HANDLE", tostring(h ~= nil))
hl.env("BAD", tostring((hl.bind("q + SUPER", hl.dsp.window.close()))))
hl.bind("SUPER + Enter", hl.dsp.window.close())
hl.bind("SUPER + mouse:272", hl.dsp.window.drag(), { locked = true })]])
        local b = sim.binds()
        T.eq(#b, 1)
        T.eq({ b[1].combo, b[1].modmask, b[1].keyname, b[1].dispatcher }, { "SUPER + SHIFT + q", 65, "q", "window.close{}" })
        T.eq(b[1].unknown_opts, { "mouse" })
        T.eq(sim.getenv("HANDLE"), "true")
        T.eq(sim.getenv("BAD"), "nil")
        T.has(sim.errors(), "hl.bind: Modifiers must come first in the list")
        T.has(sim.errors(), 'did you mean "Return"')
        T.has(sim.errors(), "hl.bind: mouse is exclusive")
    end)

    T.test("binds: several keys held together (the key is the last), special syms alone", function()
        local combo = H.parse_combo("CTRL + Control_R + Q")
        T.eq({ combo.modmask, combo.key, combo.keys, combo.text }, { 4, "Q", { "Control_R", "Q" }, "CTRL + Control_R + Q" })
        T.eq(select(2, H.parse_combo("SUPER + mouse:272 + Q")), "Cannot combine special syms (e.g. mouse_down + Q)")
        T.eq(select(2, H.parse_combo("SUPER + Q + mouse:272")), "Cannot combine special syms (e.g. mouse_down + Q)")
        local sim = run([[
hl.bind("CTRL + Control_R + Q", hl.dsp.exec_cmd("both"))
hl.bind("CTRL + Q", hl.dsp.exec_cmd("one"))
hl.unbind("CTRL + Q")]])
        T.eq(sim.errors(), {})
        T.eq(#sim.binds(), 1)
        T.eq(sim.press("CTRL + control_r + q"), { "exec_cmd{both}" })
    end)

    T.test("binds: hl.unbind matches the bind's text (spaces and case ignored) in every submap", function()
        local sim = run([[
hl.bind("SUPER + CTRL + SHIFT + Right", hl.dsp.exec_cmd("a"))
hl.bind("CTRL + SUPER + SHIFT + Left", hl.dsp.exec_cmd("b"))
hl.define_submap("s", function() hl.bind("SUPER + F9", hl.dsp.submap("reset")) end)
hl.unbind("CTRL + SUPER + SHIFT + Right")
hl.unbind("ctrl+super+shift+left")
hl.unbind("SUPER + F9")
hl.unbind("not a combo")]])
        T.eq(sim.errors(), {})
        T.eq(#sim.binds(), 1)
        T.eq(sim.binds()[1].key, "SUPER + CTRL + SHIFT + Right")
    end)

    T.test("sandbox: writes, subprocesses, timers and dofile are violations", function()
        local sim = run([[
io.open("/tmp/x", "w")
os.execute("true")
io.popen("true")
hl.timer(function() end, { timeout = 10, type = "oneshot" })
dofile("/m/x.lua")]], { ["/m/x.lua"] = "" })
        local kinds = {}
        for _, v in ipairs(sim.violations()) do kinds[#kinds + 1] = v.kind end
        T.eq(kinds, { "write", "os.execute", "io.popen", "hl.timer", "dofile" })
    end)

    T.test("hl.config checks option names against Hyprland's stub", function()
        local sim = run('hl.config({ general = { gaps_in = 4, col = { active_border = { colors = { "a" }, angle = 1 } } }, nope = { x = 1 } })')
        T.eq(sim.option("general.gaps_in"), 4)
        T.eq(sim.option("general.col.active_border"), { colors = { "a" }, angle = 1 })
        T.has(sim.errors(), "unknown config option 'nope'")
    end)

    T.test("hl.config refuses an input.accel_profile outside adaptive, flat and custom<anything> as 0.57.1 does, hl.device does not", function()
        local function accel(value, version)
            return H.with_version(version, function()
                local sim = run(('hl.config({ input = { accel_profile = %q } })\nhl.device({ name = "m", accel_profile = %q })'):format(value, value))
                return sim.errors(), sim.option("input.accel_profile")
            end)
        end
        for _, ok in ipairs({ "adaptive", "flat", "custom", "custom 0.1000 0.0000 0.5000" }) do
            local errors, value = accel(ok, "0.57.1")
            T.eq(errors, {}, ok .. " is accepted")
            T.eq(value, ok)
        end
        for _, bad in ipairs({ "", "linear", "Custom 0.1 0 0.5", " custom" }) do
            local errors, value = accel(bad, "0.57.1")
            T.eq(errors, { 'hl.config: error setting \'input.accel_profile\': bad value "' .. bad .. '", allowed values are: "adaptive", "flat", "custom*"' }, bad .. " is refused")
            T.eq(value, nil, "the refused value is not set, and the device block raised nothing")
        end
        T.eq(accel("linear", "0.56.2"), {}, "0.56.2 never wired the validator")
    end)

    T.test("hl.config: a plugin's options are not checked against the stub, the section plugin included", function()
        local sim = run('hl.config({ plugin = { hyprnux_appmenu = { gtk3_titlebars = false } }, nope = 1 })')
        T.eq(sim.errors(), { "hl.config: unknown config option 'nope'" })
        T.eq(sim.option("plugin.hyprnux_appmenu.gtk3_titlebars"), false)
    end)

    T.test("json: round trip", function()
        local v = { a = { 1, 2, { b = "x\n\"y\"" } }, c = true, d = "é—" }
        T.eq(H.from_json(H.to_json(v)), v)
        T.eq(H.from_json('{"s":"\\u00e9\\u2014","n":-1.5e2,"z":null,"e":[]}'), { s = "é—", n = -150.0, e = {} })
    end)

    -- Monitors and workspaces are userdata to the config (LuaMonitor.cpp, LuaWorkspace.cpp).
    local OUTPUTS = { { name = "DP-1", description = "Dell U2723QE", physical_width = 600, physical_height = 340, dpms_status = false },
        { name = "eDP-1", description = "BOE", physical_width = 300, physical_height = 190, dpms_status = true } }
    local WORKSPACES = { { id = 2, name = "2", monitor = "DP-1" }, { id = 3, name = "3" }, { id = 4, name = "4", monitor = "GONE-1" },
        { id = 5, name = "5", special = true, monitor = "eDP-1" } }

    T.test("handles: the config sees monitors and workspaces as userdata that read their fields, nil for a real key the fixture gives no value", function()
        local sim = run([[
local m, ws, a = hl.get_monitors(), hl.get_workspaces(), hl.get_active_workspace()
local r = {}
r[#r + 1] = type(m[1]) .. " " .. type(ws[1]) .. " " .. type(ws[1].monitor) .. " " .. type(ws[2].monitor) .. " " .. type(a) .. " " .. type({})
r[#r + 1] = m[1].name .. " " .. tostring(m[1].dpms_status) .. " " .. m[1].physical_width .. " " .. m[2].description
r[#r + 1] = tostring(m[1].serial) .. " " .. tostring(m[1].cm) .. " " .. tostring(ws[1].monitor.vrr_active) .. " " .. tostring(ws[1].windows)
r[#r + 1] = ws[1].id .. " " .. ws[1].name .. " " .. ws[1].monitor.name .. " " .. ws[1].monitor.description
r[#r + 1] = tostring(ws[3].monitor.name) .. " " .. tostring(ws[3].monitor.physical_width) .. " " .. tostring(ws[4].special) .. " " .. a.id .. a.name
r[#r + 1] = tostring(m[1]) .. " " .. tostring(ws[1]) .. " " .. tostring(ws[1].monitor)
hl.env("R", table.concat(r, "|"))]], nil, { outputs = OUTPUTS, workspaces = WORKSPACES })
        T.eq(sim.errors(), {})
        T.eq(sim.getenv("R"), table.concat({
            "userdata userdata userdata nil userdata table",
            "DP-1 false 600 BOE",
            "nil nil nil nil",
            "2 2 DP-1 Dell U2723QE",
            "GONE-1 nil true 11",
            "HL.Monitor(0:DP-1) HL.Workspace(2:2) HL.Monitor(0:DP-1)",
        }, "|"), "listed output: its fields; unlisted: its name only; no output: nil; a real key without a value: nil")
    end)

    T.test("handles: pairs, next, rawget, rawset, rawlen, setmetatable, # and a write refuse them", function()
        local sim = run([[
local m, w = hl.get_monitors()[1], hl.get_workspaces()[1]
local function says(f, ...)
    local ok, err = pcall(f, ...)
    return ok and "no error" or (tostring(err):gsub("^%S+:%d+: ", ""))
end
local r = {}
r[#r + 1] = says(function() for _ in pairs(m) do end end)
r[#r + 1] = says(next, m)
r[#r + 1] = says(rawget, m, "name")
r[#r + 1] = says(rawset, m, "name", "x")
r[#r + 1] = says(rawlen, w)
r[#r + 1] = says(setmetatable, w, {})
r[#r + 1] = says(function() return #m end)
r[#r + 1] = says(function() m.name = "x" end)
r[#r + 1] = says(function() w.monitor = nil end)
r[#r + 1] = says(next, {})
r[#r + 1] = tostring(rawequal(m, m)) .. " " .. m.name
hl.env("R", table.concat(r, "|"))]], nil, { outputs = OUTPUTS, workspaces = WORKSPACES })
        T.eq(sim.errors(), {})
        T.eq(sim.getenv("R"), table.concat({
            "bad argument #1 to 'for iterator' (table expected, got HL.Monitor)",
            "bad argument #1 to 'next' (table expected, got HL.Monitor)",
            "bad argument #1 to 'rawget' (table expected, got HL.Monitor)",
            "bad argument #1 to 'rawset' (table expected, got HL.Monitor)",
            "bad argument #1 to 'rawlen' (table expected, got HL.Workspace)",
            "bad argument #1 to 'setmetatable' (table expected, got HL.Workspace)",
            "attempt to get length of a HL.Monitor value",
            "attempt to modify read-only hl object",
            "attempt to modify read-only hl object",
            "no error",
            "true DP-1",
        }, "|"), "a plain table still goes through next")
    end)

    T.test("handles: get_workspaces' monitor is the listed output's handle; equal ones are the same monitor or workspace", function()
        local sim = run([[
local ws, ms = hl.get_workspaces(), hl.get_monitors()
local r = {}
r[#r + 1] = tostring(ws[1].monitor == ms[1]) .. tostring(ws[1].monitor == ms[2]) .. tostring(ws[1].monitor == hl.get_workspaces()[1].monitor)
r[#r + 1] = tostring(ws[1] == hl.get_workspaces()[1]) .. tostring(ws[1] == ws[2]) .. tostring(ws[1].monitor == { name = "DP-1" })
r[#r + 1] = tostring(pcall(function() return ws[1] == ms[1] end))
hl.env("R", table.concat(r, "|"))]], nil, { outputs = OUTPUTS, workspaces = WORKSPACES })
        T.eq(sim.errors(), {})
        T.eq(sim.getenv("R"), "truefalsetrue|truefalsefalse|false")
        local fresh, again = sim.G.hl.get_monitors(), sim.G.hl.get_monitors()
        T.ok(not rawequal(fresh[1], again[1]) and fresh[1] == again[1], "a fresh handle each call, one monitor")
        T.eq(H.serialize({ fresh[1] }), "{HL.Monitor(0:DP-1)}", "dispatcher arguments and snapshots print a handle, never walk it")
        T.eq(H.to_json({ m = fresh[1] }), '{"m":"HL.Monitor(0:DP-1)"}')
    end)

    T.test("handles: sim.emit hands a monitor event's table as a handle, a handle as is, other events' tables untouched", function()
        local sim = run([[
global <const> *
global got
hl.on("monitor.added", function(m) got = m hl.env("ADDED", type(m) .. " " .. m.name .. " " .. tostring(m.physical_width)) end)
hl.on("monitor.removed", function(m) hl.env("REMOVED", type(m) .. " " .. m.name) end)
hl.on("monitor.focused", function(m) hl.env("FOCUSED", type(m) .. " " .. m.name) end)
hl.on("window.open", function(w, extra) hl.env("OPEN", type(w) .. " " .. tostring(extra)) end)]])
        T.eq(sim.errors(), {})
        sim.emit("monitor.added", { name = "DP-1", physical_width = 600 })
        sim.emit("monitor.removed", { name = "DP-2" })
        sim.emit("monitor.focused", { name = "DP-3" })
        sim.emit("window.open", { title = "x" }, "more")
        T.eq({ sim.getenv("ADDED"), sim.getenv("REMOVED"), sim.getenv("FOCUSED"), sim.getenv("OPEN") },
            { "userdata DP-1 600", "userdata DP-2", "userdata DP-3", "table more" })
        local h = H.handle("monitor", { name = "DP-9" })
        sim.emit("monitor.added", h)
        T.ok(rawequal(sim.G.got, h), "an existing handle passes through")
        T.eq(sim.runtime_errors(), {})
    end)

    -- A handle knows the keys of Hyprland's objects only (LuaMonitor.cpp, LuaWorkspace.cpp), those of the
    -- installed Hyprland, H.VERSION. The real ones answer nil to any other, so a typo goes unseen in
    -- production; the double refuses it and records the read, which T.run_case turns into a failed case.
    T.test("handles: a key the real object lacks raises, naming the kind and the key, and fails the case", function()
        local ok, err = T.run_case(function()
            return H.handle("monitor", { name = "DP-1" }).physical_widht
        end)
        T.eq(ok, false)
        T.has(err, "HL.Monitor has no key 'physical_widht' in Hyprland " .. H.VERSION .. " (LuaMonitor.cpp)")
        T.has(err, "test_hyprsim.lua:", "where it was read")
        ok, err = T.run_case(function() return H.handle("workspace", { id = 1 }).physical_width end)
        T.eq(ok, false, "a monitor's key is not a workspace's")
        T.has(err, "HL.Workspace has no key 'physical_width' in Hyprland " .. H.VERSION .. " (LuaWorkspace.cpp)")
        ok, err = T.run_case(function() return H.handle("monitor", { name = "DP-1" })[1] end)
        T.eq(ok, false, "an index is the key \"1\", which no object has")
        T.has(err, "HL.Monitor has no key '1'")
        T.eq(#H.unknown_reads, 0, "run_case takes the reads it reports off the list")
    end)

    T.test("handles: a read inside pcall is swallowed there, and still fails the case", function()
        local sim
        local ok, err = T.run_case(function()
            sim = run([[
local m = hl.get_monitors()[1]
local ok, v = pcall(function() return m.physical_widht end)
hl.env("R", tostring(ok) .. " " .. tostring(v):match("has no key '[%w_]+'"))]], nil, { outputs = OUTPUTS })
        end)
        T.eq(sim.errors(), {})
        T.eq(sim.getenv("R"), "false has no key 'physical_widht'", "the config's pcall caught the error")
        T.eq(ok, false, "the case fails all the same")
        T.has(err, "HL.Monitor has no key 'physical_widht'")
        T.has(err, MAIN .. ":2", "the line of the read in the config")
    end)

    T.test("handles: a fixture with a key the real object lacks is refused", function()
        local function refusal(f)
            local ok, err = pcall(f)
            return not ok and err or ""
        end
        T.has(refusal(function() H.handle("monitor", { name = "DP-1", physical_widht = 600 }) end),
            "HL.Monitor has no key 'physical_widht' in Hyprland " .. H.VERSION .. " (LuaMonitor.cpp): a fixture gives the real keys only")
        T.has(refusal(function() H.handle("workspace", { id = 1, width = 600 }) end), "HL.Workspace has no key 'width'")
        T.has(refusal(function() H.new({ outputs = { OUTPUTS[1], { name = "DP-2", dpms = true } } }) end),
            "hyprsim.new: outputs[2]: HL.Monitor has no key 'dpms'")
        T.has(refusal(function() H.new({ workspaces = { { id = 1, monitor = "DP-1", window_count = 2 } } }) end),
            "hyprsim.new: workspaces[1]: HL.Workspace has no key 'window_count'")
        T.has(refusal(function() run("", nil).emit("monitor.added", { name = "DP-3", bogus = 1 }) end), "has no key 'bogus'")
        T.eq(refusal(function() H.new({ outputs = OUTPUTS, workspaces = WORKSPACES }) end), "", "the real keys pass")
    end)

    -- The keys of each Hyprland the double knows, how many: a Hyprland added to hyprsim gets its counts here.
    local COUNTS = { ["0.56.2"] = { monitor = 27, workspace = 19 }, ["0.57.1"] = { monitor = 30, workspace = 19 } }

    T.test("handles: every key of the real object reads, and one the fixture gives no value reads nil, whichever known Hyprland", function()
        for _, version in ipairs(H.known_versions()) do
            T.ok(COUNTS[version], "the key counts of Hyprland " .. version .. " are not in this test")
            H.with_version(version, function()
                for _, kind in ipairs({ "monitor", "workspace" }) do
                    local keys, fields = H.handle_keys(kind), {}
                    T.eq(#keys, COUNTS[version][kind], kind .. " keys of Hyprland " .. version)
                    for _, k in ipairs(keys) do fields[k] = "value of " .. k end
                    local full, bare = H.handle(kind, fields), H.handle(kind, {})
                    for _, k in ipairs(keys) do
                        T.eq(full[k], "value of " .. k, version .. " " .. kind .. "." .. k)
                        T.eq(bare[k], nil, version .. " " .. kind .. "." .. k .. " without a value")
                    end
                end
            end)
        end
    end)

    -- The sorted key lists of a known Hyprland, { monitor = names, workspace = names }.
    local function lists_of(version)
        return H.with_version(version, function() return { monitor = H.handle_keys("monitor"), workspace = H.handle_keys("workspace") } end)
    end

    -- What the objects of 0.57.1 have that those of 0.56.2 lack, and the reverse (the C++ of both).
    local ADDED_IN_0571 = { monitor = { "enabled", "hardware_details", "mode" }, workspace = { "addressable_name" } }
    local DROPPED_IN_0571 = { monitor = {}, workspace = { "config_name" } }

    T.test("handles: the keys of 0.57.1 are those of 0.56.2 with enabled, mode, hardware_details and addressable_name added, config_name gone", function()
        local old, new = lists_of("0.56.2"), lists_of("0.57.1")
        for _, kind in ipairs({ "monitor", "workspace" }) do
            local had, has = {}, {}
            for _, k in ipairs(old[kind]) do had[k] = true end
            for _, k in ipairs(new[kind]) do has[k] = true end
            local added, dropped = {}, {}
            for _, k in ipairs(new[kind]) do if not had[k] then added[#added + 1] = k end end
            for _, k in ipairs(old[kind]) do if not has[k] then dropped[#dropped + 1] = k end end
            T.eq(added, ADDED_IN_0571[kind], kind .. " keys 0.57.1 has")
            T.eq(dropped, DROPPED_IN_0571[kind], kind .. " keys 0.57.1 lacks")
        end
    end)

    T.test("handles: a key only 0.57.1 has is refused under 0.56.2 and reads back as given under 0.57.1; config_name the other way", function()
        local FIXTURES = {
            { "monitor", "enabled", true },
            { "monitor", "mode", { width = 2560, height = 1440, refresh_rate = 59.95 } },
            { "monitor", "hardware_details", { backend = "drm", hdr = true, chroma = true, bt2020 = false, vrr_capable = true } },
            { "workspace", "addressable_name", "name:web" },
        }
        local function refusal(f)
            local ok, err = pcall(f)
            return not ok and err or ""
        end
        H.with_version("0.56.2", function()
            for _, fx in ipairs(FIXTURES) do
                local kind, key, value = table.unpack(fx)
                local spec = kind == "monitor" and { name = "DP-1" } or { id = 1 }
                local name = kind == "monitor" and "HL.Monitor" or "HL.Workspace"
                local fields = { [key] = value }
                for k, v in pairs(spec) do fields[k] = v end
                T.has(refusal(function() H.handle(kind, fields) end),
                    name .. " has no key '" .. key .. "' in Hyprland 0.56.2 (", "fixture " .. key)
                local ok, err = T.run_case(function() return H.handle(kind, spec)[key] end)
                T.eq(ok, false, "read of " .. key)
                T.has(err, name .. " has no key '" .. key .. "' in Hyprland 0.56.2 (")
            end
            T.has(refusal(function() H.new({ outputs = { { name = "DP-1", enabled = true } } }) end),
                "hyprsim.new: outputs[1]: HL.Monitor has no key 'enabled' in Hyprland 0.56.2")
            T.eq(H.handle("workspace", { id = 1, config_name = "1" }).config_name, "1", "0.56.2 reads config_name")
        end)
        H.with_version("0.57.1", function()
            for _, fx in ipairs(FIXTURES) do
                local kind, key, value = table.unpack(fx)
                local h = H.handle(kind, { [key] = value })
                T.eq(h[key], value, "0.57.1 reads " .. key)
            end
            T.has(refusal(function() H.handle("workspace", { id = 1, config_name = "1" }) end),
                "HL.Workspace has no key 'config_name' in Hyprland 0.57.1 (LuaWorkspace.cpp): a fixture gives the real keys only")
            local ok, err = T.run_case(function() return H.handle("workspace", { id = 1 }).config_name end)
            T.eq(ok, false, "read of config_name")
            T.has(err, "HL.Workspace has no key 'config_name' in Hyprland 0.57.1 (LuaWorkspace.cpp)")
            -- Through a config: the outputs are handles of the version the sim runs under.
            local sim = run([[
local m = hl.get_monitors()[1]
hl.env("R", tostring(m.enabled) .. " " .. m.mode.width .. "x" .. m.mode.height .. " " .. m.hardware_details.backend
    .. " " .. hl.version())]], nil, { outputs = { { name = "DP-1", enabled = true, mode = { width = 2560, height = 1440, refresh_rate = 60 },
        hardware_details = { backend = "drm" } } } })
            T.eq(sim.errors(), {})
            T.eq(sim.getenv("R"), "true 2560x1440 drm 0.57.1")
        end)
        H.with_version("0.56.2", function() T.eq(run('hl.env("V", hl.version())').getenv("V"), "0.56.2") end)
    end)

    T.test("handles: a handle keeps the keys of the Hyprland it was made under", function()
        local old = H.with_version("0.56.2", function() return H.handle("monitor", { name = "DP-1" }) end)
        local new = H.with_version("0.57.1", function() return H.handle("monitor", { name = "DP-1", enabled = true }) end)
        T.eq(new.enabled, true, "read outside the version it was made under")
        local ok, err = T.run_case(function() return old.enabled end)
        T.eq(ok, false, "an old handle does not learn a new key")
        T.has(err, "HL.Monitor has no key 'enabled' in Hyprland 0.56.2 (LuaMonitor.cpp)")
    end)

    T.test("with_version: runs under the version asked, returns its results, and restores the previous one even when it raises", function()
        local before = H.VERSION
        T.eq({ H.with_version("0.57.1", function()
            return H.VERSION, H.with_version("0.56.2", function() return H.VERSION end), H.VERSION
        end) }, { "0.57.1", "0.56.2", "0.57.1" })
        T.eq(H.VERSION, before)
        for _, version in ipairs(H.known_versions()) do
            local ok, err = pcall(H.with_version, version, function()
                T.eq(H.VERSION, version)
                error("boom", 0)
            end)
            T.eq({ ok, err }, { false, "boom" })
            T.eq(H.VERSION, before, "after a raise under " .. version)
            T.eq(#H.handle_keys("monitor"), COUNTS[before].monitor, "the keys went back too")
        end
        local ok, err = pcall(H.with_version, "0.1.0", function() end)
        T.eq(ok, false)
        T.has(err, "hyprsim.with_version: no Hyprland 0.1.0 is known (" .. table.concat(H.known_versions(), ", ") .. ")")
        T.eq(H.VERSION, before)
    end)

    -- A stub's text as hl.meta.lua writes its classes, for the key lists given (a kind with no list is
    -- left out): a class, its fields, then the next `local __`. Other classes around them, whose fields
    -- must not leak into the lists. Never the real file.
    local function stub_text(keys)
        local function class(name, names)
            local lines = { "---@class " .. name }
            for _, k in ipairs(names) do lines[#lines + 1] = "---@field " .. k .. " fun(self: " .. name .. ", ...): any" end
            lines[#lines + 1] = "local __" .. name:gsub("%.", "_") .. " = {}"
            return table.concat(lines, "\n") .. "\n\n"
        end
        return "---@meta\n\n" .. class("HL.Window", { "title", "class" }) .. (keys.monitor and class("HL.Monitor", keys.monitor) or "")
            .. class("HL.MonitorSpec", { "output", "mode" }) .. (keys.workspace and class("HL.Workspace", keys.workspace) or "")
            .. class("HL.Notification", { "dismiss" })
    end
    local function with_key(list, key)
        local copy = { key }
        for _, k in ipairs(list) do copy[#copy + 1] = k end
        return copy
    end

    T.test("stub_version: a stub with the lists of a known Hyprland is that Hyprland, in whatever order, and no other class leaks in", function()
        T.eq(H.stub_version(stub_text(lists_of("0.56.2"))), "0.56.2")
        T.eq(H.stub_version(stub_text(lists_of("0.57.1"))), "0.57.1")
        for _, version in ipairs(H.known_versions()) do
            local lists = lists_of(version)
            for _, kind in ipairs({ "monitor", "workspace" }) do
                local reversed = {}
                for i = #lists[kind], 1, -1 do reversed[#reversed + 1] = lists[kind][i] end
                lists[kind] = reversed
            end
            T.eq(H.stub_version(stub_text(lists)), version, "reversed fields of " .. version)
            T.eq(H.parse_stub(stub_text(lists)), lists_of(version), "parsed: sorted, the neighbours' fields left out")
        end
    end)

    T.test("stub_version: a key more or less in either class matches no version, and the reason names the class and the keys", function()
        local NAMES = { monitor = "HL.Monitor", workspace = "HL.Workspace" }
        for _, version in ipairs(H.known_versions()) do
            for _, kind in ipairs({ "monitor", "workspace" }) do
                local other = kind == "monitor" and "workspace" or "monitor"
                local lists = lists_of(version)
                local name, other_name = NAMES[kind], NAMES[other]
                lists[kind] = with_key(lists[kind], "brand_new_key")
                local found, why = H.stub_version(stub_text(lists))
                T.eq(found, nil, "an extra " .. kind .. " key on top of " .. version)
                T.has(why, name .. ": the stub adds brand_new_key", version)
                T.has(why, other_name .. ": same keys", version)
                T.has(why, "against the closest, " .. version)
                lists = lists_of(version)
                local dropped = table.remove(lists[kind])
                found, why = H.stub_version(stub_text(lists))
                T.eq(found, nil, "one " .. kind .. " key less than " .. version)
                T.has(why, name .. ": the stub lacks " .. dropped, version)
            end
        end
    end)

    T.test("stub_version: the classes are told apart; one class of one version with the other of another matches none", function()
        local old, new = lists_of("0.56.2"), lists_of("0.57.1")
        local found, why = H.stub_version(stub_text({ monitor = new.monitor, workspace = old.workspace }))
        T.eq(found, nil, "0.57.1 monitor, 0.56.2 workspace")
        T.has(why, "HL.Monitor: same keys")
        T.has(why, "HL.Workspace: the stub adds config_name and lacks addressable_name")
        T.has(why, "against the closest, 0.57.1")
        found, why = H.stub_version(stub_text({ monitor = old.monitor, workspace = new.workspace }))
        T.eq(found, nil, "0.56.2 monitor, 0.57.1 workspace")
        T.has(why, "HL.Monitor: same keys")
        T.has(why, "HL.Workspace: the stub adds addressable_name and lacks config_name")
        T.has(why, "against the closest, 0.56.2")
        -- Both classes differ: one reason says so for each, in the fixed order.
        local both = lists_of("0.57.1")
        both.monitor, both.workspace = with_key(both.monitor, "x_monitor"), with_key(both.workspace, "x_workspace")
        found, why = H.stub_version(stub_text(both))
        T.eq(found, nil)
        local at_monitor = why:find("HL.Monitor: the stub adds x_monitor", 1, true)
        local at_workspace = why:find("HL.Workspace: the stub adds x_workspace", 1, true)
        T.ok(at_monitor and at_workspace and at_monitor < at_workspace, "both classes, monitor first: " .. why)
    end)

    T.test("stub_version: a class missing from the stub is said, and matches nothing", function()
        local lists = lists_of("0.57.1")
        local found, why = H.stub_version(stub_text({ monitor = lists.monitor }))
        T.eq({ found, why }, { nil, "HL.Workspace is not in the stub" })
        found, why = H.stub_version(stub_text({ workspace = lists.workspace }))
        T.eq({ found, why }, { nil, "HL.Monitor is not in the stub" })
        found, why = H.stub_version(stub_text({}))
        T.eq({ found, why }, { nil, "HL.Monitor and HL.Workspace are not in the stub" })
        T.eq(H.stub_version(""), nil)
    end)

    T.test("handles: the key lists are those of one known Hyprland, the one the installed stub's classes equal", function()
        local f = io.open(H.STUBS, "r")
        if not f then return T.skip(H.STUBS .. " is not installed") end
        local stub = f:read("a")
        f:close()
        local version, why = H.stub_version(stub)
        T.eq(H.STUB_MISMATCH, why, "what the double recorded when it loaded")
        if not version then T.ok(false, why .. ": check LuaMonitor.cpp and LuaWorkspace.cpp of the new Hyprland and add its list") end
        T.eq(H.VERSION, version, "the double follows the Hyprland the stub is")
        T.eq(H.STUB_MISMATCH, nil)
    end)

    T.test("followed_version: no stub follows the oldest; a stub equal to none follows it too and says why; the double did the same at load", function()
        local oldest = H.known_versions()[1]
        T.eq({ H.followed_version(nil) }, { oldest })
        T.eq({ H.followed_version(stub_text(lists_of("0.57.1"))) }, { "0.57.1" })
        T.eq({ H.followed_version(stub_text(lists_of("0.56.2"))) }, { "0.56.2" })
        local odd = lists_of("0.57.1")
        odd.workspace = with_key(odd.workspace, "brand_new_key")
        local version, why = H.followed_version(stub_text(odd))
        T.eq(version, oldest, "a stub equal to none leaves the oldest lists")
        T.eq(why, select(2, H.stub_version(stub_text(odd))))
        T.has(why, "HL.Workspace: the stub adds brand_new_key")
        version, why = H.followed_version("---@meta\n")
        T.eq({ version, why }, { oldest, "HL.Monitor and HL.Workspace are not in the stub" })
        -- The load did the same with the installed stub (or with none).
        local f = io.open(H.STUBS, "r")
        local installed = f and f:read("a")
        if f then f:close() end
        T.eq({ H.VERSION, H.STUB_MISMATCH }, { H.followed_version(installed) }, "the version and mismatch at load")
    end)

    T.test("handles: an expired handle reads nil for every real key and prints as expired; an unknown key still raises", function()
        for _, version in ipairs(H.known_versions()) do
            H.with_version(version, function()
                local m = H.handle("monitor", { id = 3, name = "DP-1", physical_width = 600 })
                local w = H.handle("workspace", { id = 2, name = "2", monitor = m })
                T.eq({ m.name, w.monitor == m, tostring(m) }, { "DP-1", true, "HL.Monitor(3:DP-1)" })
                H.expire(m)
                H.expire(w)
                local values = {}
                for _, k in ipairs(H.handle_keys("monitor")) do values[#values + 1] = tostring(m[k]) end
                for _, k in ipairs(H.handle_keys("workspace")) do values[#values + 1] = tostring(w[k]) end
                T.eq(table.concat(values), ("nil"):rep(COUNTS[version].monitor + COUNTS[version].workspace), version)
                T.eq(tostring(m) .. " " .. tostring(w), "HL.Monitor(expired) HL.Workspace(expired)")
                local ok, err = T.run_case(function() return m.nope end)
                T.eq(ok, false, "a typo is a typo whatever the object's state")
                T.has(err, "HL.Monitor has no key 'nope'")
            end)
        end
    end)

    -- hl.gesture (TrackpadGestures.cpp addGesture, removeGesture; LuaBindingsConfigRules.cpp hlGesture).
    local function gestures(src)
        local sim = run(src)
        local out = {}
        for _, g in ipairs(sim.gestures()) do out[#out + 1] = g.fingers .. " " .. g.direction .. " " .. g.modmask end
        return out, sim
    end

    T.test("hl.gesture: added from the most precise to the most general, only an exact duplicate is refused", function()
        local list, sim = gestures([[
hl.gesture({ fingers = 3, direction = "left", action = "move" })
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
hl.gesture({ fingers = 3, direction = "up", action = "close" })
hl.gesture({ fingers = 3, direction = "swipe", action = "resize" })
hl.gesture({ fingers = 3, direction = "pinchin", action = "float" })
hl.gesture({ fingers = 3, direction = "pinch", action = "fullscreen" })
hl.gesture({ fingers = 3, direction = "LEFT", action = "close", scale = 2 })]])
        T.eq(list, { "3 LEFT 0", "3 HORIZONTAL 0", "3 UP 0", "3 SWIPE 0", "3 PINCH_IN 0", "3 PINCH 0" })
        T.eq(sim.errors(), { "hl.gesture: Gesture will be overshadowed by a previous gesture. Previous LEFT shadows new LEFT" })
        T.eq(sim.gesture_calls()[7].result, "refused")
    end)

    T.test("hl.gesture: a general gesture shadows a later precise one on the same fingers and modifiers", function()
        local list, sim = gestures([[
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
hl.gesture({ fingers = 3, direction = "right", action = "move" })
hl.gesture({ fingers = 4, direction = "swipe", action = "move" })
hl.gesture({ fingers = 4, direction = "down", action = "close" })
hl.gesture({ fingers = 4, direction = "pinch", action = "close" })
hl.gesture({ fingers = 5, direction = "pinch", action = "fullscreen" })
hl.gesture({ fingers = 5, direction = "pinchout", action = "close" })
hl.gesture({ fingers = 5, direction = "pinchout", action = "close", mods = "SUPER" })
hl.gesture({ fingers = 3, direction = "vertical", action = "workspace" })]])
        T.eq(list, { "3 HORIZONTAL 0", "4 SWIPE 0", "4 PINCH 0", "5 PINCH 0", "5 PINCH_OUT 64", "3 VERTICAL 0" },
            "a swipe never shadows a pinch; other modifiers, or another axis, are other gestures")
        T.eq(sim.errors(), {
            "hl.gesture: Gesture will be overshadowed by a previous gesture. Previous HORIZONTAL shadows new RIGHT",
            "hl.gesture: Gesture will be overshadowed by a previous gesture. Previous SWIPE shadows new DOWN",
            "hl.gesture: Gesture will be overshadowed by a previous gesture. Previous PINCH shadows new PINCH_OUT" })
    end)

    T.test("hl.gesture: unset removes the first gesture with the same fingers, direction, modifiers, scale and disable_inhibit, whatever its action", function()
        local list, sim = gestures([[
local f = function() end
hl.gesture({ fingers = 4, direction = "horizontal", action = { start = f, update = f, finish = f } })
hl.gesture({ fingers = 4, direction = "horizontal", action = "unset" })
hl.gesture({ fingers = 4, direction = "horizontal", action = "workspace", mods = "SUPER ALT", scale = 1.5, disable_inhibit = true })
hl.gesture({ fingers = 4, direction = "horizontal", action = "unset", mods = "SUPER ALT", scale = 1.5 })
hl.gesture({ fingers = 4, direction = "horizontal", action = "unset", mods = "SUPER ALT", disable_inhibit = true })
hl.gesture({ fingers = 4, direction = "horiz", action = "unset", mods = "ALT SUPER", scale = 1.5, disable_inhibit = true })
hl.gesture({ fingers = 3, direction = "up", action = f })
hl.gesture({ fingers = 3, direction = "u", action = "unset" })]])
        T.eq(list, {})
        T.eq(sim.errors(), { "hl.gesture: Can't remove a non-existent gesture", "hl.gesture: Can't remove a non-existent gesture" })
        local results = {}
        for i, c in ipairs(sim.gesture_calls()) do results[i] = c.result end
        T.eq(results, { "added", "removed", "added", "error", "error", "removed", "added", "removed" })
    end)

    T.test("hl.gesture: a table action needs start, update or finish, each a function; a bad spec is a config error", function()
        local list, sim = gestures([[
local f = function() end
hl.gesture({ fingers = 3, direction = "up", action = { finish = f } })
hl.gesture({ fingers = 3, direction = "down", action = { ["end"] = f } })
hl.gesture({ fingers = 3, direction = "left", action = { start = f, update = 3 } })
hl.gesture({ fingers = 3, direction = "right", action = "dance" })
hl.gesture({ fingers = 10, direction = "right", action = "move" })
hl.gesture({ fingers = 3, direction = "sideways", action = "move" })
hl.gesture({ fingers = 3, direction = "right", action = "move", scale = 20 })
hl.gesture({ fingers = 2, direction = "zoomout", action = "cursorZoom", zoom_level = "2" })]])
        T.eq(list, { "3 UP 0", "2 PINCH_OUT 0" })
        T.eq(sim.errors(), { "hl.gesture: action callback table must define at least one of start, update, end, or finish",
            "hl.gesture: action.update must be a function", 'hl.gesture: unknown action "dance"',
            "hl.gesture: fingers: value out of range 2..9", 'hl.gesture: invalid direction "sideways"',
            'hl.gesture: field "scale": value out of range 0.1..10' })
        T.eq(sim.snapshot().gestures, { '{action="{finish}",direction="up",fingers=3}',
            '{action="cursorZoom",direction="zoomout",fingers=2,zoom_level="2"}' })
    end)

    T.test("sim.swipe and sim.pinch: the first gesture that fits runs, with exactly its modifiers, past Hyprland's start distance", function()
        local _, sim = gestures([[
global <const> *
global seen
seen = {}
hl.gesture({ fingers = 3, direction = "up", action = { start = function(e) seen[#seen + 1] = "start " .. e.direction .. " " .. e.delta.y end,
    update = function(e) seen[#seen + 1] = "update " .. e.direction .. " " .. e.delta.y end,
    finish = function(e) seen[#seen + 1] = "finish " .. e.direction .. " " .. tostring(e.cancelled) end } })
hl.gesture({ fingers = 3, direction = "swipe", action = "move" })
hl.gesture({ fingers = 3, direction = "swipe", action = "close", mods = "SUPER" })
hl.gesture({ fingers = 3, direction = "pinch", action = function() seen[#seen + 1] = "pinch" end })]])
        T.eq(sim.swipe({ fingers = 3, updates = { { 0, -3 }, { 0, -4 }, { 0, -10 } } }).kind, "callbacks")
        T.eq(sim.G.seen, { "start UP -4", "update UP -4", "update UP -10", "finish UP false" },
            "nothing before 5 units; start and update get the update that matched")
        T.eq(sim.swipe({ fingers = 3, updates = { { 10, 0 } } }).action, "move")
        T.eq(sim.swipe({ fingers = 3, mods = "SUPER", updates = { { 0, -10 } } }).action, "close")
        T.eq(sim.swipe({ fingers = 3, mods = "ALT", updates = { { 0, -10 } } }), nil)
        T.eq(sim.swipe({ fingers = 4, updates = { { 0, -10 } } }), nil)
        T.eq(sim.swipe({ fingers = 3, updates = { { 0, -4 } } }), nil, "never far enough to start")
        T.eq(sim.pinch({ fingers = 3, scales = { 1.05, 0.85 } }).kind, "function")
        T.eq(sim.G.seen[#sim.G.seen], "pinch")
        T.eq(sim.pinch({ fingers = 3, scales = { 1.05 } }), nil)
    end)
end
