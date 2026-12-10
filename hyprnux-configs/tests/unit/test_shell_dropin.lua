-- The shell's drop-in (hyprnux-shell installs hyprland/hyprnux-shell.lua as
-- /usr/share/hyprnux/hyprland.d/50-hyprnux-shell.lua) loaded on top of this base, from the same
-- checkout: it must follow the base's drop-in rules. Also the shell's browser list (the dock's
-- default pin), which follows the base's browser role. Skipped when the shell is not next to it.
return function(T)
    local DROPIN = "/usr/share/hyprnux/hyprland.d/50-hyprnux-shell.lua"
    local source, path = T.sibling("hyprnux-shell", "hyprland/hyprnux-shell.lua")
    if not source then return end
    local SHELL = path:match("^(.*)/[^/]*$")   -- the shell's hyprland/ folder

    local function load(files)
        local sim = T.sim({ files = files, real = { SHELL }, dirs = { "/usr/share/hyprnux/hyprland.d" } })
        T.ok(sim.load())
        return sim
    end
    local function combos(sim)
        local keys = {}
        for _, x in ipairs(sim.binds()) do
            if x.submap == "" then keys[x.combo] = x.description end -- the main submap: the tour's copies are its own
        end
        return keys
    end

    T.test("shell drop-in: loads with no error, every bind described and conflict-free, every layer rule named", function()
        local sim = load({ [DROPIN] = source })
        T.eq(sim.errors(), {})
        T.eq(sim.runtime_errors(), {})
        T.eq(sim.violations(), {}, "no global, dofile, timer or subprocess at load")
        local b = sim.G.hyprnux.lib.binds
        T.eq(b.conflicts(), {})
        T.eq(b.failures(), {})
        for _, x in ipairs(sim.binds()) do T.ok(b.valid_description(x.description), x.combo .. ": " .. tostring(x.description)) end
        T.ok(sim.rule("layer", "hyprnux-shell:layer:bar"), "hyprnux-shell:layer:bar")
        T.ok(sim.rule("layer", "hyprnux-shell:layer:launcher"), "hyprnux-shell:layer:launcher")
        for _, r in ipairs(sim.layer_rules()) do
            T.ok(type(r.name) == "string" and (r.name:match("^hyprnux:") or r.name:match("^hyprnux%-shell:")), "unnamed layer rule")
        end
        T.eq(combos(sim)["SUPER + L"], "Session: Lock", "the shell binds its shortcuts")
        T.eq(combos(sim)["SUPER + Space"], "App: Toggle launcher (chord)")
    end)

    T.test("shell drop-in: every key is named the same in every layout (digits and punctuation bind by key code)", function()
        local sim = load({ [DROPIN] = source })
        local bad = {}
        for _, x in ipairs(sim.binds()) do
            if T.layout_bound_key(x.combo) then bad[#bad + 1] = x.combo end
        end
        T.eq(bad, {})
        -- Exactly the accepted conflicts of layout_exceptions.lua: none more, none stale.
        T.eq(T.layout_conflicts(sim.binds()), T.layout_exceptions, "a code bind on a key that types a bound letter")
    end)

    T.test("shell drop-in: a config that also requires the shell's own copy binds nothing twice", function()
        local once = load({ [DROPIN] = source })
        local twice = load({ [DROPIN] = source,
            [T.CONFIG .. "/custom.lua"] = ('require("%s/hyprnux-shell")\n'):format(SHELL) })
        T.eq(twice.errors(), {})
        T.eq(#twice.binds(), #once.binds())
        T.ok(#once.binds() > #load({}).binds(), "the drop-in adds binds")
        T.eq(twice.G.hyprnux.lib.binds.conflicts(), {})
    end)

    -- The rescue for windows the dock hid is the base's own bind (defaults/binds/hidden.lua), so it works with the
    -- shell dead: the drop-in has no bind of it, and the key has one owner, with or without the drop-in.
    T.test("shell drop-in: the hidden-windows rescue (SUPER + SHIFT + H) is the base's, the shell binds nothing for it", function()
        local base = load({})
        local sim = load({ [DROPIN] = source })
        for _, s in ipairs({ base, sim }) do
            T.eq(combos(s)["SUPER + SHIFT + H"], "Window: Show every hidden window")
            local n = 0
            for _, x in ipairs(s.binds()) do
                if x.combo == "SUPER + SHIFT + H" then n = n + 1 end
            end
            T.eq(n, 1, "no other bind on the combo")
            T.eq(s.G.hyprnux.lib.binds.conflicts(), {})
            T.eq(combos(s)["SUPER + H"], nil, "SUPER + H stays free (voice dictation)")
        end
        T.eq(sim.G.hyprnux.lib.binds.combos("hyprnux-shell/dockShowHidden"), {}, "no shell action of that name")
        T.eq(source:find("dockShowHidden", 1, true), nil, "nothing of it in the drop-in's text")
    end)

    T.test("shell drop-in: Settings' overrides move or turn off a shell shortcut", function()
        local sim = load({ [DROPIN] = source, [T.CONFIG .. "/hyprnux/shortcut-overrides.lua"] =
            'return { ["hyprnux-shell"] = { lock = false, controlCenterToggle = { "SUPER + ALT + C" } } }' })
        local keys = combos(sim)
        T.eq(keys["SUPER + L"], nil, "lock turned off")
        T.eq(keys["SUPER + ALT + C"], "Shell: Toggle control center")
        T.eq(keys["SUPER + C"], nil)
    end)

    T.test("shell browsers.json: its commands, in order and once each, are the base's browser role", function()
        local doc = T.hyprsim.from_json(T.read(SHELL .. "/../config/browsers.json"))
        local commands, seen = {}, {}
        for _, b in ipairs(doc.browsers) do
            T.ok(type(b.desktop) == "string" and b.desktop ~= "", "a desktop entry id")
            if not seen[b.command] then seen[b.command] = true; commands[#commands + 1] = b.command end
        end
        local prefs = assert(loadfile(T.base .. "/defaults/prefs.lua", "t", {}))()
        T.eq(commands, prefs.apps.browser)
    end)

    T.test("shell drop-in: a key pressed while Super is held cancels the launcher tap, a key without Super does not", function()
        local CANCEL = "global{quickshell:launcherToggleInterrupt}"
        local function count(sim)
            local n = 0
            for _, d in ipairs(sim.dispatched()) do if d == CANCEL then n = n + 1 end end
            return n
        end
        local sim = load({ [DROPIN] = source })
        sim.emit("input.keyboard.key", 38, 1, 1)   -- A, no Super
        T.eq(count(sim), 0, "typing alone sends nothing")
        sim.emit("input.keyboard.key", 133, 2, 1)  -- Super_L down
        T.eq(count(sim), 0, "Super alone sends nothing")
        sim.emit("input.keyboard.key", 24, 3, 1)   -- Q down: a chord
        sim.emit("input.keyboard.key", 25, 4, 1)   -- W down: still one cancel
        T.eq(count(sim), 1, "a chord cancels once")
        sim.emit("input.keyboard.key", 24, 5, 0)
        sim.emit("input.keyboard.key", 133, 6, 0)  -- Super up
        sim.emit("input.keyboard.key", 24, 7, 1)
        T.eq(count(sim), 1, "after Super is up a key sends nothing")
        sim.emit("input.keyboard.key", 134, 8, 1)  -- Super_R down: armed again
        sim.emit("input.keyboard.key", 24, 9, 1)
        T.eq(count(sim), 2, "the next Super hold cancels again")
        local off = load({ [T.CONFIG .. "/hyprnux/shortcut-overrides.lua"] = 'return { ["hyprnux-shell"] = { launcherTap = false } }',
            [DROPIN] = source })
        off.emit("input.keyboard.key", 133, 1, 1)
        off.emit("input.keyboard.key", 24, 2, 1)
        T.eq(count(off), 0, "the tap turned off in Settings: no listener")
    end)

    T.test("shell drop-in: a repeated Super (a virtual keyboard's state 2) is neither a new press nor a release", function()
        local CANCEL = "global{quickshell:launcherToggleInterrupt}"
        local sim = load({ [DROPIN] = source })
        sim.emit("input.keyboard.key", 133, 1, 1)  -- Super_L down
        sim.emit("input.keyboard.key", 133, 2, 2)  -- Super_L repeat
        sim.emit("input.keyboard.key", 133, 3, 2)  -- Super_L repeat
        sim.emit("input.keyboard.key", 24, 4, 1)   -- Q down: a chord
        local n = 0
        for _, d in ipairs(sim.dispatched()) do if d == CANCEL then n = n + 1 end end
        T.eq(n, 1, "the chord cancels exactly once")
    end)
end
