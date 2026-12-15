-- lib/binds, the JSON catalog (shortcuts.d/hyprnux-configs.json), its generated catalog.lua and
-- the Lua-only families (defaults/binds/{workspaces,zoom,submaps}.lua).
-- SHORTCUTS_EXTRA=<file.json>[:<file.json>...] adds catalogs to the cross-source duplicate check
-- (e.g. the root checkout's newer hyprnux-shell.json); a file replaces the repo's copy of its source.
return function(T)
    local gen = assert(loadfile(T.pkg .. "/tools/gen-catalog.lua"))("--module")
    local B = assert(loadfile(T.base .. "/lib/binds.lua"))()
    local JSON = T.pkg .. "/shortcuts.d/hyprnux-configs.json"
    local CATALOG = T.base .. "/defaults/binds/catalog.lua"
    local C = T.CONFIG

    local function id(combo) return select(2, B.normalize(combo)) end

    -- The binds of a load, as "combo -> dispatcher" (optionally only those whose description matches).
    -- What a press runs: the dispatcher, or for a function bind what it dispatches, joined by " + ".
    local function pressed(sim, b)
        local n = #sim.dispatched()
        sim.press(b.combo, b.submap)
        local out = {}
        for i = n + 1, #sim.dispatched() do out[#out + 1] = sim.dispatched()[i] end
        return table.concat(out, " + ")
    end
    -- `expand`: show what a function bind dispatches (presses it) instead of "function".
    local function bound(sim, pattern, expand)
        local out = {}
        for _, b in ipairs(sim.binds()) do
            if not pattern or b.description:find(pattern) then
                local what = (expand and b.dispatcher == "function") and pressed(sim, b) or b.dispatcher
                out[#out + 1] = b.combo .. " -> " .. what
            end
        end
        return out
    end
    local function find(sim, combo, submap)
        for _, b in ipairs(sim.binds()) do
            if id(b.combo) == id(combo) and b.submap == (submap or "") then return b end
        end
    end

    ------------------------------------------------------------------ normalize / descriptions
    T.test("normalize: aliases, canonical order, key kept verbatim, case-insensitive identity", function()
        T.eq({ B.normalize("shift+super + q") }, { "SUPER + SHIFT + q", "65:q" })
        T.eq({ B.normalize("  win + control + mod1 + Return ") }, { "SUPER + CTRL + ALT + Return", "76:return" })
        T.eq(B.normalize("META + LOGO + MOD4 + x"), "SUPER + x", "aliases of one modifier count once")
        T.eq(B.normalize("SUPER + ALT + Page_down"), "SUPER + ALT + Page_down")
        T.eq(B.normalize("SUPER + code:87"), "SUPER + code:87")
        T.eq(B.normalize("SUPER + mouse:272"), "SUPER + mouse:272")
        T.eq(B.normalize("XF86AudioRaiseVolume"), "XF86AudioRaiseVolume")
        T.eq(B.normalize("CAPS + MOD2 + MOD3 + MOD5 + SHIFT + ALT + CTRL + SUPER + a"),
            "SUPER + CTRL + ALT + SHIFT + CAPS + MOD2 + MOD3 + MOD5 + a")
        T.eq(id("SUPER + SHIFT + Q"), id("shift + SUPER + q"))
        T.ok(id("SUPER + Q") ~= id("SUPER + SHIFT + Q"))
        for _, bad in ipairs({ "SUPER +", "SUPER + SHIFT", "", "Q + SUPER", "SUPER + A + B", "SUPER + Page Up", "SUPER ++ Q" }) do
            local text, err = B.normalize(bad)
            T.eq(text, nil, bad)
            T.ok(type(err) == "string" and err ~= "", bad)
        end
        T.eq(select(2, B.normalize(42)), "combo must be a string")
    end)

    T.test("descriptions: 'Category: label' with exactly the eleven Settings groups", function()
        T.eq(B.CATEGORIES, { "Window", "Workspace", "Group", "Monitor", "Screen", "Capture", "Session", "App", "Media",
            "Utilities", "Shell" })
        for _, c in ipairs(B.CATEGORIES) do T.ok(B.valid_description(c .. ": Something"), c) end
        for _, bad in ipairs({ "Windows: Close", "window: Close", "Window:Close", "Window: ", "Window:  x", "Close",
            ": Close", "Record: screen" }) do
            T.eq(B.valid_description(bad), false, bad)
        end
        T.eq(B.valid_description(nil), false)
        T.eq(B.valid_description({ "Window: x" }), false)
    end)

    T.test("bind: a conflict is two accepted binds on one combo, per submap; rejected and non-consuming binds don't count", function()
        local sim = T.synthetic('{ { "t", pkg = "m" } }', { ["m.lua"] = [[
global <const> *
local b = hyprnux.lib.binds
b.bind("p/nodesc", "SUPER + K", hl.dsp.window.close(), {})
b.bind("p/k", "SUPER + K", hl.dsp.window.close(), { description = "Window: Close" })
b.bind("p/enter1", "SUPER + Enter", hl.dsp.window.close(), { description = "Window: Close" })
b.bind("p/enter2", "SUPER + Enter", hl.dsp.window.close(), { description = "Window: Close" })
b.bind("p/k2", "super + k", hl.dsp.window.pin(), { description = "Window: Pin" })
b.submap("resize", function()
    b.bind("p/k3", "SUPER + K", hl.dsp.submap("reset"), { description = "Window: Leave resize" })
end)
b.bind("p/bad", "SUPER + L", hl.dsp.window.close(), { description = "Window: Close", locked = "yes" })
b.bind("owner-without-id", "SUPER + M", hl.dsp.window.close(), { description = "Window: Close" })
b.bind("p/none", "SUPER + N", nil, { description = "Window: Close" })
b.bind("p/tell", "SUPER + K", hl.dsp.global("x:y"), { description = "App: Tell", non_consuming = true })
b.bind("p/tell2", "SUPER + O", hl.dsp.global("x:y"), { description = "App: Tell", non_consuming = true })
b.bind("p/o", "SUPER + O", hl.dsp.window.close(), { description = "Window: Close" })]] })
        T.ok(sim.load())
        local lib = sim.G.hyprnux.lib.binds
        T.eq(lib.conflicts(), { "SUPER + k: p/k and p/k2" }, "a non-consuming bind shares its combo without a conflict")
        T.eq(lib.count(), 6)
        T.has(lib.failures(), "SUPER + L (p/bad): option 'locked' must be true or false")
        T.has(lib.failures(), "SUPER + M (owner-without-id): owner must be 'source/id'")
        T.has(lib.failures(), "SUPER + N (p/none): no action")
        T.has(sim.G.hyprnux.report_text(), "binds: 6 bound, 1 conflict(s), 6 failure(s)")
    end)

    ------------------------------------------------------------------ catalog() and overrides
    local DEMO = [[
global <const> *
hyprnux.lib.apps.register("terminal", { "foot" })
hyprnux.lib.binds.catalog({ source = "demo", actions = {
    { id = "close", description = "Window: Close", dispatch = { fn = "window.close" }, defaults = { "SUPER + Q" } },
    { id = "float", description = "Window: Float", dispatch = { fn = "window.float", args = { action = "toggle" } },
      defaults = { "SUPER + V", "SUPER + ALT + V" } },
    { id = "pin", description = "Window: Pin", dispatch = { fn = "window.pin" }, defaults = { "SUPER + P" } },
    { id = "term", description = "App: Terminal", app = "terminal", defaults = { "SUPER + Return" } },
    { id = "vol", description = "Media: Volume up", dispatch = { fn = "exec_cmd", args = "wpctl" },
      flags = { "locked", "repeating" }, defaults = { "XF86AudioRaiseVolume" } },
    { id = "odd", description = "Window: Odd", dispatch = { fn = "window.center" }, defaults = { "SUPER + O" } },
    { id = "picker", description = "Window: Center", dispatch = { fn = "window.center" }, defaults = {} },
} }, OVERRIDES)
]]
    local function demo(overrides, prelude)
        return T.synthetic('{ { "t", pkg = "m" } }', { ["m.lua"] = DEMO:gsub("OVERRIDES", overrides) },
            { files = { ["/usr/bin/foot"] = "" }, prelude = prelude })
    end

    T.test("catalog: no overrides binds every default with its flags", function()
        local sim = demo("nil")
        T.ok(sim.load())
        T.eq(bound(sim, nil, true), { "SUPER + Q -> window.close{}", 'SUPER + V -> window.float{{action="toggle"}}',
            'SUPER + ALT + V -> window.float{{action="toggle"}}', "SUPER + P -> window.pin{}",
            "SUPER + Return -> exec_cmd{foot}", "XF86AudioRaiseVolume -> exec_cmd{wpctl}",
            "SUPER + O -> window.center{} + event{hyprnux-layout}" })
        local vol = find(sim, "XF86AudioRaiseVolume")
        T.eq({ vol.flags.locked, vol.flags.repeating, vol.flags.release }, { true, true, false })
        T.eq(find(sim, "SUPER + V").description, "Window: Float")
    end)

    T.test("catalog: an override list replaces the defaults, false unbinds, a missing id keeps them", function()
        local sim = demo([[{ demo = { float = { "SUPER + SHIFT + F" }, pin = false, term = { "SUPER + T", "CTRL + ALT + T" },
            picker = { "SUPER + C" }, gone = { "SUPER + G" }, odd = "SUPER + X" }, other = { close = false } }]])
        T.ok(sim.load())
        T.eq(bound(sim, nil, true), { "SUPER + Q -> window.close{}", 'SUPER + SHIFT + F -> window.float{{action="toggle"}}',
            "SUPER + T -> exec_cmd{foot}", "CTRL + ALT + T -> exec_cmd{foot}", "XF86AudioRaiseVolume -> exec_cmd{wpctl}",
            "SUPER + O -> window.center{} + event{hyprnux-layout}", "SUPER + C -> window.center{} + event{hyprnux-layout}" })
        T.has(sim.errors(), 'require("hyprnux: binds"): demo/odd: override must be a list of combos or false; defaults kept')
        T.eq(sim.G.hyprnux.lib.binds.failures(), {})
    end)

    T.test("catalog: the base reads ~/.config/hypr/hyprnux/shortcut-overrides.lua (data only)", function()
        local sim = T.sim({ files = { [C .. "/hyprnux/shortcut-overrides.lua"] = [[
-- written by Settings
return { ["hyprnux-configs"] = { windowClose = { "SUPER + SHIFT + W" }, windowPin = false, windowCenter = { "SUPER + ALT + X" } },
         ["hyprnux-shell"] = { lock = false } }]] } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(find(sim, "SUPER + Q"), nil)
        T.eq(find(sim, "SUPER + SHIFT + W").dispatcher, "window.close{}")
        T.eq(find(sim, "SUPER + P"), nil)
        T.eq(find(sim, "SUPER + ALT + X").description, "Window: Center")
        T.eq(find(sim, "SUPER + D").description, "Window: Maximize", "untouched actions keep their defaults")

        local evil = T.sim({ files = { [C .. "/hyprnux/shortcut-overrides.lua"] = 'hl.bind("SUPER + Z", hl.dsp.exit())\nreturn {}' } })
        T.ok(evil.load())
        T.eq(find(evil, "SUPER + Z"), nil, "an overrides file cannot run hl")
        T.has(evil.errors(), "shortcut-overrides.lua")
        T.ok(find(evil, "SUPER + Q"), "defaults still bound")
    end)

    T.test("catalog: a keyboard action that moves or sizes a tiled window sends hyprnux-layout right after", function()
        local sim = T.sim()
        T.ok(sim.load())
        local function runs(desc, combo)
            local b = assert(find(sim, combo), combo)
            T.eq(b.description, desc, combo)
            return pressed(sim, b)
        end
        local E = " + event{hyprnux-layout}"
        T.eq(runs("Window: Move left", "SUPER + SHIFT + Left"), 'window.move{{direction="l"}}' .. E)
        T.eq(runs("Window: Move right", "SUPER + SHIFT + Right"), 'window.move{{direction="r"}}' .. E)
        T.eq(runs("Window: Move up", "SUPER + SHIFT + Up"), 'window.move{{direction="u"}}' .. E)
        T.eq(runs("Window: Move down", "SUPER + SHIFT + Down"), 'window.move{{direction="d"}}' .. E)
        T.eq(runs("Window: Shrink the split", "SUPER + ALT + code:20"), "layout{splitratio -0.1}" .. E)
        T.eq(runs("Window: Grow the split", "SUPER + ALT + code:21"), "layout{splitratio +0.1}" .. E)
        T.eq(runs("Window: Resize to 640x480", "CTRL + SUPER + code:51"), "window.resize{{x=640,y=480}}" .. E)
        -- Every other catalog bind stays a plain dispatcher: a mouse drag, focus, another workspace.
        local layout = 0
        for _, b in ipairs(sim.binds()) do
            local category = b.description:match("^(%a+):")
            if b.dispatcher == "function" and (category == "Window" or category == "Workspace")
                and pressed(sim, b):find("hyprnux-layout", 1, true) then
                layout = layout + 1
            end
        end
        T.eq(layout, 7, "the 7 layout binds above, no other Window or Workspace bind")
        T.eq(find(sim, "SUPER + mouse:273").dispatcher, "window.resize{}", "a mouse drag")
        T.eq(find(sim, "SUPER + mouse:272").dispatcher, "window.drag{}")
    end)

    T.test("catalog: a Hyprland without hl.dsp.event keeps every bind on its own dispatcher, and says so", function()
        local sim = demo("nil", "hl.dsp.event = nil\n")
        T.ok(sim.load())
        T.eq(bound(sim, "^Window: Odd"), { "SUPER + O -> window.center{}" })
        T.eq(#sim.binds(), 7)
        T.has(sim.errors(), 'require("hyprnux: binds"): hl.dsp.event missing: layout binds send no hyprnux-layout')
    end)

    T.test("changes_layout: by dispatcher, never a mouse drag, a window.move only by direction", function()
        local yes = { { fn = "layout", args = "togglesplit" }, { fn = "layout", args = "swapsplit" }, { fn = "window.swap", args = { direction = "l" } },
            { fn = "window.center" }, { fn = "window.resize", args = { x = 10, y = 0 } }, { fn = "window.move", args = { direction = "l" } } }
        for _, d in ipairs(yes) do T.eq(B.changes_layout(d, "SUPER + K"), true, d.fn) end
        local no = { { fn = "window.move", args = { workspace = "r+1" } }, { fn = "window.move" }, { fn = "focus", args = { direction = "l" } },
            { fn = "window.close" }, { fn = "exec_cmd", args = "layout" } }
        for _, d in ipairs(no) do T.eq(B.changes_layout(d, "SUPER + K"), false, d.fn) end
        T.eq(B.changes_layout({ fn = "window.resize" }, "SUPER + mouse:273"), false, "a mouse drag")
        T.eq(B.changes_layout(nil, "SUPER + K"), false, "a global or an app")
    end)

    ------------------------------------------------------------------ JSON <-> catalog.lua
    T.test("catalog.lua is exactly what tools/gen-catalog.lua makes of the JSON", function()
        local out, problems = gen.generate(T.read(JSON))
        T.eq(problems, nil)
        T.ok(out == T.read(CATALOG), "catalog.lua is stale: run `lua tools/gen-catalog.lua`")
        T.has(out, "-- Generated by tools/gen-catalog.lua from shortcuts.d/hyprnux-configs.json. Do not edit")
    end)

    T.test("the base's essential shortcuts are exactly these (the shortcut memo's Essential tab)", function()
        local cat, marked = gen.decode(T.read(JSON)), {}
        for _, e in ipairs(cat.actions) do if e.essential then marked[#marked + 1] = e.id end end
        for _, e in ipairs(cat.families or {}) do if e.essential then marked[#marked + 1] = e.id end end
        table.sort(marked)
        T.eq(marked, { "windowClose", "windowFullscreen", "windowMaximize", "workspaceFocus", "workspaceSend" })
    end)

    T.test("each short label is one line of at most 22 characters, in every locale", function()
        local cat = gen.decode(T.read(JSON))
        local long = {}
        for _, lang in ipairs({ "en", "fr" }) do
            local tree = gen.decode(T.read(T.pkg .. "/settings.d/hyprnux-configs/locales/" .. lang .. ".json"))
            for _, list in ipairs({ cat.actions, cat.families or {} }) do
                for _, e in ipairs(list) do
                    if e.shortLabel then
                        local v = tree
                        for part in e.shortLabel:sub(2):gmatch("[^.]+") do v = v[part] end
                        if utf8.len(v) > 22 or v:find("\n") then long[#long + 1] = lang .. ": " .. v end
                    end
                end
            end
        end
        T.eq(long, {})
    end)

    T.test("every action and family of the JSON has an icon for its memo tile", function()
        local cat = gen.decode(T.read(JSON))
        local missing = {}
        for _, e in ipairs(cat.actions) do if e.icon == nil then missing[#missing + 1] = e.id end end
        for _, e in ipairs(cat.families or {}) do if e.icon == nil then missing[#missing + 1] = e.id end end
        T.eq(missing, {})
    end)

    T.test("catalog.lua holds the JSON's actions and families; package commands run from hyprnux.base", function()
        local function load_catalog(base)
            return assert(load(T.read(CATALOG), "=catalog", "t", { hyprnux = { base = base } }))()
        end
        local json = gen.decode(T.read(JSON))
        T.eq(load_catalog("/usr/share/hyprnux/hyprland"), json, "installed: same data as the JSON")
        local dev = load_catalog("/home/me/src/hyprnux-configs/hyprland")
        local quoted = load_catalog("/home/me/My Stuff/hyprland")
        for i, a in ipairs(json.actions) do
            local args = a.dispatch and a.dispatch.args
            if type(args) == "string" and args:find("^/usr/share/hyprnux/hyprland/") then
                T.eq(dev.actions[i].dispatch.args, args:gsub("^/usr/share/hyprnux/hyprland", "/home/me/src/hyprnux-configs/hyprland"))
                T.eq(quoted.actions[i].dispatch.args, args:gsub("^/usr/share/hyprnux/hyprland", "'/home/me/My Stuff/hyprland'"))
            else
                T.eq(dev.actions[i], a)
            end
        end
    end)

    T.test("gen-catalog rejects what Settings, Hyprland or the base would not take", function()
        local function problems(actions, families)
            local cat = { source = "hyprnux-configs", actions = actions, families = families }
            return gen.check(cat)
        end
        local function a(t)
            local x = { id = "x", label = "$configs.shortcuts.x", description = "Window: X", dispatch = { fn = "window.close" }, defaults = {} }
            for k, v in pairs(t) do x[k] = v end
            if x.id ~= "x" and t.label == nil then x.label = "$configs.shortcuts." .. x.id end
            return x
        end
        local function fam(t)
            local x = { id = "f", label = "$configs.shortcuts.f", description = "Workspace: Go to {n}", editable = false,
                members = { { n = 1, combo = "SUPER + 1" }, { n = 2, combo = "SUPER + 2" } } }
            for k, v in pairs(t) do x[k] = v end
            return x
        end
        T.eq(problems({ a({}) }, { fam({}) }), {})
        T.has(problems({ a({ description = "Windows: X" }) }), "x: description must be 'Category: label'")
        T.has(problems({ a({ flags = { "mouse" } }) }), "x: unknown flag 'mouse'")
        T.has(problems({ a({ flags = { "locked", "locked" } }) }), "x: flag 'locked' twice")
        T.has(problems({ a({ label = "X" }) }), "x: label must be $configs.shortcuts.x")
        T.has(problems({ a({ app = "terminal" }) }), "x: needs exactly one of dispatch, app, global")
        T.has(problems({ a({ mouse = true }) }), "x: unknown field 'mouse'")
        T.hasnt(problems({ a({ essential = true }) }, { fam({ essential = true }) }), "essential must be true or absent")
        T.has(problems({ a({ essential = false }) }), "x: essential must be true or absent")
        T.has(problems({}, { fam({ essential = "yes" }) }), "f: essential must be true or absent")
        T.eq(problems({ a({ icon = "x-square" }) }, { fam({ icon = "squares-four" }) }), {})
        T.eq(problems({ a({ id = "windowClose", label = "$configs.shortcuts.windowClose", essential = true,
            shortLabel = "$configs.shortcuts.short.windowClose" }) }), {})
        T.has(problems({ a({ essential = true }) }), "x: an essential entry needs a shortLabel")
        T.has(problems({ a({ id = "short", label = "$configs.shortcuts.short" }) }), "short: id 'short' is taken by the short labels")
        T.has(problems({ a({ shortLabel = "Close" }) }), "x: shortLabel must be $configs.shortcuts.short.x")
        T.has(problems({ a({ shortLabel = "$configs.shortcuts.short.x" }) }), "x: shortLabel: no en translation for configs.shortcuts.short.x")
        T.has(problems({ a({ shortLabel = "$configs.shortcuts.short.x" }) }), "x: shortLabel: no fr translation for configs.shortcuts.short.x")
        if gen.has_icons() then
            T.has(problems({ a({ icon = "no-such-icon" }) }), "x: unknown icon 'no-such-icon'")
        else
            -- Only the refusal of a name needs the shell's icon map (the copy this package ships); the rest of this case holds without it.
            io.stderr:write("skipped: tools/data/foreign/hyprnux-shell/assets/icons/phosphor.json is not in this package\n")
            T.skip("the shell's icon map copy is not in this package")
        end
        T.has(problems({}, { fam({ icon = 3 }) }), "f: unknown icon '3'")
        T.has(problems({ a({ defaults = { "SUPER + Q" } }), a({ id = "y", defaults = { "super + q" } }) }),
            "y: 'super + q' is already used by x")
        T.has(problems({ a({ defaults = { "SUPER +" } }) }), "x: bad key in 'SUPER +'")
        T.has(problems({ a({}), a({}) }), "x: duplicate id")
        T.has(problems({}, { fam({ description = "Workspace: Go" }) }), "f: description must contain {n} exactly once")
        T.has(problems({}, { fam({ description = "Workspace: {n} to {n}" }) }), "f: description must contain {n} exactly once")
        T.has(problems({}, { fam({ members = { { n = 1, combo = "SUPER + 1" }, { n = 2, combo = "SUPER + ALT + 2" } } }) }),
            "f: every member must use the same modifiers")
        T.has(problems({}, { fam({ members = {} }) }), "f: members must list at least 2")
        T.has(problems({}, { fam({ members = { { n = 1, combo = "SUPER + 1" } } }) }), "f: members must list at least 2")
        T.has(problems({}, { fam({ editable = true }) }), "f: editable families are not supported")
        local function app(role) local x = a({ app = role }); x.dispatch = nil; return x end
        T.has(problems({ app("termnal") }), "x: unknown app role 'termnal'")
        T.eq(problems({ app("browser") }), {})
        T.has(problems({ a({ kind = "modifierTap" }) }), "x: kind 'modifierTap' would never be bound by the base")
        T.has(problems({}, { fam({ members = { { n = 1, combo = "SUPER + 1" }, { n = 1, combo = "SUPER + 2" } } }) }), "f: member n = 1 twice")
        T.has(problems({ a({ defaults = { "SUPER + 2" } }) }, { fam({}) }), "f: 'SUPER + 2' is already used by x")
        T.has(problems({}, { fam({}), fam({ id = "g", label = "$configs.shortcuts.g" }) }), "g: 'SUPER + 1' is already used by f")
        T.has(gen.check({ source = "hyprnux-configs", actions = {}, extra = 1 }), "extra: unknown top-level field")
        local _, errs = gen.generate('{ "source": "hyprnux-configs", "actions": [ } ')
        T.has(errs, "JSON:")
    end)

    ------------------------------------------------------------------ across every catalog
    -- Every shortcuts.d catalog of the repo (plus SHORTCUTS_EXTRA), by source; nil outside the repo
    -- (a copy of this package alone). This package's own folder is added when the repo's packages/ does not
    -- hold it, which is so once it is a component.
    local function catalogs()
        if not T.repo then
            io.stderr:write("skipped: packages/hyprnux-shell/shortcuts.d is not in this repository\n")
            return nil
        end
        local by_source, order, seen = {}, {}, {}
        local function add(path)
            if seen[path] then return end
            seen[path] = true
            local cat = gen.decode(T.read(path))
            if not by_source[cat.source] then order[#order + 1] = cat.source end
            by_source[cat.source] = { path = path, cat = cat }
        end
        local h = io.popen("ls -1 '" .. T.repo .. "'/packages/*/shortcuts.d/*.json 2>/dev/null")
        for path in h:lines() do add(path) end
        h:close()
        h = io.popen("ls -1 '" .. T.pkg .. "'/shortcuts.d/*.json 2>/dev/null")
        for path in h:lines() do add(path) end
        h:close()
        for path in (os.getenv("SHORTCUTS_EXTRA") or ""):gmatch("[^:]+") do add(path) end
        local out = {}
        for _, s in ipairs(order) do out[#out + 1] = by_source[s] end
        return out
    end

    -- "<source>/<id> and <source>/<id>: <combo>" for every combo used twice.
    local function duplicates(list)
        local owner, dups = {}, {}
        local function claim(who, combo)
            local key = id(combo)
            if key and owner[key] then dups[#dups + 1] = ("%s and %s: %s"):format(owner[key], who, combo)
            elseif key then owner[key] = who end
        end
        for _, c in ipairs(list) do
            for _, a in ipairs(c.cat.actions or {}) do
                for _, combo in ipairs(a.defaults or {}) do claim(c.cat.source .. "/" .. a.id, combo) end
            end
            for _, f in ipairs(c.cat.families or {}) do
                for _, m in ipairs(f.members or {}) do claim(c.cat.source .. "/" .. f.id, m.combo) end
            end
        end
        return dups
    end

    T.test("no default combo is used twice across every shortcuts.d catalog (actions and families)", function()
        local list = catalogs()
        if not list then return T.skip("not inside the repo (no sibling packages)") end
        local sources = {}
        for _, c in ipairs(list) do sources[#sources + 1] = c.cat.source end
        T.has(sources, "hyprnux-configs")
        local shell = io.open(T.repo .. "/packages/hyprnux-shell/shortcuts.d")   -- the shell is in this checkout
            or io.open(T.repo .. "/components/hyprnux-shell/hyprnux-shell/shortcuts.d")
        if shell then shell:close(); T.has(sources, "hyprnux-shell") end
        T.eq(duplicates(list), {})
        local clash = { { cat = { source = "a", actions = { { id = "x", defaults = { "SUPER + V" } } } } },
            { cat = { source = "b", actions = {}, families = { { id = "f", members = { { n = 1, combo = "super + v" } } } } } } }
        T.eq(duplicates(clash), { "a/x and b/f: super + v" }, "the check itself catches a cross-source clash")
    end)

    T.test("no other catalog's default takes a combo the base binds, Lua-only binds included", function()
        local list = catalogs()
        if not list then return T.skip("not inside the repo (no sibling packages)") end
        local sim = T.sim()
        T.ok(sim.load())
        local base = {}
        for _, b in ipairs(sim.binds()) do
            local key = (b.submap == "" or b.flags.submap_universal) and id(b.combo)
            if key then base[key] = b.description or b.combo end
        end
        T.ok(base[id("SUPER + code:21")] and base[id("SUPER + ALT + F1")], "the Lua-only binds are in the list")
        local clashes = {}
        for _, c in ipairs(list) do
            if c.cat.source ~= "hyprnux-configs" then
                local function check(who, combo)
                    local key = id(combo)
                    if key and base[key] then
                        clashes[#clashes + 1] = ("%s/%s: %s (the base: %s)"):format(c.cat.source, who, combo, base[key])
                    end
                end
                for _, a in ipairs(c.cat.actions or {}) do
                    for _, combo in ipairs(a.defaults or {}) do check(a.id, combo) end
                end
                for _, f in ipairs(c.cat.families or {}) do
                    for _, m in ipairs(f.members or {}) do check(f.id, m.combo) end
                end
            end
        end
        T.eq(clashes, {})
    end)

    T.test("every dispatch.fn is a real hl.dsp dispatcher on Settings' catalog allowlist", function()
        local PREFIXES = { "window.", "workspace.", "group.", "cursor." }   -- hyprnux-settings catalog.rs
        local EXACT = { focus = true, exec_cmd = true, global = true, layout = true, submap = true, dpms = true, pass = true,
            send_shortcut = true }
        local D = T.hyprsim.DISPATCHERS
        for _, a in ipairs(gen.decode(T.read(JSON)).actions) do
            if a.dispatch then
                local fn = a.dispatch.fn
                local ok = EXACT[fn] == true
                for _, p in ipairs(PREFIXES) do ok = ok or (fn:sub(1, #p) == p and fn:sub(#p + 1):match("^[%a_][%w_]*$") ~= nil) end
                T.ok(ok, a.id .. ": " .. fn .. " is not on Settings' allowlist")
                local ns, leaf = fn:match("^(%w+)%.(.+)$")
                local known = ns and type(D[ns]) == "table" and false or D[fn] == true
                if ns then for _, x in ipairs(D[ns] or {}) do known = known or x == leaf end end
                T.ok(known, a.id .. ": hl.dsp." .. fn .. " does not exist")
            end
        end
    end)

    T.test("every catalog label is a $configs.shortcuts.<id> key both catalogs define", function()
        local json = gen.decode(T.read(JSON))
        local langs = {}
        for _, lang in ipairs({ "en", "fr" }) do
            local path = T.pkg .. "/settings.d/hyprnux-configs/locales/" .. lang .. ".json"
            langs[lang] = assert(gen.decode(T.read(path)).configs.shortcuts, path)
        end
        local entries = {}
        for _, a in ipairs(json.actions) do entries[#entries + 1] = a end
        for _, f in ipairs(json.families) do entries[#entries + 1] = f end
        local ids = {}
        for _, e in ipairs(entries) do
            T.eq(e.label, "$configs.shortcuts." .. e.id)
            ids[e.id] = true
            for lang, keys in pairs(langs) do
                T.ok(type(keys[e.id]) == "string" and keys[e.id] ~= "", lang .. ".json has no configs.shortcuts." .. e.id)
            end
        end
        -- configs.shortcuts.short holds the short labels: one per entry that names it, and no other.
        local shorts = {}
        for _, e in ipairs(entries) do if e.shortLabel then shorts[e.id] = true end end
        for lang, keys in pairs(langs) do
            for k in pairs(keys) do
                if k ~= "short" then T.ok(ids[k], lang .. ".json: configs.shortcuts." .. k .. " is not in the catalog") end
            end
            for k in pairs(type(keys.short) == "table" and keys.short or {}) do
                T.ok(shorts[k], lang .. ".json: configs.shortcuts.short." .. k .. " is not a shortLabel of the catalog")
            end
        end
    end)

    ------------------------------------------------------------------ the real base
    T.test("base: every catalog action and family member is bound, described, without conflict", function()
        local sim = T.sim({ files = { ["/usr/bin/foot"] = "" } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        local b = sim.G.hyprnux.lib.binds
        T.eq(b.conflicts(), {})
        T.eq(b.failures(), {})
        local json = gen.decode(T.read(JSON))
        local want = 0
        for _, a in ipairs(json.actions) do
            for _, combo in ipairs(a.defaults) do
                want = want + 1
                local got = find(sim, combo)
                T.ok(got, combo .. " not bound")
                T.eq(got.key, combo, "bound with the text it is written with")
                T.eq(got.description, a.description, combo)
                for _, flag in ipairs(a.flags or {}) do T.eq(got.flags[flag], true, combo .. " " .. flag) end
            end
        end
        for _, f in ipairs(json.families) do
            for _, m in ipairs(f.members) do
                want = want + 1
                local got = find(sim, m.combo)
                T.ok(got, m.combo .. " not bound")
                T.eq(got.description, (f.description:gsub("{n}", tostring(m.n))), m.combo)
                T.eq(got.dispatcher, "function")
            end
        end
        want = want + 10   -- zoom in/out, the virtual-machine toggle, the lid, the four snap arrows, the hidden-windows rescue
        -- The welcome tour's submap repeats some of them (test_tour.lua).
        local main = 0
        for _, x in ipairs(sim.binds()) do if x.submap ~= "hyprnux-tour" then main = main + 1 end end
        T.eq(main, want)
        T.eq(b.count(), #sim.binds())
        for _, x in ipairs(sim.binds()) do T.ok(B.valid_description(x.description), x.combo .. ": " .. x.description) end
    end)

    T.test("base: every default key is named the same in every layout (digits and punctuation bind by key code)", function()
        local sim = T.sim()
        T.ok(sim.load())
        local bad = {}
        for _, x in ipairs(sim.binds()) do
            if T.layout_bound_key(x.combo) then bad[#bad + 1] = x.combo end
        end
        T.eq(bad, {})
        T.eq(T.unaccepted_layout_conflicts(sim.binds()), {}, "a code bind on a key that types a bound letter")
        T.has(T.layout_conflicts({ { combo = "SUPER + code:60" }, { combo = "SUPER + V" } }), "us:dvorak: SUPER + code:60 = SUPER + V")
        local m = T.layout_conflicts({ { combo = "SUPER + code:47" }, { combo = "super + m" } })
        T.has(m, "fr: SUPER + code:47 = super + m")
        T.has(m, "be: SUPER + code:47 = super + m")
        T.eq(T.unaccepted_layout_conflicts({ { combo = "SUPER + code:61" }, { combo = "SUPER + F" } }), {}, "an accepted conflict")
        T.has(T.unaccepted_layout_conflicts({ { combo = "SUPER + code:60" }, { combo = "SUPER + V" } }), "us:dvorak: SUPER + code:60 = SUPER + V")
        T.eq(find(sim, "SUPER + code:10").description, "Workspace: Go to workspace 1")
        T.eq(find(sim, "SUPER + ALT + code:19").description, "Window: Send to workspace 10")
        T.eq(find(sim, "SUPER + code:20").description, "Screen: Zoom out")
        T.eq(T.layout_bound_key("SUPER + 1"), "1")
        T.eq(T.layout_bound_key("SUPER + slash"), "slash")
        T.eq(T.layout_bound_key("SUPER + Period"), "Period")
        T.eq(T.layout_bound_key("SUPER + Q"), nil)
        T.eq(T.layout_bound_key("SUPER + F1"), nil)
        T.eq(T.layout_bound_key("SUPER + code:61"), nil)
        T.eq(T.layout_bound_key("SUPER + ampersand"), "ampersand", "an AZERTY keysym")
        T.eq(T.layout_bound_key("SUPER + eacute"), "eacute")
        T.eq(T.layout_bound_key("SUPER + KP_End"), "KP_End", "the keypad binds by code")
        T.eq(T.layout_bound_key("SUPER + XF86AudioMute"), nil)
        T.eq(T.layout_bound_key("switch:on:Lid Switch"), nil)
        T.eq(T.layout_bound_key("SUPER + mouse:272"), nil)
    end)

    T.test("base: the fixture generator and the key-label library list the same key codes", function()
        local function codes(source, pattern)
            local list = source:match(pattern)
            local out = {}
            for n in list:gmatch("%d+") do out[#out + 1] = tonumber(n) end
            return out
        end
        local gen = codes(T.read(T.pkg .. "/tools/gen-keymaps.py"), "\nCODES = (%b[])")
        T.eq(#gen, 22, "tools/gen-keymaps.py lists the codes")
        local lib = T.sibling("hyprnux-keylabels", "src/lib.rs")   -- in the repository, not in a package's source tree
        if not lib then return end
        T.eq(gen, codes(lib, "LAYOUT_DEPENDENT_CODES: %b[] = (%b[])"))
    end)

    T.test("base: hl.unbind with the combo's written text removes it; another modifier order misses", function()
        local sim = T.sim({ files = { [C .. "/custom.lua"] = 'hl.unbind("CTRL + SUPER + SHIFT + Right")\nhl.unbind("super+shift+alt+q")\n' } })
        T.ok(sim.load())
        T.eq(find(sim, "CTRL + SUPER + SHIFT + Right"), nil)
        T.eq(find(sim, "SUPER + SHIFT + ALT + Q"), nil, "spaces and case do not count")
        local other = T.sim({ files = { [C .. "/custom.lua"] = 'hl.unbind("SUPER + CTRL + SHIFT + Right")\n' } })
        T.ok(other.load())
        T.ok(find(other, "CTRL + SUPER + SHIFT + Right"), "a different modifier order is another text")
    end)

    T.test("base: record binds call the shell's recorder, never on the lock screen", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.eq(find(sim, "SUPER + SHIFT + R").dispatcher, "global{quickshell:recordRegion}")
        T.eq(find(sim, "SUPER + ALT + R").dispatcher, "global{quickshell:recordRegion}")
        T.eq(find(sim, "CTRL + ALT + R").dispatcher, "global{quickshell:recordScreen}")
        T.eq(find(sim, "SUPER + SHIFT + ALT + R").dispatcher, "global{quickshell:recordScreenSound}")
        for _, k in ipairs({ "SUPER + SHIFT + R", "SUPER + ALT + R", "CTRL + ALT + R", "SUPER + SHIFT + ALT + R" }) do
            -- Not locked: a press at the lock screen would start an unbounded recording. The
            -- shell stops one already running when the screen locks.
            T.eq(find(sim, k).flags.locked, false, k)
            T.has(find(sim, k).description, "Capture: Record ")
        end
    end)

    T.test("base: removed and shell-owned combos stay unbound", function()
        local sim = T.sim()
        T.ok(sim.load())
        for _, k in ipairs({ "SUPER + CTRL + T", "SUPER + SHIFT + A", "SUPER + SHIFT + ALT + mouse:273", "SUPER + ALT + F11",
            "SUPER + ALT + F12", "SUPER + ALT + Equal", "SUPER + V", "SUPER + Period" }) do
            T.eq(find(sim, k), nil, k)
        end
    end)

    T.test("workspace families: the digit goes to that workspace of the current group", function()
        local sim = T.sim()
        T.ok(sim.load())
        for i = #sim.dispatched(), 1, -1 do sim.dispatched()[i] = nil end   -- the load's events (defaults/announce.lua)
        sim.G.hl.get_active_workspace = function() return { id = 23, name = "23" } end
        sim.press("SUPER + code:13")
        sim.press("SUPER + code:19")
        sim.press("SUPER + ALT + code:10")
        sim.press("SUPER + code:89")
        sim.press("SUPER + ALT + code:90")
        T.eq(sim.dispatched(), { "focus{{workspace=24}}", "focus{{workspace=30}}", "window.move{{follow=false,workspace=21}}",
            "focus{{workspace=23}}", "window.move{{follow=false,workspace=30}}" })
        sim.G.hl.get_active_workspace = function() return nil end
        sim.press("SUPER + code:11")
        T.eq(sim.dispatched()[6], "focus{{workspace=2}}", "no active workspace: the first group")
    end)

    T.test("workspace families: an unknown family is reported, the others still bind", function()
        local src = T.read(CATALOG):gsub('id = "workspaceSendKeypad"', 'id = "workspaceSomething"')
        local sim = T.sim({ files = { [T.base .. "/defaults/binds/catalog.lua"] = src } })
        T.ok(sim.load())
        T.has(sim.errors(), 'require("hyprnux: binds"): hyprnux-configs/workspaceSomething: no workspace action for this family')
        T.ok(find(sim, "SUPER + ALT + code:12"), "the other families are bound")
        T.eq(find(sim, "SUPER + ALT + code:89"), nil)
    end)

    T.test("zoom: SUPER + code:20 / code:21 (minus / equal) step 0.3 between 1 and 3, repeating", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.eq(find(sim, "SUPER + code:21").flags.repeating, true)
        T.eq(find(sim, "SUPER + code:20").flags.repeating, true)
        local function zoom() return (sim.option("cursor.zoom_factor")) end
        for _ = 1, 3 do sim.press("SUPER + code:21") end
        T.ok(math.abs(zoom() - 1.9) < 1e-9, tostring(zoom()))
        for _ = 1, 5 do sim.press("SUPER + code:21") end
        T.eq(zoom(), 3.0)
        for _ = 1, 20 do sim.press("SUPER + code:20") end
        T.eq(zoom(), 1.0)
    end)

    T.test("virtual-machine submap: SUPER + ALT + F1 enters and leaves, in every submap", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.has(sim.submaps(), "virtual-machine")
        for i = #sim.dispatched(), 1, -1 do sim.dispatched()[i] = nil end   -- the load's events (defaults/announce.lua)
        local b = find(sim, "SUPER + ALT + F1", "virtual-machine")
        T.eq(b.flags.submap_universal, true)
        T.eq(b.description, "Utilities: Pass keys to a virtual machine")
        sim.press("SUPER + ALT + F1", "virtual-machine")
        T.eq(sim.dispatched(), { "exec_cmd{notify-send 'Entered Virtual Machine submap' 'Keybinds disabled. hit SUPER+ALT+F1 to escape' -a 'Hyprland'}",
            "submap{virtual-machine}" })
        sim.G.hl.get_current_submap = function() return "virtual-machine" end
        sim.press("SUPER + ALT + F1", "virtual-machine")
        T.eq(sim.dispatched()[3], "exec_cmd{notify-send 'Exited Virtual Machine submap' 'Keybinds re-enabled' -a 'Hyprland'}")
        T.eq(sim.dispatched()[4], "submap{reset}")
    end)

    -- The JSON decoder's string scanner, run under an instruction budget: a decoder that stops
    -- advancing fails the test instead of spinning (and growing memory) forever.
    local function bounded_decode(text)
        local budget = 200000
        debug.sethook(function() error("decoder did not finish within its budget", 0) end, "", budget)
        local ok, res = pcall(gen.decode, text)
        debug.sethook()
        return ok, res
    end

    T.test("JSON decoder: a raw DEL (0x7F) in a string is a plain character", function()
        local ok, res = bounded_decode('["a\127b", "\127", "x\127"]')
        T.ok(ok, res)
        T.eq(res[1], "a\127b")
        T.eq(res[2], "\127")
        T.eq(res[3], "x\127")
    end)

    T.test("JSON decoder: a raw control byte (0x00-0x1F) in a string is refused with an error", function()
        for _, byte in ipairs({ 0, 1, 9, 10, 31 }) do
            local ok, err = bounded_decode('["a' .. string.char(byte) .. 'b"]')
            T.ok(not ok, "byte " .. byte .. " was accepted")
            T.has(err, "control character in string")
        end
    end)

    T.test("JSON decoder: \\u007f decodes to DEL", function()
        local ok, res = bounded_decode('{"k": "a\\u007fb"}')
        T.ok(ok, res)
        T.eq(res.k, "a\127b")
    end)

    T.test("JSON decoder: an unterminated string is refused with an error", function()
        for _, text in ipairs({ '"abc', '["abc', '{"k": "abc\127', '"abc\\' }) do
            local ok, err = bounded_decode(text)
            T.ok(not ok, "accepted " .. text)
            T.ok(type(err) == "string" and err:find("JSON:", 1, true), "not a JSON error: " .. tostring(err))
        end
    end)
end
