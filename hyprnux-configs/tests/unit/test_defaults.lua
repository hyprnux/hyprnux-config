-- defaults/{env,monitors,input,general,decoration,colors,animations,layout,misc,ecosystem,gestures,session}.lua:
-- the resolved options are exactly the ones below (general.col.* and misc.background_color are
-- colors.lua's alone),
-- every option key has exactly one owner file, and session.lua's autostart, session target and stop.
return function(T)
    local C = T.CONFIG
    -- The resolved values, minus general.col.* (a "fallback" duplicate here would be a second writer
    -- of the keys colors.lua alone owns).
    local EXPECTED = {
        ["general.gaps_in"] = 4,
        ["general.gaps_out"] = 5,
        ["general.gaps_workspaces"] = 50,
        ["general.border_size"] = 1,
        ["general.resize_on_border"] = true,
        ["general.no_focus_fallback"] = true,
        ["general.allow_tearing"] = true,
        ["general.snap.enabled"] = true,
        ["general.snap.window_gap"] = 4,
        ["general.snap.monitor_gap"] = 5,
        ["general.snap.respect_gaps"] = true,
        ["general.col.active_border"] = "rgba(4D8FEBAA)",
        ["general.col.inactive_border"] = "rgba(1a1b2033)",
        ["decoration.rounding_power"] = 2.5,
        ["decoration.rounding"] = 18,
        ["decoration.blur.enabled"] = true,
        ["decoration.blur.xray"] = true,
        ["decoration.blur.special"] = false,
        ["decoration.blur.new_optimizations"] = true,
        ["decoration.blur.size"] = 10,
        ["decoration.blur.passes"] = 3,
        ["decoration.blur.brightness"] = 1,
        ["decoration.blur.noise"] = 0.05,
        ["decoration.blur.contrast"] = 0.89,
        ["decoration.blur.vibrancy"] = 0.5,
        ["decoration.blur.vibrancy_darkness"] = 0.5,
        ["decoration.blur.popups"] = false,
        ["decoration.blur.popups_ignorealpha"] = 0.6,
        ["decoration.blur.input_methods"] = true,
        ["decoration.blur.input_methods_ignorealpha"] = 0.8,
        ["decoration.shadow.enabled"] = true,
        ["decoration.shadow.range"] = 20,
        ["decoration.shadow.render_power"] = 3,
        ["decoration.shadow.color"] = "rgba(00000020)",
        ["decoration.dim_inactive"] = true,
        ["decoration.dim_strength"] = 0.05,
        ["decoration.dim_special"] = 0.2,
        ["animations.enabled"] = true,
        ["dwindle.preserve_split"] = true,
        ["dwindle.smart_split"] = false,
        ["dwindle.smart_resizing"] = false,
        ["input.kb_layout"] = "us",
        ["input.numlock_by_default"] = true,
        ["input.repeat_delay"] = 250,
        ["input.repeat_rate"] = 35,
        ["input.follow_mouse"] = 1,
        ["input.off_window_axis_events"] = 2,
        ["input.touchpad.natural_scroll"] = true,
        ["input.touchpad.disable_while_typing"] = true,
        ["input.touchpad.clickfinger_behavior"] = true,
        ["input.touchpad.scroll_factor"] = 0.7,
        ["binds.scroll_event_delay"] = 0,
        ["binds.hide_special_on_workspace_change"] = true,
        ["cursor.zoom_factor"] = 1,
        ["cursor.zoom_rigid"] = false,
        ["cursor.zoom_disable_aa"] = true,
        ["cursor.hotspot_padding"] = 1,
        ["xwayland.force_zero_scaling"] = true,
        ["misc.disable_hyprland_logo"] = true,
        ["misc.disable_splash_rendering"] = true,
        ["misc.vrr"] = 0,
        ["misc.mouse_move_enables_dpms"] = true,
        ["misc.key_press_enables_dpms"] = true,
        ["misc.animate_manual_resizes"] = false,
        ["misc.animate_mouse_windowdragging"] = false,
        ["misc.enable_swallow"] = false,
        ["misc.swallow_regex"] = "(foot|kitty|allacritty|Alacritty)",
        ["misc.on_focus_under_fullscreen"] = 2,
        ["misc.allow_session_lock_restore"] = true,
        ["misc.session_lock_xray"] = true,
        ["misc.initial_workspace_tracking"] = false,
        ["misc.focus_on_activate"] = true,
        ["misc.background_color"] = "rgba(080A1EFF)", -- the boot splash's color, as the login screen's
        ["gestures.workspace_swipe_distance"] = 700,
        ["gestures.workspace_swipe_cancel_ratio"] = 0.2,
        ["gestures.workspace_swipe_min_speed_to_force"] = 5,
        ["gestures.workspace_swipe_direction_lock"] = true,
        ["gestures.workspace_swipe_direction_lock_threshold"] = 10,
        ["gestures.workspace_swipe_create_new"] = true,
        ["ecosystem.no_donation_nag"] = true,
        ["ecosystem.no_update_news"] = true,
    }

    T.test("defaults: a full load resolves exactly these options, no stray keys", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        for key, value in pairs(EXPECTED) do
            T.eq(select(1, sim.option(key)), value, key)
        end
        T.eq(select(1, sim.option("decoration.shadow.offset")), { 0, 2 })
        -- Hyprland rejects an out-of-range value and keeps its own default (0.57: render_power is 1..4).
        local power = select(1, sim.option("decoration.shadow.render_power"))
        T.ok(power >= 1 and power <= 4, "decoration.shadow.render_power is within Hyprland's 1..4")
        local extra = {}
        for key in pairs(sim.options()) do
            if EXPECTED[key] == nil and key ~= "decoration.shadow.offset" then extra[#extra + 1] = key end
        end
        table.sort(extra)
        T.eq(extra, {}, "unexpected option key(s)")
    end)

    -- The keyboard chosen at installation: systemd-localed's X11 file, as localectl writes it.
    local X11 = "/etc/X11/xorg.conf.d/00-keyboard.conf"
    local function localed(options)
        local lines = { "# Written by systemd-localed(8), read by systemd-localed and Xorg.", 'Section "InputClass"',
            '        Identifier "system-keyboard"', '        MatchIsKeyboard "on"' }
        for _, o in ipairs(options) do lines[#lines + 1] = ('        Option "Xkb%s" "%s"'):format(o[1], o[2]) end
        lines[#lines + 1] = "EndSection"
        return table.concat(lines, "\n") .. "\n"
    end
    local function keyboard(files)
        local sim = T.sim({ files = files })
        T.ok(sim.load())
        local kb = {}
        for _, k in ipairs({ "kb_layout", "kb_variant", "kb_model", "kb_options" }) do kb[k] = sim.option("input." .. k) end
        return kb, sim
    end

    T.test("input: the installed keyboard comes from localed's X11 file, else us", function()
        T.eq(keyboard({}), { kb_layout = "us" }, "no file")
        local kb, sim = keyboard({ [X11] = localed({ { "Layout", "fr" }, { "Model", "pc105" }, { "Variant", "azerty" },
            { "Options", "terminate:ctrl_alt_bksp,lv3:ralt_switch" } }) })
        T.eq(kb, { kb_layout = "fr", kb_variant = "azerty", kb_model = "pc105", kb_options = "terminate:ctrl_alt_bksp,lv3:ralt_switch" })
        T.has(select(2, sim.option("input.kb_layout")), "defaults/input.lua")
        T.eq(keyboard({ [X11] = localed({ { "Layout", "fr,us" }, { "Variant", ",intl" } }) }), { kb_layout = "fr,us", kb_variant = ",intl" },
            "a list, a variant per layout, empty for the first")
        T.eq(keyboard({ [X11] = localed({ { "Layout", "jp,nec_vndr/jp" }, { "Variant", "" }, { "Options", "" } }) }), { kb_layout = "jp,nec_vndr/jp" },
            "empty fields are left unset")
        T.eq(keyboard({ [X11] = localed({ { "Layout", "de" }, { "Layout", "fr" } }) }), { kb_layout = "de" }, "the first line wins, like the login screen")
        T.eq(keyboard({ [X11] = localed({ { "Model", "pc105" } }) }), { kb_layout = "us" }, "no layout: us")
    end)

    T.test("input: any malformed value in localed's file leaves us, with no variant, model or options", function()
        for _, bad in ipairs({
            { { "Layout", "" } }, { { "Layout", "fr us" } }, { { "Layout", "fr;us" } }, { { "Layout", "fr," } }, { { "Layout", ",fr" } },
            { { "Layout", "fr(azerty)" } }, { { "Layout", "a,b,c,d,e" } }, { { "Layout", ("x"):rep(65) } },
            { { "Layout", "fr" }, { "Variant", "azerty,mac" } }, { { "Layout", "fr" }, { "Variant", "aze rty" } },
            { { "Layout", "fr" }, { "Model", "pc 105" } }, { { "Layout", "fr" }, { "Options", "ctrl_nocaps" } },
            { { "Layout", "fr" }, { "Options", "caps:escape,,grp:win_space_toggle" } }, { { "Layout", "fr" }, { "Options", "caps:escape;x" } },
        }) do
            local name = {}
            for _, o in ipairs(bad) do name[#name + 1] = o[1] .. "=" .. o[2] end
            T.eq(keyboard({ [X11] = localed(bad) }), { kb_layout = "us" }, table.concat(name, " "))
        end
        T.eq(keyboard({ [X11] = 'Option "XkbLayout" "fr" # a comment\n' }), { kb_layout = "us" }, "a line not as localed writes it is not read")
        T.eq(keyboard({ [X11] = "\0\255garbage" }), { kb_layout = "us" }, "not a localed file")
    end)

    T.test("input: Settings and custom.lua still set the keyboard after the installed one", function()
        local kb, sim = keyboard({ [X11] = localed({ { "Layout", "fr" }, { "Variant", "azerty" } }),
            [C .. "/custom.lua"] = 'hl.config({ input = { kb_layout = "de", kb_variant = "nodeadkeys" } })' })
        T.eq(kb, { kb_layout = "de", kb_variant = "nodeadkeys" })
        T.has(select(2, sim.option("input.kb_layout")), "custom.lua")
    end)

    T.test("defaults: Hyprland's own blur is the fallback when hyprglass is not loaded", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.eq(select(1, sim.option("decoration.blur.enabled")), true, "no plugin: Hyprland blurs the shell's layers")
        sim = T.sim({ plugins = { "hyprglass" } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(select(1, sim.option("decoration.blur.enabled")), false, "hyprglass draws the glass")
    end)

    T.test("defaults: Hyprnux apps (matched by title) get no border, other windows keep theirs", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.eq(sim.map_window({ class = "", title = "Hyprnux Réglages" }).dynamic.border_size, 0)
        T.eq(sim.map_window({ class = "foot", title = "Hyprnux notes.md - nvim" }).dynamic.border_size, 0,
            "a title starting with the name matches too: the rule is title-based by design")
        T.eq(sim.map_window({ class = "foot", title = "foot" }).dynamic.border_size, nil)
    end)

    T.test("defaults: every option key has exactly one owner file", function()
        local sim = T.sim()
        T.ok(sim.load())
        for key, owners in pairs(sim.option_writes()) do
            local unique = {}
            for _, o in ipairs(owners) do unique[o] = true end
            local names = {}
            for o in pairs(unique) do names[#names + 1] = o end
            table.sort(names)
            T.eq(#names, 1, key .. " written by " .. table.concat(names, ", "))
        end
    end)

    T.test("defaults: monitor fallback, gestures and animation curves/leaves are registered", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.eq(sim.monitors()[""], { output = "", mode = "preferred", position = "auto", scale = "auto" })
        T.eq(#sim.gestures(), 3)
        -- Each leaf names a curve of its kind (Hyprland refuses "no such bezier/spring"), and a
        -- spring's three fields are numbers >= 0.5 (its spelling is "dampening").
        local kinds, leaves = {}, {}
        for _, c in ipairs(sim.calls()) do
            local name, spec = c.args[1], c.args[2]
            if c.fn == "curve" then
                kinds[name] = spec.type
                if spec.type == "spring" then
                    for _, k in ipairs({ "mass", "stiffness", "dampening" }) do
                        T.ok(type(spec[k]) == "number" and spec[k] >= 0.5, name .. "." .. k)
                    end
                end
            end
            if c.fn == "animation" then leaves[#leaves + 1] = name end
        end
        T.eq(#leaves, 14)
        for _, leaf in ipairs(leaves) do
            local kind = leaf.spring and "spring" or "bezier"
            T.eq(kinds[leaf.spring or leaf.bezier], kind, leaf.leaf)
        end
        T.eq(kinds.springMove, "spring")
        T.eq(kinds.springPop, "spring")
    end)

    T.test("monitors: an output with no physical size gets scale 1, unless a later layer decides", function()
        local HEADLESS = { name = "HEADLESS-1", description = "", physical_width = 0, physical_height = 0 }
        local LAPTOP = { name = "eDP-1", description = "BOE 0x0BCA", physical_width = 300, physical_height = 190 }
        local CAPTURE = { name = "HDMI-A-2", description = "Elgato Cam Link 4K", physical_width = 0, physical_height = 0 }
        local function custom(src) return { [C .. "/custom.lua"] = src } end

        -- Outputs already there (a config reload): a rule by name before the later layers.
        local sim = T.sim({ outputs = { HEADLESS, LAPTOP } })
        T.ok(sim.load())
        T.eq(sim.monitors()["HEADLESS-1"], { output = "HEADLESS-1", scale = 1 })
        T.eq(sim.monitors()["eDP-1"], nil, "an output with a size keeps \"auto\"")
        sim = T.sim({ outputs = { HEADLESS }, files = custom('hl.monitor({ output = "HEADLESS-1", scale = 1.5 })') })
        T.ok(sim.load())
        T.eq(sim.monitors()["HEADLESS-1"].scale, 1.5, "a later scale wins")

        -- Outputs plugged in later, and every output at first start: monitor.added.
        sim = T.sim()
        T.ok(sim.load())
        T.eq(sim.monitors()["HEADLESS-1"], nil)
        sim.emit("monitor.added", HEADLESS)
        sim.emit("monitor.added", LAPTOP)
        T.eq(sim.monitors()["HEADLESS-1"], { output = "HEADLESS-1", scale = 1 })
        T.eq(sim.monitors()["eDP-1"], nil)
        T.eq(sim.runtime_errors(), {})

        sim = T.sim({ files = custom('hl.monitor({ output = "HEADLESS-1", scale = 1.5 })') })
        T.ok(sim.load())
        sim.emit("monitor.added", HEADLESS)
        T.eq(sim.monitors()["HEADLESS-1"].scale, 1.5, "a later rule by name with a scale is kept")

        sim = T.sim({ files = custom('hl.monitor({ output = "HEADLESS-1", position = "0x0" })') })
        T.ok(sim.load())
        sim.emit("monitor.added", HEADLESS)
        T.eq(sim.monitors()["HEADLESS-1"], { output = "HEADLESS-1", position = "0x0", scale = 1 },
            "a later rule by name without a scale gets scale 1 merged in, as at a reload")

        sim = T.sim({ files = custom('hl.monitor({ output = "desc:Elgato Cam Link", mode = "1920x1080@60" })') })
        T.ok(sim.load())
        sim.emit("monitor.added", CAPTURE)
        T.eq(sim.monitors()["HDMI-A-2"], nil, "a later desc: rule for it is left alone")
        sim.emit("monitor.added", HEADLESS)
        T.eq(sim.monitors()["HEADLESS-1"], { output = "HEADLESS-1", scale = 1 }, "one for another output does not count")
    end)

    T.test("session: core execs fire once on hyprland.start, none of them a background service", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.eq(sim.execs(), {}, "nothing execs at load time")
        sim.emit("hyprland.start")
        local cmds = {}
        for _, x in ipairs(sim.execs()) do cmds[#cmds + 1] = x.cmd end
        -- Everything but the last (chained) command: none of these names a background service of
        -- its own, since the chain itself legitimately names hypridle/cliphist for reset-failed.
        local rest = {}
        for i = 1, #cmds - 1 do rest[#rest + 1] = cmds[i] end
        T.hasnt(rest, "geoclue")
        T.hasnt(rest, "gnome-keyring", "its socket, enabled by its package, and D-Bus activation start it")
        T.hasnt(rest, "hypridle", "hypridle.service, started by the session target (reset-failed names it, in the chain)")
        T.hasnt(cmds, "--all")
        T.hasnt(cmds, "sleep")
        T.hasnt(rest, "wl-paste", "cliphist.service and hyprnux-cliphist-image.service, started by the session target")
        T.has(cmds, "hyprctl setcursor 'Hyprnux' '24'")
        T.has(cmds, "gdbus wait --session --timeout 10 org.hyprnux.Shell.Ready >/dev/null 2>&1; exec 'easyeffects' '--hide-window' '--service-mode'",
            "easyeffects, an app, starts once the shell is up (hyprnux.autostart)")
        T.hasnt(cmds, "easyeffects --hide-window", "never before the shell")
        T.eq(cmds[#cmds], "dbus-update-activation-environment --systemd PATH XDG_DATA_DIRS ELECTRON_OZONE_PLATFORM_HINT "
            .. "QT_QPA_PLATFORM QT_QPA_PLATFORMTHEME QT_STYLE_OVERRIDE XCURSOR_THEME XCURSOR_SIZE && { systemctl --user reset-failed hyprnux-session.target "
            .. "'hyprnux-*.service' hypridle.service cliphist.service; systemctl --user restart hyprnux-session.target; }",
            "the base's last command: its own hl.env names exported, then reset-failed, then the session target")
        T.hasnt(rest, "hyprnux-shell.service", "the shell unit starts with the target, never by name")
    end)

    T.test("session: the cursor is desktop sync's choice, in the environment and at start", function()
        local sim = T.sim({ files = { [C .. "/hyprnux/desktop.lua"] = 'return { cursor = { theme = "Adwaita", size = 32 } }' } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq({ sim.getenv("XCURSOR_THEME"), sim.getenv("XCURSOR_SIZE") }, { "Adwaita", "32" })
        sim.emit("hyprland.start")
        local cmds = {}
        for _, e in ipairs(sim.execs()) do cmds[#cmds + 1] = e.cmd end
        T.has(cmds, "hyprctl setcursor 'Adwaita' '32'")
    end)

    T.test("session: without a cursor choice, or with a bad field, Hyprnux 24 fills in", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.eq({ sim.getenv("XCURSOR_THEME"), sim.getenv("XCURSOR_SIZE") }, { "Hyprnux", "24" })
        sim = T.sim({ files = { [C .. "/hyprnux/desktop.lua"] = 'return { cursor = { theme = "Adwaita", size = 500 } }' } })
        T.ok(sim.load())
        T.eq({ sim.getenv("XCURSOR_THEME"), sim.getenv("XCURSOR_SIZE") }, { "Adwaita", "24" }, "the bad size only")
    end)

    T.test("session: custom.lua's own cursor is the one Hyprland gets at start", function()
        local sim = T.sim({ files = {
            [C .. "/hyprnux/desktop.lua"] = 'return { cursor = { theme = "Adwaita", size = 32 } }',
            [C .. "/custom.lua"] = 'hl.env("XCURSOR_THEME", "My \'Cursor\'")',
        } })
        T.ok(sim.load())
        sim.emit("hyprland.start")
        local cmds = {}
        for _, e in ipairs(sim.execs()) do cmds[#cmds + 1] = e.cmd end
        T.has(cmds, [[hyprctl setcursor 'My '\''Cursor'\''' '32']], "quoted for the shell")
    end)

    T.test("session: a clean exit stops the session target, without waiting, and nothing else", function()
        local sim = T.sim()
        T.ok(sim.load())
        sim.emit("hyprland.start")
        local started = #sim.execs()
        sim.emit("hyprland.shutdown")
        local cmds = {}
        for i = started + 1, #sim.execs() do cmds[#cmds + 1] = sim.execs()[i].cmd end
        T.eq(cmds, { "systemctl --user --no-block stop hyprnux-session.target" })
        T.eq(sim.runtime_errors(), {})
    end)

    -- systemd/<unit> as { ["Section.Key"] = { values... } }, comments and blank lines skipped.
    local function unit_file(name)
        local f = io.open(T.pkg .. "/systemd/" .. name, "r")
        if not f then return nil end
        local out, section = {}, ""
        for line in f:lines() do
            local s = line:match("^%[(.+)%]$")
            if s then section = s
            elseif not line:match("^%s*[#;]") and line:match("=") then
                local k, v = line:match("^([%w]+)=(.*)$")
                if k then
                    local key = section .. "." .. k
                    out[key] = out[key] or {}
                    table.insert(out[key], v)
                end
            end
        end
        f:close()
        return out
    end

    T.test("session: every unit the session names ships in systemd/; the target binds the graphical session", function()
        local sim = T.sim()
        T.ok(sim.load())
        sim.emit("hyprland.start")
        sim.emit("hyprland.shutdown")
        local named = 0
        for _, x in ipairs(sim.execs()) do
            for unit in x.cmd:gmatch("systemctl %-%-user [%w%- ]-(hyprnux[%w%-]*%.%a+)") do
                T.ok(unit_file(unit), unit .. " is not in systemd/")
                named = named + 1
            end
        end
        T.eq(named, 3, "reset-failed and restart at start, stop at exit")
        local target = unit_file("hyprnux-session.target")
        T.eq(target["Unit.BindsTo"], { "graphical-session.target" })
        T.eq(target["Unit.PropagatesStopTo"], { "graphical-session.target" }, "a stop or restart reaches its PartOf= units")
        T.eq(target["Unit.Wants"], { "graphical-session-pre.target" })
        T.eq(target["Unit.After"], { "graphical-session-pre.target" })
        T.eq(target["Install.WantedBy"], nil, "started by Hyprland only, never enabled")
    end)

    T.test("session: hypridle waits for a config, restarts a second after a crash, and a notice says when it gives up", function()
        local d = unit_file("hypridle.service.d/10-hyprnux.conf")
        T.eq(d["Service.RestartSec"], { "1s" })
        T.eq(d["Service.RestartMode"], { "direct" }, "no OnFailure= on a failure followed by a restart")
        T.eq(d["Unit.OnFailure"], { "hyprnux-service-failed@%n.service" })
        T.eq({ d["Unit.StartLimitBurst"][1], d["Unit.StartLimitIntervalSec"][1] }, { "10", "30s" })
        T.eq(d["Unit.ConditionPathExists"], { "|%E/hypr/hypridle.conf", "|%h/.config/hypr/hypridle.conf",
            "|/etc/xdg/hypr/hypridle.conf" }, "skipped, not crash-looped, while no hypridle.conf exists")
        local notice = unit_file("hyprnux-service-failed@.service")
        T.has(notice["Service.ExecStart"][1], "/usr/bin/notify-send --urgency=critical ")
        T.eq(notice["Service.Type"], { "oneshot" })
        T.eq(notice["Service.ExecStartPre"], { "-/usr/bin/gdbus wait --session --timeout 120 org.freedesktop.Notifications" },
            "waits for the shell's notification name, and a timeout still sends")
        T.eq(notice["Service.ExecStartPre"][1]:sub(1, 1), "-", "a timeout is not a failure")
        T.eq(notice["Service.ExecStartPre"][1]:find("--activate", 1, true), nil, "starts no other notification daemon")
        T.eq(notice["Service.TimeoutStartSec"], nil, "a oneshot has no start timeout; one would kill the unit before notify-send")
        T.has(unit_file("hyprnux-service-failed@hypridle.service.service.d/10-hyprnux.conf")["Service.Environment"][1],
            '"SUMMARY=Idle lock stopped"')
    end)

    T.test("session: systemd never restarts hyprsunset, so it never comes back with a gone Hyprland's environment", function()
        local d = T.ok(unit_file("hyprsunset.service.d/10-hyprnux.conf"), "no hyprsunset drop-in in systemd/")
        T.eq(d, { ["Service.Restart"] = { "no" } }, "Restart=no and nothing else: Night Light starts it when it needs it")
    end)

    T.test("session: cliphist.service ends a stuck store, so one copy that never ends never freezes the history", function()
        local d = T.ok(unit_file("cliphist.service.d/10-hyprnux.conf"), "no cliphist drop-in in systemd/")
        T.eq(d, { ["Service.ExecStart"] = { "", "/usr/bin/wl-paste --watch timeout -k 5 30 cliphist store" } },
            "ExecStart= resets the package's line first, then the same watch with timeout in front of the store, and nothing else")
    end)

    T.test("session: reset-failed names every unit the target wants (vendor ones by name, ours by their glob)", function()
        local sim = T.sim()
        T.ok(sim.load())
        sim.emit("hyprland.start")
        local chain = sim.execs()[#sim.execs()].cmd
        local list = T.ok(chain:match("systemctl %-%-user reset%-failed ([^;]*);"), "no reset-failed in " .. chain)
        local named = {}
        for w in list:gmatch("%S+") do named[w] = true end
        T.ok(named["'hyprnux-*.service'"], "the glob of our own units")
        local h = io.popen("ls -1 '" .. T.pkg .. "/systemd/hyprnux-session.target.wants'")
        local n = 0
        for unit in h:lines() do
            n = n + 1
            -- A path unit of ours has its trigger limit off, so it never sits failed (checked below).
            if not unit:match("^hyprnux%-.*%.service$") and not unit:match("^hyprnux%-.*%.path$") then
                T.ok(named[unit], unit .. " is wanted by hyprnux-session.target but not reset-failed first")
            end
        end
        h:close()
        T.ok(n > 0, "no link in systemd/hyprnux-session.target.wants/")
    end)

    T.test("session: the image clipboard watcher stores images only, in the graphical session, like cliphist.service", function()
        local u = unit_file("hyprnux-cliphist-image.service")
        T.eq(u["Service.ExecStart"], { "/usr/bin/wl-paste --type image --watch timeout -k 5 30 cliphist store" },
            "a store stuck on a copy whose source never closes the pipe is ended (TERM at 30 s, KILL 5 s later)")
        for _, key in ipairs({ "PartOf", "After", "Requisite" }) do T.eq(u["Unit." .. key], { "graphical-session.target" }, key) end
        T.eq(u["Service.Restart"], { "on-failure" })
        T.eq(u["Install.WantedBy"], { "hyprnux-session.target" })
    end)

    T.test("session: the input watcher rescans on hot-plug, restarts after a failure, and a notice says when it gives up", function()
        local u = unit_file("hyprnux-input-watch.service")
        T.eq(u["Service.ExecStart"], { "/usr/bin/bash /usr/share/hyprnux/hyprland/scripts/input-watch.sh" })
        T.eq(u["Unit.PartOf"], { "graphical-session.target" })
        T.eq(u["Unit.After"], { "graphical-session.target" })
        T.eq(u["Service.Restart"], { "on-failure" })
        T.eq(u["Service.RestartSec"], { "2s" })
        T.eq(u["Service.RestartMode"], { "direct" }, "no OnFailure= on a failure followed by a restart")
        T.eq(u["Unit.OnFailure"], { "hyprnux-service-failed@%n.service" })
        T.eq({ u["Unit.StartLimitBurst"][1], u["Unit.StartLimitIntervalSec"][1] }, { "5", "60s" })
        T.eq(u["Install.WantedBy"], { "hyprnux-session.target" })
        T.has(unit_file("hyprnux-service-failed@hyprnux-input-watch.service.service.d/10-hyprnux.conf")["Service.Environment"][1],
            '"SUMMARY=Device watcher stopped"')
    end)

    T.test("session: a save of the desktop modes reloads Hyprland through the utility, watched by a path unit", function()
        local p = unit_file("hyprnux-window-modes.path")
        T.eq(p["Path.PathChanged"], { "%E/hypr/hyprnux/window-modes.lua", "%S/hyprnux/theme/window-modes.lua" },
            "the two data files the base reads: the person's, and the theme level in the state folder")
        T.eq(p["Path.Unit"], { "hyprnux-window-modes.service" })
        T.eq(p["Path.TriggerLimitIntervalSec"], { "0" }, "no failed state to reset")
        T.eq(p["Unit.PartOf"], { "graphical-session.target" })
        T.ok(p["Unit.After"] == nil,
            "a path unit is ordered before paths.target, so After=graphical-session.target closes an ordering cycle")
        T.eq(p["Install.WantedBy"], { "hyprnux-session.target" })
        local s = unit_file("hyprnux-window-modes.service")
        T.eq(s["Service.Type"], { "oneshot" })
        T.eq(s["Service.ExecStart"], { "-/usr/bin/hyprnux-hyprland-settings window-modes reload" },
            "the utility's reload, and no failure on a machine without the optional package")
        T.eq(s["Unit.StartLimitIntervalSec"], { "0" })
        T.eq(s["Unit.PartOf"], { "graphical-session.target" })
        T.ok(s["Install.WantedBy"] == nil, "started by the path unit only")
        -- Hyprland does not watch the file itself: the base reads it with loadfile (Hyprland 0.57 Lua config).
        local h = io.popen("readlink '" .. T.pkg .. "/systemd/hyprnux-session.target.wants/hyprnux-window-modes.path'")
        T.eq(h:read("*l"), "../hyprnux-window-modes.path")
        h:close()
    end)

    -- A path, socket or timer unit is ordered before paths.target, sockets.target or timers.target,
    -- all before basic.target, which graphical-session.target requires and follows: an After= on the
    -- graphical session (or on our session target, which binds to it) closes an ordering cycle, and
    -- systemd drops the start of the unit. Only DefaultDependencies=no lifts the default ordering.
    T.test("session: no path, socket or timer unit is ordered after the graphical session", function()
        local h = io.popen("ls -1 '" .. T.pkg .. "/systemd'")
        local seen = 0
        for name in h:lines() do
            if name:match("%.path$") or name:match("%.socket$") or name:match("%.timer$") then
                seen = seen + 1
                local u = T.ok(unit_file(name), name .. " is not readable in systemd/")
                local defaults = u["Unit.DefaultDependencies"]
                if not (defaults and defaults[#defaults] == "no") then
                    for _, value in ipairs(u["Unit.After"] or {}) do
                        for after in value:gmatch("%S+") do
                            T.ok(after ~= "graphical-session.target" and after ~= "hyprnux-session.target",
                                name .. " has After=" .. after .. ": with the default ordering it closes a cycle")
                        end
                    end
                end
            end
        end
        h:close()
        T.ok(seen > 0, "no .path, .socket or .timer unit in systemd/: the check proves nothing")
    end)

    T.test("session: the geolocation agent is never exec'd, even installed: its unit starts it", function()
        local sim = T.sim({ files = { ["/usr/lib/geoclue-2.0/demos/agent"] = "" } })
        T.ok(sim.load())
        sim.emit("hyprland.start")
        local cmds = {}
        for _, x in ipairs(sim.execs()) do cmds[#cmds + 1] = x.cmd end
        T.hasnt(cmds, "geoclue")
        local u = unit_file("hyprnux-geoclue-agent.service")
        T.eq(u["Service.ExecStart"], { "/usr/lib/geoclue-2.0/demos/agent" })
        T.eq(u["Unit.ConditionPathExists"], { "/usr/lib/geoclue-2.0/demos/agent" }, "skipped, not failed, when absent")
        for _, key in ipairs({ "PartOf", "After" }) do T.eq(u["Unit." .. key], { "graphical-session.target" }, key) end
        T.eq(u["Service.Restart"], { "on-failure" })
        T.eq(u["Install.WantedBy"], { "hyprnux-session.target" })
    end)

    T.test("env: XDG_DATA_DIRS is idempotent across reloads, the rest is set once", function()
        local sim = T.sim({ env = { XDG_DATA_DIRS = "/opt/extra/share" } })
        T.ok(sim.load())
        local want = "/home/u/.local/share/flatpak/exports/share:/var/lib/flatpak/exports/share:"
            .. "/usr/local/share:/usr/share:/opt/extra/share"
        T.eq(sim.getenv("XDG_DATA_DIRS"), want)
        T.eq(sim.getenv("ELECTRON_OZONE_PLATFORM_HINT"), "auto")
        T.eq(sim.getenv("QT_QPA_PLATFORM"), "wayland;xcb")
        T.eq(sim.getenv("QT_QPA_PLATFORMTHEME"), "gtk3")
        T.eq(sim.getenv("QT_STYLE_OVERRIDE"), "hyprnux")
        T.eq(sim.getenv("XDG_MENU_PREFIX"), nil, "no menu prefix: nothing that ships reads an applications.menu")
        for _ = 1, 3 do
            sim.reload()
            T.eq(sim.getenv("XDG_DATA_DIRS"), want)
        end
    end)
end
