-- The events the shell moves the wallpaper with: lib/desk_announce.lua (pure, on a fake environment) and
-- defaults/announce.lua (hyprnux.announce(), the subscriptions to window.active and workspace.active, on
-- hyprsim). The format of the lines is the contract with the shell:
--   custom>>hyprnux-desks,<vertical|horizontal>
--   custom>>hyprnux-scroll,<desk>,<index>,<count>
--   custom>>hyprnux-motion,<workspaces|windowsMove>,<0|1>,<speed>,spring,<mass>,<stiffness>,<damping>
--   custom>>hyprnux-motion,<workspaces|windowsMove>,<0|1>,<speed>,bezier,<x1>,<y1>,<x2>,<y2>
-- Written to run under tests/unit/run.lua (Lua 5.5).
return function(T)
    local A = assert(loadfile(T.base .. "/lib/desk_announce.lua"))()

    -- A window in column `index` of a desk (the layout object Hyprland gives a scrolling window), or on none.
    local function col(desk, index)
        return { workspace = { id = desk }, layout = { column = { index = index } } }
    end

    -- A fake world: the active desk, the active window and the windows of the desk, and every line published.
    local function world(w)
        local w = w or {}
        local sent = {}
        local env = {
            vertical = function() return w.vertical == true end,
            workspace = function() return w.workspace end,
            window = function() return w.window end,
            windows = function() return w.windows end,
            publish = function(text) sent[#sent + 1] = text end,
        }
        return env, sent, w
    end

    local function scrolling(id) return { id = id, tiled_layout = "scrolling" } end

    ------------------------------------------------------------------ the axis
    T.test("desk_announce: announce publishes the axis, vertical or horizontal", function()
        for vertical, name in pairs({ [true] = "vertical", [false] = "horizontal" }) do
            local env, sent = world({ vertical = vertical, workspace = { id = 1 } })
            A.new(env).announce()
            T.eq(sent[1], "hyprnux-desks," .. name)
        end
    end)

    T.test("desk_announce: an axis the environment fails to give is horizontal, the scroll line still goes out", function()
        local env, sent = world({ workspace = { id = 4 } })
        env.vertical = function() error("gone") end
        A.new(env).announce()
        T.eq(sent, { "hyprnux-desks,horizontal", "hyprnux-scroll,4,0,0" })
    end)

    ------------------------------------------------------------------ the scroll line
    T.test("desk_announce: a scrolling desk of 3 columns, the focus on the 2nd", function()
        local env, sent = world({ workspace = scrolling(3), window = col(3, 1),
            windows = { col(3, 0), col(3, 1), col(3, 2) } })
        A.new(env).announce()
        T.eq(sent, { "hyprnux-desks,horizontal", "hyprnux-scroll,3,1,3" })
    end)

    T.test("desk_announce: two windows in one column count once, the highest index counts", function()
        local env, sent = world({ workspace = scrolling(2), window = col(2, 0),
            windows = { col(2, 0), col(2, 0), col(2, 1), col(2, 3) } })
        A.new(env).announce()
        T.eq(sent[2], "hyprnux-scroll,2,0,4")
    end)

    T.test("desk_announce: floating windows (in no column) and the windows list failing never lower the count", function()
        local env, sent = world({ workspace = scrolling(2), window = col(2, 1),
            windows = { { workspace = { id = 2 } }, { workspace = { id = 2 }, layout = false }, col(2, 0) } })
        A.new(env).announce()
        T.eq(sent[2], "hyprnux-scroll,2,1,2", "the active window's own column is the least count")
        env.windows = function() error("gone") end
        local env2, sent2 = world({ workspace = scrolling(2), window = col(2, 1) })
        env2.windows = env.windows
        A.new(env2).announce()
        T.eq(sent2[2], "hyprnux-scroll,2,1,2")
    end)

    T.test("desk_announce: a desk that does not scroll is 0,0, whatever the window says", function()
        local env, sent = world({ workspace = { id = 5, tiled_layout = "dwindle" }, window = col(5, 2), windows = { col(5, 2) } })
        A.new(env).announce()
        T.eq(sent[2], "hyprnux-scroll,5,0,0")
        local env2, sent2 = world({ workspace = { id = 5 }, window = col(5, 2) })   -- no layout field at all
        A.new(env2).announce()
        T.eq(sent2[2], "hyprnux-scroll,5,0,0")
    end)

    T.test("desk_announce: a scrolling desk with no active window in a column is 0,0", function()
        for name, window in pairs({
            none = false,
            floating = { workspace = { id = 3 } },
            ["no column"] = { workspace = { id = 3 }, layout = {} },
            ["another desk"] = col(7, 1),   -- the focus has not followed the desk yet
            ["no desk"] = { layout = { column = { index = 1 } } },
        }) do
            local env, sent = world({ workspace = scrolling(3), window = window or nil, windows = { col(3, 0), col(3, 1) } })
            A.new(env).announce()
            T.eq(sent[2], "hyprnux-scroll,3,0,0", name)
        end
    end)

    T.test("desk_announce: values that are not understood publish no scroll line, and never raise", function()
        local bad = {
            { workspace = nil }, { workspace = false }, { workspace = {} }, { workspace = { id = "3" } },
            { workspace = { id = 1.5 } }, { workspace = { id = true } },
            { workspace = scrolling(3), window = { workspace = { id = 3 }, layout = { column = { index = -1 } } } },
            { workspace = scrolling(3), window = { workspace = { id = 3 }, layout = { column = { index = "1" } } } },
            { workspace = scrolling(3), window = { workspace = { id = 3 }, layout = { column = { index = 0.5 } } } },
        }
        for i, w in ipairs(bad) do
            local env, sent = world(w)
            local inst = A.new(env)
            inst.announce()
            inst.refresh()
            -- the axis always goes out; the scroll line only when it is understood (an unusable column is 0,0)
            T.eq(sent[1], "hyprnux-desks,horizontal", "case " .. i)
            for _, line in ipairs(sent) do T.ok(line:find("^hyprnux%-desks,") or line:find("^hyprnux%-scroll,3,0,0$"), "case " .. i .. ": " .. line) end
        end
        -- the environment itself raising
        local env, sent = world({})
        env.workspace = function() error("boom") end
        env.publish = function() error("closed") end
        local inst = A.new(env)
        inst.announce()
        inst.refresh()
        T.eq(sent, {})
    end)

    T.test("desk_announce: a float id with no fraction is a whole id", function()
        local env, sent = world({ workspace = { id = 3.0, tiled_layout = "scrolling" }, window = { workspace = { id = 3 }, layout = { column = { index = 1.0 } } } })
        A.new(env).announce()
        T.eq(sent[2], "hyprnux-scroll,3,1,2")
    end)

    ------------------------------------------------------------------ what is republished
    -- Every publication of the scroll line by `refresh` is the axis line, then the scroll line: a shell that missed the
    -- announcement (it started after the load, or its own ask failed) has the axis from the first change it sees.
    local D = "hyprnux-desks,horizontal"

    T.test("desk_announce: refresh publishes the axis and the scroll line only when the scroll line changed; announce publishes again", function()
        local env, sent, w = world({ workspace = scrolling(3), window = col(3, 0), windows = { col(3, 0), col(3, 1) } })
        local inst = A.new(env)
        inst.refresh()
        T.eq(sent, { D, "hyprnux-scroll,3,0,2" }, "the first one goes out, the axis just before it")
        inst.refresh()
        inst.refresh()
        T.eq(#sent, 2, "unchanged: nothing")
        w.window = col(3, 1)
        inst.refresh()
        T.eq({ table.unpack(sent, 3) }, { D, "hyprnux-scroll,3,1,2" }, "the focus moved to the 2nd column")
        inst.refresh()
        T.eq(#sent, 4)
        w.windows = { col(3, 0), col(3, 1), col(3, 2) }
        inst.refresh()
        T.eq({ table.unpack(sent, 5) }, { D, "hyprnux-scroll,3,1,3" }, "a column appeared")
        w.workspace, w.window, w.windows = scrolling(4), nil, {}
        inst.refresh()
        T.eq({ table.unpack(sent, 7) }, { D, "hyprnux-scroll,4,0,0" }, "another desk, empty")
        w.workspace = { id = 4, tiled_layout = "dwindle" }
        inst.refresh()
        T.eq(#sent, 8, "still 4,0,0: unchanged")
        -- announce republishes both, changed or not
        inst.announce()
        T.eq({ table.unpack(sent, 9) }, { D, "hyprnux-scroll,4,0,0" })
        inst.announce()
        T.eq({ table.unpack(sent, 11) }, { D, "hyprnux-scroll,4,0,0" })
        -- and it counts as the last publication
        inst.refresh()
        T.eq(#sent, 12)
    end)

    T.test("desk_announce: the axis published with a scroll line is the axis of that moment", function()
        local env, sent, w = world({ vertical = true, workspace = scrolling(3), window = col(3, 0), windows = { col(3, 0) } })
        local inst = A.new(env)
        inst.refresh()
        T.eq(sent, { "hyprnux-desks,vertical", "hyprnux-scroll,3,0,1" }, "vertical, and a shell that never heard the announcement has it")
        w.vertical = false
        w.window, w.windows = col(3, 1), { col(3, 0), col(3, 1) }
        inst.refresh()
        T.eq({ table.unpack(sent, 3) }, { "hyprnux-desks,horizontal", "hyprnux-scroll,3,1,2" }, "what the environment says now")
        -- an axis the environment fails to give is horizontal, as in announce, and the scroll line still goes out
        env.vertical = function() error("gone") end
        w.window = col(3, 0)
        inst.refresh()
        T.eq({ table.unpack(sent, 5) }, { "hyprnux-desks,horizontal", "hyprnux-scroll,3,0,2" })
    end)

    T.test("desk_announce: a refresh that does not understand the state keeps the memory, and publishes no axis alone", function()
        local env, sent, w = world({ workspace = scrolling(3), window = col(3, 1), windows = { col(3, 1) } })
        local inst = A.new(env)
        inst.refresh()
        w.workspace = false
        inst.refresh()
        w.workspace = scrolling(3)
        inst.refresh()
        T.eq(sent, { D, "hyprnux-scroll,3,1,2" }, "back to the same values: not published twice, and no axis line on its own")
    end)

    T.test("desk_announce: a new instance (a reload) publishes again what an old one had published", function()
        local env, sent = world({ workspace = { id = 1 } })
        A.new(env).refresh()
        A.new(env).refresh()
        T.eq(sent, { D, "hyprnux-scroll,1,0,0", D, "hyprnux-scroll,1,0,0" })
    end)

    ------------------------------------------------------------------ the config, on hyprsim
    local function lines(sim, from)
        local out = {}
        for i = (from or 0) + 1, #sim.dispatched() do
            local e = sim.dispatched()[i]:match("^event{(.*)}$")
            if e then out[#out + 1] = e end
        end
        return out
    end

    local SETTINGS = T.CONFIG .. "/hyprnux/settings.lua"

    -- The two motion lines of the defaults (springMove for both leaves: Hyprland ignores `speed` for a spring).
    local WS_MOTION = "hyprnux-motion,workspaces,1,7,spring,1,500,44"
    local MOVE_MOTION = "hyprnux-motion,windowsMove,1,3,spring,1,500,44"

    T.test("announce: loading the config publishes the axis, the scroll line and the two motion lines, once, after every phase", function()
        local sim = T.sim()
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(lines(sim), { "hyprnux-desks,horizontal", "hyprnux-scroll,1,0,0", WS_MOTION, MOVE_MOTION })
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("announce: the table behind the motion lines is what the defaults gave Hyprland, curves and leaves", function()
        local sim = T.sim()
        T.ok(sim.load())
        local table_ = sim.G.hyprnux.animations
        local given = {}
        for _, c in ipairs(sim.calls()) do
            if c.fn == "animation" then given[c.args[1].leaf] = c.args[1] end
            if c.fn == "curve" then T.eq(table_.curves[c.args[1]], c.args[2], "curve " .. c.args[1]) end
        end
        -- the table's leaves are what hl.animation was given (the workspaces one a second time, with its style)
        T.eq(table_.windowsMove, { leaf = "windowsMove", enabled = true, speed = 3, spring = "springMove", style = "slide" })
        T.eq(given.windowsMove, table_.windowsMove)
        T.eq(table_.workspaces, { leaf = "workspaces", enabled = true, speed = 7, spring = "springMove" })
        T.eq(table_.curves.springMove, { type = "spring", mass = 1, stiffness = 500, dampening = 44 })
    end)

    -- desktop.lua is not in the base's own `data` list (the shell's package layer loads it), so this is the base
    -- with its animations and announce files and a `settings` phase reading it, as test_consumers does.
    T.test("announce: desktop.lua's Reduce motion turns both motion lines off, the curve stays on the line", function()
        local function run(content)
            local modules = {}
            for _, rel in ipairs({ "defaults/animations", "defaults/announce", "lib/desk_announce", "lib/modes" }) do
                modules[rel .. ".lua"] = T.read(T.base .. "/" .. rel .. ".lua")
            end
            local sim = T.synthetic('{ { "defaults", pkg = { "defaults/animations", "defaults/announce" } }, { "settings", data = { "hyprnux/desktop" } } }',
                modules, { files = content and { [T.CONFIG .. "/hyprnux/desktop.lua"] = content } or nil })
            T.ok(sim.load())
            T.eq(sim.errors(), {})
            local out = {}
            for _, line in ipairs(lines(sim)) do
                if line:find("^hyprnux%-motion,") then out[#out + 1] = line end
            end
            return out
        end
        T.eq(run(nil), { WS_MOTION, MOVE_MOTION })
        T.eq(run("return { motion = { reduce = true } }"),
            { "hyprnux-motion,workspaces,0,7,spring,1,500,44", "hyprnux-motion,windowsMove,0,3,spring,1,500,44" })
        T.eq(run("return { motion = { reduce = false } }"), { WS_MOTION, MOVE_MOTION })
    end)

    T.test("announce: a vertical axis keeps the workspaces motion line (the style is not on it)", function()
        local sim = T.sim({ files = { [SETTINGS] = "return { desks_vertical = true }" } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(lines(sim), { "hyprnux-desks,vertical", "hyprnux-scroll,1,0,0", WS_MOTION, MOVE_MOTION })
    end)

    T.test("announce: the axis is vertical under desks_vertical = true and under a general Scrolling mode", function()
        local a = T.sim({ files = { [SETTINGS] = "return { desks_vertical = true }" } })
        T.ok(a.load())
        T.eq(lines(a)[1], "hyprnux-desks,vertical")
        local b = T.sim({ files = { [T.CONFIG .. "/hyprnux/window-modes.lua"] = 'return { mode = "scrolling" }' } })
        T.ok(b.load())
        T.eq(b.errors(), {})
        T.eq(lines(b)[1], "hyprnux-desks,vertical")
        local c = T.sim({ files = { [SETTINGS] = "return { desks_vertical = false }" } })
        T.ok(c.load())
        T.eq(lines(c)[1], "hyprnux-desks,horizontal")
    end)

    T.test("announce: hyprnux.announce() is a global of the config, publishes every line every time, and never raises", function()
        local sim = T.sim({ active_workspace = { id = 8, name = "8" } })
        T.ok(sim.load())
        T.eq(type(sim.G.hyprnux.announce), "function")
        local n = #sim.dispatched()
        sim.G.hyprnux.announce()
        sim.G.hyprnux.announce()
        local once = { "hyprnux-desks,horizontal", "hyprnux-scroll,8,0,0", WS_MOTION, MOVE_MOTION }
        local twice = table.move(once, 1, #once, 1, {})
        table.move(once, 1, #once, #once + 1, twice)
        T.eq(lines(sim, n), twice)
        -- the way the shell calls it, with the text of its request
        local fn = assert(load("if hyprnux and hyprnux.announce then hyprnux.announce() end", "=shell", "t", sim.G))
        n = #sim.dispatched()
        fn()
        T.eq(lines(sim, n), once)
        -- a Hyprland that fails on every call
        sim.G.hl.get_active_workspace = function() error("gone") end
        sim.G.hl.dsp.event = function() error("gone") end
        sim.G.hyprnux.announce()
        T.eq(sim.runtime_errors(), {})
    end)

    -- The desk of the rig: scrolling, 3 columns, the focus given by the test.
    local function rig(focus)
        local sim = T.sim()
        T.ok(sim.load())
        local wins = { col(3, 0), col(3, 1), col(3, 2) }
        local state = { ws = scrolling(3), win = focus and wins[focus + 1] or nil }
        sim.G.hl.get_active_workspace = function() return state.ws end
        sim.G.hl.get_active_window = function() return state.win end
        sim.G.hl.get_workspace_windows = function() return wins end
        return sim, state, wins
    end

    T.test("announce: window.active and workspace.active publish the axis and the scroll line, only when the scroll line changed", function()
        local sim, state, wins = rig(1)
        local D = "hyprnux-desks,horizontal"
        local n = #sim.dispatched()
        sim.emit("window.active", state.win)
        T.eq(lines(sim, n), { D, "hyprnux-scroll,3,1,3" })
        sim.emit("window.active", state.win)
        sim.emit("workspace.active", state.ws)
        T.eq(#lines(sim, n), 2, "no change, no line")
        state.win = wins[3]
        sim.emit("window.active", state.win)
        T.eq({ table.unpack(lines(sim, n), 3, 4) }, { D, "hyprnux-scroll,3,2,3" })
        state.ws, state.win = scrolling(9), nil
        sim.emit("workspace.active", state.ws)
        T.eq({ table.unpack(lines(sim, n), 5, 6) }, { D, "hyprnux-scroll,9,0,0" })
        T.eq(#lines(sim, n), 6)
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("announce: every scroll line of the two events comes with the axis line, just before it, in the axis of the config", function()
        for _, case in ipairs({
            { settings = "return { desks_vertical = true }", axis = "vertical" },
            { settings = "return { desks_vertical = false }", axis = "horizontal" },
        }) do
            local sim = T.sim({ files = { [SETTINGS] = case.settings } })
            T.ok(sim.load())
            local wins = { col(3, 0), col(3, 1), col(3, 2) }
            local state = { ws = scrolling(3), win = wins[2] }
            sim.G.hl.get_active_workspace = function() return state.ws end
            sim.G.hl.get_active_window = function() return state.win end
            sim.G.hl.get_workspace_windows = function() return wins end
            local n = #sim.dispatched()
            sim.emit("window.active", state.win)
            T.eq(lines(sim, n), { "hyprnux-desks," .. case.axis, "hyprnux-scroll,3,1,3" }, case.axis .. ": a window change")
            state.ws, state.win = scrolling(4), nil
            sim.emit("workspace.active", state.ws)
            T.eq({ table.unpack(lines(sim, n), 3, 4) }, { "hyprnux-desks," .. case.axis, "hyprnux-scroll,4,0,0" }, case.axis .. ": a desk change")
            T.eq(#lines(sim, n), 4, case.axis .. ": nothing else")
            T.eq(sim.runtime_errors(), {})
        end
    end)

    T.test("announce: an unexpected value in an event or in Hyprland's answers is no line and no error", function()
        local sim, state = rig(1)
        local n = #sim.dispatched()
        for _, arg in ipairs({ false, "x", 42, {}, "" }) do
            sim.emit("window.active", arg)
            sim.emit("workspace.active", arg)
        end
        sim.emit("window.active")
        sim.emit("workspace.active")
        T.eq(#lines(sim, n), 2, "the same state every time: the first pair of lines only (the axis, the scroll line)")
        state.ws = "not a workspace"
        sim.emit("window.active")
        sim.G.hl.get_active_workspace = function() error("gone") end
        sim.emit("workspace.active")
        sim.G.hl.get_active_workspace = function() return nil end
        sim.emit("workspace.active")
        T.eq(#lines(sim, n), 2, "a state that is not understood publishes nothing, not even the axis")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("announce: the line published at load is the memory: an event with the same state adds nothing", function()
        local sim = T.sim()
        T.ok(sim.load())
        local n = #sim.dispatched()
        sim.emit("window.active")
        sim.emit("workspace.active")
        T.eq(lines(sim, n), {})
        -- a reload is a new state with its own memory: it publishes both lines again
        T.ok(sim.reload())
        T.eq(sim.errors(), {})
        T.eq(lines(sim), { "hyprnux-desks,horizontal", "hyprnux-scroll,1,0,0", WS_MOTION, MOVE_MOTION })
    end)

    ------------------------------------------------------------------ the motion lines, on a fake environment
    local SPRING = { type = "spring", mass = 1, stiffness = 500, dampening = 44 }
    local SLOW = { type = "bezier", points = { { 0.05, 0.7 }, { 0.1, 1 } } }

    -- The defaults' table (a fresh copy each time, a test changes it), with `over` put on top.
    local function animations(over)
        local a = {
            curves = { springMove = SPRING, slow = SLOW },
            workspaces = { leaf = "workspaces", enabled = true, speed = 7, spring = "springMove" },
            windowsMove = { leaf = "windowsMove", enabled = true, speed = 3, spring = "springMove", style = "slide" },
        }
        for k, v in pairs(over or {}) do a[k] = v end
        return a
    end

    -- Every line the announce of a world with these animations publishes after the axis and the scroll line.
    local function motion(a, enabled)
        local env, sent = world({ workspace = { id = 1 } })
        env.animations = function() return a end
        if enabled ~= nil then env.animations_enabled = function() return enabled end end
        A.new(env).announce()
        T.eq({ table.unpack(sent, 1, 2) }, { D, "hyprnux-scroll,1,0,0" }, "the axis and the scroll line first")
        return { table.unpack(sent, 3) }
    end

    T.test("desk_announce: a spring leaf is published as mass, stiffness, damping, after the axis and scroll lines", function()
        T.eq(motion(animations()), { "hyprnux-motion,workspaces,1,7,spring,1,500,44", "hyprnux-motion,windowsMove,1,3,spring,1,500,44" })
        -- the spring's own spelling of the damping is `dampening`; the speed of a spring is published as given
        local a = animations({ workspaces = { enabled = true, speed = 0.5, spring = "pop" } })
        a.curves.pop = { type = "spring", mass = 0.8, stiffness = 300, dampening = 22.5 }
        T.eq(motion(a)[1], "hyprnux-motion,workspaces,1,0.5,spring,0.8,300,22.5")
    end)

    T.test("desk_announce: a bezier leaf is published as its two control points, the speed as given", function()
        local a = animations({ windowsMove = { enabled = true, speed = 2.5, bezier = "slow" } })
        T.eq(motion(a)[2], "hyprnux-motion,windowsMove,1,2.5,bezier,0.05,0.7,0.1,1")
        a.curves.slow = { type = "bezier", points = { { 1, -0.1 }, { 0.7, 0.85 } } }
        T.eq(motion(a)[2], "hyprnux-motion,windowsMove,1,2.5,bezier,1,-0.1,0.7,0.85")
    end)

    T.test("desk_announce: numbers are plain decimals of at most nine digits: 3.0 is 3, a third is cut", function()
        local a = animations({ workspaces = { enabled = true, speed = 3.0, bezier = "slow" } })
        a.curves.slow = { type = "bezier", points = { { 1 / 3, 0.1 + 0.2 }, { 2, 0 } } }
        T.eq(motion(a)[1], "hyprnux-motion,workspaces,1,3,bezier,0.333333333,0.3,2,0")
    end)

    T.test("desk_announce: a leaf that is off, or Hyprland's animations off, publish on = 0 with the curve kept", function()
        local off = animations()
        off.workspaces.enabled = false
        T.eq(motion(off), { "hyprnux-motion,workspaces,0,7,spring,1,500,44", "hyprnux-motion,windowsMove,1,3,spring,1,500,44" })
        for _, value in ipairs({ false, 0, "false", "0" }) do
            T.eq(motion(animations(), value), { "hyprnux-motion,workspaces,0,7,spring,1,500,44", "hyprnux-motion,windowsMove,0,3,spring,1,500,44" }, tostring(value))
        end
        for _, value in ipairs({ true, 1, "true", "x" }) do
            T.eq(#motion(animations(), value), 2, tostring(value))
            T.eq(motion(animations(), value)[1], "hyprnux-motion,workspaces,1,7,spring,1,500,44", tostring(value))
        end
    end)

    T.test("desk_announce: a leaf that is off and not understood is published on its own, one that is on and not understood is not", function()
        local a = animations()
        a.workspaces = { enabled = false }
        a.windowsMove = { enabled = true, speed = 3 }                    -- no curve named
        T.eq(motion(a), { "hyprnux-motion,workspaces,0" })
        T.eq(motion(a, false), { "hyprnux-motion,workspaces,0", "hyprnux-motion,windowsMove,0" })
    end)

    T.test("desk_announce: a leaf, a curve or a number that is not understood publishes no line for that leaf, and never raises", function()
        local bad = {
            { "no table", nil },
            { "a string", "x" },
            { "no leaf", { curves = { springMove = SPRING } } },
            { "leaf not a table", { curves = { springMove = SPRING }, workspaces = "x", windowsMove = 4 } },
            { "enabled missing", { curves = { springMove = SPRING }, workspaces = { speed = 7, spring = "springMove" } } },
            { "enabled not a boolean", { curves = { springMove = SPRING }, workspaces = { enabled = 1, speed = 7, spring = "springMove" } } },
            { "curve not named", { curves = { springMove = SPRING }, workspaces = { enabled = true, speed = 7 } } },
            { "curve name not a string", { curves = { springMove = SPRING }, workspaces = { enabled = true, speed = 7, spring = 3 } } },
            { "curve unknown", { curves = {}, workspaces = { enabled = true, speed = 7, spring = "springMove" } } },
            { "no curves", { workspaces = { enabled = true, speed = 7, spring = "springMove" } } },
            { "a spring leaf naming a bezier", { curves = { slow = SLOW }, workspaces = { enabled = true, speed = 7, spring = "slow" } } },
            { "a bezier leaf naming a spring", { curves = { springMove = SPRING }, workspaces = { enabled = true, speed = 7, bezier = "springMove" } } },
            { "spring field missing", { curves = { springMove = { type = "spring", mass = 1, stiffness = 500 } }, workspaces = { enabled = true, speed = 7, spring = "springMove" } } },
            { "spring field a string", { curves = { springMove = { type = "spring", mass = "1", stiffness = 500, dampening = 44 } }, workspaces = { enabled = true, speed = 7, spring = "springMove" } } },
            { "speed missing", { curves = { springMove = SPRING }, workspaces = { enabled = true, spring = "springMove" } } },
            { "speed nan", { curves = { springMove = SPRING }, workspaces = { enabled = true, speed = 0 / 0, spring = "springMove" } } },
            { "speed infinite", { curves = { springMove = SPRING }, workspaces = { enabled = true, speed = math.huge, spring = "springMove" } } },
            { "speed with an exponent", { curves = { springMove = SPRING }, workspaces = { enabled = true, speed = 1e-7, spring = "springMove" } } },
            { "speed too large", { curves = { springMove = SPRING }, workspaces = { enabled = true, speed = 1e300, spring = "springMove" } } },
            { "one point", { curves = { slow = { type = "bezier", points = { { 0.05, 0.7 } } } }, workspaces = { enabled = true, speed = 7, bezier = "slow" } } },
            { "points missing", { curves = { slow = { type = "bezier" } }, workspaces = { enabled = true, speed = 7, bezier = "slow" } } },
            { "a point of one number", { curves = { slow = { type = "bezier", points = { { 0.05 }, { 0.1, 1 } } } }, workspaces = { enabled = true, speed = 7, bezier = "slow" } } },
            { "a curve of another type", { curves = { springMove = { type = "other" } }, workspaces = { enabled = true, speed = 7, spring = "springMove" } } },
        }
        for _, case in ipairs(bad) do
            local env, sent = world({ workspace = { id = 1 } })
            env.animations = function() return case[2] end
            A.new(env).announce()
            for _, line in ipairs(sent) do
                T.ok(not line:find("^hyprnux%-motion,workspaces"), case[1] .. ": " .. line)
            end
        end
        -- an environment that raises, and a publication that raises
        local env, sent = world({ workspace = { id = 1 } })
        env.animations = function() error("gone") end
        A.new(env).announce()
        T.eq(sent, { D, "hyprnux-scroll,1,0,0" })
        local env2, sent2 = world({ workspace = { id = 1 } })
        env2.animations = function() return animations() end
        env2.animations_enabled = function() error("gone") end
        A.new(env2).announce()
        T.eq(#sent2, 4, "the global switch failing means on")
        T.eq(sent2[3], "hyprnux-motion,workspaces,1,7,spring,1,500,44")
    end)

    T.test("desk_announce: an environment with no animations publishes no motion line", function()
        local env, sent = world({ workspace = { id = 2 } })
        A.new(env).announce()
        T.eq(sent, { D, "hyprnux-scroll,2,0,0" })
    end)

    T.test("desk_announce: the motion lines go out on announce only, never on a refresh", function()
        local env, sent, w = world({ workspace = scrolling(3), window = col(3, 0), windows = { col(3, 0), col(3, 1) } })
        env.animations = function() return animations() end
        local inst = A.new(env)
        inst.refresh()
        w.window = col(3, 1)
        inst.refresh()
        T.eq(sent, { D, "hyprnux-scroll,3,0,2", D, "hyprnux-scroll,3,1,2" })
        inst.announce()
        T.eq({ table.unpack(sent, 5) }, { D, "hyprnux-scroll,3,1,2", "hyprnux-motion,workspaces,1,7,spring,1,500,44",
            "hyprnux-motion,windowsMove,1,3,spring,1,500,44" })
    end)

    T.test("desk_announce: a change of the table or of the global switch is what the next announce says", function()
        local env, sent = world({ workspace = { id = 1 } })
        local a, on = animations(), true
        env.animations = function() return a end
        env.animations_enabled = function() return on end
        local inst = A.new(env)
        inst.announce()
        a.windowsMove = { enabled = true, speed = 1.5, bezier = "slow" }
        on = false
        inst.announce()
        T.eq({ table.unpack(sent, 5) }, { D, "hyprnux-scroll,1,0,0", "hyprnux-motion,workspaces,0,7,spring,1,500,44",
            "hyprnux-motion,windowsMove,0,1.5,bezier,0.05,0.7,0.1,1" })
    end)
end
