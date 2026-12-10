-- Lid binds: defaults/binds/lid.lua. A test lists its outputs and workspaces as plain tables; the
-- config gets them as Hyprland does, userdata handles (hl.get_monitors, hl.get_workspaces and the
-- monitor events, through hyprsim), so a check for a table fails here as it would there. A test
-- edits its lists to play what Hyprland does between events. With the lid closed and a screen on,
-- the panel mirrors that screen: Hyprland then lists it only to hl.get_monitors({ all = true }),
-- with is_mirror, and says nothing but monitor.layout_changed when a mirror is set or dropped.
local CLOSE, OPEN = "switch:on:Lid Switch", "switch:off:Lid Switch"
local LOCK = { "global{quickshell:lock}", "exec_cmd{loginctl lock-session}" }

return function(T)
    local C = T.CONFIG

    local function laptop() return { name = "eDP-1", description = "BOE 0x0BCA", physical_width = 300, physical_height = 190, dpms_status = true } end
    local function screen() return { name = "DP-1", description = "Dell U2723QE", physical_width = 600, physical_height = 340, dpms_status = true } end
    local function headless() return { name = "HEADLESS-1", description = "", physical_width = 0, physical_height = 0, dpms_status = true } end
    local function dark(m) m.dpms_status = false return m end
    local function mirror(m) m.is_mirror = true return m end

    local function dpms(action, name) return ('dpms{{action="%s",monitor="%s"}}'):format(action, name) end
    local function focus(name) return ('focus{{monitor="%s"}}'):format(name) end
    local function move(ws, to) return ('workspace.move{{monitor="%s",workspace="%s"}}'):format(to, ws) end
    local function dispatched_from(sim, n)
        local out = {}
        for i = n + 1, #sim.dispatched() do out[#out + 1] = sim.dispatched()[i] end
        return out
    end
    -- Hyprland's list: mirrors only with { all = true }.
    local function like_hyprland(sim)
        local get = sim.G.hl.get_monitors
        sim.G.hl.get_monitors = function(o)
            local list = get(o)
            if type(o) == "table" and o.all then return list end
            local out = {}
            for _, m in ipairs(list) do
                if not m.is_mirror then out[#out + 1] = m end
            end
            return out
        end
    end
    local function new(outputs, files, workspaces)
        local sim = T.sim({ outputs = outputs, files = files, workspaces = workspaces })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        like_hyprland(sim)
        return sim
    end

    T.test("lid: the two switch binds work locked, with a Screen description", function()
        local sim = new({})
        local seen = {}
        for _, b in ipairs(sim.binds()) do
            if b.key == CLOSE or b.key == OPEN then
                seen[b.key] = true
                T.eq(b.flags.locked, true, b.key)
                T.ok(b.description:match("^Screen: "), b.description)
            end
        end
        T.eq(seen, { [CLOSE] = true, [OPEN] = true })
    end)

    T.test("lid: closed with another screen on, the panel mirrors it, dark, with its own rule; opened, it comes back lit", function()
        local outputs = { laptop(), screen() }
        local sim = new(outputs, { [C .. "/custom.lua"] =
            'hl.monitor({ output = "desc:BOE 0x0BCA", mode = "3840x2400@60", scale = 2, cm = "hdr" })' })
        local n = #sim.dispatched()
        sim.press(CLOSE)
        local rule = { output = "eDP-1", mode = "3840x2400@60", scale = 2, cm = "hdr", disabled = false, mirror = "DP-1" }
        T.eq(sim.monitors()["eDP-1"], rule, "the rule that applied, under the panel's name, as a mirror")
        T.eq(dispatched_from(sim, n), { dpms("off", "eDP-1") }, "no lock: dark")

        outputs[1] = dark(mirror(laptop())) -- Hyprland applies the mirror; never removes the output
        n = #sim.dispatched()
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), {}, "laid out as a mirror: nothing more")

        sim.press(OPEN)
        rule.mirror = ""
        T.eq(sim.monitors()["eDP-1"], rule, "its own rule again, no mirror")
        T.eq(dispatched_from(sim, n), { dpms("on", "eDP-1") }, "lit while still a mirror: listed with all = true")
        outputs[1] = laptop()
        n = #sim.dispatched()
        sim.emit("monitor.layout_changed")
        sim.emit("monitor.added", laptop())
        T.eq(dispatched_from(sim, n), {}, "given back lit: lit once only")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: screens off then on for inactivity, lid closed, the panel stays dark", function()
        local outputs = { laptop(), screen() }
        local sim = new(outputs)
        local hl = sim.G.hl
        local function wake()
            return { (sim.option("misc.mouse_move_enables_dpms")), (sim.option("misc.key_press_enables_dpms")) }
        end
        T.eq(wake(), { true, true })
        sim.press(CLOSE)
        outputs[1] = dark(mirror(laptop()))
        T.eq(wake(), { false, false }, "no wake of every output on input while the panel mirrors")

        local n = #sim.dispatched()
        hl.dispatch(hl.dsp.dpms({ action = "off" }))
        hl.dispatch(hl.dsp.dpms({ action = "on" })) -- hypridle's on-resume
        T.eq(dispatched_from(sim, n), { 'dpms{{action="off"}}', dpms("on", "DP-1") }, "the screen alone is lit")
        n = #sim.dispatched()
        hl.dispatch(hl.dsp.dpms({ action = "on", monitor = "eDP-1" }))
        T.eq(dispatched_from(sim, n), {}, "the panel under the lid is not lit by name")
        hl.dispatch(hl.dsp.dpms({ action = "on", monitor = "DP-1" }))
        T.eq(dispatched_from(sim, n), { dpms("on", "DP-1") })

        n = #sim.dispatched()
        sim.press(OPEN)
        T.eq(wake(), { true, true }, "given back at lid open")
        T.eq(dispatched_from(sim, n), { dpms("on", "eDP-1") })
        n = #sim.dispatched()
        hl.dispatch(hl.dsp.dpms({ action = "on" }))
        T.eq(dispatched_from(sim, n), { 'dpms{{action="on"}}' }, "lid open: every output, as asked")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: a panel darkened under the lid, then mirrored for a screen plugged in, comes back lit", function()
        local outputs = { laptop() }
        local sim = new(outputs)
        sim.press(CLOSE)
        outputs[1] = dark(laptop())
        outputs[2] = screen()
        local n = #sim.dispatched()
        sim.emit("monitor.added", screen())
        T.eq(sim.monitors()["eDP-1"].mirror, "DP-1", "a screen is on: the panel mirrors it")
        T.eq(dispatched_from(sim, n), { dpms("off", "eDP-1") }, "no lock: the lid closed alone already locked")
        outputs[1] = dark(mirror(laptop()))

        n = #sim.dispatched()
        sim.press(OPEN)
        T.eq(dispatched_from(sim, n), { dpms("on", "eDP-1") })
        outputs[1] = dark(mirror(laptop())) -- the rule not applied yet
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), { dpms("on", "eDP-1") }, "still a mirror: wait")
        outputs[1] = dark(laptop()) -- given back with the DPMS state it had as a mirror
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), { dpms("on", "eDP-1"), dpms("on", "eDP-1") }, "given back dark: lit")
        sim.emit("monitor.layout_changed")
        T.eq(#dispatched_from(sim, n), 2, "once")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: closed again before the panel is given back, it stays dark; a panel never mirrored is left alone", function()
        local outputs = { laptop(), screen() }
        local sim = new(outputs)
        sim.press(CLOSE)
        outputs[1] = dark(mirror(laptop()))
        sim.press(OPEN)
        sim.press(CLOSE)
        T.eq(sim.monitors()["eDP-1"].mirror, "DP-1", "mirrors again: a screen is on")
        local n = #sim.dispatched()
        outputs[1] = dark(laptop()) -- the first opening's rule applies late
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), {}, "closed: no dpms on")

        sim = new({ screen() }, { ["/proc/acpi/button/lid/LID0/state"] = "state:      open\n" })
        n = #sim.dispatched()
        sim.emit("monitor.added", laptop())
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), {}, "lid open, panel plugged as usual: nothing")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: the rule replayed is the one Hyprland picks: newest match, merges on one selector, else the catch-all", function()
        local sim = new({ laptop(), screen() }, { [C .. "/custom.lua"] = table.concat({
            'hl.monitor({ output = "eDP-1", scale = 1.5 })',
            'hl.monitor({ output = "desc:BOE", mode = "2560x1600@60" })',
            'hl.monitor({ output = "eDP-1", transform = 1 })', -- merges into the eDP-1 rule and moves it last
        }, "\n") })
        sim.press(CLOSE)
        T.eq(sim.monitors()["eDP-1"], { output = "eDP-1", scale = 1.5, transform = 1, disabled = false, mirror = "DP-1" })

        sim = new({ laptop(), screen() })
        sim.press(CLOSE)
        T.eq(sim.monitors()["eDP-1"], { output = "eDP-1", mode = "preferred", position = "auto", scale = "auto",
            disabled = false, mirror = "DP-1" }, "no rule for it: Hyprnux's catch-all")
    end)

    -- Hyprland moves a mirrored output's workspaces to another output, here HEADLESS-1.
    local function parked_sim()
        local outputs = { laptop(), headless(), screen() }
        local workspaces = {
            { id = 1, name = "1", monitor = "eDP-1" }, { id = 2, name = "2", monitor = "eDP-1" },
            { id = -1337, name = "mail", monitor = "eDP-1" }, { id = -98, name = "special:term", special = true, monitor = "eDP-1" },
            { id = 3, name = "3", monitor = "DP-1" }, { id = 100, name = "100", monitor = "HEADLESS-1" },
        }
        local sim = new(outputs, nil, workspaces)
        local function mirrored()
            outputs[1] = dark(mirror(laptop()))
            for _, w in ipairs(workspaces) do
                if w.monitor == "eDP-1" then w.monitor = "HEADLESS-1" end
            end
            sim.emit("monitor.layout_changed")
        end
        return sim, mirrored, workspaces, outputs
    end

    T.test("lid: the panel's workspaces that Hyprland puts on a virtual output follow the screen", function()
        local sim, mirrored = parked_sim()
        local n = #sim.dispatched()
        sim.press(CLOSE)
        T.eq(dispatched_from(sim, n), { dpms("off", "eDP-1") }, "nothing moves while the panel is not a mirror yet")
        n = #sim.dispatched()
        mirrored()
        T.eq(dispatched_from(sim, n), { move("1", "DP-1"), move("2", "DP-1"), move("name:mail", "DP-1") },
            "numbered and named ones, never the special one, nor the virtual output's own workspace")
        n = #sim.dispatched()
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), {}, "moved once")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: workspaces already on a seen screen stay; the lid opening forgets the panel's", function()
        local sim, mirrored, workspaces, outputs = parked_sim()
        sim.press(CLOSE)
        for _, w in ipairs(workspaces) do
            if w.monitor == "eDP-1" then w.monitor = "DP-1" end
        end
        outputs[1] = dark(mirror(laptop()))
        local n = #sim.dispatched()
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), {}, "Hyprland already put them on DP-1")

        sim, mirrored = parked_sim()
        sim.press(CLOSE)
        sim.press(OPEN)
        sim.press(CLOSE)
        n = #sim.dispatched()
        mirrored()
        T.eq(#dispatched_from(sim, n), 3, "parked again at the second closing")

        sim, mirrored, workspaces = parked_sim()
        sim.press(CLOSE)
        sim.press(OPEN)
        workspaces[1].monitor = "HEADLESS-1" -- the lid open, the user puts workspace 1 there
        sim.press(CLOSE)
        n = #sim.dispatched()
        mirrored()
        T.eq(dispatched_from(sim, n), { move("2", "DP-1"), move("name:mail", "DP-1") },
            "the lid open forgot workspace 1: only what is on the panel at the closing moves")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: a workspace settled on a seen screen is not taken back when the user moves it to a virtual output", function()
        local sim, _, workspaces, outputs = parked_sim()
        sim.press(CLOSE)
        for _, w in ipairs(workspaces) do
            if w.monitor == "eDP-1" then w.monitor = "DP-1" end
        end
        outputs[1] = dark(mirror(laptop()))
        local n = #sim.dispatched()
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), {}, "Hyprland already put them on DP-1")
        workspaces[1].monitor = "HEADLESS-1" -- the lid still closed, the user puts workspace 1 there
        local second = screen()
        second.name = "DP-2"
        outputs[#outputs + 1] = second
        sim.emit("monitor.added", second)
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), {}, "a second screen is plugged: workspace 1 stays on HEADLESS-1, the mirror stays")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: a parked workspace that is gone when the panel mirrors is forgotten; it reappears on a virtual output and stays", function()
        local sim, mirrored, workspaces, outputs = parked_sim()
        sim.press(CLOSE)
        for i, w in ipairs(workspaces) do
            if w.name == "mail" then table.remove(workspaces, i) break end
        end
        local n = #sim.dispatched()
        mirrored()
        T.eq(dispatched_from(sim, n), { move("1", "DP-1"), move("2", "DP-1") }, "mail is not listed any more")
        workspaces[#workspaces + 1] = { id = -1337, name = "mail", monitor = "HEADLESS-1" }
        n = #sim.dispatched()
        local other = headless()
        other.name = "HEADLESS-2" -- any output added runs the lid's check again
        outputs[#outputs + 1] = other
        sim.emit("monitor.added", other)
        T.eq(dispatched_from(sim, n), {}, "mail is back on HEADLESS-1: no longer the panel's")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: workspaces that cannot be listed still let the panel mirror the screen, and move nothing", function()
        local sim = new({ laptop(), screen() }, nil, { { id = 1, name = "1", monitor = "eDP-1" } })
        sim.G.hl.get_workspaces = function() error("gone") end
        local n = #sim.dispatched()
        sim.press(CLOSE)
        T.eq(sim.monitors()["eDP-1"].mirror, "DP-1")
        T.eq(dispatched_from(sim, n), { dpms("off", "eDP-1") })
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: the panel given back for want of a screen forgets its workspaces; one put on a virtual output since stays", function()
        local outputs = { laptop(), headless(), screen() }
        local workspaces = { { id = 1, name = "1", monitor = "eDP-1" } }
        local sim = new(outputs, nil, workspaces)
        sim.press(CLOSE)
        sim.emit("monitor.removed", screen()) -- the screen leaves before the panel mirrors it
        table.remove(outputs, 3)
        workspaces[1].monitor = "HEADLESS-1" -- then the user puts workspace 1 on the virtual output
        outputs[#outputs + 1] = screen()
        local n = #sim.dispatched()
        sim.emit("monitor.added", screen())
        outputs[1] = dark(mirror(laptop()))
        sim.emit("monitor.layout_changed")
        local moved = {}
        for _, d in ipairs(dispatched_from(sim, n)) do
            if d:find("^workspace%.move") then moved[#moved + 1] = d end
        end
        T.eq(moved, {}, "workspace 1 stays on HEADLESS-1")
    end)

    T.test("lid: closed with no other screen, the session locks first, then the panel goes dark", function()
        local sim = new({ laptop() })
        local n = #sim.dispatched()
        sim.press(CLOSE)
        T.eq(dispatched_from(sim, n), { LOCK[1], LOCK[2], dpms("off", "eDP-1") })
        T.eq(sim.monitors()["eDP-1"], nil, "the last output gets no rule")

        n = #sim.dispatched()
        sim.press(OPEN)
        T.eq(dispatched_from(sim, n), { dpms("on", "eDP-1") }, "opened: the panel lights up, nothing is unlocked")
    end)

    T.test("lid: virtual, blank or size-less outputs are no screen to stay on", function()
        local blank = screen()
        blank.dpms_status = false
        local sizeless = screen()
        sizeless.name, sizeless.physical_width, sizeless.physical_height = "HDMI-A-1", 0, 0
        local nested = screen()
        nested.name = "WAYLAND-1"
        local mirrored = screen()
        mirrored.name, mirrored.is_mirror = "DP-3", true
        local sim = new({ laptop(), headless(), blank, sizeless, nested, mirrored })
        local n = #sim.dispatched()
        sim.press(CLOSE)
        T.eq(dispatched_from(sim, n), { LOCK[1], LOCK[2], dpms("off", "eDP-1") })
        T.eq(sim.monitors()["eDP-1"], nil)
    end)

    T.test("lid: outputs that cannot be read lock the session", function()
        local sim = new({ laptop(), screen() })
        sim.G.hl.get_monitors = function() error("gone") end
        local n = #sim.dispatched()
        sim.press(CLOSE)
        T.eq(dispatched_from(sim, n), LOCK)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: a lock step that fails still runs the other one", function()
        local sim = new({ laptop() })
        local global = sim.G.hl.dsp.global
        sim.G.hl.dsp.global = function() error("changed API") end
        local n = #sim.dispatched()
        sim.press(CLOSE)
        T.eq(dispatched_from(sim, n), { LOCK[2], dpms("off", "eDP-1") }, "logind's lock, then the panel goes dark")
        sim.G.hl.dsp.global = global
        local dispatch = sim.G.hl.dispatch
        sim.G.hl.dispatch = function(d)
            if d.text == LOCK[1] then error("changed API") end
            return dispatch(d)
        end
        n = #sim.dispatched()
        sim.press(CLOSE)
        T.eq(dispatched_from(sim, n), { LOCK[2], dpms("off", "eDP-1") })
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: the last screen leaving with the lid closed locks; the panel, given back first, stays as itself, dark, focused", function()
        local outputs = { laptop(), screen() }
        local sim = new(outputs)
        sim.press(CLOSE)
        outputs[1] = dark(mirror(laptop()))
        sim.emit("monitor.layout_changed")
        -- Unplugged: Hyprland gives the mirror back as an output first, then drops the screen,
        -- still listed while monitor.removed runs. No output is ever missing.
        outputs[1] = dark(laptop())
        local n = #sim.dispatched()
        sim.emit("monitor.removed", screen())
        T.eq(dispatched_from(sim, n), { LOCK[1], LOCK[2], dpms("off", "eDP-1"), focus("eDP-1") })
        T.eq(sim.monitors()["eDP-1"].mirror, "", "its own rule, no mirror")
        T.eq(sim.monitors()["eDP-1"].disabled, false, "never switched off")
        table.remove(outputs, 2)
        local placed = outputs[1]
        placed.x, placed.y, placed.width, placed.height, placed.scale = 0, 0, 3840, 2400, 2
        n = #sim.dispatched()
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), { focus("eDP-1"), "cursor.move{{x=960,y=600}}" },
            "focused again once the screen is gone; no output focused: the pointer to the panel's middle")
        sim.emit("monitor.layout_changed")
        T.eq(#dispatched_from(sim, n), 2, "once")
        n = #sim.dispatched()
        sim.press(OPEN)
        T.eq(dispatched_from(sim, n), { dpms("on", "eDP-1") })
        T.eq(sim.runtime_errors(), {})

        -- An output focused already (the lock client's surface took it): the pointer stays.
        outputs = { laptop(), screen() }
        sim = new(outputs)
        sim.press(CLOSE)
        outputs[1] = dark(laptop())
        sim.emit("monitor.removed", screen())
        table.remove(outputs, 2)
        sim.G.hl.get_active_monitor = function() return sim.G.hl.get_monitors()[1] end
        n = #sim.dispatched()
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), { focus("eDP-1") })
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: a screen leaving while another stays: the panel given back stays an output, dark; mirrored again once focused", function()
        local second = screen()
        second.name = "DP-2"
        local outputs = { laptop(), screen(), second }
        local workspaces = { { id = 1, name = "1", monitor = "DP-1" }, { id = 2, name = "2", monitor = "DP-2" } }
        local sim = new(outputs, nil, workspaces)
        sim.press(CLOSE)
        T.eq(sim.monitors()["eDP-1"].mirror, "DP-1", "the first screen")
        outputs[1] = dark(mirror(laptop()))
        sim.emit("monitor.layout_changed")

        -- DP-1 leaves: Hyprland gives the panel back first, and puts DP-1's workspaces on it.
        outputs[1] = dark(laptop())
        workspaces[1].monitor = "eDP-1"
        local n = #sim.dispatched()
        sim.emit("monitor.removed", screen())
        T.eq(dispatched_from(sim, n), { move("1", "DP-2"), dpms("off", "eDP-1"), focus("DP-2") },
            "no lock: its workspaces and the focus go to the screen left, the panel stays dark")
        T.eq(sim.monitors()["eDP-1"].mirror, "DP-1", "not withdrawn at once: clients were just told about it")

        table.remove(outputs, 2)
        workspaces[1].monitor = "DP-2"
        workspaces[3] = { id = 3, name = "3", monitor = "eDP-1" } -- one Hyprland makes for it
        n = #sim.dispatched()
        sim.emit("monitor.layout_changed")
        T.eq(dispatched_from(sim, n), { move("3", "DP-2") })
        workspaces[3].monitor = "DP-2"
        sim.emit("monitor.focused", second)
        T.eq(dispatched_from(sim, n), { move("3", "DP-2") }, "the screen focused: nothing")

        sim.emit("monitor.focused", dark(laptop()))
        T.eq(sim.monitors()["eDP-1"].mirror, "DP-2", "the focus reached the panel: it mirrors the screen left")
        T.eq(dispatched_from(sim, n), { move("3", "DP-2"), dpms("off", "eDP-1") })
        outputs[1] = dark(mirror(laptop()))
        sim.emit("monitor.layout_changed")
        sim.emit("monitor.focused", dark(laptop()))
        T.eq(#dispatched_from(sim, n), 2, "mirrors: nothing more")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("lid: a reload or a start with the lid closed reads its state: the panel mirrors a screen that is on", function()
        local closed = { ["/proc/acpi/button/lid/LID0/state"] = "state:      closed\n" }
        local function has(list, want)
            for _, d in ipairs(list) do if d == want then return true end end
            return false
        end
        -- A reload while the panel mirrors: its mirror rule is back in before Hyprland applies the
        -- rules, so the panel never comes back as an output.
        local sim = new({ dark(mirror(laptop())), screen() }, closed)
        T.eq(sim.monitors()["eDP-1"].mirror, "DP-1")
        T.ok(not has(sim.dispatched(), dpms("off", "eDP-1")), "dark already: darkening a mirror darkens every output")
        T.eq({ (sim.option("misc.key_press_enables_dpms")), (sim.option("misc.mouse_move_enables_dpms")) }, { false, false })
        T.ok(not has(sim.dispatched(), LOCK[1]), "a reload never locks")

        -- A start: outputs come after the load.
        local outputs = { screen() }
        sim = new(outputs, closed)
        T.eq(sim.monitors()["eDP-1"], nil)
        outputs[2] = laptop()
        sim.emit("monitor.added", laptop())
        T.eq(sim.monitors()["eDP-1"].mirror, "DP-1")

        -- A start with the lid closed and no screen: the panel stays an output, dark.
        outputs = { laptop() }
        sim = new(outputs, closed)
        local n = #sim.dispatched()
        sim.emit("monitor.added", laptop())
        T.eq(dispatched_from(sim, n), { dpms("off", "eDP-1") })
        T.eq(sim.monitors()["eDP-1"], nil)

        sim = new({ laptop(), screen() }, { ["/proc/acpi/button/lid/LID0/state"] = "state:      open\n" })
        n = #sim.dispatched()
        sim.emit("monitor.added", screen())
        T.eq(dispatched_from(sim, n), {})
        T.eq(sim.monitors()["eDP-1"], nil, "lid open: nothing")
    end)
    -- One rule in three places: the lid binds, the brightness keys' script and the shell's brightness
    -- slider each say which outputs are the built-in panel. They must name the same connectors.
    T.test("lid: the built-in panel is the same eDP/LVDS/DSI set for the lid, brightness.sh and the shell", function()
        local WANT = { "DSI-", "LVDS-", "eDP-" }
        local function sorted(t) table.sort(t); return t end
        local lid = T.read(T.base .. "/defaults/binds/lid.lua"):match("local function builtin%(m%)(.-)\nend")
        local from_lid = {}
        for p in T.ok(lid, "lid.lua defines builtin(m)"):gmatch('starts%(m%.name, "([^"]+)"%)') do from_lid[#from_lid + 1] = p end
        T.eq(sorted(from_lid), WANT, "lid.lua")
        local alt = T.read(T.base .. "/scripts/brightness.sh"):match("=~ %^card%[0%-9%]%+%-%(([^)]+)%)%-")
        local from_sh = {}
        for p in T.ok(alt, "brightness.sh matches card<n>-(...)-"):gmatch("[^|]+") do from_sh[#from_sh + 1] = p .. "-" end
        T.eq(sorted(from_sh), WANT, "brightness.sh")
        local js = T.sibling("hyprnux-shell", "services/brightness/BacklightPick.js")
        if not js then return end
        local list = T.ok(js:match("INTERNAL_PREFIXES = %[(.-)%]"), "BacklightPick.js has INTERNAL_PREFIXES")
        local from_js = {}
        for p in list:gmatch('"([^"]+)"') do from_js[#from_js + 1] = p end
        T.eq(sorted(from_js), WANT, "the shell's BacklightPick.js")
    end)
end
