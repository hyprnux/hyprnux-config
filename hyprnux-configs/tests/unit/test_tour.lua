-- The welcome tour's practice submap (defaults/binds/tour.lua): only the taught actions, on the
-- user's own combos as bound (Settings' overrides included), Escape always leaving, and the
-- 4-finger horizontal swipe redirected to the shell while it is active. Loaded with the shell's
-- drop-in from the same checkout, like test_shell_dropin.lua; skipped when the shell is not there.
return function(T)
    local DROPIN = "/usr/share/hyprnux/hyprland.d/50-hyprnux-shell.lua"
    local OVERRIDES = T.CONFIG .. "/hyprnux/shortcut-overrides.lua"
    local TOUR = "hyprnux-tour"
    local source, path = T.sibling("hyprnux-shell", "hyprland/hyprnux-shell.lua")
    if not source then return end
    local SHELL = path:match("^(.*)/[^/]*$")

    -- opts.shell = false leaves the shell's drop-in out; opts.no_tour replaces tour.lua with an
    -- empty module (the base without the tour).
    local function load(files, opts)
        opts = opts or {}
        local all = {}
        if opts.shell ~= false then all[DROPIN] = source end
        if opts.no_tour then all[T.base .. "/defaults/binds/tour.lua"] = "global <const> *\n" end
        for p, c in pairs(files or {}) do all[p] = c end
        local sim = T.sim({ files = all, real = { SHELL }, outputs = opts.outputs,
            dirs = { "/usr/share/hyprnux/hyprland.d", "/etc/hyprnux/hyprland.d" } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.runtime_errors(), {})
        return sim
    end

    -- The tour's binds as "combo = dispatcher | description", sorted.
    local function tour_binds(sim)
        local out = {}
        for _, b in ipairs(sim.binds()) do
            if b.submap == TOUR then out[#out + 1] = ("%s = %s | %s"):format(b.key, b.dispatcher, b.description) end
        end
        table.sort(out)
        return out
    end

    -- Every bind outside the tour, with its flags, sorted.
    local function outside(sim)
        local out = {}
        for _, b in ipairs(sim.binds()) do
            if b.submap ~= TOUR then
                out[#out + 1] = table.concat({ b.key, b.submap, b.dispatcher, T.hyprsim.serialize(b.flags), b.description }, " | ")
            end
        end
        table.sort(out)
        return out
    end

    local function press(sim, combo)
        local before = #sim.dispatched()
        sim.press(combo, TOUR)
        return table.move(sim.dispatched(), before + 1, #sim.dispatched(), 1, {})
    end

    local G1, G2 = "global{quickshell:tourGo1}", "global{quickshell:tourGo2}"
    local S1, S2 = "global{quickshell:tourSend1}", "global{quickshell:tourSend2}"
    local LAUNCHER = "global{quickshell:tourLauncher}"
    local CHORD = "global{quickshell:tourLauncherChord}"
    local INTERRUPT = "global{quickshell:tourLauncherInterrupt}"
    local CLOSE_DEMO = "global{quickshell:tourClose}"
    local FLOAT, PIN = "global{quickshell:tourFloat}", "global{quickshell:tourPin}"
    local MAXIMIZE, FULLSCREEN = "global{quickshell:tourMaximize}", "global{quickshell:tourFullscreen}"
    local CLIPBOARD = "global{quickshell:tourClipboard}"
    local POWER_MENU = "global{quickshell:powerMenuToggle}"
    local POWER_KEY = "global{quickshell:powerKey}"
    -- The launcher tap's cancel keys, as the shell binds them (non-consuming, beside the tap).
    local CANCEL_KEYS = { "CTRL + Super_L", "CTRL + Super_R", "SUPER + mouse:272", "SUPER + mouse:273", "SUPER + mouse:274",
        "SUPER + mouse:275", "SUPER + mouse:276", "SUPER + mouse:277", "SUPER + mouse_up", "SUPER + mouse_down" }
    local CANCEL_DESCRIPTION = "Shell: Tour: cancel the launcher tap"

    local DEFAULT_TOUR = {
        "Escape = global{quickshell:tourExit} | Shell: Tour: tell the shell the tour is over",
        "Escape = submap{reset} | Shell: Tour: leave the tour",
        "SUPER + ALT + code:10 = global{quickshell:tourSend1} | Shell: Tour: send the window to workspace 1",
        "SUPER + ALT + code:11 = global{quickshell:tourSend2} | Shell: Tour: send the window to workspace 2",
        "SUPER + ALT + code:87 = global{quickshell:tourSend1} | Shell: Tour: send the window to workspace 1",
        "SUPER + ALT + code:88 = global{quickshell:tourSend2} | Shell: Tour: send the window to workspace 2",
        "SUPER + ALT + Space = " .. FLOAT .. " | Shell: Tour: float or tile the window",
        "SUPER + D = " .. MAXIMIZE .. " | Shell: Tour: maximize the window",
        "SUPER + F = " .. FULLSCREEN .. " | Shell: Tour: make the window fullscreen",
        "SUPER + P = " .. PIN .. " | Shell: Tour: pin the window",
        "SUPER + V = " .. CLIPBOARD .. " | Shell: Tour: toggle the clipboard history",
        "SUPER + Down = focus{{direction=\"d\"}} | Shell: Tour: focus the window below",
        "SUPER + Left = focus{{direction=\"l\"}} | Shell: Tour: focus the window on the left",
        "SUPER + Q = " .. CLOSE_DEMO .. " | Shell: Tour: close the window",
        "CTRL + ALT + Delete = " .. POWER_MENU .. " | Shell: Tour: open the power menu",
        "XF86PowerOff = " .. POWER_KEY .. " | Shell: Tour: open the power menu",
        "SUPER + Space = " .. CHORD .. " | Shell: Tour: open the launcher",
        "SUPER + Right = focus{{direction=\"r\"}} | Shell: Tour: focus the window on the right",
        "SUPER + Super_L = " .. LAUNCHER .. " | Shell: Tour: open the launcher",
        "SUPER + Super_R = " .. LAUNCHER .. " | Shell: Tour: open the launcher",
        "SUPER + Up = focus{{direction=\"u\"}} | Shell: Tour: focus the window above",
        "SUPER + code:10 = global{quickshell:tourGo1} | Shell: Tour: go to workspace 1",
        "SUPER + code:11 = global{quickshell:tourGo2} | Shell: Tour: go to workspace 2",
        "SUPER + code:87 = global{quickshell:tourGo1} | Shell: Tour: go to workspace 1",
        "SUPER + code:88 = global{quickshell:tourGo2} | Shell: Tour: go to workspace 2",
        "SUPER + mouse:272 = window.drag{} | Shell: Tour: move a window with the mouse",
        "SUPER + mouse:274 = window.drag{} | Shell: Tour: move a window with the mouse",
    }
    for _, key in ipairs(CANCEL_KEYS) do
        DEFAULT_TOUR[#DEFAULT_TOUR + 1] = ("%s = %s | %s"):format(key, INTERRUPT, CANCEL_DESCRIPTION)
    end
    table.sort(DEFAULT_TOUR)

    -- The main-submap binds that work on the lock screen, and the lock shortcut, as tour_binds
    -- lists them, with their flags: the tour keeps them as they are.
    local function always(sim)
        local out = {}
        for _, b in ipairs(sim.binds()) do
            if b.submap == "" and (b.flags.locked or b.description == "Session: Lock") then
                out[#out + 1] = ("%s = %s | %s"):format(b.key, b.dispatcher, b.description)
            end
        end
        table.sort(out)
        return out
    end
    local function signature(b) return table.concat({ b.key, b.dispatcher, T.hyprsim.serialize(b.flags), b.description }, " | ") end

    T.test("tour: with the defaults, the submap holds exactly the taught actions on their default combos", function()
        local sim = load()
        local want = table.move(DEFAULT_TOUR, 1, #DEFAULT_TOUR, 1, {})
        for _, line in ipairs(always(sim)) do want[#want + 1] = line end
        table.sort(want)
        T.eq(tour_binds(sim), want)
        local b = sim.G.hyprnux.lib.binds
        T.eq(b.conflicts(), {})
        T.eq(b.failures(), {})
        local main = {}
        for _, x in ipairs(sim.binds()) do if x.submap == "" then main[signature(x)] = true end end
        for _, x in ipairs(sim.binds()) do
            if x.submap == TOUR then
                T.ok(b.valid_description(x.description), x.key)
                T.ok(x.description:match("^Shell: Tour: ") or main[signature(x)], x.key .. ": a taught action, or a main bind kept as it is")
            end
        end
        -- The tap's keys keep the original's flags (it needs ignore_mods), the cancel keys stay
        -- non-consuming (the key still reaches the next bind), and so is Escape's global; the others have none.
        local cancel = { Escape = true }
        for _, key in ipairs(CANCEL_KEYS) do cancel[key] = true end
        for _, x in ipairs(sim.binds()) do
            if x.submap == TOUR and x.description:match("^Shell: Tour: ") then
                T.eq(x.flags.ignore_mods == true, x.dispatcher == LAUNCHER, x.key)
                T.eq(x.flags.non_consuming == true, cancel[x.key] == true and (x.dispatcher == INTERRUPT or x.dispatcher == "global{quickshell:tourExit}"), x.key)
            end
        end
        T.ok(T.hyprsim.serialize(sim.submaps()):find(TOUR, 1, true), "the submap is defined")
    end)

    T.test("tour: each bind runs its action in the submap", function()
        local sim = load()
        T.eq(press(sim, "SUPER + Left"), { 'focus{{direction="l"}}' })
        T.eq(press(sim, "SUPER + Right"), { 'focus{{direction="r"}}' })
        T.eq(press(sim, "SUPER + Up"), { 'focus{{direction="u"}}' })
        T.eq(press(sim, "SUPER + Down"), { 'focus{{direction="d"}}' })
        T.eq(press(sim, "SUPER + Q"), { CLOSE_DEMO })
        T.eq(press(sim, "SUPER + ALT + Space"), { FLOAT })
        T.eq(press(sim, "SUPER + P"), { PIN })
        T.eq(press(sim, "SUPER + D"), { MAXIMIZE })
        T.eq(press(sim, "SUPER + F"), { FULLSCREEN })
        T.eq(press(sim, "SUPER + V"), { CLIPBOARD })
        T.eq(press(sim, "SUPER + Space"), { CHORD })
        T.eq(press(sim, "CTRL + ALT + Delete"), { POWER_MENU })
        T.eq(press(sim, "XF86PowerOff"), { POWER_KEY })
        -- The cancel keys share SUPER + mouse:272 and :274 with the drag: both run, the key reaches the drag.
        T.eq(press(sim, "SUPER + mouse:272"), { "window.drag{}", INTERRUPT })
        T.eq(press(sim, "SUPER + mouse:274"), { "window.drag{}", INTERRUPT })
        T.eq(press(sim, "SUPER + Super_L"), { LAUNCHER })
        T.eq(press(sim, "SUPER + Super_R"), { LAUNCHER })
        T.eq(press(sim, "SUPER + code:10"), { G1 })
        T.eq(press(sim, "SUPER + code:87"), { G1 })
        T.eq(press(sim, "SUPER + code:11"), { G2 })
        T.eq(press(sim, "SUPER + code:88"), { G2 })
        T.eq(press(sim, "SUPER + ALT + code:10"), { S1 })
        T.eq(press(sim, "SUPER + ALT + code:87"), { S1 })
        T.eq(press(sim, "SUPER + ALT + code:11"), { S2 })
        T.eq(press(sim, "SUPER + ALT + code:88"), { S2 })
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("tour: keys it does not teach do nothing in the submap", function()
        local sim = load()
        for _, combo in ipairs({ "SUPER + Return", "SUPER + T", "SUPER + code:12", "SUPER + ALT + code:12",
            "SUPER + CTRL + Space", "SUPER + ALT + F", "SUPER + ALT + V", "CTRL + ALT + Backspace" }) do
            T.eq(press(sim, combo), {}, combo)
        end
    end)

    T.test("tour: the lid, the lock-screen keys and the lock shortcut keep working, as they are", function()
        local CLOSE, OPEN = "switch:on:Lid Switch", "switch:off:Lid Switch"
        local sim = load({}, { outputs = { { name = "eDP-1", description = "BOE 0x0BCA", physical_width = 300,
            physical_height = 190, dpms_status = true } } })
        local tour = tour_binds(sim)
        T.has(tour, CLOSE .. " = function | Screen: Lid closed")
        T.has(tour, OPEN .. " = function | Screen: Lid opened")
        T.has(tour, "XF86AudioRaiseVolume = exec_cmd{")
        T.has(tour, "XF86AudioMute = exec_cmd{")
        T.has(tour, "XF86AudioPlay = exec_cmd{playerctl play-pause} | Media: Play or pause")
        T.has(tour, "XF86MonBrightnessUp = exec_cmd{")
        T.has(tour, "SUPER + SHIFT + L = exec_cmd{systemctl sleep || loginctl suspend} | Session: Sleep")
        T.has(tour, "SUPER + L = global{quickshell:lock} | Session: Lock")
        local main, kept = {}, 0
        for _, x in ipairs(sim.binds()) do if x.submap == "" then main[signature(x)] = true end end
        for _, x in ipairs(sim.binds()) do
            if x.submap == TOUR and not x.description:match("^Shell: Tour: ") then
                T.ok(main[signature(x)], x.key .. ": same flags and description as outside")
                kept = kept + 1
            end
        end
        T.eq(kept, #always(sim))
        -- Closing the lid in the tour runs the lid's own handler: lock, then the panel goes dark.
        T.eq(press(sim, CLOSE), { "global{quickshell:lock}", "exec_cmd{loginctl lock-session}", 'dpms{{action="off",monitor="eDP-1"}}' })
        T.eq(press(sim, OPEN), { 'dpms{{action="on",monitor="eDP-1"}}' })
        T.eq(press(sim, "SUPER + L"), { "global{quickshell:lock}" })
        T.eq(#press(sim, "XF86AudioRaiseVolume"), 1)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("tour: nothing changes outside the submap", function()
        T.eq(outside(load()), outside(load({}, { no_tour = true })))
        T.eq(outside(load({}, { shell = false })), outside(load({}, { shell = false, no_tour = true })))
        local sim = load({}, { no_tour = true })
        T.eq(tour_binds(sim), {})
    end)

    T.test("tour: a moved shortcut is practised on its new combo", function()
        local sim = load({ [OVERRIDES] = 'return { ["hyprnux-configs"] = { windowClose = { "SUPER + W", "ALT + Q" } }, '
            .. '["hyprnux-shell"] = { clipboardToggle = { "SUPER + O" } } }' })
        local tour = tour_binds(sim)
        T.has(tour, "SUPER + W = " .. CLOSE_DEMO .. " | Shell: Tour: close the window")
        T.has(tour, "ALT + Q = " .. CLOSE_DEMO .. " | Shell: Tour: close the window")
        T.hasnt(tour, "SUPER + Q =")
        T.has(tour, "SUPER + O = " .. CLIPBOARD .. " | Shell: Tour: toggle the clipboard history")
        T.hasnt(tour, "SUPER + V =")
        T.eq(press(sim, "SUPER + W"), { CLOSE_DEMO })
        T.eq(press(sim, "SUPER + Q"), {})
    end)

    T.test("tour: float, pin, maximize, fullscreen and the clipboard go to the shell, on the user's keys", function()
        local sim = load()
        local want = { ["SUPER + ALT + Space"] = FLOAT, ["SUPER + P"] = PIN, ["SUPER + D"] = MAXIMIZE,
            ["SUPER + F"] = FULLSCREEN, ["SUPER + V"] = CLIPBOARD }
        for combo, global in pairs(want) do T.eq(press(sim, combo), { global }, combo) end
        -- Plain global dispatchers: no function, so a key release never runs them twice; and never the real action.
        for _, b in ipairs(sim.binds()) do
            if b.submap == TOUR and want[b.key] then
                T.ok(type(b.action) ~= "function", b.key)
                T.eq(b.flags.non_consuming, false, b.key)
            end
        end
        T.eq(press(sim, "SUPER + ALT + F"), {}, "fake fullscreen is not in the tour")
        T.eq(press(sim, "SUPER + ALT + V"), {}, "the mixer is not in the tour")
        -- Moved in Settings: practised where each is now; the old combos do nothing.
        sim = load({ [OVERRIDES] = 'return { ["hyprnux-configs"] = { windowMaximize = { "SUPER + M", "ALT + M" }, windowFloat = { "SUPER + G" }, '
            .. 'windowPin = { "SUPER + F9" }, windowFullscreen = { "SUPER + ALT + Return" } }, '
            .. '["hyprnux-shell"] = { clipboardToggle = { "SUPER + F10" } } }' })
        local tour = tour_binds(sim)
        T.has(tour, "SUPER + M = " .. MAXIMIZE .. " | Shell: Tour: maximize the window")
        T.has(tour, "ALT + M = " .. MAXIMIZE .. " | Shell: Tour: maximize the window")
        T.has(tour, "SUPER + G = " .. FLOAT .. " | Shell: Tour: float or tile the window")
        T.has(tour, "SUPER + F9 = " .. PIN .. " | Shell: Tour: pin the window")
        T.has(tour, "SUPER + ALT + Return = " .. FULLSCREEN .. " | Shell: Tour: make the window fullscreen")
        T.has(tour, "SUPER + F10 = " .. CLIPBOARD .. " | Shell: Tour: toggle the clipboard history")
        T.eq(press(sim, "SUPER + M"), { MAXIMIZE })
        T.eq(press(sim, "ALT + M"), { MAXIMIZE })
        T.eq(press(sim, "SUPER + F10"), { CLIPBOARD })
        for _, old in ipairs({ "SUPER + D", "SUPER + ALT + Space", "SUPER + P", "SUPER + F", "SUPER + V" }) do
            T.eq(press(sim, old), {}, old)
        end
        T.eq(sim.G.hyprnux.lib.binds.failures(), {})
        T.eq(sim.G.hyprnux.lib.binds.conflicts(), {})
    end)

    T.test("tour: float, pin, maximize, fullscreen and the clipboard are left out when turned off, or without the shell", function()
        for _, case in ipairs({
            { '["hyprnux-configs"] = { windowFloat = false }', FLOAT },
            { '["hyprnux-configs"] = { windowPin = false }', PIN },
            { '["hyprnux-configs"] = { windowMaximize = false }', MAXIMIZE },
            { '["hyprnux-configs"] = { windowFullscreen = false }', FULLSCREEN },
            { '["hyprnux-shell"] = { clipboardToggle = false }', CLIPBOARD },
        }) do
            local sim = load({ [OVERRIDES] = "return { " .. case[1] .. " }" })
            local tour = tour_binds(sim)
            T.hasnt(tour, case[2])
            for _, other in ipairs({ FLOAT, PIN, MAXIMIZE, FULLSCREEN, CLIPBOARD }) do
                if other ~= case[2] then T.has(tour, other) end
            end
            T.eq(sim.G.hyprnux.lib.binds.failures(), {}, case[1])
        end
        -- The clipboard is the shell's: no shell, no clipboard bind; the window ones stay.
        local tour = tour_binds(load({}, { shell = false }))
        T.hasnt(tour, CLIPBOARD)
        T.has(tour, FLOAT)
        T.has(tour, FULLSCREEN)
    end)

    T.test("tour: a workspace slot is practised on the combos bound for it, not the catalog's", function()
        -- The families are not editable in Settings; whatever binds a slot's owner counts.
        local sim = load({ ["/etc/hyprnux/hyprland.d/50-slot.lua"] = 'global <const> *\n'
            .. 'hyprnux.lib.binds.bind("hyprnux-configs/workspaceFocus/2", "SUPER + F2", hl.dsp.focus({ workspace = 2 }), '
            .. '{ description = "Workspace: Go to workspace 2" })\n' })
        local tour = tour_binds(sim)
        T.has(tour, "SUPER + F2 = " .. G2 .. " | Shell: Tour: go to workspace 2")
        T.eq(press(sim, "SUPER + F2"), { G2 })
        T.eq(sim.G.hyprnux.lib.binds.combos("hyprnux-configs/workspaceFocus/2"), { "SUPER + code:11", "SUPER + F2" })
    end)

    T.test("tour: an action turned off is not practised, with no error", function()
        local sim = load({ [OVERRIDES] = 'return { ["hyprnux-configs"] = { windowClose = false, focusLeft = false }, '
            .. '["hyprnux-shell"] = { launcherTap = false, lock = false } }' })
        local tour = tour_binds(sim)
        T.hasnt(tour, "close the window")
        T.hasnt(tour, "on the left")
        T.hasnt(tour, LAUNCHER)
        T.hasnt(tour, INTERRUPT)
        T.hasnt(tour, "SUPER + L =")
        T.has(tour, "Escape = global{quickshell:tourExit}")
        T.has(tour, "Escape = submap{reset}")
        T.eq(sim.G.hyprnux.lib.binds.failures(), {})
        T.eq(sim.G.hyprnux.lib.binds.conflicts(), {})
    end)

    T.test("tour: SUPER + Space opens the launcher through the shell, with or without the Super tap", function()
        T.eq(press(load(), "SUPER + Space"), { CHORD })
        local sim = load({ [OVERRIDES] = 'return { ["hyprnux-shell"] = { launcherTap = false } }' })
        T.has(tour_binds(sim), "SUPER + Space = " .. CHORD .. " | Shell: Tour: open the launcher")
        T.eq(press(sim, "SUPER + Space"), { CHORD })
        T.eq(press(sim, "SUPER + Super_L"), {}, "the tap is off")
        -- Moved in Settings: the chord is practised where it is now.
        sim = load({ [OVERRIDES] = 'return { ["hyprnux-shell"] = { launcherToggle = { "SUPER + F3" } } }' })
        T.eq(press(sim, "SUPER + F3"), { CHORD })
        T.eq(press(sim, "SUPER + Space"), {})
    end)

    T.test("tour: SUPER + Q closes through the shell, never the active window", function()
        local sim = load()
        T.eq(press(sim, "SUPER + Q"), { CLOSE_DEMO })
        for _, b in ipairs(sim.binds()) do
            if b.submap == TOUR then
                T.hasnt({ b.dispatcher }, "window.close")
                T.hasnt({ b.dispatcher }, "killactive")
            end
        end
    end)

    T.test("tour: the power menu key is the panic key, with its own action", function()
        local sim = load()
        T.eq(press(sim, "CTRL + ALT + Delete"), { POWER_MENU })
        sim = load({ [OVERRIDES] = 'return { ["hyprnux-configs"] = { powerMenu = { "CTRL + ALT + P" } } }' })
        T.eq(press(sim, "CTRL + ALT + P"), { POWER_MENU })
        T.eq(press(sim, "CTRL + ALT + Delete"), {})
        sim = load({ [OVERRIDES] = 'return { ["hyprnux-configs"] = { powerMenu = false } }' })
        T.hasnt(tour_binds(sim), POWER_MENU)
        T.eq(sim.G.hyprnux.lib.binds.failures(), {})
    end)

    T.test("tour: the power key opens the power menu in the tour too, and follows its override", function()
        local sim = load()
        T.eq(press(sim, "XF86PowerOff"), { POWER_KEY })
        sim = load({ [OVERRIDES] = 'return { ["hyprnux-configs"] = { powerKey = { "SUPER + F12" } } }' })
        T.eq(press(sim, "SUPER + F12"), { POWER_KEY })
        T.eq(press(sim, "XF86PowerOff"), {})
        sim = load({ [OVERRIDES] = 'return { ["hyprnux-configs"] = { powerKey = false } }' })
        T.hasnt(tour_binds(sim), POWER_KEY)
        T.eq(sim.G.hyprnux.lib.binds.failures(), {})
    end)

    T.test("tour: every cancel key of the Super tap is in the tour, non-consuming, telling the shell", function()
        local sim = load()
        local b = sim.G.hyprnux.lib.binds
        local seen = {}
        for _, x in ipairs(sim.binds()) do
            if x.submap == TOUR and x.dispatcher == INTERRUPT then
                seen[#seen + 1] = x.key
                T.eq(x.flags.non_consuming, true, x.key)
                T.eq(x.flags.ignore_mods, false, x.key)
                T.eq(x.description, CANCEL_DESCRIPTION)
            end
        end
        table.sort(seen)
        local want = table.move(CANCEL_KEYS, 1, #CANCEL_KEYS, 1, {})
        table.sort(want)
        T.eq(seen, want)
        -- The drag shares two of them: the key reaches the drag and tells the shell.
        local drag = { ["SUPER + mouse:272"] = true, ["SUPER + mouse:274"] = true }
        for _, key in ipairs(CANCEL_KEYS) do
            T.eq(press(sim, key), drag[key] and { "window.drag{}", INTERRUPT } or { INTERRUPT }, key)
        end
        T.eq(b.conflicts(), {})
        T.eq(b.failures(), {})
    end)

    T.test("tour: the cancel keys are the ones the recorder has, whatever the tap is moved to", function()
        local function cancel_keys(sim)
            local out = {}
            for _, x in ipairs(sim.binds()) do
                if x.submap == TOUR and x.dispatcher == INTERRUPT then out[#out + 1] = x.key end
            end
            table.sort(out)
            return out
        end
        local function main_cancel_keys(sim)
            local out = {}
            for _, x in ipairs(sim.binds()) do
                if x.submap == "" and x.description == "App: Cancel the launcher tap" then out[#out + 1] = x.key end
            end
            table.sort(out)
            return out
        end
        -- The tap moved to other keys: the cancel keys are still the shell's.
        local moved = load({ [OVERRIDES] = 'return { ["hyprnux-shell"] = { launcherTap = { "SUPER + F12" } } }' })
        T.eq(cancel_keys(moved), main_cancel_keys(moved))
        T.eq(#cancel_keys(moved), #CANCEL_KEYS)
        T.eq(press(moved, "SUPER + F12"), { LAUNCHER })
        T.eq(press(moved, "SUPER + Super_L"), {})
        T.eq(press(moved, "CTRL + Super_L"), { INTERRUPT })
        -- The tap off: the shell binds no cancel key, so the tour has none.
        local off = load({ [OVERRIDES] = 'return { ["hyprnux-shell"] = { launcherTap = false } }' })
        T.eq(main_cancel_keys(off), {})
        T.eq(cancel_keys(off), {})
        T.eq(press(off, "CTRL + Super_L"), {})
        T.eq(off.G.hyprnux.lib.binds.conflicts(), {})
        T.eq(off.G.hyprnux.lib.binds.failures(), {})
        -- Without the shell there is no tap and nothing to cancel.
        T.eq(cancel_keys(load({}, { shell = false })), {})
    end)

    T.test("tour: without the shell's drop-in, the shell's actions are left out silently", function()
        local sim = load({}, { shell = false })
        local tour = tour_binds(sim)
        T.hasnt(tour, "launcher")
        T.has(tour, "SUPER + Q = " .. CLOSE_DEMO)
        T.has(tour, "CTRL + ALT + Delete = " .. POWER_MENU)
        T.has(tour, "XF86PowerOff = " .. POWER_KEY)
        T.has(tour, "Escape = global{quickshell:tourExit}")
        T.has(tour, "Escape = submap{reset}")
        T.has(tour, "switch:on:Lid Switch = function | Screen: Lid closed")
        T.hasnt(tour, "Session: Lock")
        local reports = table.concat(sim.G.hyprnux.lib.binds.report_lines(), "\n")
        T.eq(sim.G.hyprnux.lib.binds.failures(), {}, reports)
    end)

    -- The tour's binds on `combo`, in declaration order (the order Hyprland tries them in).
    local function binds_on(sim, combo)
        local out = {}
        for _, b in ipairs(sim.binds()) do
            if b.submap == TOUR and b.key == combo then out[#out + 1] = b end
        end
        return out
    end

    T.test("tour: Escape is two plain binds, the shell's global first (non-consuming), then the reset", function()
        local sim = load()
        local esc = binds_on(sim, "Escape")
        T.eq(#esc, 2)
        T.eq(esc[1].dispatcher, "global{quickshell:tourExit}")
        T.eq(esc[1].flags.non_consuming, true, "the key must reach the reset bind")
        T.eq(esc[2].dispatcher, "submap{reset}")
        T.eq(esc[2].flags.non_consuming, false)
        for _, b in ipairs(esc) do
            T.ok(type(b.action) ~= "function", "a plain dispatcher, never a function: " .. b.description)
        end
        local b = sim.G.hyprnux.lib.binds
        T.eq(b.failures(), {}, table.concat(b.report_lines(), "\n"))
        T.eq(b.conflicts(), {})
        T.eq(b.combos("hyprnux-configs/tourExit"), {}, "tour binds are not the user's main combos")
        T.eq(b.combos("hyprnux-configs/tourExitNotify"), {})
    end)

    T.test("tour: Escape tells the shell, then resets the submap, with nothing to run twice", function()
        local sim = load()
        T.eq(press(sim, "Escape"), { "global{quickshell:tourExit}", "submap{reset}" })
        T.eq(sim.runtime_errors(), {})
        T.eq(sim.G.hyprnux.errors, {}, "no function runs, so nothing is reported")
    end)

    T.test("tour: the two Escape binds are independent: each is one dispatcher, no pcall, no report", function()
        local sim = load()
        local esc = binds_on(sim, "Escape")
        -- Hyprland tries each bind on its own, so one failing leaves the other untouched: neither
        -- carries a function that would have to guard the other.
        for _, b in ipairs(esc) do T.eq(b.unknown_opts, {}) end
        local source = T.read(T.base .. "/defaults/binds/tour.lua")
        T.hasnt(source, "pcall")
        T.hasnt(source, "hyprnux.report")
        T.eq(sim.G.hyprnux.errors, {})
    end)

    -- A bind that is a Lua function and dispatches a global is re-run when the key is released
    -- (Hyprland sets releasePending on a global dispatched during a bind, then runs the handler
    -- again), which would reset the submap a second time and tell the shell a second time. Plain
    -- dispatcher binds are not re-run. The swipe callbacks are gestures, not keybinds. The only
    -- functions left are the lid's own, kept as they are: they dispatch no global.
    T.test("tour: no bind in the tour is a Lua function but the kept lid binds", function()
        local sim = load()
        local seen = 0
        for _, b in ipairs(sim.binds()) do
            if b.submap == TOUR and type(b.action) == "function" then
                seen = seen + 1
                T.ok(b.key:match("^switch:"), "a function bind in the tour: " .. b.key .. " | " .. b.description)
            end
        end
        T.ok(seen > 0, "the lid binds are kept")
        for _, b in ipairs(binds_on(sim, "Escape")) do T.ok(type(b.action) ~= "function") end
    end)

    T.test("tour: the slot owner is one format, shared by the workspace binds and the tour", function()
        local sim = load()
        local b = sim.G.hyprnux.lib.binds
        T.eq(b.slot_owner("hyprnux-configs/workspaceFocus", 3), "hyprnux-configs/workspaceFocus/3")
        T.eq(b.combos(b.slot_owner("hyprnux-configs/workspaceSendKeypad", 2)), { "SUPER + ALT + code:88" })
    end)

    T.test("tour: binds.combos lists an owner's combos as bound in the main submap", function()
        local sim = load({ [OVERRIDES] = 'return { ["hyprnux-configs"] = { windowClose = { "SUPER + W" } } }' })
        local b = sim.G.hyprnux.lib.binds
        T.eq(b.combos("hyprnux-configs/windowClose"), { "SUPER + W" })
        T.eq(b.combos("hyprnux-configs/focusLeft"), { "SUPER + Left" })
        T.eq(b.combos("hyprnux-configs/windowDrag"), { "SUPER + mouse:272", "SUPER + mouse:274" })
        T.eq(b.combos("hyprnux-configs/workspaceFocus/1"), { "SUPER + code:10" })
        T.eq(b.combos("hyprnux-configs/workspaceFocusKeypad/1"), { "SUPER + code:87" })
        T.eq(b.combos("hyprnux-configs/workspaceSend/2"), { "SUPER + ALT + code:11" })
        T.eq(b.combos("hyprnux-shell/clipboardToggle"), { "SUPER + V" })
        -- The tap's own keys: its non-consuming cancel binds only listen.
        T.eq(b.combos("hyprnux-shell/launcherTap"), { "SUPER + Super_L", "SUPER + Super_R" })
        -- An owner made only of a non-consuming bind still has it.
        T.eq(b.combos("hyprnux-configs/closeHint"), { "ALT + F4" })
        -- Binds made inside a submap are not the user's main combos.
        T.eq(b.combos("hyprnux-configs/virtualMachine"), {})
        T.eq(b.combos("hyprnux-configs/tourExit"), {})
        T.eq(b.combos("nobody/nothing"), {})
        T.eq(b.combos("hyprnux-configs/lidClosed"), { "switch:on:Lid Switch" })
        local locked = b.owners("locked")
        T.has(locked, "hyprnux-configs/lidClosed")
        T.has(locked, "hyprnux-configs/lidOpened")
        T.has(locked, "hyprnux-configs/volumeUp")
        T.hasnt(locked, "hyprnux-configs/windowClose")
        T.hasnt(locked, "hyprnux-configs/terminal")
        T.hasnt(locked, "hyprnux-configs/virtualMachine")
        T.ok(#b.owners() > #locked, "every owner without a flag")
        local copy = b.combos("hyprnux-configs/focusLeft")
        copy[1] = "SUPER + X"
        T.eq(b.combos("hyprnux-configs/focusLeft"), { "SUPER + Left" }, "a copy")
    end)

    T.test("tour: binds.mirror only works inside a submap", function()
        local sim = load()
        local b = sim.G.hyprnux.lib.binds
        local before = #sim.binds()
        b.mirror("hyprnux-configs/windowClose")
        T.eq(#sim.binds(), before)
        T.eq(b.conflicts(), {})
        T.has(b.failures(), "mirror")
    end)

    T.test("tour: binds.mirror_non_consuming takes only an owner's non-consuming binds, and only inside a submap", function()
        local sim = load()
        local b = sim.G.hyprnux.lib.binds
        local before = #sim.binds()
        b.mirror_non_consuming("hyprnux-shell/launcherTap", sim.G.hl.dsp.global("x:y"), { description = "Shell: Probe" })
        T.eq(#sim.binds(), before)
        T.has(b.failures(), "mirror_non_consuming")

        sim = load({ ["/etc/hyprnux/hyprland.d/60-probe.lua"] = "global <const> *\n"
            .. "local b = hyprnux.lib.binds\n"
            .. "b.submap('probe', function()\n"
            .. "  b.mirror_non_consuming('hyprnux-configs/focusLeft', hl.dsp.global('x:left'), { description = 'Shell: Probe' })\n"
            .. "  b.mirror_non_consuming('hyprnux-shell/launcherTap', hl.dsp.global('x:tap'), { description = 'Shell: Probe' })\n"
            .. "end)\n"
            .. "b.submap('probe2', function()\n"
            .. "  b.mirror_non_consuming('hyprnux-shell/launcherTap', nil, { description = 'Shell: Probe' })\n"
            .. "end)\n" })
        local keys, own = {}, {}
        for _, x in ipairs(sim.binds()) do
            if x.submap == "probe" then
                keys[#keys + 1] = x.key
                T.eq(x.dispatcher, "global{x:tap}")
                T.eq(x.flags.non_consuming, true)
                T.eq(x.flags.ignore_mods, false, "not the tap's own keys")
            elseif x.submap == "probe2" then
                own[#own + 1] = x.key
                T.eq(x.dispatcher, "global{quickshell:launcherToggleInterrupt}", "the original action when none is given")
            end
        end
        table.sort(keys)
        table.sort(own)
        local want = table.move(CANCEL_KEYS, 1, #CANCEL_KEYS, 1, {})
        table.sort(want)
        T.eq(keys, want)
        T.eq(own, want)
        T.eq(sim.G.hyprnux.lib.binds.failures(), {})
        T.eq(sim.G.hyprnux.lib.binds.conflicts(), {})
    end)

    T.test("tour: it loads after the shell's drop-in and Settings' generated keybinds", function()
        local sim = load({ [T.CONFIG .. "/hyprnux/keybinds.lua"] = "global <const> *\n" })
        local index = {}
        for i, s in ipairs(sim.G.hyprnux.steps) do index[s.id] = i end
        local tour = index[T.base .. "/defaults/binds/tour"]
        T.ok(tour, "tour.lua runs")
        T.eq(T.step(sim, "defaults/binds/tour").status, "ok")
        T.ok(tour > index[T.CONFIG .. "/hyprnux/keybinds.lua"], "after Settings' keybinds")
        local dropins = index["/usr/share/hyprnux/hyprland.d"]
        T.eq(sim.G.hyprnux.steps[dropins].status, "ok")
        T.ok(tour > dropins, "after the shell's drop-in")
        T.ok(tour < index[T.CONFIG .. "/custom.lua"], "before custom.lua")
    end)

    -- ── The 4-finger horizontal swipe ────────────────────────────────────────
    -- Hyprnux's default gestures have no 4-finger workspace swipe nor 4-finger launcher swipe any more (the 4 fingers move the
    -- window), so the tests of the borrow itself run on a saved list that has them, as a person who set them has: a saved
    -- list replaces the defaults whole. The defaults' own borrow is proved at the end.
    local GESTURES_FILE = T.CONFIG .. "/hyprnux/gestures.lua"
    local SAVED = { [GESTURES_FILE] = 'return { version = 1, gestures = {\n'
        .. '  { fingers = 3, direction = "any", action = "move" },\n'
        .. '  { fingers = 3, direction = "pinch", action = "fullscreen" },\n'
        .. '  { fingers = 4, direction = "horizontal", action = "workspace" },\n'
        .. '  { fingers = 4, direction = "up", action = "shortcut", shortcut = "hyprnux-shell/launcherToggle" } } }' }
    local function load_saved(files, opts)
        local all = {}
        for p, c in pairs(SAVED) do all[p] = c end
        for p, c in pairs(files or {}) do all[p] = c end
        return load(all, opts)
    end
    local DEFAULT_SWIPE = '{action="workspace",direction="horizontal",fingers=4}'
    local UNSET = '{action="unset",direction="horizontal",fingers=4}'
    local TOUR_SWIPE = '{action="<tour>",direction="horizontal",fingers=4}'

    -- The tour's callback table: the one tour.lua sends (the last table action on 4 fingers
    -- horizontal without modifiers).
    local function tour_action(sim)
        local found
        for _, c in ipairs(sim.gesture_calls()) do
            local s = c.spec
            if type(s.action) == "table" and s.fingers == 4 and s.direction == "horizontal" and s.mods == nil then found = s.action end
        end
        return T.ok(found, "a tour gesture")
    end
    -- hl.gesture calls after the first `from`, as text; the tour's callbacks as <tour>.
    local function gesture_calls(sim, from)
        local out, tour = {}, nil
        for _, c in ipairs(sim.gesture_calls()) do
            if type(c.spec.action) == "table" and c.spec.fingers == 4 and c.spec.direction == "horizontal" and c.spec.mods == nil then
                tour = c.spec.action
            end
        end
        for i = from + 1, #sim.gesture_calls() do
            local spec = sim.gesture_calls()[i].spec
            if spec.action == tour then
                local copy = {}
                for k, v in pairs(spec) do copy[k] = v end
                copy.action = "<tour>"
                out[#out + 1] = T.hyprsim.serialize(copy)
            else
                out[#out + 1] = T.hyprsim.gesture_text(spec)
            end
        end
        return out
    end
    -- Hyprland's list now, as text.
    local function active(sim)
        local out, tour = {}, nil
        for _, c in ipairs(sim.gesture_calls()) do
            if type(c.spec.action) == "table" and c.spec.fingers == 4 and c.spec.direction == "horizontal" and c.spec.mods == nil then
                tour = c.spec.action
            end
        end
        for _, g in ipairs(sim.gestures()) do
            out[#out + 1] = g.action == tour and TOUR_SWIPE or T.hyprsim.gesture_text(g.spec)
        end
        return out
    end
    local FOUR_UP = '{action="{finish,start,update}",direction="up",fingers=4}'
    local PINCH = '{action="fullscreen",direction="pinch",fingers=3}'
    local MOVE = '{action="move",direction="swipe",fingers=3}'

    -- One swipe through the callbacks the way Hyprland calls them: start with the first update's
    -- event, then update with that same event and each later one, then finish.
    local function swipe(sim, dxs, cancelled)
        local a = tour_action(sim)
        local before = #sim.dispatched()
        a.start({ phase = "start", direction = dxs[1] < 0 and "LEFT" or "RIGHT", type = "swipe", fingers = 4, delta = { x = dxs[1], y = 0 } })
        for _, dx in ipairs(dxs) do
            a.update({ phase = "update", direction = "HORIZONTAL", type = "swipe", fingers = 4, delta = { x = dx, y = 1 } })
        end
        a.finish({ phase = "end", direction = "HORIZONTAL", type = "swipe", cancelled = cancelled or false })
        return table.move(sim.dispatched(), before + 1, #sim.dispatched(), 1, {})
    end

    T.test("tour gestures: a saved list at load, nothing of the tour's", function()
        local sim = load_saved()
        T.eq(active(sim), { FOUR_UP, PINCH, DEFAULT_SWIPE, MOVE })
        T.eq(sim.G.hyprnux.gestures.swipe_min, 120, "the threshold lib/gestures counts with")
    end)

    T.test("tour gestures: entering borrows the 4-finger horizontal swipe, leaving gives it back, once each", function()
        local sim = load_saved()
        local n = #sim.gesture_calls()
        sim.emit("keybinds.submap", "virtual-machine")
        sim.emit("keybinds.submap", "")
        T.eq(gesture_calls(sim, n), {}, "other submaps change nothing")
        sim.emit("keybinds.submap", TOUR)
        T.eq(gesture_calls(sim, n), { UNSET, TOUR_SWIPE })
        T.eq(active(sim), { FOUR_UP, PINCH, MOVE, TOUR_SWIPE }, "the 4-finger up gesture stays")
        sim.emit("keybinds.submap", TOUR)
        T.eq(gesture_calls(sim, n), { UNSET, TOUR_SWIPE }, "entering twice does nothing more")
        sim.emit("keybinds.submap", "")
        T.eq(gesture_calls(sim, n), { UNSET, TOUR_SWIPE, UNSET, DEFAULT_SWIPE })
        T.eq(active(sim), { FOUR_UP, PINCH, MOVE, DEFAULT_SWIPE })
        sim.emit("keybinds.submap", "")
        sim.emit("keybinds.submap", "virtual-machine")
        T.eq(gesture_calls(sim, n), { UNSET, TOUR_SWIPE, UNSET, DEFAULT_SWIPE }, "leaving twice does nothing more")
        sim.emit("keybinds.submap", TOUR)
        sim.emit("keybinds.submap", "virtual-machine")
        T.eq(gesture_calls(sim, n), { UNSET, TOUR_SWIPE, UNSET, DEFAULT_SWIPE, UNSET, TOUR_SWIPE, UNSET, DEFAULT_SWIPE },
            "any other submap leaves")
        T.eq(sim.errors(), {}, "Hyprland refused nothing")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("tour gestures: a real 4-finger swipe reaches the tour's callbacks inside, the workspace swipe outside", function()
        local sim = load_saved()
        sim.emit("keybinds.submap", TOUR)
        local before = #sim.dispatched()
        local g = sim.swipe({ fingers = 4, updates = { { -10, 0 }, { -60, 0 }, { -60, 0 } } })
        T.eq(g and g.kind, "callbacks")
        T.eq(table.move(sim.dispatched(), before + 1, #sim.dispatched(), 1, {}), { "global{quickshell:tourSwipeLeft}" })
        sim.emit("keybinds.submap", "")
        g = sim.swipe({ fingers = 4, updates = { { -10, 0 }, { -60, 0 } } })
        T.eq(g and g.action, "workspace")
    end)

    T.test("tour gestures: a completed swipe sends one global by finger direction; short or cancelled ones none", function()
        local sim = load_saved()
        sim.emit("keybinds.submap", TOUR)
        T.eq(swipe(sim, { -10, -40, -40, -40 }), { "global{quickshell:tourSwipeLeft}" })
        T.eq(swipe(sim, { 10, 40, 40, 40 }), { "global{quickshell:tourSwipeRight}" })
        T.eq(swipe(sim, { -10, -40, -40 }), {}, "90 units is too short")
        T.eq(swipe(sim, { 30, 30, 30, 29 }), {}, "119 units is too short")
        T.eq(swipe(sim, { 30, 30, 30, 30 }), { "global{quickshell:tourSwipeRight}" }, "120 units is enough")
        T.eq(swipe(sim, { -60, -60, -60 }, true), {}, "a cancelled swipe sends nothing")
        T.eq(swipe(sim, { 200, -200, -10 }), {}, "back where it started")
        T.eq(swipe(sim, { -70 }), {}, "the first event counts once")
        T.eq(swipe(sim, { 70 }), {})
        T.eq(swipe(sim, { 70 }), {}, "a new swipe starts from zero")
        T.eq(swipe(sim, { -200 }), { "global{quickshell:tourSwipeLeft}" })
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("tour gestures: the threshold is the one hyprnux.gestures exports", function()
        local sim = load_saved()
        local min = sim.G.hyprnux.gestures.swipe_min
        T.ok(type(min) == "number" and min > 0, "a threshold")
        T.eq(min, dofile(T.base .. "/lib/gestures.lua").SWIPE_MIN)
        sim.emit("keybinds.submap", TOUR)
        T.eq(swipe(sim, { -(min - 1) }), {}, "one unit short")
        T.eq(swipe(sim, { -min }), { "global{quickshell:tourSwipeLeft}" }, "the threshold itself")
        T.eq(swipe(sim, { min }), { "global{quickshell:tourSwipeRight}" })
    end)

    T.test("tour gestures: a reload during the tour borrows once, and leaving still gives the list back", function()
        -- The drop-in runs before tour.lua and makes the current submap the tour's, as a reload
        -- of Hyprland keeps it.
        local inside = { ["/etc/hyprnux/hyprland.d/50-inside.lua"] =
            'global <const> *\nhl.get_current_submap = function() return "' .. TOUR .. '" end\n' }
        local sim = load_saved(inside)
        T.eq(gesture_calls(sim, 0), { FOUR_UP, PINCH, DEFAULT_SWIPE, MOVE, UNSET, TOUR_SWIPE },
            "the list is sent, the swipe unset, then the tour's: not doubled")
        local n = #sim.gesture_calls()
        sim.emit("keybinds.submap", TOUR)
        T.eq(#sim.gesture_calls(), n, "already borrowed: entering again does nothing")
        sim.emit("keybinds.submap", "")
        T.eq(gesture_calls(sim, n), { UNSET, DEFAULT_SWIPE })
        T.eq(active(sim), { FOUR_UP, PINCH, MOVE, DEFAULT_SWIPE })
        T.eq(sim.runtime_errors(), {})
        -- Outside the tour a load adds nothing.
        local plain = load_saved()
        T.eq(#plain.gesture_calls(), 4)
    end)

    -- tour.lua's known limits: a 4-finger gesture without modifiers that custom.lua (or a package)
    -- adds is not the list's, and Hyprland tells Lua nothing when it refuses one.
    local CUSTOM = T.CONFIG .. "/custom.lua"
    local NO_4_HORIZONTAL = 'return { version = 1, gestures = { { fingers = 3, direction = "any", action = "move" } } }'
    local function results(sim, from)
        local out = {}
        for i = from + 1, #sim.gesture_calls() do out[#out + 1] = sim.gesture_calls()[i].result end
        return out
    end

    T.test("tour gestures, limit: custom.lua's 4-finger any-direction swipe refuses the tour's, then the workspace swipe, until a reload", function()
        local sim = load_saved({ [CUSTOM] = 'hl.gesture({ fingers = 4, direction = "swipe", action = "resize" })\n' })
        local CUSTOM_SWIPE = '{action="resize",direction="swipe",fingers=4}'
        T.eq(active(sim), { FOUR_UP, PINCH, DEFAULT_SWIPE, MOVE, CUSTOM_SWIPE }, "both at load: horizontal first")
        local n = #sim.gesture_calls()
        sim.emit("keybinds.submap", TOUR)
        T.eq(results(sim, n), { "removed", "refused" }, "the tour's swipe is refused")
        T.eq(sim.swipe({ fingers = 4, updates = { { -10, 0 }, { -130, 0 } } }).action, "resize", "custom.lua's runs instead")
        n = #sim.gesture_calls()
        sim.emit("keybinds.submap", "")
        T.eq(gesture_calls(sim, n), { UNSET, DEFAULT_SWIPE })
        T.eq(results(sim, n), { "error", "refused" }, "the unset fails and the workspace swipe is refused back")
        T.eq(active(sim), { FOUR_UP, PINCH, MOVE, CUSTOM_SWIPE }, "the workspace swipe is gone")
        T.eq(#sim.errors(), 3, "3 error banners")
        T.has(sim.errors()[1], "Previous SWIPE shadows new HORIZONTAL")
        T.has(sim.errors()[2], "Can't remove a non-existent gesture")
        T.has(sim.errors()[3], "Previous SWIPE shadows new HORIZONTAL")
    end)

    T.test("tour gestures, limit: custom.lua's 4-finger horizontal gesture, with none in the list, is taken off when the tour ends", function()
        local sim = load({ [GESTURES_FILE] = NO_4_HORIZONTAL,
            [CUSTOM] = 'hl.gesture({ fingers = 4, direction = "horizontal", action = "close" })\n' })
        T.eq(active(sim), { MOVE, '{action="close",direction="horizontal",fingers=4}' })
        local n = #sim.gesture_calls()
        sim.emit("keybinds.submap", TOUR)
        T.eq(results(sim, n), { "refused" }, "the tour's swipe is refused")
        n = #sim.gesture_calls()
        sim.emit("keybinds.submap", "")
        T.eq(gesture_calls(sim, n), { UNSET })
        T.eq(results(sim, n), { "removed" }, "the unset finds custom.lua's gesture")
        T.eq(active(sim), { MOVE }, "custom.lua's gesture is gone")
        T.eq(#sim.errors(), 1, "one error banner: the refusal")
    end)

    T.test("tour gestures, limit: custom.lua's 4-finger left gesture keeps the left swipe during the tour", function()
        local sim = load({ [GESTURES_FILE] = NO_4_HORIZONTAL,
            [CUSTOM] = 'hl.gesture({ fingers = 4, direction = "left", action = "close" })\n' })
        sim.emit("keybinds.submap", TOUR)
        T.eq(sim.errors(), {}, "the tour's swipe goes in after it")
        T.eq(sim.swipe({ fingers = 4, updates = { { -10, 0 }, { -130, 0 } } }).action, "close", "left: custom.lua's")
        T.eq(sim.swipe({ fingers = 4, updates = { { 10, 0 }, { 130, 0 } } }).kind, "callbacks", "right: the tour's")
        sim.emit("keybinds.submap", "")
        T.eq(active(sim), { MOVE, '{action="close",direction="left",fingers=4}' }, "nothing lost")
        T.eq(sim.errors(), {})
    end)

    -- ── Hyprnux's own default lists (no saved list) ──────────────────────────
    -- The 4 fingers move the window in both defaults, in any direction: that is the gesture the tour borrows.
    local SETTINGS_FILE = T.CONFIG .. "/hyprnux/settings.lua"
    local FOUR_MOVE = '{action="move",direction="swipe",fingers=4}'
    local UNSET_FOUR_MOVE = '{action="unset",direction="swipe",fingers=4}'
    local WORKSPACE_3 = '{action="workspace",direction="horizontal",fingers=3}'
    local WORKSPACE_3_VERTICAL = '{action="workspace",direction="vertical",fingers=3}'
    local SCROLL_3 = '{action="scroll_move",direction="horizontal",fingers=3}'

    local function borrow_and_give_back(sim, list, inside)
        local n = #sim.gesture_calls()
        T.eq(active(sim), list)
        sim.emit("keybinds.submap", TOUR)
        T.eq(gesture_calls(sim, n), { UNSET_FOUR_MOVE, TOUR_SWIPE }, "the 4-finger move is unset, the tour's swipe goes in")
        T.eq(active(sim), inside)
        local g = sim.swipe({ fingers = 4, updates = { { -10, 0 }, { -60, 0 }, { -60, 0 } } })
        T.eq(g and g.kind, "callbacks", "inside the tour a 4-finger swipe is the tour's")
        sim.emit("keybinds.submap", "")
        T.eq(gesture_calls(sim, n), { UNSET_FOUR_MOVE, TOUR_SWIPE, UNSET, FOUR_MOVE }, "leaving gives the move back")
        T.eq(active(sim), list)
        g = sim.swipe({ fingers = 4, updates = { { -10, 0 }, { -60, 0 } } })
        T.eq(g and g.action, "move", "outside the tour the 4 fingers move the window again")
        T.eq(sim.errors(), {}, "Hyprland refused nothing")
        T.eq(sim.runtime_errors(), {})
    end

    T.test("tour gestures: the horizontal default list lends its 4-finger move to the tour and gets it back", function()
        local sim = load()
        borrow_and_give_back(sim, { WORKSPACE_3, PINCH, FOUR_MOVE }, { WORKSPACE_3, PINCH, TOUR_SWIPE })
    end)

    T.test("tour gestures: the vertical default list lends its 4-finger move to the tour and gets it back", function()
        local sim = load({ [SETTINGS_FILE] = "return { desks_vertical = true }" })
        borrow_and_give_back(sim, { WORKSPACE_3_VERTICAL, SCROLL_3, PINCH, FOUR_MOVE },
            { WORKSPACE_3_VERTICAL, SCROLL_3, PINCH, TOUR_SWIPE })
    end)
end
