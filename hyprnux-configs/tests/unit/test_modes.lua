-- Desktop modes: lib/modes.lua, defaults/rules/modes.lua, the consumer window_modes and the plain
-- arrows of lib/binds.lua, through hyprsim. The data file is ~/.config/hypr/hyprnux/window-modes.lua,
-- and under it the theme level, ~/.local/state/hyprnux/theme/window-modes.lua (the general mode and the peek only).
-- The sim has no layout engine: what is proved here is which rules, options and dispatchers the base
-- produces. Whether Hyprland lays a workspace out again on a layout rule change, and whether
-- config.reloaded reaches the new state, only a real Hyprland shows (lib/modes.lua header).
return function(T)
    local FILE = T.CONFIG .. "/hyprnux/window-modes.lua"
    local SETTINGS = T.CONFIG .. "/hyprnux/settings.lua"
    local THEME = T.STATE .. "/hyprnux/theme/window-modes.lua"
    local modes = assert(loadfile(T.base .. "/lib/modes.lua"))()

    -- o.settings: the text of hyprnux/settings.lua (where the setting "desks vertical" is written).
    -- o.theme: the text of the theme level, in the state folder.
    -- `listed`: the windows hl.get_windows lists in the desk tests below (window() and sibling() fill it); a sim made
    -- by new() starts with none, unless o.windows lists some.
    local listed = {}
    local function new(source, o)
        o = o or {}
        local files = {}
        if source then files[FILE] = source end
        if o.settings then files[SETTINGS] = o.settings end
        if o.theme then files[THEME] = o.theme end
        local sim = T.sim({ files = files, windows = o.windows, workspaces = o.workspaces })
        T.ok(sim.load())
        listed = {}
        if not o.windows then sim.G.hl.get_windows = function() return listed end end
        return sim
    end
    local function since(sim, n)
        local out = {}
        for i = n + 1, #sim.dispatched() do out[#out + 1] = sim.dispatched()[i] end
        return out
    end
    local function index_of(sim, name)
        for i, r in ipairs(sim.window_rules()) do
            if r.name == name then return i end
        end
    end
    -- The workspace rules the modes made (their owner is the file being loaded, defaults/rules/modes.lua): the base has others, such as
    -- the special workspace's of defaults/rules/oneoffs.lua.
    local function ws_rules(sim)
        local out = {}
        for _, r in ipairs(sim.workspace_rules()) do
            -- the margin rules of the peek (a gaps_out) have their own helper, struts(), below
            if type(r.owner) == "string" and r.owner:find("defaults/rules/modes.lua", 1, true) and r.spec.gaps_out == nil then out[#out + 1] = r end
        end
        return out
    end
    local function mode_rules(sim)
        local out = {}
        for _, r in ipairs(sim.window_rules()) do
            if r.name and r.name:find("^hyprnux:mode:") then out[#out + 1] = r.name end
        end
        return out
    end

    T.test("modes: parse keeps the good values and reports each bad one once", function()
        local cfg, problems = modes.parse(nil)
        T.eq(cfg, { mode = "tiling", workspaces = {}, apps = {}, peek = 44 })
        T.eq(problems, {})
        cfg, problems = modes.parse({ mode = "floating", workspaces = { ["2"] = "scrolling", ["3"] = "follow" }, floating_apps = { "pavucontrol", "pavucontrol", "a.b" } })
        T.eq(cfg, { mode = "floating", workspaces = { ["2"] = "scrolling" }, apps = { "pavucontrol", "a.b" }, peek = 44 })
        T.eq(problems, {})
        cfg, problems = modes.parse({ mode = "tabbed", workspaces = { ["0"] = "floating", ["100"] = "floating", x = "floating", ["02"] = "floating", ["4"] = "grid" }, floating_apps = { "", 5 }, extra = 1 })
        T.eq(cfg, { mode = "tiling", workspaces = {}, apps = {}, peek = 44 })
        T.eq(#problems, 9, table.concat(problems, " | "))
        T.eq({ modes.parse("nope") }, { { mode = "tiling", workspaces = {}, apps = {}, peek = 44 }, { "expected a table" } })
        local many = {}
        for i = 1, modes.APPS_MAX + 5 do many[i] = "app" .. i end
        cfg, problems = modes.parse({ floating_apps = many })
        T.eq(#cfg.apps, modes.APPS_MAX)
        T.eq(#problems, 1)
    end)

    T.test("modes: without the data file nothing is added: no rule, no event, plain focus binds", function()
        local sim = new(nil)
        T.eq(sim.errors(), {})
        T.eq(mode_rules(sim), {})
        T.eq(ws_rules(sim), {})
        T.eq(sim.option("general.layout"), nil)
        for _, event in ipairs({ "window.open", "window.move_to_workspace", "window.active", "config.reloaded" }) do
            local n = #sim.dispatched()
            sim.emit(event, { address = "0x1", floating = false, workspace = { id = 1 } })
            T.eq(#sim.dispatched(), n, "no handler of the modes without the file: " .. event)
        end
        T.eq(sim.press("SUPER + Left"), { 'focus{{direction="l"}}' }, "the plain focus bind is the plain dispatcher")
    end)

    T.test("modes: a bad file is reported once and acts as the defaults", function()
        local sim = new('return { mode = "tabbed", workspaces = { ["2"] = "grid" } }')
        T.ok(#sim.errors() >= 2, "each problem listed")
        T.has(sim.errors(), "window-modes")
        T.has(sim.errors(), "mode: expected")
        T.eq(mode_rules(sim), {})
        T.eq(sim.option("general.layout"), nil)
    end)

    T.test("modes: general floating floats every window, centred, before every other default rule", function()
        local sim = new('return { mode = "floating" }')
        T.eq(sim.errors(), {})
        local rule = sim.rule("window", "hyprnux:mode:floating")
        T.eq(rule.effects.float, true)
        T.eq(rule.effects.center, true)
        T.eq(rule.match.class, ".*")
        local mine = index_of(sim, "hyprnux:mode:floating")
        for i, r in ipairs(sim.window_rules()) do
            if r.name ~= "hyprnux:mode:floating" and r.name and not r.name:find("^hyprnux:mode:") then
                T.ok(i > mine, "registered before " .. r.name)
            end
        end
        T.eq(sim.option("general.layout"), nil, "no layout change for floating")
    end)

    T.test("modes: general scrolling sets the layout; a workspace asked for tiling gets the base layout", function()
        local sim = new('return { mode = "scrolling", workspaces = { ["3"] = "tiling", ["4"] = "floating" } }')
        T.eq(sim.errors(), {})
        T.eq(sim.option("general.layout"), "scrolling")
        T.eq(#ws_rules(sim), 2)
        local by = {}
        for _, r in ipairs(ws_rules(sim)) do
            by[r.spec.workspace] = r.spec.layout
            T.eq(r.spec.animation, nil, "a workspace rule's animation is read once, at the workspace's creation: never used")
        end
        T.eq(by, { ["3"] = "dwindle", ["4"] = "dwindle" })
        T.eq(mode_rules(sim), { "hyprnux:mode:ws:4" })
        T.eq(sim.rule("window", "hyprnux:mode:ws:4").match.workspace, "4")
    end)

    -- The calls that set the global animation of the workspaces, in the order they ran.
    local function ws_animations(sim)
        local out = {}
        for _, c in ipairs(sim.calls()) do
            if c.fn == "animation" and c.args[1].leaf == "workspaces" then out[#out + 1] = c.args[1] end
        end
        return out
    end

    T.test("modes: a general Scrolling mode writes the workspaces animation vertical after the defaults, any other keeps slide", function()
        local sim = new('return { mode = "scrolling" }')
        T.eq(sim.errors(), {})
        local list = ws_animations(sim)
        T.eq(#list, 2, "the defaults' slide, then the mode's slidevert")
        T.eq(list[1], { leaf = "workspaces", enabled = true, speed = 7, spring = "springMove", style = "slide" })
        T.eq(list[2], { leaf = "workspaces", enabled = true, speed = 7, spring = "springMove", style = "slidevert" },
            "the same parameters as the defaults, only the style differs")
        for _, source in ipairs({ 'return { mode = "tiling" }', 'return { mode = "floating" }',
                'return { mode = "tiling", workspaces = { ["5"] = "scrolling" } }', 'return { workspaces = { ["2"] = "floating" } }' }) do
            local only = ws_animations(new(source))
            T.eq(#only, 1, source)
            T.eq(only[1].style, "slide", source .. ": one Scrolling workspace keeps the global animation")
        end
        T.eq(#ws_animations(new(nil)), 1, "no data file: the defaults only")
        sim = new('return { mode = "scrolling", workspaces = { ["3"] = "tiling" } }')
        T.eq(ws_animations(sim)[2].style, "slidevert", "a workspace set to another mode does not change the global animation")
    end)

    T.test("modes: a per-workspace mode over the general one: scrolling layout rule, floating and tiling window rules", function()
        local sim = new('return { mode = "tiling", workspaces = { ["2"] = "floating", ["5"] = "scrolling", ["6"] = "tiling" } }')
        T.eq(sim.errors(), {})
        T.eq(sim.option("general.layout"), nil)
        T.eq(#ws_rules(sim), 1)
        T.eq(ws_rules(sim)[1].spec, { workspace = "5", layout = "scrolling" })
        T.eq(mode_rules(sim), { "hyprnux:mode:ws:2" })
        local rule = sim.rule("window", "hyprnux:mode:ws:2")
        T.eq(rule.effects.float, true)
        T.eq(rule.effects.center, true)
        sim = new('return { mode = "floating", workspaces = { ["2"] = "tiling" } }')
        T.eq(mode_rules(sim), { "hyprnux:mode:floating", "hyprnux:mode:ws:2" })
        T.eq(sim.rule("window", "hyprnux:mode:ws:2").effects.tile, true)
        T.ok(index_of(sim, "hyprnux:mode:floating") < index_of(sim, "hyprnux:mode:ws:2"), "the workspace rule comes later and wins")
    end)

    T.test("modes: an app that always floats gets a literal class rule after the mode rules, in every mode", function()
        local sim = new('return { mode = "floating", floating_apps = { "pavucontrol", "org.gnome.Calc" } }')
        T.eq(sim.errors(), {})
        local rule = sim.rule("window", "hyprnux:mode:app:2")
        T.eq(rule.match.class, "org\\.gnome\\.Calc")
        T.eq(rule.effects.float, true)
        T.ok(index_of(sim, "hyprnux:mode:floating") < index_of(sim, "hyprnux:mode:app:1"))
        sim = new('return { floating_apps = { "pavucontrol" } }')
        T.eq(mode_rules(sim), { "hyprnux:mode:app:1" })
        T.eq(sim.option("general.layout"), nil)
    end)

    -- A rig for the plain arrows: a floating-mode workspace 2 and a tiling workspace 1.
    local function rig(source, o)
        local sim = new(source, o)
        T.eq(sim.errors(), {})
        local mon = T.hyprsim.handle("monitor", { name = "eDP-1", x = 0, y = 0, width = 3840, height = 2400, scale = 1.6,
            reserved = { left = 44, top = 0, right = 0, bottom = 0 } })
        local r = { sim = sim, win = { address = "0xabc", floating = true, at = { x = 100, y = 80 }, size = { x = 900, y = 700 },
            monitor = mon, workspace = { id = 2, special = false } } }
        sim.G.hl.get_active_window = function() return r.win end
        -- the active workspace, read only when no window has the focus (an empty workspace)
        sim.G.hl.get_active_workspace = function() return r.ws end
        function r.press(keys)
            local n = #sim.dispatched()
            local ran = sim.press(keys)
            return since(sim, n), ran
        end
        return r
    end
    local MOVE_LEFT = 'window.move{{window="address:0xabc",x=49,y=5}}'

    T.test("modes: on a floating workspace the plain arrow snaps like SUPER + ALT + the arrow", function()
        local r = rig('return { workspaces = { ["2"] = "floating" } }')
        local plain, ran = r.press("SUPER + Left")
        T.eq(ran, { "function" })
        T.eq(plain[3], MOVE_LEFT, "a move, a resize, then the exact move to the half's corner")
        r.win.at, r.win.size = { x = 100, y = 80 }, { x = 900, y = 700 }
        local alt = r.press("SUPER + ALT + Left")
        T.eq(plain, alt, "the same handler")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("modes: on a tiling workspace the plain arrow stays a focus move; on a scrolling one it is a layout message", function()
        local r = rig('return { workspaces = { ["2"] = "floating" } }')
        r.win.workspace = { id = 1, special = false }
        T.eq(r.press("SUPER + Left"), { 'focus{{direction="l"}}' })
        r = rig('return { mode = "scrolling", workspaces = { ["2"] = "floating", ["3"] = "tiling" } }')
        r.win.workspace = { id = 1, special = false }
        for dir, key in pairs({ l = "Left", r = "Right", u = "Up", d = "Down" }) do
            T.eq(r.press("SUPER + " .. key), { "layout{focus " .. dir .. "}" }, "scrolling: focus " .. dir)
        end
        T.eq(modes.SCROLLING_FOCUS, { l = "focus l", r = "focus r", u = "focus u", d = "focus d" })
        r.win.workspace = { id = 3, special = false }
        T.eq(r.press("SUPER + Down"), { 'focus{{direction="d"}}' }, "a tiling workspace of a scrolling desktop: plain focus")
        r.win = nil
        T.eq(r.press("SUPER + Right"), { 'focus{{direction="r"}}' }, "no window: plain focus")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("modes: a scrolling workspace sets the column options; tiling and floating ones do not", function()
        local OPTIONS = { column_width = 0.5, explicit_column_widths = "0.333, 0.5, 0.667, 1.0" }
        for _, source in ipairs({ 'return { mode = "scrolling" }', 'return { mode = "tiling", workspaces = { ["5"] = "scrolling" } }' }) do
            local sim = new(source)
            T.eq(sim.errors(), {})
            T.eq(sim.option("scrolling.column_width"), 0.5, source)
            T.eq(sim.option("scrolling.explicit_column_widths"), OPTIONS.explicit_column_widths, source)
        end
        T.eq(modes.SCROLLING_OPTIONS, OPTIONS)
        for _, source in ipairs({ 'return { mode = "floating" }', 'return { mode = "tiling" }', 'return { workspaces = { ["2"] = "floating" } }' }) do
            local sim = new(source)
            T.eq(sim.option("scrolling.column_width"), nil, source)
            T.eq(sim.option("scrolling.explicit_column_widths"), nil, source)
        end
        T.eq(new(nil).option("scrolling.column_width"), nil, "no data file: Hyprland's own default")
    end)

    -- The workspace rules the peek makes: a gaps_out on a workspace id, by id (the base has another, the special
    -- workspace's). The rules come from an after_load function, so their owner is not defaults/rules/modes.lua.
    local function struts(sim)
        local out = {}
        for _, r in ipairs(sim.workspace_rules()) do
            local id = type(r.spec.workspace) == "string" and r.spec.workspace:match("^%d+$")
            if id and r.spec.gaps_out ~= nil then
                T.eq(r.spec, { workspace = id, gaps_out = r.spec.gaps_out }, "a margin rule says nothing else: the layout rule is not touched")
                out[tonumber(id)] = r.spec.gaps_out
            end
        end
        return out
    end
    local function count(t)
        local n = 0
        for _ in pairs(t) do n = n + 1 end
        return n
    end
    -- The margins of the default gaps (gaps_out 5, gaps_in 4, border 1; measured by the bench scenario
    -- snap/peek-struts): the sides are the peek plus 5, the gaps_in and the border of a column.
    local function sides(side) return { top = 5, right = side, bottom = 5, left = side } end

    T.test("modes: the peek is a whole number from 0 to 120, 44 when missing; anything else is bounded and reported, never an error", function()
        local function peek(v)
            local cfg, p = modes.parse({ scrolling_peek = v })
            return cfg.peek, #p
        end
        T.eq(modes.PEEK_DEFAULT, 44)
        T.eq(modes.PEEK_MAX, 120)
        T.eq({ peek(0) }, { 0, 0 })
        T.eq({ peek(120) }, { 120, 0 })
        T.eq({ peek(56) }, { 56, 0 })
        T.eq({ peek(56.0) }, { 56, 0 })
        T.eq({ peek(-4) }, { 0, 1 })
        T.eq({ peek(121) }, { 120, 1 })
        T.eq({ peek(1e9) }, { 120, 1 })
        T.eq({ peek(math.huge) }, { 120, 1 })
        T.eq({ peek(-math.huge) }, { 0, 1 })
        T.eq({ peek(12.4) }, { 12, 1 })
        T.eq({ peek(0 / 0) }, { 44, 1 })
        T.eq({ peek("40") }, { 44, 1 })
        T.eq({ peek(true) }, { 44, 1 })
        T.eq({ peek({}) }, { 44, 1 })
        local sim = new('return { mode = "scrolling", scrolling_peek = "wide" }')
        T.has(sim.errors(), "scrolling_peek: expected a whole number from 0 to 120; 44 used")
        T.eq(sim.runtime_errors(), {})
        T.eq(struts(sim)[7], sides(49), "a value that is not a number: the default peek applies")
        sim = new('return { mode = "scrolling", scrolling_peek = 500 }')
        T.has(sim.errors(), "scrolling_peek: expected a whole number from 0 to 120; 120 used")
        T.eq(struts(sim)[7], sides(125), "past the highest value: the highest")
        sim = new('return { mode = "scrolling", scrolling_peek = -3 }')
        T.has(sim.errors(), "scrolling_peek: expected a whole number from 0 to 120; 0 used")
        T.eq(struts(sim), {}, "below the lowest value: 0, no margin")
    end)

    T.test("modes: under a general Scrolling mode every workspace but the ones of another mode gets the margins, 44 px by default", function()
        local sim = new('return { mode = "scrolling", workspaces = { ["3"] = "tiling", ["4"] = "floating", ["5"] = "scrolling" } }')
        T.eq(sim.errors(), {})
        local s = struts(sim)
        T.eq(count(s), 97, "1 to 99 but 3 and 4")
        T.eq(s[1], sides(49))
        T.eq(s[5], sides(49))
        T.eq(s[99], sides(49))
        T.eq(s[3], nil)
        T.eq(s[4], nil)
        T.eq(s[100], nil)
        T.eq(#ws_rules(sim), 2, "the layout rules of 3 and 4 are the same as without the peek")
        T.eq(sim.runtime_errors(), {})
        T.eq(count(struts(new('return { mode = "scrolling" }'))), 99, "no field: every workspace")
    end)

    T.test("modes: a peek of 0 adds no rule; the value of the file sets the margins on both sides, the top and the bottom keep the gaps", function()
        T.eq(struts(new('return { mode = "scrolling", scrolling_peek = 0 }')), {})
        T.eq(struts(new('return { mode = "tiling", scrolling_peek = 0, workspaces = { ["5"] = "scrolling" } }')), {})
        T.eq(struts(new('return { mode = "scrolling", scrolling_peek = 120 }'))[7], sides(125))
        T.eq(struts(new('return { mode = "scrolling", scrolling_peek = 56 }'))[7], sides(61))
        T.eq(struts(new('return { mode = "scrolling", scrolling_peek = 1 }'))[7], sides(6))
        -- the left margin keeps the right gap of the column before, the right margin the left gap of the column itself
        T.eq(modes.struts(30, { top = 1, right = 2, bottom = 3, left = 4 }, { left = 7, right = 9 }), { top = 1, right = 37, bottom = 3, left = 39 })
    end)

    T.test("modes: nothing outside a scrolling workspace changes: no file, tiling, floating, and under a per-workspace Scrolling only that workspace", function()
        for _, source in ipairs({ false, 'return { mode = "tiling" }', 'return { mode = "floating", workspaces = { ["2"] = "tiling" } }',
            'return { workspaces = { ["2"] = "floating", ["3"] = "tiling" }, scrolling_peek = 120 }' }) do
            local sim = new(source or nil)
            T.eq(sim.errors(), {}, tostring(source))
            T.eq(struts(sim), {}, tostring(source))
        end
        local sim = new('return { mode = "tiling", workspaces = { ["5"] = "scrolling", ["6"] = "tiling", ["7"] = "floating" } }')
        T.eq(sim.errors(), {})
        local s = struts(sim)
        T.eq(count(s), 1)
        T.eq(s[5], sides(49))
        T.eq(#ws_rules(sim), 1)
        T.eq(ws_rules(sim)[1].spec, { workspace = "5", layout = "scrolling" }, "the layout rule of the workspace is the one it was")
        -- a vertical axis from the setting does not make a workspace scroll
        T.eq(struts(new('return { mode = "tiling" }', { settings = "return { desks_vertical = true }" })), {})
    end)

    T.test("modes: the margins are made of the gaps once every layer has loaded: a gaps_out and a gaps_in of custom.lua count", function()
        local sim = T.sim({ files = {
            [FILE] = 'return { mode = "scrolling", scrolling_peek = 40 }',
            [T.CONFIG .. "/custom.lua"] = 'hl.config({ general = { gaps_out = { top = 10, right = 12, bottom = 14, left = 16 }, gaps_in = 6, border_size = 2 } })',
        } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(struts(sim)[2], { top = 10, right = 48, bottom = 14, left = 48 }, "40 + 6 + 2 on each side, the top and the bottom as they are")
        sim = T.sim({ files = { [FILE] = 'return { mode = "scrolling", scrolling_peek = 40 }',
            [T.CONFIG .. "/custom.lua"] = "hl.config({ general = { gaps_out = 0, gaps_in = 0, border_size = 0 } })" } })
        T.ok(sim.load())
        T.eq(struts(sim)[2], { top = 0, right = 40, bottom = 0, left = 40 }, "no gaps and no border: the margin is the peek")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: the margins at the edges of the window frame keys desktop sync may write (border 10, gaps 0 and 64)", function()
        local function margins(frame)
            local sim = T.sim({ files = { [FILE] = 'return { mode = "scrolling", scrolling_peek = 40 }',
                [T.CONFIG .. "/custom.lua"] = "hl.config({ general = { " .. frame .. " } })" } })
            T.ok(sim.load())
            T.eq(sim.errors(), {})
            T.eq(sim.runtime_errors(), {})
            return struts(sim)[2]
        end
        -- peek 40, gaps_in 64 and border 10 on each side: 114; the top and the bottom are gaps_out
        T.eq(margins("gaps_out = 64, gaps_in = 64, border_size = 10"), { top = 64, right = 114, bottom = 64, left = 114 })
        T.eq(margins("gaps_out = 0, gaps_in = 0, border_size = 10"), { top = 0, right = 50, bottom = 0, left = 50 })
        T.eq(margins("gaps_out = 64, gaps_in = 0, border_size = 0"), { top = 64, right = 40, bottom = 64, left = 40 })
    end)

    -- The peek gives way while the active window of a desk fills it (maximized or in fake fullscreen). A desk is a
    -- workspace { id, name, last_window }; a window is the table Hyprland's events carry: `fullscreen` is the
    -- compositor's state (0 none, 1 maximized, 2 fullscreen), `fullscreen_client` the client's own. window() makes
    -- the window the last focused one of its desk, as a focus does. A window has a monitor (2400 x 1500 logical px,
    -- 44 reserved on the left and 8 on the right: a usable area of 2348 from x = 44, less the margins of the desk) and,
    -- unless the test gives it a box, one of its own: a column of 1500 px, the first of its desk at x = 0 (cut off on
    -- the left of the usable area), the next ones 1000 px further (the last is cut off on its right), so that two such
    -- windows overflow the work area and both sides have a neighbor (the peek on both sides), whichever margins the
    -- desk has. lay() below sets the boxes a layout would.
    local function desk(id) return { id = id, name = tostring(id) } end
    local MONITOR = { x = 0, y = 0, width = 2400, height = 1500, scale = 1, reserved = { left = 44, top = 0, right = 8, bottom = 0 } }
    local function window(address, ws, o)
        local win = { address = address, mapped = true, floating = false, fullscreen = 0, fullscreen_client = 0, workspace = ws,
            monitor = MONITOR }
        for k, v in pairs(o or {}) do win[k] = v end
        ws.last_window = win
        local at = #listed + 1 -- the place in the list: a window already there is replaced
        for i, w in ipairs(listed) do
            if w.address == address then at = i end
        end
        if win.at == nil then
            local before = 0 -- the windows of the same desk listed before this one
            for i = 1, at - 1 do
                if listed[i].workspace == ws then before = before + 1 end
            end
            win.at, win.size = { x = 1000 * before, y = 5 }, { x = 1500, y = 1000 }
        end
        listed[at] = win
        return win
    end
    -- The boxes a layout gives the windows of a desk: `columns` is a list of { fraction, window, ... } (the windows of
    -- one entry are stacked in a column), from the left of the strip. A column of the fraction f is f x the work area
    -- wide, its window less the 10 px of edges (gaps_in 4 + border 1 on each side). The work area is the 2348 px of
    -- the usable area less the margins in force, told by `state`: "both" (or false: the load's), "left", "right" or
    -- "none" (or true), the margin being 49 px with the peek (44 + 5) and 5 plain. So "both" is 2250 px from x = 93,
    -- "none" 2338 from 49, "left" 2294 from 93, "right" 2294 from 49. `shift` moves the strip along x: a strip
    -- scrolled so that columns are out of the usable area on the left and on the right.
    local EDGES = { both = { 49, 49 }, left = { 49, 5 }, right = { 5, 49 }, none = { 5, 5 } }
    local function lay(columns, state, shift)
        if state == true then state = "none" elseif not state then state = "both" end
        local l, r = EDGES[state][1], EDGES[state][2]
        local work, x = 2348 - l - r, 44 + l + (shift or 0)
        for _, col in ipairs(columns) do
            local wide = math.floor(col[1] * work + 0.5)
            for i = 2, #col do col[i].at, col[i].size = { x = x + 5, y = 5 }, { x = wide - 10, y = 1000 } end
            x = x + wide
        end
    end
    -- Another tiled window of the desk, listed, that is not its last focused one: with its own wide column the desk
    -- has a neighbor out of the screen to show, whatever the window under test is.
    local function sibling(ws, address)
        local last = ws.last_window
        window(address, ws)
        ws.last_window = last
    end
    -- How many margin rules the config has written so far, the ones of the load included.
    local function margin_rules(sim)
        local n = 0
        for _, r in ipairs(sim.workspace_rules()) do
            if r.spec.gaps_out ~= nil then n = n + 1 end
        end
        return n
    end
    -- The margins of a desk that shows no neighbour: the gaps_out of the defaults (5), on the four sides.
    local PLAIN = sides(5)
    -- The peek on one side only: 44 + 5 there, the ordinary margin (5) on the other.
    local RIGHT = { top = 5, right = 49, bottom = 5, left = 5 }
    local LEFT = { top = 5, right = 5, bottom = 5, left = 49 }
    -- What the sim answers for the two options of the prediction of a click (forecast in lib/modes.lua): nothing, unless a
    -- test says so with this; an option that does not read has Hyprland's default, 1 (fit) and 0.4, so the prediction
    -- plays by default. A test of the MEASURE alone reads a fit method other than 1 (fit_options(sim, 0)).
    local function fit_options(sim, method, visible)
        local get = sim.G.hl.get_config
        sim.G.hl.get_config = function(key)
            if key == "scrolling:focus_fit_method" then return method end
            if key == "scrolling:follow_min_visible" then return visible end
            return get(key)
        end
    end

    T.test("modes: a maximized active window lifts the margins of its desk and the peek is back when it leaves the state", function()
        local sim = new('return { mode = "scrolling" }')
        T.eq(sim.errors(), {})
        local d7, d8 = desk(7), desk(8)
        sibling(d7, "0xc1")
        local a = window("0xa1", d7)
        window("0xb1", d8)
        local loaded = margin_rules(sim)
        T.eq(count(struts(sim)), 99, "the desks 1 to 99 carry the peek (the base has a margin rule of its own, the special workspace's)")
        sim.emit("window.fullscreen", a)
        T.eq(margin_rules(sim), loaded, "a window in no state: nothing written")
        a.fullscreen = 1
        sim.emit("window.fullscreen", a)
        T.eq(margin_rules(sim), loaded + 1, "one rule, for the desk of the window")
        T.eq(struts(sim)[7], PLAIN, "the plain margins: the user's gaps_out, no peek")
        T.eq(struts(sim)[8], sides(49), "another desk keeps its peek")
        T.eq(struts(sim)[1], sides(49))
        sim.emit("window.fullscreen", a)
        sim.emit("window.update_rules", a)
        T.eq(margin_rules(sim), loaded + 1, "the same state again, however often it is told: nothing written")
        a.fullscreen = 0
        sim.emit("window.fullscreen", a)
        T.eq(margin_rules(sim), loaded + 2)
        T.eq(struts(sim)[7], sides(49), "the state is left: the peek is back, the same margins as at the load")
        T.eq(struts(sim)[8], sides(49))
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: a window in fake fullscreen lifts them too, told by window.update_rules, which fires all the time", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        sibling(d7, "0xc1")
        local a = window("0xa1", d7)
        local loaded = margin_rules(sim)
        for _ = 1, 5 do sim.emit("window.update_rules", a) end
        T.eq(margin_rules(sim), loaded, "a window in no state: nothing written, however many events")
        a.fullscreen_client = 2
        sim.emit("window.update_rules", a)
        T.eq(struts(sim)[7], PLAIN, "internal 0, client 2: what the fake fullscreen bind sets")
        for _ = 1, 5 do sim.emit("window.update_rules", a) end
        T.eq(margin_rules(sim), loaded + 1, "five more events of the same state: nothing written")
        a.fullscreen_client = 0
        sim.emit("window.update_rules", a)
        T.eq(struts(sim)[7], sides(49))
        T.eq(margin_rules(sim), loaded + 2)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: real fullscreen, a client that is only maximized, a floating or an unmapped window lift nothing", function()
        local sim = new('return { mode = "scrolling" }')
        fit_options(sim, 0) -- the measure alone: the active column (the third, 1995 to 3505) is cut, and would be predicted
        local d7 = desk(7)
        sibling(d7, "0xc1")
        sibling(d7, "0xc2")
        local loaded = margin_rules(sim)
        for _, state in ipairs({
            { fullscreen = 2, fullscreen_client = 2 }, -- real fullscreen: the window covers the monitor whatever the margins
            { fullscreen = 2, fullscreen_client = 0 },
            { fullscreen = 0, fullscreen_client = 1 }, -- the client alone says maximized: no layout change
            { fullscreen = 0, fullscreen_client = 3 },
            { fullscreen = 1, floating = true },       -- a floating window is not in a column
            { fullscreen = 1, mapped = false },
            { fullscreen = nil, fullscreen_client = nil },
        }) do
            local a = window("0xa1", d7, state)
            if state.fullscreen == nil then a.fullscreen, a.fullscreen_client = nil, nil end
            sim.emit("window.active", a)
            sim.emit("window.fullscreen", a)
            sim.emit("window.update_rules", a)
        end
        T.eq(margin_rules(sim), loaded)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: the peek is back when another window becomes the active one of the desk; a floating window changes nothing", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        local a = window("0xa1", d7, { fullscreen = 1 })
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], PLAIN, "the maximized window is the active one")
        local b = window("0xb1", d7)
        sim.emit("window.active", b)
        T.eq(struts(sim)[7], sides(49), "a window that fills nothing is the active one: the peek")
        d7.last_window = a
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], PLAIN, "back to the maximized one")
        local n = margin_rules(sim)
        local dialog = window("0xd1", d7, { floating = true })
        sim.emit("window.active", dialog)
        T.eq(margin_rules(sim), n, "a dialog takes the focus: the desk keeps the margins of the window it lays out")
        sim.emit("window.update_rules", dialog)
        T.eq(margin_rules(sim), n)
        d7.last_window = b
        sim.emit("window.update_rules", a)
        T.eq(margin_rules(sim), n, "a window that is not the active one of its desk has no say, whatever its state")
        sim.emit("window.update_rules", b)
        T.eq(margin_rules(sim), n + 1, "the active one is told: it fills nothing, the peek")
        T.eq(struts(sim)[7], sides(49))
        sim.emit("window.active", nil)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: the peek is back when the active window of a lifted desk closes", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        local other = window("0xb1", d7)
        sibling(d7, "0xb2")
        local a = window("0xa1", d7, { fullscreen = 1 })
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], PLAIN)
        sim.emit("window.close", other)
        T.eq(struts(sim)[7], PLAIN, "another window of the desk closes: the active one still fills it")
        sim.emit("window.close", a)
        T.eq(struts(sim)[7], sides(49), "the window that filled the desk closes")
        -- no window left to take the focus: the closed window is the one the last window.active tells of
        a.fullscreen = 1
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], PLAIN)
        a.mapped = false
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], sides(49), "an unmapped window fills nothing")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: no other desk, no other mode and no peek are touched: no rule, and no handler of the margins", function()
        for _, source in ipairs({ 'return { mode = "tiling" }', 'return { mode = "floating" }', 'return { mode = "scrolling", scrolling_peek = 0 }',
            'return { mode = "tiling", scrolling_peek = 0, workspaces = { ["5"] = "scrolling" } }', 'return { mode = "scrolling", workspaces = { ["5"] = "tiling" } }' }) do
            local sim = new(source)
            T.eq(sim.errors(), {}, source)
            local d5 = desk(5)
            local a = window("0xa1", d5, { fullscreen = 1, fullscreen_client = 2 })
            local loaded = margin_rules(sim)
            for _, event in ipairs({ "window.active", "window.fullscreen", "window.update_rules", "window.close", "window.move_to_workspace", "config.reloaded" }) do
                sim.emit(event, a, d5)
            end
            T.eq(margin_rules(sim), loaded, source .. ": desk 5 is not a scrolling one with a peek")
            T.eq(struts(sim)[5], nil, source)
            T.eq(sim.runtime_errors(), {}, source)
        end
        for _, source in ipairs({ false, 'return { mode = "tiling" }', 'return { mode = "floating" }', 'return { mode = "scrolling", scrolling_peek = 0 }' }) do
            local sim = new(source or nil)
            T.eq(sim.events()["window.update_rules"], nil, tostring(source) .. ": nothing listens to the state of the windows")
            T.eq(sim.events()["window.fullscreen"], nil, tostring(source))
        end
        T.ok(new('return { mode = "scrolling" }').events()["window.update_rules"], "a peek of 44: the state of the windows is followed")
        -- under a per-workspace Scrolling only that desk gives way, the other desks of the mode do not
        local sim = new('return { mode = "tiling", workspaces = { ["5"] = "scrolling" } }')
        local d5, d6 = desk(5), desk(6)
        local a6 = window("0xa6", d6, { fullscreen = 1 })
        local a5 = window("0xa5", d5, { fullscreen = 1 })
        sim.emit("window.fullscreen", a6)
        T.eq(struts(sim)[6], nil, "a tiling desk: no margin rule, none added")
        sim.emit("window.fullscreen", a5)
        T.eq(struts(sim)[5], PLAIN)
        T.eq(count(struts(sim)), 1)
        T.eq(#ws_rules(sim), 1, "the layout rule of the desk is not touched")
        T.eq(ws_rules(sim)[1].spec, { workspace = "5", layout = "scrolling" })
    end)

    T.test("modes: the desks are read again on config.reloaded and when a window moves: a window already filling its desk lifts it", function()
        local d7, d8 = desk(7), desk(8)
        local sim = new('return { mode = "scrolling" }', { workspaces = { d7, d8 } })
        sibling(d7, "0xc7")
        local a = window("0xa1", d7, { fullscreen = 1 })
        sibling(d8, "0xc8")
        window("0xb1", d8)
        T.eq(struts(sim)[7], sides(49), "a load starts from the peek everywhere")
        sim.emit("config.reloaded")
        T.eq(struts(sim)[7], PLAIN, "the maximized window was there before the reload")
        T.eq(struts(sim)[8], sides(49))
        local n = margin_rules(sim)
        sim.emit("config.reloaded")
        T.eq(margin_rules(sim), n, "again: nothing changes")
        a.fullscreen = 0
        sim.emit("window.move_to_workspace", a, d8)
        T.eq(struts(sim)[7], sides(49), "a window moved: every desk is read again")
        a.fullscreen_client = 2
        sim.emit("window.move_to_workspace", a, d8)
        T.eq(struts(sim)[7], PLAIN)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: the lifted margins are the user's gaps_out, the peek's are made of them; a rule says the margins and nothing else", function()
        local sim = T.sim({ files = {
            [FILE] = 'return { mode = "scrolling", scrolling_peek = 40 }',
            [T.CONFIG .. "/custom.lua"] = 'hl.config({ general = { gaps_out = { top = 10, right = 12, bottom = 14, left = 16 }, gaps_in = 6, border_size = 2 } })',
        } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        listed = {}
        sim.G.hl.get_windows = function() return listed end
        local d2 = desk(2)
        sibling(d2, "0xc2")
        local a = window("0xa1", d2, { fullscreen = 1 })
        sim.emit("window.fullscreen", a)
        T.eq(struts(sim)[2], { top = 10, right = 12, bottom = 14, left = 16 }, "the gaps_out of custom.lua on the four sides")
        a.fullscreen = 0
        sim.emit("window.fullscreen", a)
        T.eq(struts(sim)[2], { top = 10, right = 48, bottom = 14, left = 48 }, "the peek of the load again")
        T.eq(modes.plain_struts({ top = 1, right = 2, bottom = 3, left = 4, inner_x = 8, inner_y = 8 }), { top = 1, right = 2, bottom = 3, left = 4 })
        T.eq(sim.runtime_errors(), {})
    end)

    -- A lone window has no neighbor to show: a desk with at most one mapped, non floating window has the plain margins,
    -- with no box to read. A second window whose column overflows (window() gives it one of 1500 px) brings the peek back.
    T.test("modes: a lone window takes the plain margins, the peek is back with a second window, and again plain when one closes", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        local a = window("0xa1", d7)
        local loaded = margin_rules(sim)
        sim.emit("window.open", a)
        T.eq(struts(sim)[7], PLAIN, "one window on the desk: no neighbor")
        T.eq(struts(sim)[8], sides(49), "another desk keeps its peek")
        for _, event in ipairs({ "window.open", "window.active", "window.update_rules", "window.fullscreen" }) do sim.emit(event, a) end
        T.eq(margin_rules(sim), loaded + 1, "the same state again, whatever the event: nothing written")
        local b = window("0xb1", d7)
        sim.emit("window.open", b)
        T.eq(struts(sim)[7], sides(49), "a second window: the peek is back")
        T.eq(margin_rules(sim), loaded + 2)
        sim.emit("window.close", b) -- still listed while it closes: it does not count
        T.eq(struts(sim)[7], PLAIN, "one of the two closes: plain again")
        T.eq(margin_rules(sim), loaded + 3)
        table.remove(listed, 2) -- b is gone
        d7.last_window = a
        sim.emit("window.close", a)
        T.eq(margin_rules(sim), loaded + 3, "the last window closes: the desk stays plain, so its next window opens wide")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: a floating window does not count: a dialog beside a lone window leaves the margins plain", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        local a = window("0xa1", d7)
        sim.emit("window.open", a)
        local n = margin_rules(sim)
        local dialog = window("0xd1", d7, { floating = true })
        for _, event in ipairs({ "window.open", "window.active", "window.update_rules" }) do sim.emit(event, dialog) end
        d7.last_window = a
        sim.emit("window.active", a)
        T.eq(margin_rules(sim), n, "the dialog opens and the focus comes back: nothing written")
        T.eq(struts(sim)[7], PLAIN)
        d7.last_window = dialog
        sim.emit("window.close", dialog)
        T.eq(margin_rules(sim), n)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: a window moved to another desk, or a reload, counts the windows of every desk again", function()
        local d7, d8 = desk(7), desk(8)
        local sim = new('return { mode = "scrolling" }', { workspaces = { d7, d8 } })
        window("0xa1", d7)
        local b = window("0xb1", d7)
        sim.emit("config.reloaded")
        T.eq(struts(sim)[7], sides(49), "two windows on desk 7: the peek")
        T.eq(struts(sim)[8], PLAIN, "no window on desk 8: plain")
        b.workspace, d8.last_window, d7.last_window = d8, b, listed[1]
        sim.emit("window.move_to_workspace", b, d8)
        T.eq(struts(sim)[7], PLAIN, "desk 7 is left with one window")
        T.eq(struts(sim)[8], PLAIN, "desk 8 has one")
        T.eq(sim.runtime_errors(), {})
    end)

    -- The peek shows only when the columns overflow the work area (lib/modes.lua header). The boxes come from lay():
    -- the geometry of the margins in force (the load's peek, or the plain ones once lifted), with the sizes in
    -- pixels worked out by hand in the comments: work area 2250 with the peek, 2338 plain, edges of 10 per column.
    T.test("modes: columns that fit the work area keep the margins plain: one column, two halves, three thirds", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        local a, b, c = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7)
        lay({ { 1 / 3, a }, { 1 / 3, b }, { 1 / 3, c } }, false) -- the load's peek: 3 x 750 of 2250
        sim.emit("window.active", c)
        T.eq(struts(sim)[7], PLAIN, "three thirds: (740 + 10) x 3 / 2250 = 1")
        local n = margin_rules(sim)
        lay({ { 1 / 3, a }, { 1 / 3, b }, { 1 / 3, c } }, true) -- laid out again with the plain margins: 3 x 779 of 2338
        sim.emit("window.active", c)
        T.eq(margin_rules(sim), n, "the same fractions in the plain margins: the same verdict, nothing written")
        table.remove(listed, 3)
        lay({ { 0.5, a }, { 0.5, b } }, true) -- 2 x 1169 of 2338
        sim.emit("window.active", b)
        T.eq(margin_rules(sim), n, "two halves: (1159 + 10) x 2 / 2338 = 1")
        table.remove(listed, 2)
        lay({ { 1, a } }, true)
        sim.emit("window.active", a)
        T.eq(margin_rules(sim), n, "one column of the full width")
        T.eq(struts(sim)[7], PLAIN)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: three columns of half the work area overflow it: the peek is there", function()
        local sim = new('return { mode = "scrolling" }')
        fit_options(sim, 0) -- the measure alone: c, opened last, is cut on the right and would be predicted
        local d7 = desk(7)
        local a = window("0xa1", d7)
        sim.emit("window.open", a)
        T.eq(struts(sim)[7], PLAIN, "a lone window")
        local n = margin_rules(sim)
        local b, c = window("0xb1", d7), window("0xc1", d7)
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, true) -- 3 x 1169 of 2338: 1.5
        sim.emit("window.open", c)
        -- a starts at 54, after the left edge (44) of the usable area; c ends at 3551, past its right edge (2392)
        T.eq(struts(sim)[7], RIGHT, "a third column is out of the screen, on the right: the view is at the left edge of the strip")
        T.eq(margin_rules(sim), n + 1)
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, "right") -- the layout again with that margin: 3 x 1147 of 2294, 1.5
        sim.emit("window.active", c)
        T.eq(margin_rules(sim), n + 1, "the same verdict with the peek: nothing written")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: windows stacked in one column count once, with the widest of them", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        local a = window("0xa1", d7)
        sim.emit("window.open", a)
        local n = margin_rules(sim)
        local b, c = window("0xb1", d7), window("0xc1", d7)
        lay({ { 0.5, a, b }, { 0.5, c } }, true) -- a and b share an x: two columns of 1169, 2338 of 2338
        sim.emit("window.active", c)
        T.eq(margin_rules(sim), n, "three windows, two columns of half: no peek")
        lay({ { 0.667, a, b }, { 0.5, c } }, true) -- 1559 (a window of 1549) and 1169 (1159)
        a.size = { x = 400, y = 1000 }              -- the narrow one comes first: the column is as wide as b
        sim.emit("window.active", c)
        T.eq(struts(sim)[7], RIGHT, "(1549 + 10) + (1159 + 10) = 2728 of 2338, 1.167: the second column ends at 2772, past 2392")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: a column of 0.667 and one of 0.5 overflow, with the peek or without: the verdict does not flap", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        local a = window("0xa1", d7)
        sim.emit("window.open", a)
        local b = window("0xb1", d7)
        lay({ { 0.667, a }, { 0.5, b } }, true) -- 1559 and 1169 of 2338: 2728 / 2338
        sim.emit("window.open", b)
        T.eq(struts(sim)[7], RIGHT, "1.167: the peek, on the right (the second column ends at 2772)")
        local n = margin_rules(sim)
        lay({ { 0.667, a }, { 0.5, b } }, "right") -- 1530 and 1147 of 2294: 2677 / 2294
        sim.emit("window.active", b)
        T.eq(margin_rules(sim), n, "1.167 again with the peek: nothing written")
        -- three halves are 1.5 in all states, and two halves are 1 in all: the peek and the plain margins alternate
        -- only when the windows change, never by themselves
        local c = window("0xc1", d7)
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, "right")
        sim.emit("window.active", a) -- a, whole in the work area (49 to 1196): measured; c would be cut and predicted
        T.eq(margin_rules(sim), n, "three halves: still the peek on the right")
        a.fullscreen = 1
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], PLAIN, "the active window fills the desk: plain whatever the columns")
        a.fullscreen = 0
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, true)
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], RIGHT, "it leaves the state: 3 x 1169 of 2338, the peek is back, on the right")
        n = margin_rules(sim)
        table.remove(listed, 3)
        lay({ { 0.5, a }, { 0.5, b } }, "right") -- 2 x 1147 of 2294: 1
        sim.emit("window.close", c)
        T.eq(struts(sim)[7], PLAIN, "the third closes: two halves fit")
        T.eq(margin_rules(sim), n + 1)
        lay({ { 0.5, a }, { 0.5, b } }, true) -- 2 x 1169 of 2338: 1
        sim.emit("window.active", a)
        T.eq(margin_rules(sim), n + 1, "laid out again without the peek: the same verdict, nothing written")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: a box or a monitor that cannot be read changes nothing, whichever the state", function()
        local sim = new('return { mode = "scrolling" }')
        fit_options(sim, 0) -- the measure alone: b (2995 to 4505) is cut and would be predicted once it reads
        local d7 = desk(7)
        local a = window("0xa1", d7)
        sim.emit("window.open", a)
        local n = margin_rules(sim)
        local b = window("0xb1", d7, { at = { x = 3000, y = 5 }, size = { x = 0, y = 0 } }) -- not laid out yet
        sim.emit("window.open", b)
        T.eq(margin_rules(sim), n, "a size of 0: nothing written, the desk stays plain")
        b.size = nil
        sim.emit("window.active", b)
        T.eq(margin_rules(sim), n, "no size")
        b.size, b.at = { x = 1500, y = 1000 }, nil
        sim.emit("window.active", b)
        T.eq(margin_rules(sim), n, "no position")
        b.at, a.monitor, b.monitor = { x = 3000, y = 5 }, false, false
        sim.emit("window.active", b)
        T.eq(margin_rules(sim), n, "no monitor")
        a.monitor, b.monitor = MONITOR, MONITOR
        sim.emit("window.active", b)
        T.eq(struts(sim)[7], sides(49), "everything reads: two columns of 1500 overflow, the peek")
        n = margin_rules(sim)
        b.size = nil
        sim.emit("window.active", b)
        T.eq(margin_rules(sim), n, "and a box that stops reading does not lift the margins")
        T.eq(struts(sim)[7], sides(49))
        T.eq(sim.runtime_errors(), {})
    end)

    -- The peek per side. The usable area of the test monitor is x = 44 to 2392: a column whose window starts before 43
    -- has a neighbor on the left, one whose window ends after 2393 has one on the right. lay() puts the strip: the
    -- margins in force (its state) and `shift`, the move of the strip along x.
    T.test("modes: three columns of half: the view on the first two has the peek on the right only, on the last two on the left only", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        local a, b, c = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7)
        local loaded = margin_rules(sim)
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, "none") -- 3 x 1169 of 2338 from 49: a at 54, c ends at 3551
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], RIGHT, "the edge of the strip on the left: nothing there, a column out of the screen on the right")
        T.eq(margin_rules(sim), loaded + 1)
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, "right") -- the layout with that margin: 3 x 1147 of 2294 from 49
        sim.emit("window.active", a)
        T.eq(margin_rules(sim), loaded + 1, "the same verdict from the pixels of the new margins: nothing written")
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, "right", -1147) -- the view on b and c: a at -1093, c ends at 2338
        sim.emit("window.active", c)
        T.eq(struts(sim)[7], LEFT, "the edge of the strip on the right: a column hidden on the left only")
        T.eq(margin_rules(sim), loaded + 2)
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, "left", -1147) -- the layout with that margin: from 93 - 1147, c ends at 2382
        sim.emit("window.active", c)
        T.eq(margin_rules(sim), loaded + 2, "the same verdict from the pixels of the new margins: nothing written")
        T.eq(struts(sim)[8], sides(49), "another desk keeps its load")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: five columns of half: both sides in the middle of the strip, and the margin of a side goes at its edge", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        local a, b, c, d, e = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7), window("0xd1", d7), window("0xe1", d7)
        local five = { { 0.5, a }, { 0.5, b }, { 0.5, c }, { 0.5, d }, { 0.5, e } }
        local loaded = margin_rules(sim)
        lay(five, "none") -- the view on a and b: d is out of the screen on the right
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], RIGHT)
        lay(five, "right", -1147) -- the view on b and c: a at -1093 (box -1098), d from 2348 (box 2343)
        sim.emit("window.active", c)
        T.eq(struts(sim)[7], sides(49), "in the middle: a neighbor on each side")
        T.eq(margin_rules(sim), loaded + 2)
        lay(five, "both") -- back at the left edge, with the margins of both sides: 5 x 1125 from 93
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], RIGHT, "the margin of the left side is gone")
        T.eq(margin_rules(sim), loaded + 3)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: the sides of a view are the same from the pixels of the state without margin and from those with them", function()
        for _, case in ipairs({ { "first two", 0, RIGHT }, { "last two", 1, LEFT } }) do
            for _, state in ipairs({ "none", "both" }) do
                local sim = new('return { mode = "scrolling" }')
                local d7 = desk(7)
                local a, b, c = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7)
                local half = state == "none" and 1169 or 1125 -- half of 2338 and of 2250
                lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, state, -half * case[2])
                sim.emit("window.active", case[2] == 0 and a or c)
                T.eq(struts(sim)[7], case[3], case[1] .. ", pixels of " .. state)
                T.eq(sim.runtime_errors(), {})
            end
        end
    end)

    T.test("modes: side_struts is the peek on the sides asked for and the ordinary margin on the others", function()
        local gaps, column = { top = 1, right = 2, bottom = 3, left = 4 }, { left = 7, right = 9 }
        T.eq(modes.side_struts(30, gaps, column, true, true), { top = 1, right = 37, bottom = 3, left = 39 }, "both: M.struts")
        T.eq(modes.side_struts(30, gaps, column, true, false), { top = 1, right = 2, bottom = 3, left = 39 }, "left only")
        T.eq(modes.side_struts(30, gaps, column, false, true), { top = 1, right = 37, bottom = 3, left = 4 }, "right only")
        T.eq(modes.side_struts(30, gaps, column, false, false), { top = 1, right = 2, bottom = 3, left = 4 }, "none: the plain margins")
        T.eq(modes.side_struts(30, gaps, column, true, true), modes.struts(30, gaps, column))
        T.eq(modes.side_struts(30, gaps, column, false, false), modes.plain_struts(gaps))
    end)

    -- The guard: a margin moves the windows and fires the events again; while the order of a desk (its active window,
    -- its columns by x and their fractions to a twentieth) is the same, its state is written twice at most.
    T.test("modes: for one order of the desk a third change of state is not written; another order starts again", function()
        local sim = new('return { mode = "scrolling" }')
        fit_options(sim, 0) -- the measure alone: a at the right pixels is cut with nothing showing, and would be predicted
        local d7 = desk(7)
        local a, b, c = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7)
        local trio = { { 0.5, a }, { 0.5, b }, { 0.5, c } }
        local loaded = margin_rules(sim)
        lay(trio, "both") -- the load's margins: the view on a and b
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], RIGHT, "first change")
        lay(trio, "right", -1147) -- the same order, the pixels of a view on b and c
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], LEFT, "second change")
        T.eq(margin_rules(sim), loaded + 2)
        lay(trio, "left") -- the same order again, and the verdict is the right: a third change
        sim.emit("window.active", a)
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], LEFT, "third change: not written")
        T.eq(margin_rules(sim), loaded + 2)
        sim.emit("window.active", b) -- another active window: another order
        T.eq(struts(sim)[7], RIGHT, "written again")
        T.eq(margin_rules(sim), loaded + 3)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: a window that fills the desk, and columns that fit the work area, lift the peek on both sides", function()
        local sim = new('return { mode = "scrolling" }')
        local d7 = desk(7)
        local a, b, c = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7)
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, "none")
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], RIGHT)
        a.fullscreen = 1
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], PLAIN, "the active window fills the desk")
        a.fullscreen = 0
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], RIGHT, "it leaves the state: the side with a neighbor again")
        table.remove(listed, 3)
        lay({ { 0.5, a }, { 0.5, b } }, "right", -200) -- 2 x 1147 of 2294, 1: fits, whichever the pixels
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], PLAIN, "two halves fit: no margin on either side")
        T.eq(sim.runtime_errors(), {})
    end)

    -- A focus event (a click) comes before Hyprland scrolls the strip, so the boxes it finds are the ones from before:
    -- when the active column is cut with little of it showing, the sides are predicted (forecast in lib/modes.lua,
    -- fit_options above says how the sim answers the options).
    T.test("modes: a click on the first column, cut on the left, gets the peek of where it will stand (fit method 1 only)", function()
        for _, case in ipairs({
            { method = 1, visible = 0.4, want = RIGHT, what = "fit: the first column will stand at the left edge: a neighbor on the right only" },
            { method = 0, visible = 0.4, want = LEFT, what = "another fit method: measured, the column is still cut" },
            { method = nil, visible = 0.4, want = RIGHT, what = "the method does not read: Hyprland's default, 1, predicted" },
            { method = 1, visible = nil, want = RIGHT, what = "the threshold does not read: Hyprland's default, 0.4, predicted" },
        }) do
            local sim = new('return { mode = "scrolling" }')
            fit_options(sim, case.method, case.visible)
            local d7 = desk(7)
            local a, b, c = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7)
            local trio = { { 0.5, a }, { 0.5, b }, { 0.5, c } }
            local loaded = margin_rules(sim)
            lay(trio, "both", -1125) -- the view on b and c: c's box is whole in the work area, so it is measured
            sim.emit("window.active", c)
            T.eq(struts(sim)[7], LEFT, "the view on the last two")
            -- the click on a, the pixels from before the scroll: its box -1054 to 93, the work area 93 to 2387, nothing of
            -- it shows (0 < 0.4); a will stand against the left edge: no column before it, 3 x 1147 of 2294 from it on
            lay(trio, "left", -1147)
            sim.emit("window.active", a)
            T.eq(struts(sim)[7], case.want, case.what)
            T.eq(margin_rules(sim), loaded + (case.want == RIGHT and 2 or 1), case.what)
            T.eq(sim.runtime_errors(), {})
        end
    end)

    T.test("modes: with no option set in the sim, the click is predicted with Hyprland's defaults: fit method 1 and 0.4", function()
        T.eq(modes.FOCUS_FIT_DEFAULT, 1)
        T.eq(modes.FOLLOW_MIN_VISIBLE_DEFAULT, 0.4)
        local sim = new('return { mode = "scrolling" }')
        T.eq(sim.G.hl.get_config("scrolling:focus_fit_method"), nil, "nothing reads: no fit_options here")
        T.eq(sim.G.hl.get_config("scrolling:follow_min_visible"), nil)
        local d7 = desk(7)
        local a, b, c = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7)
        local trio = { { 0.5, a }, { 0.5, b }, { 0.5, c } }
        local loaded = margin_rules(sim)
        lay(trio, "both", -1125) -- the view on b and c
        sim.emit("window.active", c)
        T.eq(struts(sim)[7], LEFT)
        lay(trio, "left", -1147) -- the click on a: its box -1054 to 93 in the work area 93 to 2387, nothing of it shows
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], RIGHT, "predicted, the measure would say left")
        T.eq(margin_rules(sim), loaded + 2)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: window.update_rules, fired by the rule of a prediction, predicts too and does not undo it before the scroll", function()
        local sim = new('return { mode = "scrolling" }')
        fit_options(sim, 1, 0.4)
        local d7 = desk(7)
        local a, b, c = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7)
        local trio = { { 0.5, a }, { 0.5, b }, { 0.5, c } }
        local loaded = margin_rules(sim)
        lay(trio, "both", -1125) -- the view on b and c
        sim.emit("window.active", c)
        T.eq(struts(sim)[7], LEFT)
        lay(trio, "left", -1147) -- the click on a: the pixels from before the scroll
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], RIGHT, "predicted")
        d7.last_window = a -- a is the desk's active window now
        sim.emit("window.update_rules", a) -- the refresh of that rule, the boxes still the old ones: measured, it would say left
        T.eq(struts(sim)[7], RIGHT, "predicted again, the same verdict")
        T.eq(margin_rules(sim), loaded + 2, "nothing written")
        lay(trio, "right") -- the strip has scrolled: a against the left edge, its box 49 to 1196, whole in the work area
        sim.emit("window.update_rules", a)
        T.eq(struts(sim)[7], RIGHT, "measured: c ends at 3485, past 2393, and a starts at 54")
        T.eq(margin_rules(sim), loaded + 2, "nothing written")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: the same scene reached by our own dispatch is measured, the strip having been scrolled by then", function()
        local r = rig('return { mode = "scrolling" }')
        fit_options(r.sim, 1, 0.4)
        local d1 = desk(1)
        local a, b, c = window("0xa1", d1), window("0xb1", d1), window("0xc1", d1)
        local trio = { { 0.5, a }, { 0.5, b }, { 0.5, c } }
        local loaded = margin_rules(r.sim)
        lay(trio, "both", -1125)
        r.sim.emit("window.active", c)
        T.eq(struts(r.sim)[1], LEFT)
        lay(trio, "left", -1147) -- a is still cut on the left in what is read
        r.win = a
        T.eq(r.press("SUPER + mouse_down"), { "layout{focus l}" })
        T.eq(struts(r.sim)[1], LEFT, "measured: a at -1049 starts before the usable area, c ends at 2382")
        T.eq(margin_rules(r.sim), loaded + 1, "nothing written")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("modes: a click on the last column, cut on the right, gets the peek on the left only", function()
        local sim = new('return { mode = "scrolling" }')
        fit_options(sim, 1, 0.4)
        local d7 = desk(7)
        local a, b, c = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7)
        local trio = { { 0.5, a }, { 0.5, b }, { 0.5, c } }
        local loaded = margin_rules(sim)
        lay(trio, "both") -- the view on a and b: whole, measured
        sim.emit("window.active", a)
        T.eq(struts(sim)[7], RIGHT)
        -- the click on c, the pixels from before the scroll: its box 2343 to 3490, the work area 49 to 2343, nothing of
        -- it shows; c will stand against the right edge: no column after it, 3 x 1147 of 2294 up to it
        lay(trio, "right")
        sim.emit("window.active", c)
        T.eq(struts(sim)[7], LEFT, "the measure would say right")
        T.eq(margin_rules(sim), loaded + 2)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: a cut column that still shows more than follow_min_visible does not scroll: measured", function()
        for _, case in ipairs({
            { visible = 0.4, want = sides(49), writes = 2, what = "0.651 of a shows: measured, a neighbor on both sides" },
            { visible = 0.7, want = RIGHT, writes = 1, what = "0.651 is under 0.7: predicted, a will stand at the left edge" },
        }) do
            local sim = new('return { mode = "scrolling" }')
            fit_options(sim, 1, case.visible)
            local d7 = desk(7)
            local a, b, c = window("0xa1", d7), window("0xb1", d7), window("0xc1", d7)
            local trio = { { 0.5, a }, { 0.5, b }, { 0.5, c } }
            local loaded = margin_rules(sim)
            lay(trio, "both")
            sim.emit("window.active", a)
            T.eq(struts(sim)[7], RIGHT)
            -- a's box -351 to 796, the work area 49 to 2343: (796 - 49) / 1147 = 0.651 of it shows. Measured: a at -346
            -- starts before 43, c at 1948 ends at 3085, past 2393
            lay(trio, "right", -400)
            sim.emit("window.active", a)
            T.eq(struts(sim)[7], case.want, case.what)
            T.eq(margin_rules(sim), loaded + case.writes, case.what)
            T.eq(sim.runtime_errors(), {})
        end
    end)

    -- Every scrolling bind: what a press dispatches on a scrolling workspace (1), on a tiling one (2)
    -- and with no window. EVENT is what the catalog's layout binds send after a layout change.
    local EVENT = "event{hyprnux-layout}"
    local function scrolling_rig()
        local r = rig('return { mode = "scrolling", workspaces = { ["2"] = "tiling" } }')
        r.win.floating = false
        r.win.workspace = { id = 1, special = false }
        function r.on(id) r.win.workspace = { id = id, special = false } end
        return r
    end

    T.test("modes: the wheel moves the focus between columns on a scrolling workspace, the workspace elsewhere", function()
        local r = scrolling_rig()
        T.eq(r.press("SUPER + mouse_down"), { "layout{focus l}" }, "wheel down: left column, no layout event")
        T.eq(r.press("SUPER + mouse_up"), { "layout{focus r}" })
        r.on(2)
        T.eq(r.press("SUPER + mouse_down"), { 'focus{{workspace="-1"}}' }, "tiling workspace: the previous workspace as before")
        T.eq(r.press("SUPER + mouse_up"), { 'focus{{workspace="+1"}}' })
        r.win.workspace = { id = -98, special = true }
        T.eq(r.press("SUPER + mouse_up"), { 'focus{{workspace="+1"}}' }, "special workspace: plain")
        r.win = nil
        T.eq(r.press("SUPER + mouse_down"), { 'focus{{workspace="-1"}}' }, "no window and no known workspace: plain")
        r.ws = { id = 2, special = false }
        T.eq(r.press("SUPER + mouse_down"), { 'focus{{workspace="-1"}}' }, "an empty tiling workspace: the workspace changes")
        r.ws = { id = 1, special = false }
        T.eq(r.press("SUPER + mouse_down"), { "layout{focus l}" }, "an empty scrolling workspace keeps the column keys")
        -- the other wheel binds are not touched
        r.win = { address = "0xabc", floating = false, workspace = { id = 1, special = false } }
        T.eq(r.press("CTRL + SUPER + mouse_up"), { 'focus{{workspace="r+1"}}' }, "CTRL + SUPER + wheel keeps the workspace")
        T.eq(r.press("SUPER + SHIFT + mouse_down"), { 'window.move{{workspace="r-1"}}' })
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("modes: desktops go vertical on a scrolling workspace: CTRL + SUPER + up and down change workspace, left and right the column", function()
        local r = scrolling_rig()
        T.eq(r.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-1"}}' }, "scrolling: the previous workspace")
        T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' }, "scrolling: the next workspace")
        T.eq(r.press("CTRL + SUPER + Left"), { "layout{focus l}" }, "scrolling: the column on the left, not a dead key")
        T.eq(r.press("CTRL + SUPER + Right"), { "layout{focus r}" })
        -- the other combos of those actions are the same everywhere
        T.eq(r.press("SUPER + Page_Up"), { 'focus{{workspace="r-1"}}' }, "SUPER + Page up: the previous workspace")
        T.eq(r.press("SUPER + Page_Down"), { 'focus{{workspace="r+1"}}' })
        T.eq(r.press("CTRL + SUPER + Page_Up"), { 'focus{{workspace="r-1"}}' })
        T.eq(r.press("CTRL + SUPER + mouse_down"), { 'focus{{workspace="r-1"}}' }, "CTRL + SUPER + wheel changes workspace")
        T.eq(r.press("CTRL + SUPER + mouse_up"), { 'focus{{workspace="r+1"}}' })
        -- a tiling workspace of the same desktop: the axis is the desktop's (vertical under a general Scrolling mode), so
        -- the same keys, the window on the side instead of the column
        r.on(2)
        T.eq(r.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-1"}}' }, "tiling desk, vertical axis: the previous workspace")
        T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' })
        T.eq(r.press("CTRL + SUPER + Left"), { 'focus{{direction="l"}}' }, "tiling desk: the window on the left")
        T.eq(r.press("CTRL + SUPER + Right"), { 'focus{{direction="r"}}' })
        -- an empty scrolling workspace (no focused window) keeps the vertical keys
        r.win, r.ws = nil, { id = 1, special = false }
        T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' })
        T.eq(r.press("CTRL + SUPER + Left"), { "layout{focus l}" })
        r.ws = { id = 2, special = false }
        T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' }, "an empty tiling workspace: the next one")
        T.eq(r.press("CTRL + SUPER + Right"), { 'focus{{direction="r"}}' })
        T.eq(r.sim.runtime_errors(), {})
        -- without any scrolling workspace the keys are the catalog's
        local t = rig('return { mode = "tiling" }')
        t.win.floating, t.win.workspace = false, { id = 1, special = false }
        T.eq(t.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-5"}}' })
        T.eq(t.press("CTRL + SUPER + Left"), { 'focus{{workspace="r-1"}}' })
    end)

    -- The axis of the desks: vertical under a general Scrolling mode or with `desks_vertical = true` in
    -- hyprnux/settings.lua (only the boolean true), else horizontal. M.vertical on a fake api (the data files by name).
    local function axis(window_modes, settings)
        local data = { ["hyprnux/window-modes"] = window_modes, ["hyprnux/settings"] = settings }
        return modes.vertical({ data = function(name) return data[name] end })
    end

    T.test("modes: the axis is vertical under a general Scrolling mode or with desks_vertical = true, else horizontal", function()
        -- the four combinations of the general mode and the setting
        T.eq(axis({ mode = "tiling" }, { desks_vertical = false }), false, "tiling, setting off")
        T.eq(axis({ mode = "tiling" }, { desks_vertical = true }), true, "tiling, setting on")
        T.eq(axis({ mode = "scrolling" }, { desks_vertical = false }), true, "scrolling, setting off")
        T.eq(axis({ mode = "scrolling" }, { desks_vertical = true }), true, "scrolling, setting on")
        -- the setting absent, the file absent, any other general mode
        T.eq(axis({ mode = "tiling" }, {}), false)
        T.eq(axis({ mode = "scrolling" }, nil), true)
        T.eq(axis(nil, nil), false, "no file at all")
        T.eq(axis(nil, { desks_vertical = true }), true, "the setting alone, without the window-modes file")
        T.eq(axis({ mode = "floating" }, nil), false)
        T.eq(axis({ mode = "floating" }, { desks_vertical = true }), true)
        T.eq(axis({ mode = "tabbed" }, nil), false, "an unknown general mode counts as tiling")
        -- the axis is global: a workspace's own Scrolling does not make it vertical
        T.eq(axis({ mode = "tiling", workspaces = { ["5"] = "scrolling" } }, nil), false)
        T.eq(axis({ mode = "scrolling", workspaces = { ["5"] = "tiling" } }, nil), true)
        -- strict: only the boolean true counts
        for _, v in ipairs({ "true", "yes", 1, 0, {}, { true } }) do
            T.eq(axis({ mode = "tiling" }, { desks_vertical = v }), false, "desks_vertical = " .. (type(v) == "table" and "a table" or tostring(v)))
        end
        T.eq(axis({ mode = "tiling" }, "nope"), false, "a settings value that is not a table")
        T.eq(modes.vertical(nil), false)
        T.eq(modes.vertical({}), false, "an api without data")
        -- the setting alone (desks_setting): the general Scrolling mode does not count
        local function setting(window_modes, settings)
            local data = { ["hyprnux/window-modes"] = window_modes, ["hyprnux/settings"] = settings }
            return modes.desks_setting({ data = function(name) return data[name] end })
        end
        T.eq(setting({ mode = "scrolling" }, nil), false, "a general Scrolling mode alone is not the setting")
        T.eq(setting({ mode = "scrolling" }, { desks_vertical = false }), false)
        T.eq(setting({ mode = "tiling" }, { desks_vertical = true }), true)
        T.eq(setting(nil, { desks_vertical = true }), true)
        T.eq(setting(nil, { desks_vertical = "true" }), false)
        T.eq(modes.desks_setting(nil), false)
    end)

    T.test("modes: the instance reads the axis from the data files of the load", function()
        for _, c in ipairs({
            { 'return { mode = "tiling" }', nil, false },
            { 'return { mode = "tiling" }', "return { desks_vertical = false }", false },
            { 'return { mode = "tiling" }', "return { desks_vertical = true }", true },
            { 'return { mode = "scrolling" }', "return { desks_vertical = false }", true },
            { 'return { mode = "scrolling" }', "return { desks_vertical = true }", true },
            { nil, "return { desks_vertical = true }", true },
            { nil, 'return { desks_vertical = "true" }', false },
            { nil, nil, false },
        }) do
            local sim = new(c[1], { settings = c[2] })
            T.eq(sim.errors(), {}, tostring(c[1]) .. " / " .. tostring(c[2]) .. ": desks_vertical is a known key, nothing reported")
            T.eq(sim.G.hyprnux.lib.modes.vertical(), c[3], tostring(c[1]) .. " / " .. tostring(c[2]))
        end
    end)

    T.test("modes: the workspaces animation is slidevert on a vertical axis (mode or setting), slide otherwise, file or not", function()
        local VERTICAL = { leaf = "workspaces", enabled = true, speed = 7, spring = "springMove", style = "slidevert" }
        for _, c in ipairs({
            { 'return { mode = "tiling" }', "return { desks_vertical = true }", true },
            { 'return { mode = "scrolling" }', "return { desks_vertical = true }", true },
            { 'return { mode = "scrolling" }', "return { desks_vertical = false }", true },
            { 'return { mode = "scrolling" }', nil, true },
            { 'return { mode = "floating" }', "return { desks_vertical = true }", true },
            { 'return { workspaces = { ["5"] = "scrolling" } }', "return { desks_vertical = true }", true },
            { nil, "return { desks_vertical = true }", true },
            { 'return { mode = "tiling" }', "return { desks_vertical = false }", false },
            { 'return { mode = "tiling" }', nil, false },
            { 'return { mode = "tiling" }', 'return { desks_vertical = "true" }', false },
            { 'return { mode = "tiling", workspaces = { ["5"] = "scrolling" } }', nil, false },
            { nil, "return { desks_vertical = false }", false },
            { nil, nil, false },
        }) do
            local why = tostring(c[1]) .. " / " .. tostring(c[2])
            local sim = new(c[1], { settings = c[2] })
            T.eq(sim.errors(), {}, why)
            local list = ws_animations(sim)
            if c[3] then
                T.eq(#list, 2, why .. ": the defaults' slide, then slidevert")
                T.eq(list[1].style, "slide", why)
                T.eq(list[2], VERTICAL, why .. ": the same parameters, only the style differs")
            else
                T.eq(#list, 1, why)
                T.eq(list[1].style, "slide", why)
            end
        end
    end)

    T.test("modes: on a vertical axis from the setting, a desk that does not scroll follows it: up and down the workspace, left and right the focus", function()
        -- the setting alone: no window-modes file, no scrolling workspace anywhere
        local r = rig(nil, { settings = "return { desks_vertical = true }" })
        r.win.floating, r.win.workspace = false, { id = 1, special = false }
        T.eq(r.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-1"}}' }, "the previous workspace, not the jump of 5")
        T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' })
        T.eq(r.press("CTRL + SUPER + Left"), { 'focus{{direction="l"}}' }, "the plain focus on the left, not the previous workspace")
        T.eq(r.press("CTRL + SUPER + Right"), { 'focus{{direction="r"}}' })
        -- the other combos of those actions, and the plain arrows, are as the catalog says
        T.eq(r.press("SUPER + Page_Up"), { 'focus{{workspace="r-1"}}' })
        T.eq(r.press("SUPER + Page_Down"), { 'focus{{workspace="r+1"}}' })
        T.eq(r.press("CTRL + SUPER + Page_Up"), { 'focus{{workspace="r-1"}}' })
        T.eq(r.press("CTRL + SUPER + mouse_down"), { 'focus{{workspace="r-1"}}' })
        T.eq(r.press("CTRL + SUPER + mouse_up"), { 'focus{{workspace="r+1"}}' })
        T.eq(r.press("SUPER + mouse_down"), { 'focus{{workspace="-1"}}' }, "SUPER + wheel is not on the axis: no scrolling workspace, the catalog's")
        T.eq(r.press("SUPER + Left"), { 'focus{{direction="l"}}' })
        T.eq(r.press("SUPER + SHIFT + Left"), { 'window.move{{direction="l"}}', EVENT }, "the width and window-move keys are untouched")
        -- the same on a floating workspace (the mode of the workspace does not matter) and with nothing focused
        r.win.floating = true
        T.eq(r.press("CTRL + SUPER + Left"), { 'focus{{direction="l"}}' })
        r.win, r.ws = nil, { id = 3, special = false }
        T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' }, "an empty workspace")
        T.eq(r.press("CTRL + SUPER + Right"), { 'focus{{direction="r"}}' })
        r.ws = nil
        T.eq(r.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-1"}}' }, "no workspace known")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("modes: the CTRL + SUPER arrows follow the axis on every desk, whatever the mode of the desk", function()
        local ON = "return { desks_vertical = true }"
        -- a horizontal axis (general tiling, no setting), workspace 5 scrolling by itself: the catalog's keys on every desk, the
        -- scrolling one included; the wheel, which moves the columns of a scrolling desk, is not on the axis and keeps that
        local r = rig('return { workspaces = { ["5"] = "scrolling" } }')
        r.win.floating = false
        for _, id in ipairs({ 5, 1 }) do
            r.win.workspace = { id = id, special = false }
            T.eq(r.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-5"}}' }, "horizontal axis, desk " .. id .. ": the jump")
            T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+5"}}' })
            T.eq(r.press("CTRL + SUPER + Left"), { 'focus{{workspace="r-1"}}' }, "horizontal axis, desk " .. id .. ": the previous workspace")
            T.eq(r.press("CTRL + SUPER + Right"), { 'focus{{workspace="r+1"}}' })
        end
        r.win.workspace = { id = 5, special = false }
        T.eq(r.press("SUPER + mouse_down"), { "layout{focus l}" }, "the wheel still moves the columns of a scrolling desk")
        -- the same workspace with the setting on (vertical axis): the scrolling desk keeps its columns, the others follow the axis
        r = rig('return { workspaces = { ["5"] = "scrolling" } }', { settings = ON })
        r.win.floating, r.win.workspace = false, { id = 5, special = false }
        T.eq(r.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-1"}}' })
        T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' })
        T.eq(r.press("CTRL + SUPER + Left"), { "layout{focus l}" })
        T.eq(r.press("CTRL + SUPER + Right"), { "layout{focus r}" })
        r.win.workspace = { id = 1, special = false }
        T.eq(r.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-1"}}' })
        T.eq(r.press("CTRL + SUPER + Left"), { 'focus{{direction="l"}}' })
        T.eq(r.sim.runtime_errors(), {})
        -- a general Scrolling mode (vertical axis, with or without the setting): the desks it scrolls are as ever, and a desk the
        -- per-desk mode takes out of Scrolling (tiling or floating) follows the axis, not its own layout
        local MODE = 'return { mode = "scrolling", workspaces = { ["2"] = "tiling", ["3"] = "floating" } }'
        for _, settings in ipairs({ ON, "return { desks_vertical = false }", "return {}", "none" }) do
            r = rig(MODE, { settings = settings ~= "none" and settings or nil })
            r.win.floating = false
            r.win.workspace = { id = 1, special = false }
            T.eq(r.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-1"}}' }, settings .. ": a scrolling desk")
            T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' }, settings)
            T.eq(r.press("CTRL + SUPER + Left"), { "layout{focus l}" }, settings)
            T.eq(r.press("CTRL + SUPER + Right"), { "layout{focus r}" }, settings)
            for _, id in ipairs({ 2, 3 }) do
                r.win.workspace = { id = id, special = false }
                T.eq(r.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-1"}}' }, settings .. ": desk " .. id .. " taken out of Scrolling")
                T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' }, settings .. ": desk " .. id)
                T.eq(r.press("CTRL + SUPER + Left"), { 'focus{{direction="l"}}' }, settings .. ": desk " .. id)
                T.eq(r.press("CTRL + SUPER + Right"), { 'focus{{direction="r"}}' }, settings .. ": desk " .. id)
            end
            -- the empty desk taken out of Scrolling too
            r.win, r.ws = nil, { id = 2, special = false }
            T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' }, settings .. ": an empty desk taken out of Scrolling")
            T.eq(r.sim.runtime_errors(), {}, settings)
        end
        -- the setting also makes the desks of a general floating mode vertical
        r = rig('return { mode = "floating" }', { settings = ON })
        r.win.floating, r.win.workspace = true, { id = 1, special = false }
        T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+1"}}' })
        T.eq(r.press("CTRL + SUPER + Right"), { 'focus{{direction="r"}}' })
    end)

    T.test("modes: with the setting off, any other value, or no field, the keys are the catalog's", function()
        for _, settings in ipairs({ "return { desks_vertical = false }", 'return { desks_vertical = "true" }', "return { desks_vertical = 1 }", "return {}" }) do
            local r = rig('return { mode = "tiling" }', { settings = settings })
            r.win.floating, r.win.workspace = false, { id = 1, special = false }
            T.eq(r.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-5"}}' }, settings)
            T.eq(r.press("CTRL + SUPER + Down"), { 'focus{{workspace="r+5"}}' }, settings)
            T.eq(r.press("CTRL + SUPER + Left"), { 'focus{{workspace="r-1"}}' }, settings)
            T.eq(r.press("CTRL + SUPER + Right"), { 'focus{{workspace="r+1"}}' }, settings)
        end
        -- no hook at all: the bind is the plain dispatcher
        local sim = new(nil, { settings = "return { desks_vertical = false }" })
        T.eq(sim.press("CTRL + SUPER + Up"), { 'focus{{workspace="r-5"}}' })
    end)

    T.test("modes: the width keys act on the column of a scrolling workspace only", function()
        local r = scrolling_rig()
        T.eq(r.press("SUPER + R"), { "layout{colresize +conf}", EVENT }, "SUPER + R: the next width")
        T.eq(r.press("SUPER + ALT + code:20"), { "layout{colresize -0.1}", EVENT })
        T.eq(r.press("SUPER + ALT + code:21"), { "layout{colresize +0.1}", EVENT })
        r.on(2)
        T.eq(r.press("SUPER + R"), {}, "no effect on a tiling workspace")
        T.eq(r.press("SUPER + ALT + code:20"), { "layout{splitratio -0.1}", EVENT }, "the split ratio, as before")
        T.eq(r.press("SUPER + ALT + code:21"), { "layout{splitratio +0.1}", EVENT })
        r.win = nil
        T.eq(r.press("SUPER + R"), {}, "no window: nothing")
        T.eq(r.sim.runtime_errors(), {})
        -- without the data file nothing scrolls: SUPER + R is bound and does nothing, the split keys are plain
        local sim = new(nil)
        local n = #sim.dispatched()
        T.eq(sim.press("SUPER + R"), { "function" })
        T.eq(#sim.dispatched(), n, "nothing dispatched")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: the layout messages of ours (width keys, swapcol, focus) make the decision of the margins again for the active window's desk", function()
        local r = rig('return { mode = "scrolling" }')
        local d1 = desk(1)
        local a, b, c = window("0xa1", d1), window("0xb1", d1), window("0xc1", d1)
        r.win = a
        lay({ { 1 / 3, a }, { 1 / 3, b }, { 1 / 3, c } }, false) -- the load's peek: 3 x 750 of 2250, a ratio of 1
        local n = margin_rules(r.sim)
        T.eq(r.press("SUPER + R"), { "layout{colresize +conf}", EVENT }, "the dispatches are the same as before")
        T.eq(struts(r.sim)[1], PLAIN, "no column out of the screen: the margins are lifted")
        T.eq(margin_rules(r.sim), n + 1)
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, true) -- 3 x 1169 of 2338, 1.5
        T.eq(r.press("SUPER + ALT + code:21"), { "layout{colresize +0.1}", EVENT })
        T.eq(struts(r.sim)[1], RIGHT, "a column out of the screen on the right: the peek is back, there only")
        T.eq(margin_rules(r.sim), n + 2)
        lay({ { 1 / 3, a }, { 1 / 3, b }, { 1 / 3, c } }, "right") -- 3 x 765 of 2294: 2295 / 2294
        T.eq(r.press("SUPER + ALT + code:20"), { "layout{colresize -0.1}", EVENT })
        T.eq(struts(r.sim)[1], PLAIN)
        local m = margin_rules(r.sim)
        -- the other layout messages of ours make the decision again too: swapcol, then the focus of a column
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, true) -- 3 x 1169 of 2338 from 49: c ends at 3551, a at 54
        T.eq(r.press("SUPER + SHIFT + Left"), { "layout{swapcol l}", EVENT }, "swapcol: the decision is made again")
        T.eq(struts(r.sim)[1], RIGHT, "the view on the first two: a neighbor on the right only")
        T.eq(margin_rules(r.sim), m + 1)
        r.win = c
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, "right", -1147) -- the view on b and c: a at -1093, c ends at 2338
        T.eq(r.press("SUPER + mouse_up"), { "layout{focus r}" }, "a focus message: no layout event, the decision again")
        T.eq(struts(r.sim)[1], LEFT, "the view on the last two: a neighbor on the left only")
        T.eq(margin_rules(r.sim), m + 2)
        lay({ { 0.5, a }, { 0.5, b }, { 0.5, c } }, "left", -1147) -- laid out again with that margin: the same verdict
        T.eq(r.press("SUPER + Right"), { "layout{focus r}" }, "the plain arrow is a focus message too")
        T.eq(margin_rules(r.sim), m + 2, "the same verdict: nothing written")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("modes: SUPER + SHIFT + left and right swap the column on a scrolling workspace, up and down never", function()
        local r = scrolling_rig()
        T.eq(r.press("SUPER + SHIFT + Left"), { "layout{swapcol l}", EVENT })
        T.eq(r.press("SUPER + SHIFT + Right"), { "layout{swapcol r}", EVENT })
        T.eq(r.press("SUPER + SHIFT + Up"), { 'window.move{{direction="u"}}', EVENT }, "up: the window move as before")
        T.eq(r.press("SUPER + SHIFT + Down"), { 'window.move{{direction="d"}}', EVENT })
        r.on(2)
        T.eq(r.press("SUPER + SHIFT + Left"), { 'window.move{{direction="l"}}', EVENT }, "tiling workspace: the window move")
        T.eq(r.press("SUPER + SHIFT + Right"), { 'window.move{{direction="r"}}', EVENT })
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("modes: the scrolling binds are the plain dispatchers while no workspace scrolls", function()
        local r = rig('return { workspaces = { ["2"] = "floating" } }')
        r.win.floating, r.win.workspace = false, { id = 1, special = false }
        T.eq(r.press("SUPER + mouse_down"), { 'focus{{workspace="-1"}}' })
        T.eq(r.press("SUPER + ALT + code:20"), { "layout{splitratio -0.1}", EVENT })
        T.eq(r.press("SUPER + SHIFT + Left"), { 'window.move{{direction="l"}}', EVENT })
    end)

    T.test("modes: the mode that counts is the one of the focused window's workspace at the press", function()
        local r = rig('return { mode = "floating", workspaces = { ["1"] = "tiling" } }')
        T.eq(r.press("SUPER + Up")[3], 'window.move{{window="address:0xabc",x=49,y=5}}', "workspace 2 follows floating")
        r.win.workspace = { id = 1, special = false }
        T.eq(r.press("SUPER + Up"), { 'focus{{direction="u"}}' }, "workspace 1 is tiling")
        r.win.workspace = { id = -98, special = true }
        T.eq(r.press("SUPER + Up"), { 'focus{{direction="u"}}' }, "a special workspace: plain focus")
    end)

    T.test("modes: a window opened on a floating workspace is recorded as floated by the mode", function()
        local sim = new('return { workspaces = { ["2"] = "floating" } }')
        local n = #sim.dispatched()
        sim.emit("window.open", { address = "0xa1", floating = true, class = "foot", tags = "", workspace = { id = 2 } })
        T.eq(since(sim, n), { 'window.tag{{tag="+hyprnux-wm-floating",window="address:0xa1"}}',
            'window.tag{{tag="+hyprnux-wm-floated",window="address:0xa1"}}' })
        n = #sim.dispatched()
        sim.emit("window.open", { address = "0xa2", floating = false, class = "foot", tags = {}, workspace = { id = 2 } })
        T.eq(since(sim, n), { 'window.float{{action="toggle",window="address:0xa2"}}',
            'window.tag{{tag="+hyprnux-wm-floating",window="address:0xa2"}}',
            'window.tag{{tag="+hyprnux-wm-floated",window="address:0xa2"}}' }, "floated if the rule missed it")
        n = #sim.dispatched()
        sim.emit("window.open", { address = "0xa3", floating = true, class = "foot", tags = "hyprnux-file-dialog", workspace = { id = 2 } })
        T.eq(since(sim, n), { 'window.tag{{tag="+hyprnux-wm-floating",window="address:0xa3"}}' }, "a class floated it: not by the mode")
        n = #sim.dispatched()
        sim.emit("window.open", { address = "0xa4", floating = true, class = "foot", tags = "", workspace = { id = 1 } })
        T.eq(since(sim, n), {}, "a tiling workspace and a tiling window: nothing to do")
        sim.emit("window.open", { address = "0xa5", floating = false, class = "foot", tags = "", workspace = { id = -98, special = true } })
        T.eq(since(sim, n), {}, "a special workspace is left alone")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: an app that always floats is not recorded as floated by the mode", function()
        local sim = new('return { mode = "floating", floating_apps = { "pavucontrol" } }')
        local n = #sim.dispatched()
        sim.emit("window.open", { address = "0xb1", floating = true, class = "pavucontrol", tags = "", workspace = { id = 1 } })
        T.eq(since(sim, n), { 'window.tag{{tag="+hyprnux-wm-floating",window="address:0xb1"}}' })
    end)

    T.test("modes: moving a window to another workspace conforms it to that workspace's mode", function()
        local sim = new('return { workspaces = { ["2"] = "floating" } }')
        local n = #sim.dispatched()
        sim.emit("window.move_to_workspace", { address = "0xc1", floating = false, class = "foot", tags = "", workspace = { id = 2 } })
        T.eq(#since(sim, n), 3, "float, then the two tags")
        n = #sim.dispatched()
        -- back to workspace 1: it was floated by the mode, so it tiles again
        sim.emit("window.move_to_workspace", { address = "0xc1", floating = true, class = "foot",
            tags = "hyprnux-wm-floating hyprnux-wm-floated", workspace = { id = 1 } })
        T.eq(since(sim, n), { 'window.float{{action="toggle",window="address:0xc1"}}',
            'window.tag{{tag="-hyprnux-wm-floating",window="address:0xc1"}}',
            'window.tag{{tag="-hyprnux-wm-floated",window="address:0xc1"}}',
            'window.tag{{tag="+hyprnux-wm-tiling",window="address:0xc1"}}' })
    end)

    T.test("modes: the live switch tiles the windows the mode floated and leaves the others floating", function()
        local win = function(addr, tags, floating, id)
            return { address = addr, mapped = true, floating = floating, class = "foot", tags = tags, workspace = { id = id or 1 } }
        end
        -- the file now says tiling; the windows carry what the previous state left on them
        local sim = new('return { mode = "tiling" }', { windows = {
            win("0xd1", "hyprnux-wm-floating hyprnux-wm-floated", true),
            win("0xd2", "hyprnux-wm-floating", true),
            win("0xd3", "hyprnux-wm-floating hyprnux-wm-floated", false),
            win("0xd4", "", true),
        } })
        local n = #sim.dispatched()
        sim.emit("config.reloaded")
        T.eq(since(sim, n), {
            'window.float{{action="toggle",window="address:0xd1"}}',
            'window.tag{{tag="-hyprnux-wm-floating",window="address:0xd1"}}',
            'window.tag{{tag="-hyprnux-wm-floated",window="address:0xd1"}}',
            'window.tag{{tag="+hyprnux-wm-tiling",window="address:0xd1"}}',
            'window.tag{{tag="-hyprnux-wm-floating",window="address:0xd2"}}',
            'window.tag{{tag="+hyprnux-wm-tiling",window="address:0xd2"}}',
            'window.tag{{tag="-hyprnux-wm-floating",window="address:0xd3"}}',
            'window.tag{{tag="-hyprnux-wm-floated",window="address:0xd3"}}',
            'window.tag{{tag="+hyprnux-wm-tiling",window="address:0xd3"}}',
        }, "d1 tiled again, d2 (the user's) stays floating, d3 only loses its tags, d4 untouched")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: the live switch to floating floats every tiled window and records it", function()
        local sim = new('return { mode = "floating" }', { windows = {
            { address = "0xe1", mapped = true, floating = false, class = "foot", tags = "", workspace = { id = 1 } },
            { address = "0xe2", mapped = true, floating = true, class = "foot", tags = "", workspace = { id = 1 } },
        } })
        local n = #sim.dispatched()
        sim.emit("config.reloaded")
        T.eq(since(sim, n), {
            'window.float{{action="toggle",window="address:0xe1"}}',
            'window.tag{{tag="+hyprnux-wm-floating",window="address:0xe1"}}',
            'window.tag{{tag="+hyprnux-wm-floated",window="address:0xe1"}}',
            'window.tag{{tag="+hyprnux-wm-floating",window="address:0xe2"}}',
        }, "a window the user had floated is recorded but never counted as floated by the mode")
        -- the same pass again changes nothing: the work is driven by the change
        local again = #sim.dispatched()
        T.eq(again, n + 4)
    end)

    T.test("modes: the focus conforms the window when config.reloaded did not reach the new state", function()
        local sim = new('return { mode = "floating" }')
        local n = #sim.dispatched()
        sim.emit("window.active", { address = "0xf1", floating = false, class = "foot", tags = "", workspace = { id = 1 } })
        T.eq(#since(sim, n), 3)
        sim.emit("window.active", nil)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("modes: every layout message the scrolling binds send is one the bench scenario `layout-messages` proves", function()
        local text = T.sibling("hyprnux-shell", "tests/container-bench/scenarios/snap/layout-messages/scenario.json")
        if not text then return end
        local sent = {}
        for _, msg in pairs(modes.SCROLLING_FOCUS) do sent[msg] = true end
        for _, msg in pairs(modes.SCROLLING_ACTIONS) do sent[msg] = true end
        for _, keys in pairs(modes.SCROLLING_KEYS) do
            for _, what in pairs(keys) do
                if type(what) == "string" then sent[what] = true end
            end
        end
        local n = 0
        for msg in pairs(sent) do
            n = n + 1
            T.has(text, "hl.dsp.layout('" .. msg .. "')")
        end
        T.eq(n, 9, "focus l r u d, colresize +conf -0.1 +0.1, swapcol l r: a new message needs a step in the scenario")
    end)

    T.test("modes: the rules file is first of the rules and the data file is a known consumer", function()
        local init = T.read(T.base .. "/defaults/rules/init.lua")
        local at_modes, at_oneoffs = init:find("defaults/rules/modes", 1, true), init:find("defaults/rules/oneoffs", 1, true)
        T.ok(at_modes and at_oneoffs and at_modes < at_oneoffs, "modes before oneoffs")
        local hyprland = T.read(T.base .. "/hyprland.lua")
        T.has(hyprland, '"hyprnux/window-modes"')
        T.has(T.read(T.base .. "/lib/consumers.lua"), "function M.window_modes(")
    end)

    T.test("modes: the Window modes page offers the desktop direction outside Scrolling and a note in Scrolling, on one key", function()
        local page = T.read(T.pkg .. "/settings.d/hyprnux-configs/desktop/window-modes.json")
        -- the condition (the next `{...}` after a marker) of the control that carries the marker
        local function condition(marker)
            local at = page:find(marker, 1, true)
            T.ok(at, marker .. " is on the page")
            return T.ok(page:match('"condition": (%b{})', at), marker .. " has a condition")
        end
        local choice = condition('"key": "desktopsVertical"')
        local note = condition('"value": "$configs.windowModes.deskDirection.scrolling"')
        T.has(choice, '"ne": "scrolling"')
        T.has(note, '"eq": "scrolling"')
        for _, part in ipairs({ '"key": "windowModeGeneral"', '"store": "hyprland"' }) do
            T.has(choice, part, "the choice")
            T.has(note, part, "the note")
        end
        T.has(page, '{ "label": "$configs.windowModes.deskDirection.options.horizontal", "value": false }')
        T.has(page, '{ "label": "$configs.windowModes.deskDirection.options.vertical", "value": true }')
    end)

    -- ---------------------------------------------------------------- the theme level
    -- Below the person's file: a key the person's file does not carry follows it (the general mode and the peek only).
    local THEME_SCROLLING = 'return { mode = "scrolling", scrolling_peek = 32 }'
    local function theme_step(sim)
        for _, st in ipairs(sim.G.hyprnux.steps) do
            if st.id:sub(-#"hyprnux/theme/window-modes.lua") == "hyprnux/theme/window-modes.lua" then return st end
        end
    end
    local function occurrences(list, needle)
        local n = 0
        for _, line in ipairs(list) do
            if tostring(line):find(needle, 1, true) then n = n + 1 end
        end
        return n
    end

    T.test("modes: parse_theme keeps the good values, ignores a bad one without bounding it, and only counts unknown keys", function()
        T.eq({ modes.parse_theme(nil) }, { {}, {}, {} })
        T.eq({ modes.parse_theme({ mode = "floating", scrolling_peek = 32 }) }, { { mode = "floating", scrolling_peek = 32 }, {}, {} })
        T.eq({ modes.parse_theme({ scrolling_peek = 0 }) }, { { scrolling_peek = 0 }, {}, {} })
        T.eq({ modes.parse_theme({ scrolling_peek = modes.PEEK_MAX }) }, { { scrolling_peek = modes.PEEK_MAX }, {}, {} })
        T.eq({ modes.parse_theme({ scrolling_peek = 32.0 }) }, { { scrolling_peek = 32 }, {}, {} }, "a float that is a whole number")
        for _, bad in ipairs({ -1, modes.PEEK_MAX + 1, 12.5, 1e9, math.huge, -math.huge, 0 / 0, "40", true, {} }) do
            local values, problems = modes.parse_theme({ scrolling_peek = bad })
            T.eq(values, {}, "a bad peek is ignored, not bounded: " .. tostring(bad))
            T.eq(#problems, 1, tostring(bad))
        end
        local values, problems = modes.parse_theme({ mode = "tabbed" })
        T.eq({ values, #problems }, { {}, 1 })
        T.has(problems[1], "mode: expected tiling, scrolling or floating")
        values, problems = modes.parse_theme({ mode = 5 })
        T.eq({ values, #problems }, { {}, 1 })
        -- a key this base does not know is no problem, only a name, sorted
        T.eq({ modes.parse_theme({ zed = 1, mode = "tiling", frob = "x", [3] = true }) }, { { mode = "tiling" }, {}, { "3", "frob", "zed" } })
        T.eq({ modes.parse_theme("nope") }, { {}, { "expected a table" }, {} })
        -- the keys of the person's file that are not the theme's are unknown here
        T.eq(select(3, modes.parse_theme({ workspaces = {}, floating_apps = {} })), { "floating_apps", "workspaces" })
        -- unknown keys of any value, a `false` and the other types included: only their names, sorted by text
        T.eq({ modes.parse_theme({ mode = "floating", other = true, n = 1.5, neg = -1, s = "x", t = {}, nested = { a = { b = 1 } }, [3] = false, gone = nil }) },
            { { mode = "floating" }, {}, { "3", "n", "neg", "nested", "other", "s", "t" } }, "a good key stays whatever the unknown ones hold")
        T.eq({ modes.parse_theme({ "positional", true, scrolling_peek = 7 }) }, { { scrolling_peek = 7 }, {}, { "1", "2" } }, "positions are unknown keys too")
    end)

    T.test("modes: the settings in force are the person's, else the theme level's, else the base's own, key by key", function()
        local function settings(person, theme)
            local data = { [modes.FILE] = person }
            local state = { [modes.THEME_FILE] = theme }
            local cfg, loaded = modes.settings({
                data = function(name) return data[name] end,
                state_data = function(name) return state[name] end,
            })
            return cfg.mode, cfg.peek, loaded
        end
        local theme = { mode = "scrolling", scrolling_peek = 32 }
        T.eq({ settings(nil, nil) }, { "tiling", modes.PEEK_DEFAULT, false }, "nothing anywhere")
        T.eq({ settings(nil, theme) }, { "scrolling", 32, true }, "the theme level alone acts")
        T.eq({ settings({}, theme) }, { "scrolling", 32, true }, "a person's file with neither key follows the theme level")
        T.eq({ settings({ mode = "floating" }, theme) }, { "floating", 32, true }, "the person's mode wins, the peek follows the theme")
        T.eq({ settings({ scrolling_peek = 10 }, theme) }, { "scrolling", 10, true })
        T.eq({ settings({ mode = "tiling", scrolling_peek = 0 }, theme) }, { "tiling", 0, true })
        T.eq({ settings({ mode = "tabbed" }, theme) }, { "tiling", 32, true }, "a bad value of the person's file masks the theme level: the default")
        T.eq({ settings({ scrolling_peek = "wide" }, theme) }, { "scrolling", modes.PEEK_DEFAULT, true })
        T.eq({ settings({ workspaces = { ["2"] = "floating" } }, nil) }, { "tiling", modes.PEEK_DEFAULT, true }, "the person's file alone, as ever")
        T.eq({ settings(nil, { mode = "tabbed", scrolling_peek = 500 }) }, { "tiling", modes.PEEK_DEFAULT, false }, "a theme level with no good key does not act")
        T.eq({ settings(nil, { frob = 1 }) }, { "tiling", modes.PEEK_DEFAULT, false })
        -- a theme level acts only if it changes something the base would do without the person's file
        T.eq({ settings(nil, { mode = "tiling" }) }, { "tiling", modes.PEEK_DEFAULT, false }, "it says what the base says")
        T.eq({ settings(nil, { mode = "tiling", scrolling_peek = modes.PEEK_DEFAULT }) }, { "tiling", modes.PEEK_DEFAULT, false })
        T.eq({ settings(nil, { mode = "tiling", scrolling_peek = 32 }) }, { "tiling", 32, false }, "a peek counts on a scrolling workspace only, and the person's file makes none")
        T.eq({ settings(nil, { scrolling_peek = 32 }) }, { "tiling", 32, false })
        T.eq({ settings(nil, { mode = "floating" }) }, { "floating", modes.PEEK_DEFAULT, true })
        T.eq({ settings({}, { mode = "tiling" }) }, { "tiling", modes.PEEK_DEFAULT, true }, "the person's file is there")
        T.eq({ settings("nope", theme) }, { "scrolling", 32, true }, "a person's value that is not a table counts as no key")
        -- an api that has no state_data, or no data at all
        T.eq({ modes.settings({ data = function() return { mode = "floating" } end }) }, { { mode = "floating", workspaces = {}, apps = {}, peek = modes.PEEK_DEFAULT }, true,
            { values = {}, problems = {}, unknown = {}, present = false } })
        T.eq((modes.settings(nil)).mode, "tiling")
    end)

    T.test("modes: a theme level alone acts: its mode sets the layout, its peek the margins", function()
        local sim = new(nil, { theme = THEME_SCROLLING })
        T.eq(sim.errors(), {})
        T.eq(sim.runtime_errors(), {})
        T.eq(sim.option("general.layout"), "scrolling")
        T.eq(sim.option("scrolling.column_width"), 0.5)
        local s = struts(sim)
        T.eq(count(s), 99, "every workspace scrolls")
        T.eq(s[1], sides(32 + 5))
        T.eq(s[99], sides(32 + 5))
        T.eq(sim.G.hyprnux.lib.modes.mode_for(3), "scrolling")
        T.eq(sim.G.hyprnux.lib.modes.vertical(), true)
        T.eq(ws_animations(sim)[2].style, "slidevert")
        local step = theme_step(sim)
        T.eq({ step.kind, step.status, step.detail }, { "state", "ok", nil })
        -- the same level with no peek: the base's own
        sim = new(nil, { theme = 'return { mode = "scrolling" }' })
        T.eq(struts(sim)[7], sides(modes.PEEK_DEFAULT + 5))
        -- a theme level that only sets the peek acts on a workspace the person set to scrolling
        sim = new('return { workspaces = { ["5"] = "scrolling" } }', { theme = 'return { scrolling_peek = 32 }' })
        T.eq(sim.errors(), {})
        T.eq(sim.option("general.layout"), nil)
        T.eq(count(struts(sim)), 1)
        T.eq(struts(sim)[5], sides(32 + 5))
        -- floating from the theme level floats every window, centered, like the person's file does
        sim = new(nil, { theme = 'return { mode = "floating" }' })
        T.eq(mode_rules(sim), { "hyprnux:mode:floating" })
        T.eq(sim.rule("window", "hyprnux:mode:floating").effects.float, true)
    end)

    -- The bytes `hyprnux-hyprland-settings window-modes theme-set` writes for the two keys of a theme, and
    -- what `person-clear` leaves of a person's file that held nothing but those two keys. The Rust test
    -- `the_texts_the_lua_test_of_the_theme_level_loads_are_the_bytes_the_tool_writes`
    -- (settings-provider/src/window_modes.rs) pins the same texts: change the shape of one and both break.
    local WRITTEN_HEADER = "-- ~/.local/state/hyprnux/theme/window-modes.lua — generated by Hyprnux from the active desktop theme. Do not edit this file.\n"
    local WRITTEN_SCROLLING = WRITTEN_HEADER .. 'return {\n    mode = "scrolling",\n    scrolling_peek = 44,\n}\n'
    local WRITTEN_FLOATING = WRITTEN_HEADER .. 'return {\n    mode = "floating",\n}\n'
    local PERSON_EMPTIED = "-- ~/.config/hypr/hyprnux/window-modes.lua — generated by Hyprnux Settings. Do not edit this file.\nreturn {\n}\n"

    T.test("modes: the theme level the tool writes sets the scrolling layout, on load and after a reload", function()
        -- loaded with the level in place, and no file of the person's
        local sim = new(nil, { theme = WRITTEN_SCROLLING })
        T.eq(sim.errors(), {})
        T.eq(sim.runtime_errors(), {})
        T.eq(sim.option("general.layout"), "scrolling", "after the load")
        T.eq(struts(sim)[7], sides(44 + 5), "the peek of the level")
        sim.write_file(THEME, WRITTEN_SCROLLING)
        T.ok(sim.reload())
        T.eq(sim.errors(), {})
        T.eq(sim.option("general.layout"), "scrolling", "after the reload")
        T.eq(struts(sim)[7], sides(44 + 5))
        -- the level written while Hyprland runs, then the reload the tool's change brings
        sim = new(nil)
        T.eq(sim.option("general.layout"), nil, "no level yet: the base's own layout")
        sim.write_file(THEME, WRITTEN_SCROLLING)
        T.ok(sim.reload())
        T.eq(sim.errors(), {})
        T.eq(sim.option("general.layout"), "scrolling", "after the reload that follows the write")
        T.eq(struts(sim)[7], sides(44 + 5))
    end)

    T.test("modes: the theme level the tool writes sets the floating rule, on load and after a reload", function()
        local sim = new(nil, { theme = WRITTEN_FLOATING })
        T.eq(sim.errors(), {})
        T.eq(sim.runtime_errors(), {})
        T.eq(mode_rules(sim), { "hyprnux:mode:floating" }, "after the load")
        T.eq(sim.rule("window", "hyprnux:mode:floating").effects.float, true)
        sim.write_file(THEME, WRITTEN_FLOATING)
        T.ok(sim.reload())
        T.eq(sim.errors(), {})
        T.eq(mode_rules(sim), { "hyprnux:mode:floating" }, "after the reload")
        T.eq(sim.rule("window", "hyprnux:mode:floating").effects.float, true)
        sim = new(nil)
        T.eq(mode_rules(sim), {}, "no level yet")
        sim.write_file(THEME, WRITTEN_FLOATING)
        T.ok(sim.reload())
        T.eq(mode_rules(sim), { "hyprnux:mode:floating" }, "after the reload that follows the write")
    end)

    T.test("modes: a person's file the tool just emptied of its two keys lets the theme level speak", function()
        for _, case in ipairs({
            { text = WRITTEN_SCROLLING, check = function(sim) T.eq(sim.option("general.layout"), "scrolling") end },
            { text = WRITTEN_FLOATING, check = function(sim) T.eq(sim.rule("window", "hyprnux:mode:floating").effects.float, true) end },
        }) do
            -- the person's own setting is what acts first
            local sim = new('return { mode = "tiling" }')
            T.eq(sim.option("general.layout"), nil)
            T.eq(sim.rule("window", "hyprnux:mode:floating"), nil)
            -- the tool writes the level and takes the two keys out of the person's file, then the configuration reloads
            sim.write_file(THEME, case.text)
            sim.write_file(FILE, PERSON_EMPTIED)
            T.ok(sim.reload())
            T.eq(sim.errors(), {})
            T.eq(sim.runtime_errors(), {})
            case.check(sim)
            -- loaded that way from the start
            case.check(new(PERSON_EMPTIED, { theme = case.text }))
        end
        -- and the person who had set scrolling themselves, then floating by a style: the style wins once the keys are out
        local sim = new('return { mode = "scrolling" }')
        T.eq(sim.option("general.layout"), "scrolling")
        sim.write_file(THEME, WRITTEN_FLOATING)
        sim.write_file(FILE, PERSON_EMPTIED)
        T.ok(sim.reload())
        T.eq(sim.option("general.layout"), nil, "the scrolling layout of the person is gone with the keys")
        T.eq(mode_rules(sim), { "hyprnux:mode:floating" })
    end)

    T.test("modes: the person's mode wins over the theme level's, and a theme peek still counts", function()
        local sim = new('return { mode = "floating", workspaces = { ["5"] = "scrolling" } }', { theme = THEME_SCROLLING })
        T.eq(sim.errors(), {})
        T.eq(sim.option("general.layout"), nil, "the theme level's Scrolling does not apply: the person said floating")
        T.eq(mode_rules(sim), { "hyprnux:mode:floating", "hyprnux:mode:ws:5" })
        T.eq(count(struts(sim)), 1)
        T.eq(struts(sim)[5], sides(32 + 5), "the peek is the theme level's: the person's file says none")
        T.eq(sim.G.hyprnux.lib.modes.vertical(), false, "the axis follows the mode in force")
        -- a person's peek wins over the theme level's too
        sim = new('return { scrolling_peek = 10 }', { theme = THEME_SCROLLING })
        T.eq(sim.option("general.layout"), "scrolling", "the mode is the theme level's")
        T.eq(struts(sim)[7], sides(10 + 5))
    end)

    T.test("modes: a person's file without the two keys follows the theme level, its workspaces and apps still apply", function()
        local sim = new('return { workspaces = { ["2"] = "floating" }, floating_apps = { "pavucontrol" } }', { theme = THEME_SCROLLING })
        T.eq(sim.errors(), {})
        T.eq(sim.option("general.layout"), "scrolling")
        local m = sim.G.hyprnux.lib.modes
        T.eq({ m.mode_for(2), m.mode_for(3) }, { "floating", "scrolling" }, "a per-workspace mode still wins on its workspace")
        T.eq(mode_rules(sim), { "hyprnux:mode:ws:2", "hyprnux:mode:app:1" })
        T.eq(count(struts(sim)), 98, "every workspace but the floating one")
        T.eq(struts(sim)[1], sides(32 + 5))
        T.eq(struts(sim)[2], nil)
    end)

    T.test("modes: a key of the person's file masks the theme level even when its value is bad: the problem and the default", function()
        local sim = new('return { mode = "tabbed" }', { theme = THEME_SCROLLING })
        T.has(sim.errors(), "mode: expected tiling, scrolling or floating; tiling used")
        T.eq(sim.option("general.layout"), nil, "tiling, not the theme level's Scrolling")
        sim = new('return { mode = "scrolling", scrolling_peek = "wide" }', { theme = THEME_SCROLLING })
        T.has(sim.errors(), "scrolling_peek: expected a whole number from 0 to " .. modes.PEEK_MAX .. "; " .. modes.PEEK_DEFAULT .. " used")
        T.eq(struts(sim)[7], sides(modes.PEEK_DEFAULT + 5), "the default peek, not the theme level's")
    end)

    T.test("modes: a bad value of the theme level is reported once, under its file, and the base's own value applies", function()
        for _, person in ipairs({ false, "return {}" }) do
            local sim = new(person or nil, { theme = 'return { mode = "tabbed", scrolling_peek = 500 }' })
            T.eq(occurrences(sim.errors(), "mode: expected tiling, scrolling or floating; ignored"), 1, tostring(person))
            T.eq(occurrences(sim.errors(), "scrolling_peek: expected a whole number from 0 to " .. modes.PEEK_MAX .. "; ignored"), 1, tostring(person))
            T.has(sim.errors(), "theme/window-modes.lua")
            T.eq(sim.option("general.layout"), nil, "tiling")
            T.eq(struts(sim), {})
            T.eq(sim.runtime_errors(), {})
            local step = theme_step(sim)
            T.eq({ step.status, step.detail }, { "warn", "2 problem(s)" })
        end
        -- one bad key leaves the other one in force
        local sim = new(nil, { theme = 'return { mode = "tabbed", scrolling_peek = 32 }' })
        T.eq(#sim.errors(), 1)
        T.eq(sim.option("general.layout"), nil)
        sim = new(nil, { theme = 'return { mode = "scrolling", scrolling_peek = 12.5 }' })
        T.eq(#sim.errors(), 1)
        T.eq(sim.option("general.layout"), "scrolling")
        T.eq(struts(sim)[7], sides(modes.PEEK_DEFAULT + 5), "a peek that is not whole is ignored, not rounded")
    end)

    T.test("modes: a key of the theme level this base does not know is ignored without a report, and only counted in its step", function()
        local sim = new(nil, { theme = 'return { mode = "scrolling", zed = 1, frob = "x", workspaces = {} }' })
        T.eq(sim.errors(), {}, "never an error: a newer writer may add keys")
        T.eq(sim.runtime_errors(), {})
        T.eq(sim.option("general.layout"), "scrolling")
        local step = theme_step(sim)
        T.eq({ step.status, step.detail }, { "ok", "3 key(s) this base does not know, ignored: frob, workspaces, zed" })
        T.has(sim.G.hyprnux.report_text(), "3 key(s) this base does not know, ignored: frob, workspaces, zed")
        -- a level with only keys it does not know gives nothing: nothing acts
        sim = new(nil, { theme = "return { frob = 1 }" })
        T.eq(sim.errors(), {})
        T.eq(sim.option("general.layout"), nil)
        T.eq(mode_rules(sim), {})
        T.eq(theme_step(sim).detail, "1 key(s) this base does not know, ignored: frob")
    end)

    T.test("modes: a theme level with unknown keys of every kind keeps the good keys, counts the others and reports nothing", function()
        local text = 'return { mode = "scrolling", scrolling_peek = 32, other = true, n = 1.5, neg = -1, s = "x", t = {}, nested = { a = { b = 1 } }, [3] = false, gone = nil }'
        local sim = new(nil, { theme = text })
        T.eq(sim.errors(), {}, "unknown keys are never an error, whatever their value")
        T.eq(sim.runtime_errors(), {})
        T.eq(sim.option("general.layout"), "scrolling")
        T.eq(struts(sim)[7], sides(32 + 5))
        local step = theme_step(sim)
        T.eq({ step.status, step.detail }, { "ok", "7 key(s) this base does not know, ignored: 3, n, neg, nested, other, s, t" },
            "`gone = nil` makes no key")
        -- the person's own keys are unknown here, and a `true` among them costs nothing
        sim = new(nil, { theme = 'return { mode = "floating", workspaces = {}, floating_apps = true }' })
        T.eq(sim.errors(), {})
        T.eq(sim.G.hyprnux.lib.modes.mode_for(3), "floating")
        T.eq(theme_step(sim).detail, "2 key(s) this base does not know, ignored: floating_apps, workspaces")
    end)

    T.test("modes: a theme level that is not a table or does not load is reported and gives nothing", function()
        for _, text in ipairs({ "return 5", "return {", 'return { mode = os.getenv("HOME") }' }) do
            local sim = new(nil, { theme = text })
            T.ok(#sim.errors() >= 1, text)
            T.has(sim.errors(), "theme/window-modes.lua")
            T.eq(sim.option("general.layout"), nil, text)
            T.eq(mode_rules(sim), {}, text)
            T.eq(theme_step(sim).status, "failed", text)
        end
    end)

    T.test("modes: no theme level and no person's file changes nothing: no step, no report", function()
        local sim = new(nil)
        T.eq(sim.errors(), {})
        T.eq(theme_step(sim), nil)
        T.eq(sim.option("general.layout"), nil)
        T.eq(sim.G.hyprnux.lib.modes.vertical(), false)
        -- the person's file alone is what it was: no step for the theme level either
        sim = new('return { mode = "scrolling" }')
        T.eq(theme_step(sim), nil)
        T.eq(sim.option("general.layout"), "scrolling")
    end)

    -- The listeners install registers, counted per event: what other files of the base register for the same
    -- events does not matter, only what the modes add to it.
    local MODE_EVENTS = { "window.open", "window.move_to_workspace", "window.active", "config.reloaded", "window.fullscreen", "window.update_rules", "window.close" }
    local function listeners(sim)
        local out = {}
        for _, event in ipairs(MODE_EVENTS) do out[event] = #(sim.events()[event] or {}) end
        return out
    end

    T.test("modes: a theme level that changes nothing without the person's file adds no listener, no rule and no margin", function()
        local idle = listeners(new(nil))
        for _, text in ipairs({
            'return { mode = "tiling" }',
            'return { mode = "tiling", scrolling_peek = ' .. modes.PEEK_DEFAULT .. " }",
            "return { scrolling_peek = " .. modes.PEEK_DEFAULT .. " }",
            -- a peek of another value counts on a scrolling workspace only, and no person's file means none
            "return { scrolling_peek = 32 }",
            'return { mode = "tiling", scrolling_peek = 0 }',
        }) do
            local sim = new(nil, { theme = text })
            T.eq(sim.errors(), {}, text)
            T.eq(sim.runtime_errors(), {}, text)
            T.eq(theme_step(sim).status, "ok", "the level is still read and noted: " .. text)
            T.eq(listeners(sim), idle, "no listener added: " .. text)
            T.eq(mode_rules(sim), {}, text)
            T.eq(ws_rules(sim), {}, text)
            T.eq(struts(sim), {}, text)
            T.eq(sim.option("general.layout"), nil, text)
            local n = #sim.dispatched()
            sim.emit("window.open", { address = "0x1", floating = false, workspace = { id = 1 } })
            T.eq(#sim.dispatched(), n, "no window is conformed: " .. text)
        end
        -- what does act still registers its listeners: a theme level that scrolls or floats, and any person's file
        local window_open = idle["window.open"]
        T.ok(listeners(new(nil, { theme = THEME_SCROLLING }))["window.open"] > window_open, "a theme level that scrolls")
        T.ok(listeners(new(nil, { theme = 'return { mode = "floating" }' }))["window.open"] > window_open, "a theme level that floats")
        T.ok(listeners(new("return {}", { theme = 'return { mode = "tiling" }' }))["window.open"] > window_open, "a person's file")
    end)

    T.test("modes: a bad value of the person's file still masks the theme level, with the value the base normalizes it to", function()
        local function settings(person, theme)
            return modes.settings({
                data = function(name) if name == modes.FILE then return person end end,
                state_data = function(name) if name == modes.THEME_FILE then return theme end end,
            })
        end
        local cfg, acts = settings({ mode = "bogus", scrolling_peek = 130 }, { mode = "scrolling", scrolling_peek = 32 })
        T.eq({ cfg.mode, cfg.peek, acts }, { "tiling", modes.PEEK_MAX, true }, "an unknown mode is tiling, a peek above the top is the top")
        cfg = settings({ mode = 5, scrolling_peek = -3 }, { mode = "scrolling", scrolling_peek = 32 })
        T.eq({ cfg.mode, cfg.peek }, { "tiling", 0 }, "a mode that is no text is tiling, a negative peek is 0")
        cfg = settings({ scrolling_peek = "wide" }, { scrolling_peek = 32 })
        T.eq(cfg.peek, modes.PEEK_DEFAULT, "a peek that is no number is the base's own")
        -- whole config: the values are the base's, and each problem is reported once
        local sim = new('return { mode = "bogus", scrolling_peek = 130, workspaces = { ["5"] = "scrolling" } }', { theme = THEME_SCROLLING })
        T.eq(occurrences(sim.errors(), "mode: expected tiling, scrolling or floating; tiling used"), 1)
        T.eq(occurrences(sim.errors(), "scrolling_peek: expected a whole number from 0 to " .. modes.PEEK_MAX .. "; " .. modes.PEEK_MAX .. " used"), 1)
        T.eq(sim.option("general.layout"), nil, "tiling, not the theme level's Scrolling")
        T.eq(count(struts(sim)), 1)
        T.eq(struts(sim)[5], sides(modes.PEEK_MAX + 5), "the person's peek, bounded, not the theme level's")
    end)

    -- The forms of the person's two keys that `parse` takes or normalizes, through the loader that runs a data file
    -- (a text, an empty environment). The utility (settings-provider/src/window_modes.rs, its test
    -- `the_person_file_is_read_field_by_field`) reads the forms of a plain number or text the same way; the others
    -- (a name, a call, an expression, a hexadecimal number, a text with a backslash or in long brackets) it only
    -- reports as `unread`: the key is there and masks the theme level, as it does here. A key the table does not give
    -- is not there (`nil`, a name of the empty environment), so the theme level's value applies.
    T.test("modes: every form of the person's mode and peek is read as the utility reads it, and masks the theme level when it is there", function()
        local THEME_LEVEL = { mode = "scrolling", scrolling_peek = 32 }
        local function settings(person)
            return modes.settings({
                data = function(name) if name == modes.FILE then return person end end,
                state_data = function(name) if name == modes.THEME_FILE then return THEME_LEVEL end end,
            })
        end
        local cases = {
            -- numbers: bounded, rounded, written however
            { "scrolling_peek = 56.5", peek = 57 }, { "scrolling_peek = 56.4", peek = 56 }, { "scrolling_peek = 32.0", peek = 32 },
            { "scrolling_peek = -3", peek = 0 }, { "scrolling_peek = - 3", peek = 0 }, { "scrolling_peek = -0.4", peek = 0 },
            { "scrolling_peek = 120.4", peek = 120 }, { "scrolling_peek = 119.5", peek = 120 }, { "scrolling_peek = 130", peek = 120 },
            { "scrolling_peek = 1e9", peek = 120 }, { "scrolling_peek = 1e2", peek = 100 }, { "scrolling_peek = 1E+1", peek = 10 },
            { "scrolling_peek = .5", peek = 1 }, { "scrolling_peek = 5.", peek = 5 }, { "scrolling_peek = 007", peek = 7 },
            { "scrolling_peek = 0x10", peek = 16 }, { "scrolling_peek = 0XA.8p0", peek = 11 },
            { "scrolling_peek = 99999999999999999999", peek = 120 },
            -- what is no number is 44, whichever it is
            { "scrolling_peek = true", peek = 44 }, { "scrolling_peek = false", peek = 44 }, { 'scrolling_peek = "40"', peek = 44 },
            { "scrolling_peek = 'wide'", peek = 44 }, { "scrolling_peek = [[40]]", peek = 44 }, { "scrolling_peek = {}", peek = 44 },
            { "scrolling_peek = { 40 }", peek = 44 },
            -- `nil` takes the key out, the last one wins
            { "scrolling_peek = nil" }, { "scrolling_peek = 5, scrolling_peek = nil" },
            { "scrolling_peek = nil; scrolling_peek = 9", peek = 9 }, { "scrolling_peek = 5, scrolling_peek = 9", peek = 9 },
            { "scrolling_peek = unknown_name" },
            -- the environment the file runs in is an empty table, not nil
            { "scrolling_peek = _ENV", peek = 44 }, { "mode = _ENV", mode = "tiling" },
            -- the mode: a text that is one, however it is written
            { "mode = 'floating'", mode = "floating" }, { "mode = [[floating]]", mode = "floating" },
            { "mode = [==[floating]==]", mode = "floating" }, { [[mode = "\102loating"]], mode = "floating" },
            { [[mode = "\x66loating"]], mode = "floating" }, { [[mode = "\u{66}loating"]], mode = "floating" },
            { 'mode = "flo\\z \n    ating"', mode = "floating" }, { '["mode"] = "floating"', mode = "floating" },
            { "['mode'] = 'floating'", mode = "floating" }, { "[ [[mode]] ] = 'floating'", mode = "floating" },
            { "mode = 'floating', mode = 'scrolling'", mode = "scrolling" },
            { "mode = 'floating', ['mode'] = 'scrolling'", mode = "scrolling" },
            -- what is no mode is tiling, and still masks the theme level
            { "mode = 'oblique'", mode = "tiling" }, { "mode = ''", mode = "tiling" }, { "mode = 'Floating'", mode = "tiling" },
            { "mode = 5", mode = "tiling" }, { "mode = 5.5", mode = "tiling" }, { "mode = true", mode = "tiling" },
            { "mode = false", mode = "tiling" }, { "mode = {}", mode = "tiling" }, { "mode = { 'scrolling' }", mode = "tiling" },
            { "mode = nil" }, { "mode = unknown_name" }, { "mode = 'floating', mode = nil" },
            -- the other keys of the table never matter, whatever they hold
            { "frob = true, mode = 'floating'", mode = "floating" }, { "frob = nil, mode = 'floating'", mode = "floating" },
            { "frob = -1.5e3, mode = 'floating'", mode = "floating" }, { "frob = {}, mode = 'floating'", mode = "floating" },
            { "frob = { a = { b = { c = 1 } } }, mode = 'floating'", mode = "floating" },
            { "[1] = 1, [true] = 2, [{}] = 3, [2.5] = 4, 'x', mode = 'floating'", mode = "floating" },
            { "true, false, nil, 1, 'x', {}, mode = 'floating'", mode = "floating" },
            { "workspaces = { ['3'] = 'floating' }, mode = 'floating'", mode = "floating" },
            -- spaces and comments, short and long, anywhere
            { "-- mode = 'floating'" }, { "--[[ mode = 'floating' ]] scrolling_peek = 7", peek = 7 },
            { "--[==[ ]] ]==] mode = 'floating'", mode = "floating" },
            { "mode --[[ a ]] = --[[ b ]] 'floating' --[[ c ]], -- d\n scrolling_peek = 7", mode = "floating", peek = 7 },
            { "--[ not long\n mode = 'floating'", mode = "floating" },
            { "mode = 'floating';\n scrolling_peek = 7;", mode = "floating", peek = 7 },
            { "mode = 'floating',\n\v\f scrolling_peek = 7,", mode = "floating", peek = 7 },
        }
        for _, c in ipairs(cases) do
            local person = assert(load("return {\n" .. c[1] .. "\n}\n", "=person", "t", {}))()
            local cfg, acts = settings(person)
            T.eq({ cfg.mode, cfg.peek, acts }, { c.mode or "scrolling", c.peek or 32, true }, c[1])
        end
        -- the file as a whole, not only the table: a `;` after it, no space after `return`, long comments around
        -- (a byte order mark and a first line that begins with `#` are `loadfile`'s own, which the sim does not run)
        for _, text in ipairs({
            "return { mode = 'floating' };\n",
            "return{mode='floating'}",
            "--[[ a\nlong\ncomment ]]\nreturn { mode = 'floating' }\n--[[ and another ]]",
        }) do
            T.eq(assert(load(text, "=person", "t", {}))().mode, "floating", text)
        end
    end)

    T.test("modes: a person's file that does not load counts as no file: the theme level applies in full, the error is reported", function()
        -- the utility reads a text that is not `return`, one table and nothing else as no file (its test
        -- `a_person_file_that_counts_as_no_file_lets_the_theme_apply_in_full`); a call in a value (`os.getenv`, `tiling()`)
        -- it cannot run, so it reports the key as `unread`, there and masking the theme level
        for _, text in ipairs({
            "return {", "return 5 +", 'return { mode = os.getenv("HOME") }',
            "this is not a table (", 'return { mode = "tiling", mode = }', "return { mode = tiling() }",
            'return { mode = "tiling" } print(1)', 'return { mode = "tiling" } --[[ not closed', "return { mode = 'tiling }",
            [[return { mode = "a\qb" }]], "return { mode = 1x }", 'return { [nil] = 1, mode = "tiling" }',
            "return { 5 = 1 }", "return { end = 1 }", "return { true = 1 }", "return { scrolling_peek = 0x }",
            "return 5\n", "return\n", "",
        }) do
            local sim = new(text, { theme = THEME_SCROLLING })
            T.ok(#sim.errors() >= 1, text)
            T.has(sim.errors(), "hyprnux/window-modes.lua")
            T.eq(sim.runtime_errors(), {}, text)
            T.eq(sim.option("general.layout"), "scrolling", text)
            T.eq(struts(sim)[7], sides(32 + 5), text)
            T.eq(sim.G.hyprnux.lib.modes.mode_for(3), "scrolling", text)
        end
        -- no theme level either: the base's own values, nothing acts
        local sim = new("return {")
        T.has(sim.errors(), "hyprnux/window-modes.lua")
        T.eq(sim.option("general.layout"), nil)
        T.eq(mode_rules(sim), {})
        T.eq(struts(sim), {})
    end)

    T.test("modes: a key written twice is the last one, in the person's file and in the theme level, as in any Lua table", function()
        local sim = new(nil, { theme = 'return { mode = "floating", mode = "scrolling", scrolling_peek = 10, scrolling_peek = 32 }' })
        T.eq(sim.errors(), {})
        T.eq(sim.option("general.layout"), "scrolling")
        T.eq(struts(sim)[7], sides(32 + 5))
        sim = new('return { mode = "tiling", mode = "scrolling" }', { theme = 'return { mode = "floating" }' })
        T.eq(sim.errors(), {})
        T.eq(sim.option("general.layout"), "scrolling", "the person's last mode, over the theme level's")
    end)

    T.test("modes: the axis of the desks follows a theme level that says scrolling, unless the person's mode says otherwise", function()
        T.eq(modes.vertical({ data = function() end, state_data = function(name)
            if name == modes.THEME_FILE then return { mode = "scrolling" } end
        end }), true)
        T.eq(modes.vertical({ data = function(name) if name == modes.FILE then return { mode = "tiling" } end end,
            state_data = function() return { mode = "scrolling" } end }), false, "the person's tiling masks it")
        T.eq(modes.vertical({ data = function() end, state_data = function() return { mode = "floating" } end }), false)
        T.eq(modes.vertical({ data = function(name) if name == modes.SETTINGS_FILE then return { desks_vertical = true } end end,
            state_data = function() return { mode = "tiling" } end }), true, "the setting still makes it vertical")
        -- the instance, with the real loader
        local sim = new(nil, { theme = THEME_SCROLLING })
        T.eq(sim.G.hyprnux.lib.modes.vertical(), true)
        T.eq(#ws_animations(sim), 2)
        T.eq(ws_animations(sim)[2].style, "slidevert")
        sim = new('return { mode = "tiling" }', { theme = THEME_SCROLLING })
        T.eq(sim.G.hyprnux.lib.modes.vertical(), false)
        T.eq(ws_animations(sim)[#ws_animations(sim)].style, "slide")
    end)

    T.test("modes: the state folder is XDG_STATE_HOME when it is absolute, else ~/.local/state", function()
        local function floats(env, path)
            local sim = T.sim({ env = env, files = { [path] = 'return { mode = "floating" }' } })
            T.ok(sim.load())
            return #mode_rules(sim) == 1
        end
        T.eq(floats({ XDG_STATE_HOME = "/var/st" }, "/var/st/hyprnux/theme/window-modes.lua"), true)
        T.eq(floats({ XDG_STATE_HOME = "/var/st" }, THEME), false, "the default folder is not read when the variable says another")
        T.eq(floats({ XDG_STATE_HOME = "" }, THEME), true, "empty: the default")
        T.eq(floats({ XDG_STATE_HOME = "relative/st" }, THEME), true, "relative: the default")
        T.eq(floats({}, THEME), true)
    end)

    T.test("modes: the path unit watches the theme level as well as the person's file", function()
        local unit = T.read(T.pkg .. "/systemd/hyprnux-window-modes.path")
        T.has(unit, "PathChanged=%E/hypr/hyprnux/window-modes.lua")
        T.has(unit, "PathChanged=%S/" .. modes.THEME_FILE .. ".lua", "the unit's path is the theme file's, in the state folder")
    end)
end
