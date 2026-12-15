-- lib/core.lua: the phase table, the loader kinds, isolation of broken files, report(), data(),
-- once(), package.path.
return function(T)
    local C = T.CONFIG

    local function statuses(sim)
        local out = {}
        for _, s in ipairs(sim.G.hyprnux.steps) do out[#out + 1] = s.phase .. " " .. s.kind .. " " .. s.status end
        return out
    end

    T.test("the entry loads end to end on an empty home", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.violations(), {})
        local expected = {}
        for _ = 1, 16 do expected[#expected + 1] = "defaults pkg ok" end
        for _, s in ipairs({ "packages dir empty", "machine dir empty", "settings data absent", "settings data absent",
            "settings data absent", "settings data absent", "settings data absent", "settings data absent", "settings gen absent", "settings gen absent", "settings gen absent", "policies pkg ok", "policies pkg ok", "you cfg absent" }) do expected[#expected + 1] = s end
        T.eq(statuses(sim), expected)
        T.eq(sim.G.hyprnux.errors, {})
        T.eq(sim.globals(), { hyprnux = T.base .. "/hyprland.lua" }, "the only global is hyprnux")
    end)

    T.test("the phase table: every layer in order, display.lua with Settings' files", function()
        local sim = T.sim()
        sim.load()
        local p = sim.G.hyprnux.phases
        local names = {}
        for i, phase in ipairs(p) do names[i] = phase[1] end
        T.eq(names, { "defaults", "packages", "machine", "settings", "policies", "you" })
        T.eq(p[1].pkg, { "defaults/env", "defaults/monitors", "defaults/input", "defaults/general",
            "defaults/decoration", "defaults/colors", "defaults/animations", "defaults/layout", "defaults/misc", "defaults/ecosystem",
            "defaults/gestures", "defaults/rules", "defaults/apps", "defaults/binds", "defaults/session", "defaults/announce" })
        T.eq(p[2].dir, "/usr/share/hyprnux/hyprland.d")
        T.eq(p[3].dir, "/etc/hyprnux/hyprland.d")
        T.eq(p[4].data, { "hyprnux/colors", "hyprnux/settings", "hyprnux/locale", "hyprnux/input", "hyprnux/special-workspaces", "hyprnux/window-modes" })
        -- display.lua (Settings' Displays page) loads before hyprnux/keybinds: a gen entry like
        -- keybinds.lua, code (hl.monitor calls), not a data table with a consumer.
        -- hyprnux/mouse-buttons (the Mouse page's extra buttons and the horizontal scroll of its
        -- wheel) is code too, bound after the shortcuts.
        T.eq(p[4].gen, { "hyprnux/display", "hyprnux/keybinds", "hyprnux/mouse-buttons" })
        T.eq(p[5].pkg, { "defaults/rules/policies", "defaults/binds/tour" })
        T.eq(p[6].cfg, "custom")
    end)

    T.test("display.lua (Settings' Displays page) loads as gen: its hl.monitor calls apply", function()
        local sim = T.sim({ files = {
            [C .. "/hyprnux/display.lua"] = 'hl.monitor({ output = "desc:Fixture Solo", mode = "2560x1440@60", position = "0x0", scale = 1.25 })',
        } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(T.step(sim, "hyprnux/display.lua").status, "ok")
        T.eq(sim.monitors()["desc:Fixture Solo"],
            { output = "desc:Fixture Solo", mode = "2560x1440@60", position = "0x0", scale = 1.25 })
    end)

    T.test("custom.lua's own hl.monitor call still wins over display.lua, field by field", function()
        local sim = T.sim({ files = {
            [C .. "/hyprnux/display.lua"] = 'hl.monitor({ output = "desc:Fixture Test", mode = "1920x1080@60", '
                .. 'position = "100x100", scale = 1, bitdepth = 10 })',
            -- Layer 5 (custom.lua) only touches position: display.lua's other fields must survive.
            [C .. "/custom.lua"] = 'hl.monitor({ output = "desc:Fixture Test", position = "0x0" })',
        } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.monitors()["desc:Fixture Test"], {
            output = "desc:Fixture Test", mode = "1920x1080@60", position = "0x0", scale = 1, bitdepth = 10,
        })
    end)

    T.test("a broken package module is reported and the rest loads", function()
        local sim = T.synthetic([[{
            { "one", pkg = { "m/a", "m/b", "m/c", "m/missing", "m/e" } },
            { "two", pkg = "m/f" },
        }]], {
            ["m/a.lua"] = 'hl.env("A", "1")',
            ["m/b.lua"] = 'hl.env("B", "before")\nerror("b is broken")\nhl.env("B", "after")',
            ["m/c.lua"] = 'hl.env("C", "1"',
            ["m/e.lua"] = 'hl.env("E", "1")',
            ["m/f.lua"] = 'hl.env("F", "1")',
        })
        T.ok(sim.load())
        T.eq({ sim.getenv("A"), sim.getenv("B"), sim.getenv("C"), sim.getenv("E"), sim.getenv("F") },
            { "1", "before", nil, "1", "1" })
        local errors = sim.errors()
        T.eq(#errors, 3)
        T.has(errors, 'require("hyprnux: m/b"): /sbase/m/b.lua:2: b is broken')
        T.has(errors, 'require("hyprnux: m/c"): error loading module')
        T.has(errors, "require(\"hyprnux: m/missing\"): module '/sbase/m/missing' not found")
        T.eq(statuses(sim), { "one pkg ok", "one pkg failed", "one pkg failed", "one pkg failed", "one pkg ok", "two pkg ok" })
    end)

    T.test("without __require a failing module still counts as failed", function()
        local sim = T.synthetic('{ { "one", pkg = { "m/a", "m/b" } } }', {
            ["m/a.lua"] = 'hl.env("A", "1")',
            ["m/b.lua"] = 'error("b is broken")',
        }, { prelude = "__require = nil\n" })
        T.ok(sim.load())
        T.eq(statuses(sim), { "one pkg ok", "one pkg failed" })
        T.has(sim.errors(), 'require("/sbase/m/b"): /sbase/m/b.lua:1: b is broken')
    end)

    T.test("a broken custom.lua is reported and its own modules stay isolated", function()
        local sim = T.sim({ files = {
            [C .. "/custom.lua"] = 'require("custom.good")\nrequire("custom.bad")\nhl.env("AFTER_BAD", "1")\n'
                .. 'error("custom top-level")\nhl.env("NEVER", "1")',
            [C .. "/custom/good.lua"] = 'hl.env("GOOD", "1")',
            [C .. "/custom/bad.lua"] = 'error("bad module")',
        } })
        T.ok(sim.load())
        T.eq({ sim.getenv("GOOD"), sim.getenv("AFTER_BAD"), sim.getenv("NEVER") }, { "1", "1", nil })
        T.has(sim.errors(), 'require("custom.bad"): ' .. C .. "/custom/bad.lua:1: bad module")
        T.has(sim.errors(), 'require("hyprnux: ~/.config/hypr/custom.lua"): ' .. C .. "/custom.lua:4: custom top-level")
        T.eq(T.step(sim, "/custom.lua").status, "failed")
        T.eq(T.step(sim, "defaults/rules/policies").status, "ok")
    end)

    T.test("a missing module inside custom.lua is one short line, not the paths tried", function()
        local sim = T.sim({ files = { [C .. "/custom.lua"] = 'hl.env("BEFORE", "1")\nrequire("nope.missing")\nhl.env("NEVER", "1")' } })
        T.ok(sim.load())
        T.eq(sim.getenv("BEFORE"), "1")
        local want = 'require("hyprnux: ~/.config/hypr/custom.lua"): ' .. C .. "/custom.lua:2: module 'nope.missing' not found"
        T.eq(sim.errors(), { want })
        T.eq(T.step(sim, "/custom.lua").detail, C .. "/custom.lua:2: module 'nope.missing' not found")
    end)

    T.test("a custom.lua with a syntax error is reported and everything before it applies", function()
        local sim = T.sim({ files = {
            [C .. "/hyprnux/colors.lua"] = 'return { background = "rgba(121318FF)" }',
            [C .. "/custom.lua"] = 'hl.env("X", "1"',
        } })
        T.ok(sim.load())
        T.eq(sim.option("misc.background_color"), "rgba(121318FF)")
        T.has(sim.errors(), 'require("hyprnux: ~/.config/hypr/custom.lua"): error loading module')
        T.eq(T.step(sim, "/custom.lua").status, "failed")
    end)

    T.test("a broken generated file is reported and custom.lua still runs", function()
        local sim = T.sim({ files = {
            [C .. "/hyprnux/keybinds.lua"] = 'error("generated file is broken")',
            [C .. "/custom.lua"] = 'hl.env("CUSTOM", "1")',
        } })
        T.ok(sim.load())
        T.eq(sim.getenv("CUSTOM"), "1")
        T.has(sim.errors(), 'require("hyprnux: ~/.config/hypr/hyprnux/keybinds.lua")')
        T.eq(T.step(sim, "hyprnux/keybinds.lua").status, "failed")
        T.eq(T.step(sim, "/custom.lua").status, "ok")
    end)

    -- What the utility writes for the Mouse page's "Mouse buttons" rows (settings-provider's pointing/buttons.rs):
    -- the chosen shortcuts on the bare keys of the extra buttons and of the wheel's horizontal
    -- scroll. A bind Hyprland refuses (here an unknown key) is skipped and the others still bind.
    T.test("hyprnux/mouse-buttons.lua binds the chosen shortcuts on the bare mouse keys", function()
        local text = table.concat({
            "-- ~/.config/hypr/hyprnux/mouse-buttons.lua \u{2014} generated by Hyprnux Settings. Do not edit this file.",
            "-- Change it in Settings > System > Mouse and touchpad > Mouse.",
            "",
            "local function bind(keys, dispatcher, opts)",
            "    pcall(hl.bind, keys, dispatcher, opts)",
            "end",
            "",
            'bind("mouse_left", hl.dsp.global("quickshell:probe"), { description = "Mouse buttons: probe/left", non_consuming = true })',
            'bind("mouse_right", hl.dsp.global("quickshell:probe"), { description = "Mouse buttons: probe/right" })',
            'bind("mouse:275", hl.dsp.window.close(), { description = "Window: Close" })',
            'bind("Enter", hl.dsp.window.close(), { description = "Mouse buttons: probe/refused" })',
            'if hyprnux then bind("mouse:276", hyprnux.lib.apps.command("terminal"), { description = "Mouse buttons: probe/app" }) end',
            "",
        }, "\n")
        local sim = T.sim({ files = { [C .. "/hyprnux/mouse-buttons.lua"] = text } })
        T.ok(sim.load())
        -- Hyprland records the refusal as a config error (it does not raise), so the file still loads
        -- and the only error is the refused key's own.
        T.eq(sim.errors(), { 'hl.bind: Unknown keysym: "Enter", did you mean "Return"?' })
        T.eq(sim.violations(), {})
        T.eq(T.step(sim, "hyprnux/mouse-buttons.lua").status, "ok")
        local bare = {}
        for _, b in ipairs(sim.binds()) do
            if b.combo:find("^mouse[:_]") then bare[#bare + 1] = b.combo .. " " .. b.description end
        end
        table.sort(bare)
        T.eq(bare, {
            "mouse:275 Window: Close",
            "mouse:276 Mouse buttons: probe/app",
            "mouse_left Mouse buttons: probe/left",
            "mouse_right Mouse buttons: probe/right",
        })
        for _, b in ipairs(sim.binds()) do
            T.ok(not b.description:find("refused", 1, true), "the refused key bound nothing")
        end
    end)

    T.test("data files hold data only: no hl, os, io, code or binary chunks", function()
        local bad = {
            { 'hl.config({ misc = { background_color = "rgba(ff0000ff)" } })\nreturn {}', "global 'hl'" },
            { 'os.execute("touch x")\nreturn {}', "global 'os'" },
            { 'return { background = io.open("/etc/hostname"):read("a") }', "global 'io'" },
            { 'return require("custom.x")', "global 'require'" },
            { 'return "rgba(ff0000ff)"', "must return a table, not a string" },
            { "return {", "expected" },
            { string.dump(function() return {} end), "binary" },
        }
        local plain = T.sim()
        T.ok(plain.load())
        local fallback = plain.option("misc.background_color")   -- the base's own value
        for _, case in ipairs(bad) do
            local sim = T.sim({ files = { [C .. "/hyprnux/colors.lua"] = case[1] } })
            T.ok(sim.load())
            T.eq(T.step(sim, "hyprnux/colors.lua").status, "failed", case[2])
            T.has(sim.errors(), 'require("hyprnux: ~/.config/hypr/hyprnux/colors.lua")', case[2])
            T.has(sim.errors(), case[2])
            T.eq(sim.option("misc.background_color"), fallback, case[2])
            T.eq(sim.violations(), {}, case[2])
        end
        local sim = T.sim({ files = { [C .. "/hyprnux/colors.lua"] = 'return { background = "rgba(010203FF)" }' } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(T.step(sim, "hyprnux/colors.lua").status, "ok")
        T.eq(sim.option("misc.background_color"), "rgba(010203FF)")
    end)

    T.test("dir phase: files sorted, each isolated, only regular *.lua", function()
        local d = "/usr/share/hyprnux/hyprland.d/"
        local order = 'hl.env("ORDER", (os.getenv("ORDER") or "") .. "%s")'
        local sim = T.sim({ files = {
            [d .. "20-b.lua"] = order:format("b") .. '\nerror("b is broken")',
            [d .. "10-a.lua"] = order:format("a"),
            [d .. "30-c.lua"] = order:format("c"),
            [d .. ".hidden.lua"] = 'hl.env("HIDDEN", "1")',
            [d .. "README"] = "not lua",
            [d .. "40-dir.lua/inner.lua"] = 'hl.env("INNER", "1")',
        } })
        T.ok(sim.load())
        T.eq(sim.getenv("ORDER"), "abc")
        T.eq(sim.getenv("HIDDEN"), nil)
        T.eq(sim.getenv("INNER"), nil)
        T.eq(#sim.errors(), 1)
        T.has(sim.errors(), 'require("' .. d .. '20-b.lua"): ' .. d .. "20-b.lua:2: b is broken")
        local step = T.step(sim, "/usr/share/hyprnux/hyprland.d")
        T.eq({ step.status, step.detail }, { "warn", "3 file(s), 1 failed" }, "a broken drop-in shows in the step")
        T.has(sim.G.hyprnux.report_text(), "packages  dir  warn   /usr/share/hyprnux/hyprland.d  (3 file(s), 1 failed)")
        T.has(sim.G.hyprnux.report_text(), "1 error(s) reported by the base")
        T.has(sim.tracked(), "/usr/share/hyprnux/hyprland.d", "an existing drop-in dir is watched")
        local all = T.sim({ files = { [d .. "10-a.lua"] = 'error("a")', [d .. "20-b.lua"] = "local x = " } })
        T.ok(all.load())
        T.eq(#all.errors(), 2, "each file's error is listed once, by Hyprland")
        T.eq(T.step(all, "/usr/share/hyprnux/hyprland.d").status, "failed")
    end)

    T.test("dir phase: a missing or empty directory is 'empty', not an error", function()
        local sim = T.sim({ dirs = { "/etc/hyprnux/hyprland.d" } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(T.step(sim, "/usr/share/hyprnux/hyprland.d").status, "empty")
        T.eq(T.step(sim, "/etc/hyprnux/hyprland.d").status, "empty")
    end)

    T.test("package.path: custom modules resolve under ~/.config/hypr when /etc/xdg is the entry", function()
        local sim = T.sim({
            main = "/etc/xdg/hypr/hyprland.lua",
            files = {
                ["/etc/xdg/hypr/hyprland.lua"] = ('require("%s/hyprland")\n'):format(T.base),
                ["/etc/xdg/hypr/custom/x.lua"] = 'hl.env("X", "etc")',
                [C .. "/custom.lua"] = 'require("custom.x")',
                [C .. "/custom/x.lua"] = 'hl.env("X", "home")',
            },
        })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.getenv("X"), "home")
        local first = {}
        for entry in sim.G.package.path:gmatch("[^;]+") do first[#first + 1] = entry end
        T.eq({ first[1], first[2], first[3] }, { C .. "/?.lua", C .. "/?/init.lua", "/etc/xdg/hypr/?.lua" })
    end)

    T.test("package.path: no duplicate entries when ~/.config/hypr is the entry", function()
        local sim = T.sim()
        sim.load()
        local count = 0
        for entry in sim.G.package.path:gmatch("[^;]+") do
            if entry == C .. "/?.lua" or entry == C .. "/?/init.lua" then count = count + 1 end
        end
        T.eq(count, 2)
        T.eq(sim.G.package.path:sub(1, #C + 6), C .. "/?.lua")
    end)

    T.test("XDG_CONFIG_HOME moves the user files; a relative one is ignored", function()
        local files = {
            ["/home/u/cfg/hypr/custom.lua"] = 'hl.env("WHERE", "xdg")',
            [C .. "/custom.lua"] = 'hl.env("WHERE", "home")',
        }
        local sim = T.sim({ env = { XDG_CONFIG_HOME = "/home/u/cfg" }, files = files })
        sim.load()
        T.eq(sim.getenv("WHERE"), "xdg")
        T.eq(sim.G.hyprnux.config, "/home/u/cfg/hypr")
        sim = T.sim({ env = { XDG_CONFIG_HOME = "cfg" }, files = files })
        sim.load()
        T.eq(sim.getenv("WHERE"), "home")
    end)

    T.test("report() lists the error and the load goes on", function()
        local sim = T.sim({ files = { [C .. "/custom.lua"] = 'hyprnux.report("custom", "look here")\nhl.env("AFTER", "1")' } })
        T.ok(sim.load())
        T.eq(sim.errors(), { 'require("hyprnux: custom"): look here' })
        T.eq(sim.getenv("AFTER"), "1")
        T.eq(sim.G.hyprnux.errors, { "custom: look here" })
        T.eq(sim.G.package.loaded["hyprnux: custom"], nil)
        T.eq(sim.G.package.preload["hyprnux: custom"], nil)
    end)

    T.test("relist_errors() lists every problem of hyprnux.errors again, once each, as report() did", function()
        local d = "/usr/share/hyprnux/hyprland.d/"
        local sim = T.sim({ files = {
            [d .. "20-b.lua"] = 'error("b is broken")',
            [C .. "/custom.lua"] = 'hyprnux.report("custom", "look here")\nhyprnux.report("custom", "and here")',
        } })
        T.ok(sim.load())
        local errors = sim.errors()
        for i = #errors, 1, -1 do errors[i] = nil end   -- what `hyprctl repl` does first
        sim.G.hyprnux.relist_errors()
        T.eq(sim.errors(), {
            'require("hyprnux: ' .. d:sub(1, -2) .. '"): 1 file(s), 1 failed (see hyprctl repl \'return hyprnux.report_text()\', then hyprctl configerrors)',
            'require("hyprnux: custom"): look here',
            'require("hyprnux: custom"): and here',
        }, "the folder's summary stands for the file error only Hyprland knew")
        T.eq(#sim.G.hyprnux.errors, 3, "relisting adds nothing to hyprnux.errors")
        T.eq(sim.G.package.loaded["hyprnux: custom"], nil)
    end)

    T.test("once() is true only the first time in a load", function()
        local sim = T.sim({ files = { [C .. "/custom.lua"] =
            'hl.env("ONCE", tostring(hyprnux.once("x")) .. tostring(hyprnux.once("x")) .. tostring(hyprnux.once("y")))' } })
        sim.load()
        T.eq(sim.getenv("ONCE"), "truefalsetrue")
        sim.reload()
        T.eq(sim.getenv("ONCE"), "truefalsetrue", "a reload starts over")
    end)

    T.test("data() is cached per load and a broken file is reported once", function()
        local sim = T.sim({ files = {
            [C .. "/hyprnux/shortcut-overrides.lua"] = "return {",
            [C .. "/custom.lua"] = 'local v, err = hyprnux.data("hyprnux/shortcut-overrides")\n'
                .. 'hl.env("DATA", tostring(v) .. "|" .. tostring(err ~= nil))\n'
                .. 'hl.env("ABSENT", tostring(hyprnux.data("hyprnux/nothing")))',
        } })
        T.ok(sim.load())
        local n = 0
        for _, e in ipairs(sim.errors()) do if e:find("shortcut-overrides", 1, true) then n = n + 1 end end
        T.eq(n, 1)
        T.eq(sim.getenv("DATA"), "nil|true")
        T.eq(sim.getenv("ABSENT"), "nil")
    end)

    T.test("data(p, true) reads the file again and leaves a read error to the caller", function()
        local F = C .. "/hyprnux/thing.lua"
        local sim = T.sim({ files = { [F] = "return { n = 1 }" } })
        T.ok(sim.load())
        local api = sim.G.hyprnux
        T.eq(api.data("hyprnux/thing"), { n = 1 })
        sim.write_file(F, "return { n = 2 }")
        T.eq(api.data("hyprnux/thing"), { n = 1 }, "cached")
        T.eq(api.data("hyprnux/thing", true), { n = 2 }, "read again")
        T.eq(api.data("hyprnux/thing"), { n = 2 }, "the cache holds the new value")
        sim.write_file(F, "return {")
        local v, err = api.data("hyprnux/thing", true)
        T.eq(v, nil)
        T.ok(type(err) == "string" and err ~= "", "the error comes back")
        T.eq(api.errors, {}, "and is not reported")
        T.eq(api.short(F), "~/.config/hypr/hyprnux/thing.lua")
        T.eq(api.short(T.base .. "/lib/core.lua"), "lib/core.lua")
    end)

    T.test("after_load: its functions run once every phase has loaded, in order; a failing one is reported", function()
        local sim = T.synthetic('{ { "one", pkg = "m/a" }, { "two", pkg = "m/b" } }', {
            ["m/a.lua"] = 'global <const> *\nhyprnux.after_load(function() hl.env("ORDER", (os.getenv("ORDER") or "") .. "x") end)\n'
                .. 'hyprnux.after_load(function() error("boom") end)\n'
                .. 'hyprnux.after_load(function() hl.env("ORDER", os.getenv("ORDER") .. "y") end)\n',
            ["m/b.lua"] = 'global <const> *\nhl.env("ORDER", "b")\n' })
        T.ok(sim.load())
        T.eq(sim.getenv("ORDER"), "bxy", "after the last phase")
        T.eq(#sim.G.hyprnux.errors, 1)
        T.has(sim.G.hyprnux.errors[1], "after load: ")
        T.has(sim.G.hyprnux.errors[1], "boom")
    end)

    T.test("an unknown kind in the phase table is reported", function()
        local sim = T.synthetic('{ { "one", pgk = "m/a" }, { "two", pkg = "m/a" } }', { ["m/a.lua"] = 'hl.env("A", "1")' })
        T.ok(sim.load())
        T.has(sim.errors(), "phase one: unknown kind 'pgk'")
        T.eq(sim.getenv("A"), "1")
    end)

    T.test("the base loads once per load even if required twice", function()
        local sim = T.sim({ files = { [C .. "/custom.lua"] = ('require("%s/hyprland.lua")'):format(T.base) } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(#sim.G.hyprnux.steps, 30)
    end)

    T.test("report_text lists the steps, the libs and the errors", function()
        local sim = T.sim({ files = { [C .. "/custom.lua"] = 'hyprnux.report("custom", "look here")' } })
        sim.load()
        local text = sim.G.hyprnux.report_text()
        T.has(text, "Hyprnux base " .. T.base .. ", config " .. C)
        T.has(text, "defaults  pkg  ok     defaults/env")
        T.has(text, "packages  dir  empty  /usr/share/hyprnux/hyprland.d")
        T.has(text, "you       cfg  ok     ~/.config/hypr/custom.lua")
        T.has(text, "apps: ")
        T.has(text, "rules: ")
        T.has(text, "binds: ")
        T.has(text, "1 error(s) reported by the base\n  custom: look here")
    end)

    T.test("a reload starts from a fresh Lua state and keeps the process env", function()
        local sim = T.sim({ files = { [C .. "/custom.lua"] =
            'counter = (counter or 0) + 1\nhl.env("COUNT", (os.getenv("COUNT") or "") .. counter)' } })
        sim.load()
        sim.reload()
        sim.reload()
        T.eq(sim.G.counter, 1)
        T.eq(sim.getenv("COUNT"), "111")
    end)

    T.test("monitor_matches(): desc: is a prefix of the description, anything else the exact name", function()
        local core = dofile(T.base .. "/lib/core.lua")
        local m = { name = "DP-2", description = "Dell Inc. DELL U2720Q 0x1234" }
        T.ok(core.monitor_matches("DP-2", m))
        T.ok(not core.monitor_matches("DP-1", m))
        T.ok(not core.monitor_matches("DP", m), "a name is never a prefix")
        T.ok(not core.monitor_matches("", m), "the catch-all rule names no output")
        T.ok(core.monitor_matches("desc:Dell Inc. DELL U2720Q", m))
        T.ok(core.monitor_matches("desc:  Dell Inc.  ", m), "spaces around the prefix are trimmed")
        T.ok(not core.monitor_matches("desc:DELL U2720Q", m), "a prefix, not a substring")
        T.ok(not core.monitor_matches("desc:Dell", { name = "DP-3" }), "no description")
        T.ok(core.monitor_matches("desc:", { name = "DP-3" }), "an empty prefix matches every output")
        T.ok(not core.monitor_matches(nil, m) and not core.monitor_matches("DP-2", nil))
    end)

    T.test("monitor_matches(): Hyprland's monitor object is a userdata, matched like a table", function()
        local sim = T.sim()
        T.ok(sim.load())
        local match = sim.G.hyprnux.monitor_matches -- loaded in the config's sandbox: its type sees a handle as a userdata
        local m = T.hyprsim.handle("monitor", { name = "DP-2", description = "Dell Inc. DELL U2720Q 0x1234" })
        T.eq(sim.G.type(m), "userdata")
        T.ok(match("DP-2", m))
        T.ok(not match("DP-1", m))
        T.ok(match("desc:Dell Inc. DELL U2720Q", m))
        T.ok(not match("desc:DELL U2720Q", m))
        T.ok(match("desc:", T.hyprsim.handle("monitor", { name = "DP-3" })), "no description, an empty prefix")
        T.ok(not match("DP-2", "DP-2") and not match("DP-2", 2) and not match("DP-2", true), "a string, a number or a boolean is no monitor")
    end)

    T.test("monitor_rules() lists the hl.monitor rules of the load, and hl.monitor is restored after", function()
        local sim = T.synthetic('{ { "a", pkg = "m/a" } }', { ["m/a.lua"] =
            'hl.monitor({ output = "X", scale = 2 })\nhl.monitor({ output = "desc:Y Z", mode = "preferred" })\nhl.monitor("bad")' })
        sim.load()
        local rules = { { output = "X", scale = 2 }, { output = "desc:Y Z", mode = "preferred" } }
        T.eq(sim.G.hyprnux.monitor_rules(), rules)
        sim.G.hl.monitor({ output = "LATER", scale = 1 })
        T.eq(sim.G.hyprnux.monitor_rules(), rules, "a call after the load is not recorded")
        T.eq(sim.monitors().LATER, { output = "LATER", scale = 1 }, "and still reaches Hyprland")
    end)

    -- hyprnux_dev.replace: a dir phase loads a repo copy of a drop-in where the installed one sits.
    local D = "/usr/share/hyprnux/hyprland.d/"   -- the packages folder: the only one a replacement reaches
    local MACHINE = "/etc/hyprnux/hyprland.d/"   -- the admin's folder: never replaced
    local ORDER = 'hl.env("ORDER", (os.getenv("ORDER") or "") .. "%s")'
    local function dropins(extra)
        local files = {
            [D .. "10-a.lua"] = ORDER:format("a"),
            [D .. "50-shell.lua"] = ORDER:format("S"),
            [D .. "60-z.lua"] = ORDER:format("z"),
            ["/repo/shell.lua"] = ORDER:format("R"),
        }
        for k, v in pairs(extra or {}) do files[k] = v end
        return files
    end
    local DIR_PHASE = '{ { "packages", dir = "' .. D:sub(1, -2) .. '" } }'
    local function dev_sim(global, extra)
        return T.synthetic(DIR_PHASE, {}, { files = dropins(extra), prelude = "hyprnux_dev = " .. global .. "\n" })
    end

    T.test("hyprnux_dev: without the global a dir file loads from its installed path, as before", function()
        local sim = T.synthetic(DIR_PHASE, {}, { files = dropins() })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.getenv("ORDER"), "aSz")
        T.eq(statuses(sim), { "packages dir ok" })
        T.eq(sim.G.hyprnux.report_text(), table.concat({
            "Hyprnux base /sbase, config " .. C,
            "packages  dir  ok     " .. D:sub(1, -2) .. "  (3 file(s))",
            "apps: none registered",
            "rules: 0 named, 0 turned off",
            "binds: 0 bound, 0 conflict(s), 0 failure(s)",
            "0 error(s) reported by the base",
        }, "\n"))
        local empty = dev_sim("{}")
        T.ok(empty.load())
        T.eq(empty.errors(), {})
        T.eq(empty.G.hyprnux.report_text(), sim.G.hyprnux.report_text(), "an empty hyprnux_dev changes nothing")
        local none = dev_sim("{ replace = {} }")
        T.ok(none.load())
        T.eq(none.G.hyprnux.report_text(), sim.G.hyprnux.report_text())
    end)

    T.test("hyprnux_dev: the repo file runs instead of the installed one, at its place in the order", function()
        local sim = dev_sim('{ replace = { ["50-shell.lua"] = "/repo/shell.lua" } }')
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.getenv("ORDER"), "aRz", "R in place of S, z still after it, S never")
        T.eq(sim.violations(), {})
    end)

    T.test("hyprnux_dev: report_text says which file was replaced and by what", function()
        local sim = dev_sim('{ replace = { ["50-shell.lua"] = "/repo/shell.lua" } }')
        T.ok(sim.load())
        local step = T.step(sim, D .. "50-shell.lua")
        T.eq({ step.phase, step.kind, step.status, step.detail }, { "packages", "dir", "replaced", "by /repo/shell.lua" })
        local text = sim.G.hyprnux.report_text()
        T.has(text, "packages  dir  ok     " .. D:sub(1, -2) .. "  (3 file(s))")
        T.has(text, "packages  dir  replaced " .. D .. "50-shell.lua  (by /repo/shell.lua)")
        T.has(text, "0 error(s) reported by the base")
        T.eq(sim.G.hyprnux.errors, {})
    end)

    T.test("hyprnux_dev: a bad key or value is reported and the installed file loads", function()
        local cases = {
            { '["shell.lua"] = "/repo/shell.lua"', 'replace["shell.lua"]: the key must be a file name' },
            { '["50-sub/shell.lua"] = "/repo/shell.lua"', 'replace["50-sub/shell.lua"]: the key must be a file name' },
            { '["50-shell.txt"] = "/repo/shell.lua"', 'replace["50-shell.txt"]: the key must be a file name' },
            { '["50-shell.lua"] = "repo/shell.lua"', "the path must be absolute and end in .lua (got repo/shell.lua)" },
            { '["50-shell.lua"] = "/repo/../etc/shell.lua"', "the path must not hold a .. segment" },
            { '["50-shell.lua"] = "/repo/shell.txt"', "the path must be absolute and end in .lua (got /repo/shell.txt)" },
            { '["50-shell.lua"] = 42', "must be a string, not a number" },
            { '["50-shell.lua"] = { "/repo/shell.lua" }', "must be a string, not a table" },
            { '["50-shell.lua"] = "/" .. ("a"):rep(4100) .. ".lua"', "longer than 4096" },
            { '[1] = "/repo/shell.lua"', "the key must be a file name" },
        }
        for _, case in ipairs(cases) do
            local sim = dev_sim("{ replace = { " .. case[1] .. " } }")
            T.ok(sim.load())
            T.eq(sim.getenv("ORDER"), "aSz", case[1] .. ": the installed file loads")
            local errors = sim.errors()
            T.has(errors, case[2], case[1])
            T.eq(#sim.G.hyprnux.errors, 1, case[1] .. ": reported once, and not as an unused key")
            T.eq(T.step(sim, D:sub(1, -2)).status, "ok")
            for _, s in ipairs(sim.G.hyprnux.steps) do T.eq(s.status ~= "replaced", true, case[1]) end
        end
        -- a path with a dot-dot inside a name is fine, and only the bad entry is dropped
        local sim = dev_sim('{ replace = { ["50-shell.lua"] = "/repo/shell.lua", ["bad"] = "/repo/x.lua" } }')
        T.ok(sim.load())
        T.eq(sim.getenv("ORDER"), "aRz")
        T.eq(#sim.G.hyprnux.errors, 1)
        local dots = dev_sim('{ replace = { ["50-shell.lua"] = "/repo/my..dir/shell.lua" } }', { ["/repo/my..dir/shell.lua"] = ORDER:format("D") })
        T.ok(dots.load())
        T.eq(dots.getenv("ORDER"), "aDz", "a name with two dots is not a .. segment")
        T.eq(dots.errors(), {})
    end)

    T.test("hyprnux_dev: a hyprnux_dev or replace that is not a table is reported, nothing is replaced", function()
        for _, case in ipairs({ { '"x"', "hyprnux_dev must be a table, not a string" },
                                { '{ replace = "x" }', "hyprnux_dev.replace must be a table, not a string" } }) do
            local sim = dev_sim(case[1])
            T.ok(sim.load())
            T.eq(sim.getenv("ORDER"), "aSz")
            T.has(sim.errors(), case[2])
            T.eq(#sim.G.hyprnux.errors, 1)
        end
    end)

    T.test("hyprnux_dev: the real entry's packages phase names the folder the replacement is limited to", function()
        local core = dofile(T.base .. "/lib/core.lua")
        local sim = T.sim()
        T.ok(sim.load())
        local found
        for _, phase in ipairs(sim.G.hyprnux.phases) do
            if phase[1] == "packages" then found = phase end
        end
        T.ok(found, "the entry has a packages phase")
        T.eq(found.dir, core.PACKAGES_DIR, "the packages phase and core.PACKAGES_DIR are the same folder")
        T.eq(core.PACKAGES_DIR, "/usr/share/hyprnux/hyprland.d")
    end)

    T.test("hyprnux_dev: a key that matches no file of the packages folder is reported once, after its phase", function()
        local sim = T.synthetic('{ { "one", dir = "' .. D:sub(1, -2) .. '" }, { "two", pkg = "m/a" } }', { ["m/a.lua"] = "" },
            { files = dropins(),
              prelude = 'hyprnux_dev = { replace = { ["50-shell.lua"] = "/repo/shell.lua", ["70-none.lua"] = "/repo/none.lua" } }\n' })
        T.ok(sim.load())
        T.eq(sim.getenv("ORDER"), "aRz")
        T.eq(#sim.G.hyprnux.errors, 1)
        T.has(sim.errors(), "70-none.lua")
        T.has(sim.G.hyprnux.errors[1], "no file of that name in /usr/share/hyprnux/hyprland.d; nothing replaced")
        T.eq(sim.G.hyprnux.errors[1]:find("50-shell.lua", 1, true), nil)
        T.has(sim.G.hyprnux.report_text(), "nothing replaced")
        -- reported right after the packages phase, before the machine phase's own problems
        local ordered = T.synthetic('{ { "one", dir = "' .. D:sub(1, -2) .. '" }, { "two", dir = "' .. MACHINE:sub(1, -2) .. '" } }', {},
            { files = dropins({ [MACHINE .. "50-bad.lua"] = 'error("broken policy")' }),
              prelude = 'hyprnux_dev = { replace = { ["70-none.lua"] = "/repo/none.lua" } }\n' })
        T.ok(ordered.load())
        T.has(ordered.G.hyprnux.errors[1], "70-none.lua")
        T.has(ordered.G.hyprnux.errors[#ordered.G.hyprnux.errors], "1 failed")
        -- no dir phase at all: still reported
        local nodir = T.synthetic('{ { "one", pkg = "m/a" } }', { ["m/a.lua"] = "" },
            { prelude = 'hyprnux_dev = { replace = { ["50-shell.lua"] = "/repo/shell.lua" } }\n' })
        T.ok(nodir.load())
        T.eq(#nodir.G.hyprnux.errors, 1)
        -- a dir phase of another folder is no match: a file of that name there does not count
        local other = T.synthetic('{ { "one", dir = "/dd" } }', {},
            { files = { ["/dd/50-shell.lua"] = ORDER:format("S") },
              prelude = 'hyprnux_dev = { replace = { ["50-shell.lua"] = "/repo/shell.lua" } }\n' })
        T.ok(other.load())
        T.eq(other.getenv("ORDER"), "S")
        T.eq(#other.G.hyprnux.errors, 1)
        T.has(other.errors(), "50-shell.lua")
    end)

    T.test("hyprnux_dev: the machine folder is never replaced, a file of the same name there loads as installed", function()
        local sim = T.synthetic('{ { "packages", dir = "' .. D:sub(1, -2) .. '" }, { "machine", dir = "' .. MACHINE:sub(1, -2) .. '" } }', {},
            { files = dropins({ [MACHINE .. "50-shell.lua"] = ORDER:format("M"), [MACHINE .. "80-policy.lua"] = ORDER:format("P") }),
              prelude = 'hyprnux_dev = { replace = { ["50-shell.lua"] = "/repo/shell.lua" } }\n' })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.getenv("ORDER"), "aRzMP", "the packages copy is replaced, the machine copy and policy load as installed")
        T.eq(sim.G.hyprnux.errors, {}, "the key matched a packages file, so it is not reported as unused")
        T.eq(T.step(sim, MACHINE:sub(1, -2)).status, "ok")
        local replaced = {}
        for _, s in ipairs(sim.G.hyprnux.steps) do
            if s.status == "replaced" then replaced[#replaced + 1] = s.id end
        end
        T.eq(replaced, { D .. "50-shell.lua" }, "one replaced step, and not for the machine folder")
        T.eq(sim.G.package.preload[MACHINE .. "50-shell.lua"], nil)
        -- the machine phase first: still not replaced, and the key is still unused
        local only = T.synthetic('{ { "machine", dir = "' .. MACHINE:sub(1, -2) .. '" } }', {},
            { files = dropins({ [MACHINE .. "50-shell.lua"] = ORDER:format("M") }),
              prelude = 'hyprnux_dev = { replace = { ["50-shell.lua"] = "/repo/shell.lua" } }\n' })
        T.ok(only.load())
        T.eq(only.getenv("ORDER"), "M")
        T.eq(#only.G.hyprnux.errors, 1)
        T.has(only.G.hyprnux.errors[1], "no file of that name in /usr/share/hyprnux/hyprland.d")
        for _, s in ipairs(only.G.hyprnux.steps) do T.eq(s.status ~= "replaced", true) end
    end)

    T.test("hyprnux_dev: a replacement that raises is reported and isolated, the next files still load", function()
        local sim = dev_sim('{ replace = { ["50-shell.lua"] = "/repo/shell.lua" } }',
            { ["/repo/shell.lua"] = ORDER:format("R") .. '\nerror("repo copy is broken")' })
        T.ok(sim.load())
        T.eq(sim.getenv("ORDER"), "aRz", "the code before the error ran, the installed copy did not, z still loads")
        local step = T.step(sim, D .. "50-shell.lua")
        T.eq(step.status, "failed")
        T.has(step.detail, "replaced by /repo/shell.lua: failed (")
        T.eq(sim.errors(), { 'require("/repo/shell.lua"): /repo/shell.lua:2: repo copy is broken' },
            "Hyprland lists the error once; its own require does not hand the message back")
        T.has(step.detail, "Hyprland's own error: hyprctl configerrors")
        T.eq(T.step(sim, D:sub(1, -2)).status, "warn")
        T.has(sim.G.hyprnux.report_text(), "replaced by /repo/shell.lua: failed (")
    end)

    T.test("hyprnux_dev: a replacement that does not exist is reported as failed, the next files still load", function()
        local sim = dev_sim('{ replace = { ["50-shell.lua"] = "/repo/missing.lua" } }')
        T.ok(sim.load())
        T.eq(sim.getenv("ORDER"), "az", "neither the missing copy nor the installed one ran")
        T.has(sim.errors(), "/repo/missing.lua")
        local step = T.step(sim, D .. "50-shell.lua")
        T.eq(step.status, "failed")
        T.has(step.detail, "replaced by /repo/missing.lua: failed (")
        T.has(step.detail, "not found")
        local syntax = dev_sim('{ replace = { ["50-shell.lua"] = "/repo/shell.lua" } }', { ["/repo/shell.lua"] = 'hl.env("X", "1"' })
        T.ok(syntax.load())
        T.eq(syntax.getenv("ORDER"), "az")
        T.eq(T.step(syntax, D .. "50-shell.lua").status, "failed")
    end)

    T.test("hyprnux_dev: the replacement is only for the loader of its phase and leaves no trace after it", function()
        local sim = dev_sim('{ replace = { ["50-shell.lua"] = "/repo/shell.lua" } }')
        T.ok(sim.load())
        T.eq(sim.G.package.preload[D .. "50-shell.lua"], nil, "the preload loader is cleared after the phase")
        local keyed = 0
        for k in pairs(sim.G.package.preload) do if k:find(D, 1, true) == 1 then keyed = keyed + 1 end end
        T.eq(keyed, 0)
    end)
end
