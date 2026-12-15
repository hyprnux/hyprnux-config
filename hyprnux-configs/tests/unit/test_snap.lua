-- Snap binds: defaults/binds/snap.lua, SUPER + ALT + the arrows, through hyprsim. The geometry itself
-- is tests/unit/test_zones.lua's; this file proves what the handler reads and dispatches. The sim
-- has no window: a test gives hl.get_active_window one (a plain table, the shape of Hyprland's
-- window object), a monitor handle from hyprsim (strict keys), and plays Hyprland's part between
-- two presses by applying what was dispatched to that window (float, move, resize; T.hyprland_apply
-- models the centred resize of a real Hyprland, so the geometry after a press is the real result).
return function(T)
    local SEL = "address:0xabc"
    local FLOAT = 'window.float{{action="toggle"}}'
    local LAYOUT = "event{hyprnux-layout}"

    -- Rectangles as { x, y, w, h } for eDP-1 of the default setup: 3840x2400 at scale 1.6 = 2400x1500,
    -- the bar 44 wide on the left, gaps_out 5, gaps_in 4 (8 between two zones).
    local LEFT, RIGHT = { 49, 5, 1169, 1490 }, { 1226, 5, 1169, 1490 }
    local TOP_LEFT, TOP_RIGHT = { 49, 5, 1169, 741 }, { 1226, 5, 1169, 741 }
    local BOTTOM_LEFT, BOTTOM_RIGHT = { 49, 754, 1169, 741 }, { 1226, 754, 1169, 741 }
    local MAX = { 49, 5, 2346, 1490 }
    local FREE = { 100, 80, 900, 700 } -- where the test's window starts

    local function move(r) return ('window.move{{window="%s",x=%d,y=%d}}'):format(SEL, r[1], r[2]) end
    local function resize(r) return ('window.resize{{window="%s",x=%d,y=%d}}'):format(SEL, r[3], r[4]) end
    -- What a press that places the window dispatches, without the first move (the one that prepares
    -- the centred resize, proven by its own tests below); `tiled`: the float toggle comes first.
    -- Where the window ends is proven by `geom(r.win)` after the press, through T.hyprland_apply.
    local function placed(r, tiled)
        local out = {}
        if tiled then out[1] = FLOAT end
        out[#out + 1] = resize(r)
        out[#out + 1] = move(r)
        out[#out + 1] = LAYOUT
        return out
    end
    local function geom(w) return { w.at.x, w.at.y, w.size.x, w.size.y } end

    -- Hyprland's part: the dispatchers change the window, with the centred resize of a real one.
    local settle = T.hyprland_apply

    -- A loaded config, a monitor handle and a tiled window at FREE on it. `o`: x, width, height,
    -- scale, reserved (a table the test may edit between presses).
    local function rig(o)
        o = o or {}
        local sim = T.sim()
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        local r = { sim = sim, reserved = o.reserved or { left = 44, top = 0, right = 0, bottom = 0 } }
        r.mon = T.hyprsim.handle("monitor", {
            name = "eDP-1", x = o.x or 0, y = 0, width = o.width or 3840, height = o.height or 2400,
            scale = o.scale or 1.6, reserved = r.reserved,
        })
        r.win = { address = "0xabc", floating = false, at = { x = 100, y = 80 }, size = { x = 900, y = 700 }, monitor = r.mon }
        sim.G.hl.get_active_window = function() return r.win end
        -- Presses SUPER + ALT + `arrow`; what it dispatched, after Hyprland applied it to the window.
        function r.press(arrow)
            local n = #sim.dispatched()
            sim.press("SUPER + ALT + " .. arrow)
            local out = {}
            for i = n + 1, #sim.dispatched() do out[#out + 1] = sim.dispatched()[i] end
            r.raw = out
            if r.win then settle(r.win, out) end
            return T.without_premove(out)
        end
        return r
    end

    T.test("snap: four binds, Window: Snap <arrow>, each on its own key", function()
        local sim = T.sim()
        T.ok(sim.load())
        local seen = {}
        for _, b in ipairs(sim.binds()) do
            if b.description:find("^Window: Snap ") then
                T.eq(b.dispatcher, "function", b.description)
                seen[b.description] = (seen[b.description] or 0) + 1
            end
        end
        T.eq(seen, { ["Window: Snap left"] = 1, ["Window: Snap right"] = 1, ["Window: Snap up"] = 1, ["Window: Snap down"] = 1 })
        for _, arrow in ipairs({ "Left", "Right", "Up", "Down" }) do
            T.eq(sim.press("SUPER + ALT + " .. arrow), { "function" }, arrow)
        end
        T.eq(sim.runtime_errors(), {}, "no window: no error")
    end)

    T.test("snap: the focus binds on the plain arrows stay as they were", function()
        local sim = T.sim()
        T.ok(sim.load())
        local n = #sim.dispatched()
        T.eq(sim.press("SUPER + Left"), { 'focus{{direction="l"}}' })
        T.eq(#sim.dispatched(), n + 1, "no snap, no move, no resize")
    end)

    T.test("snap: a tiled window is floated first, then placed, then the layout is told", function()
        local r = rig()
        T.eq(r.press("Left"), placed(LEFT, true))
        T.eq(r.win.floating, true)
        T.eq(geom(r.win), LEFT)
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: a floating window is not floated again", function()
        local r = rig()
        r.win.floating = true
        T.eq(r.press("Right"), placed(RIGHT, false))
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: Up from nowhere maximizes with the gaps; Down from nowhere does nothing", function()
        local r = rig()
        T.eq(r.press("Down"), {}, "hiding a window is another feature")
        T.eq(r.win.floating, false, "not even floated")
        T.eq(geom(r.win), FREE)
        T.eq(r.press("Up"), placed(MAX, true))
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: a tiled window is in no zone, even when its box is a zone's", function()
        local r = rig()
        r.win.at, r.win.size = { x = LEFT[1], y = LEFT[2] }, { x = LEFT[3], y = LEFT[4] }
        T.eq(r.press("Right"), placed(RIGHT, true), "the right half, not the way back")
        T.eq(r.press("Left"), placed(LEFT, false), "the way back is the box it had, which was the left half's")
    end)

    T.test("snap: the geometry before the first snap comes back with the opposite arrow", function()
        local r = rig()
        T.eq(r.press("Left"), placed(LEFT, true))
        T.eq(r.press("Right"), placed(FREE, false), "back, and not to the right half")
        T.eq(geom(r.win), FREE)
        -- the memory was used: from the free window the same arrow starts over
        T.eq(r.press("Right"), placed(RIGHT, false))
        T.eq(r.press("Left"), placed(FREE, false))
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: Up then Down gives the window back its geometry; Left from the middle of a zone stays", function()
        local r = rig()
        T.eq(r.press("Up"), placed(MAX, true))
        T.eq(r.press("Up"), {}, "already maximized")
        T.eq(r.press("Down"), placed(FREE, false))
        T.eq(geom(r.win), FREE)
        T.eq(r.press("Left"), placed(LEFT, false))
        T.eq(r.press("Left"), {}, "already the left half: the screen's edge")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: through the quarters the memory stays the geometry before the first snap", function()
        local r = rig()
        T.eq(r.press("Left"), placed(LEFT, true))
        T.eq(r.press("Up"), placed(TOP_LEFT, false))
        T.eq(r.press("Right"), placed(TOP_RIGHT, false))
        T.eq(r.press("Down"), placed(RIGHT, false), "back to the half")
        T.eq(r.press("Down"), placed(BOTTOM_RIGHT, false))
        T.eq(r.press("Left"), placed(BOTTOM_LEFT, false))
        T.eq(r.press("Down"), {}, "the bottom edge")
        T.eq(r.press("Up"), placed(LEFT, false))
        T.eq(r.press("Right"), placed(FREE, false), "the geometry from before the very first snap")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: a window moved by hand since the last snap is remembered where it is now", function()
        local r = rig()
        T.eq(r.press("Left"), placed(LEFT, true))
        r.win.at, r.win.size = { x = 300, y = 200 }, { x = 640, y = 480 } -- dragged out of the zone
        T.eq(r.press("Up"), placed(MAX, false))
        T.eq(r.press("Down"), placed({ 300, 200, 640, 480 }, false), "the last place before the zone, not the first one")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: within 2 pixels of a zone still counts as in it", function()
        local r = rig()
        r.win.floating = true
        r.win.at, r.win.size = { x = LEFT[1] + 2, y = LEFT[2] - 2 }, { x = LEFT[3] - 2, y = LEFT[4] + 2 }
        T.eq(r.press("Up"), placed(TOP_LEFT, false), "a half moves up to its quarter")
        r.win.at, r.win.size = { x = LEFT[1] + 3, y = LEFT[2] }, { x = LEFT[3], y = LEFT[4] }
        T.eq(r.press("Up"), placed(MAX, false), "3 pixels off: in no zone")
    end)

    T.test("snap: the reserved area is read at every press, a bar can change side between two", function()
        local r = rig()
        T.eq(r.press("Left"), placed(LEFT, true))
        -- The bar leaves the left edge and a panel takes 40 pixels at the top.
        r.reserved.left, r.reserved.top = 0, 40
        -- usable area 2400x1460 from y 40: halves 1191 wide, the right one at 5 + 1191 + 8
        local right = { 1204, 45, 1191, 1450 }
        T.eq(r.press("Right"), placed(right, false), "the old left half is in no zone now")
        T.eq(r.press("Up"), placed({ 1204, 45, 1191, 721 }, false))
        T.eq(r.press("Left"), placed({ 5, 45, 1191, 721 }, false))
        -- A dock takes 100 pixels at the bottom: the window fills no zone of the new area any more.
        r.reserved.bottom = 100
        T.eq(r.press("Down"), {}, "in no zone: nothing to move down to")
        T.eq(r.press("Up"), placed({ 5, 45, 2390, 1350 }, false), "maximized inside what the dock left")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: the gaps are read at every press: gaps_out as a number, a list or a table, gaps_in", function()
        local r = rig({ width = 1920, height = 1080, scale = 1, reserved = {} })
        local get = r.sim.G.hl.get_config
        local out, inner
        r.sim.G.hl.get_config = function(key)
            if key == "general:gaps_out" then return out end
            if key == "general:gaps_in" then return inner end
            return get(key)
        end
        r.win.floating = true
        out, inner = 0, 0
        T.eq(r.press("Left"), placed({ 0, 0, 960, 1080 }, false), "no gap: a plain half")
        out, inner = { top = 1, right = 2, bottom = 3, left = 4 }, 6
        -- width 1920 - 4 - 2 = 1914, 12 between the zones: 951 each; height 1080 - 1 - 3 = 1076
        T.eq(r.press("Right"), placed({ 967, 1, 951, 1076 }, false), "a table of four sides")
        out, inner = { 5, 10 }, 4
        -- CSS list: 5 above and below, 10 on the sides; 1900 - 8 = 1892, 946 each
        T.eq(r.press("Left"), placed({ 10, 5, 946, 1070 }, false), "a list of two")
        out, inner = "20 10", { 3, 1 }
        -- 20 above and below, 10 on the sides: 1900 wide, 1040 high; inner 3 above and below and 1
        -- on the sides: 2 and 6 between the zones, so 949 wide each
        T.eq(r.press("Right"), placed({ 10 + 949 + 2, 20, 949, 1040 }, false), "a text, a list of two for gaps_in")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: the zones at the edges of the gaps desktop sync may write (0 and 64)", function()
        -- A fresh floating window each time: an arrow pressed from a zone is another case (zones.next).
        local function with_gaps(gaps)
            local r = rig({ width = 1920, height = 1080, scale = 1, reserved = {} })
            local get = r.sim.G.hl.get_config
            r.sim.G.hl.get_config = function(key)
                if key == "general:gaps_out" or key == "general:gaps_in" then return gaps end
                return get(key)
            end
            r.win.floating = true
            return r
        end
        -- 1920 - 2 * 64 = 1792 wide, 128 between the zones: 832 each; 1080 - 128 = 952 high
        local r = with_gaps(64)
        T.eq(r.press("Left"), placed({ 64, 64, 832, 952 }, false), "gaps 64, the left half")
        T.eq(r.sim.runtime_errors(), {})
        r = with_gaps(64)
        T.eq(r.press("Right"), placed({ 64 + 832 + 128, 64, 832, 952 }, false), "gaps 64, the right half")
        T.eq(r.sim.runtime_errors(), {})
        r = with_gaps(0)
        T.eq(r.press("Left"), placed({ 0, 0, 960, 1080 }, false), "gaps 0")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: gaps that cannot be read fall back to the defaults of the config", function()
        local r = rig({ width = 1920, height = 1080, scale = 1, reserved = {} })
        r.win.floating = true
        r.sim.G.hl.get_config = function() error("gone") end
        -- gaps_out 5, gaps_in 4: 1910 - 8 = 1902, 951 each; the right one at 5 + 951 + 8
        T.eq(r.press("Right"), placed({ 964, 5, 951, 1070 }, false))
        r.sim.G.hl.get_config = function() return nil end
        -- Options that read nil give the same zones: the window is still in the right half, so Left
        -- is the way back.
        T.eq(r.press("Left"), placed(FREE, false))
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: a monitor that does not start at the origin, with no bar", function()
        local r = rig({ x = 2400, width = 1920, height = 1080, scale = 1, reserved = {} })
        r.win.floating = true
        r.win.at = { x = 2500, y = 80 }
        T.eq(r.press("Left"), placed({ 2405, 5, 951, 1070 }, false))
        T.eq(r.press("Up"), placed({ 2405, 5, 951, 531 }, false))
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: a monitor that reads no reserved area and no scale: nothing reserved, scale 1", function()
        local r = rig({ width = 1920, height = 1080, scale = 1, reserved = {} })
        r.win.floating = true
        T.eq(r.press("Up"), placed({ 5, 5, 1910, 1070 }, false))
        r.mon = T.hyprsim.handle("monitor", { name = "DP-1", x = 0, y = 0, width = 1920, height = 1080 })
        r.win.monitor = r.mon
        r.win.at, r.win.size = { x = 10, y = 10 }, { x = 400, y = 300 }
        T.eq(r.press("Up"), placed({ 5, 5, 1910, 1070 }, false), "reserved and scale read nil")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: the window's own monitor decides, else the active one", function()
        local r = rig({ width = 1920, height = 1080, scale = 1, reserved = {} })
        r.win.floating = true
        local other = T.hyprsim.handle("monitor", { name = "DP-2", x = 5000, y = 0, width = 1000, height = 600, scale = 1, reserved = {} })
        r.win.monitor = other
        -- 1000 - 10 = 990, 8 between: 491 each; 600 - 10 = 590
        T.eq(r.press("Left"), placed({ 5005, 5, 491, 590 }, false))
        r.win.monitor = nil
        r.sim.G.hl.get_active_monitor = function() return r.mon end
        T.eq(r.press("Left"), placed({ 5, 5, 951, 1070 }, false), "the active monitor")
        r.sim.G.hl.get_active_monitor = function() return nil end
        T.eq(r.press("Right"), {}, "no monitor at all")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: nothing happens with no window, or one that cannot be read", function()
        local r = rig()
        r.win = nil
        T.eq(r.press("Left"), {})
        T.eq(r.press("Up"), {})
        r.win = { address = "0xabc", floating = false, at = { x = 1, y = 2 }, size = { x = 3, y = 4 } }
        r.win.address = nil
        r.sim.G.hl.get_active_monitor = function() return r.mon end
        T.eq(r.press("Left"), {}, "no address")
        r.win = { address = "not an address", floating = false, at = { x = 1, y = 2 }, size = { x = 3, y = 4 }, monitor = r.mon }
        T.eq(r.press("Left"), {}, "an address that cannot be a selector")
        r.win = { address = "0xabc", floating = "yes", at = { x = 1, y = 2 }, size = { x = 3, y = 4 }, monitor = r.mon }
        T.eq(r.press("Left"), {}, "floating is not a boolean")
        r.win = { address = "0xabc", floating = false, size = { x = 3, y = 4 }, monitor = r.mon }
        T.eq(r.press("Left"), {}, "no position")
        r.sim.G.hl.get_active_window = function() error("gone") end
        T.eq(r.press("Left"), {}, "the call fails")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: the address is a selector with or without the 0x, in any case", function()
        local r = rig()
        r.win.address = "ABC"
        T.eq(r.press("Left"), placed(LEFT, true))
        r.win.address = "0XABC"
        r.win.floating = true
        T.eq(r.press("Right"), placed(FREE, false), "the same window: the same memory")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: each window has its own memory", function()
        local r = rig()
        local first = r.win
        T.eq(r.press("Left"), placed(LEFT, true))
        local second = { address = "0xdef", floating = false, at = { x = 700, y = 300 }, size = { x = 500, y = 400 }, monitor = r.mon }
        r.win = second
        local n = #r.sim.dispatched()
        r.sim.press("SUPER + ALT + Up")
        local out = {}
        for i = n + 1, #r.sim.dispatched() do out[#out + 1] = r.sim.dispatched()[i] end
        settle(second, out)
        T.eq(out[1], FLOAT)
        T.eq(geom(second), MAX)
        r.win = first
        T.eq(r.press("Right"), placed(FREE, false), "the first window's own geometry")
        r.win = second
        n = #r.sim.dispatched()
        r.sim.press("SUPER + ALT + Down")
        T.eq(r.sim.dispatched()[n + 3], 'window.move{{window="address:0xdef",x=700,y=300}}', "the second window's own, the last move")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: a closed window leaves no entry: the way back is then the middle of the monitor", function()
        local r = rig()
        T.eq(r.press("Left"), placed(LEFT, true))
        -- The window closes and a new one gets the same address.
        r.sim.emit("window.close", { address = "0xabc" })
        r.win.floating = true
        r.win.at, r.win.size = { x = LEFT[1], y = LEFT[2] }, { x = LEFT[3], y = LEFT[4] }
        -- three fifths of 2346x1490 = 1407x894, centered from (49, 5)
        local middle = { 518, 303, 1407, 894 }
        T.eq(r.press("Right"), placed(middle, false))
        T.eq(r.press("Right"), placed(RIGHT, false), "the entry was used up: the fresh geometry is kept now")
        T.eq(r.press("Left"), placed(middle, false), "from the right half: back to what it was")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: window.destroy drops the entry too, and another window's close leaves it", function()
        local r = rig()
        T.eq(r.press("Up"), placed(MAX, true))
        r.sim.emit("window.close", { address = "0xdef" })
        r.sim.emit("window.destroy", { address = "0x1" })
        r.sim.emit("window.close", {})
        r.sim.emit("window.close", nil)
        T.eq(r.press("Down"), placed(FREE, false), "still remembered")
        T.eq(r.press("Up"), placed(MAX, false))
        r.sim.emit("window.destroy", { address = "0xabc" })
        T.eq(r.press("Down"), placed({ 518, 303, 1407, 894 }, false))
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: without hl.dsp.event the window is still placed, no layout event", function()
        local r = rig()
        r.sim.G.hl.dsp.event = nil
        local want = placed(LEFT, true)
        table.remove(want)
        T.eq(r.press("Left"), want)
        T.eq(r.sim.runtime_errors(), {})
    end)

    -- An exact resize keeps the centre of a floating window (T.hyprland_apply): the window is moved
    -- to where the resize brings its corner onto the rectangle, resized, then moved exactly.
    local function bench(o)
        o = o or {}
        local r = rig({ x = o.x, width = 1920, height = 1080, scale = 1, reserved = {} })
        r.win.floating = true
        r.win.at, r.win.size = o.at or { x = 680, y = 500 }, o.size or { x = 640, y = 400 }
        return r
    end

    T.test("snap: growing, a move for the centred resize, the resize, then the exact move", function()
        local r = bench()
        -- the left half is 5,5 951x1070: half the growth is 155.5 across and 335 down, rounded up
        local left = { 5, 5, 951, 1070 }
        T.eq(r.press("Left"), placed(left, false))
        T.eq(r.raw, { move({ 5 + 156, 5 + 335 }), resize(left), move(left), LAYOUT })
        T.eq(geom(r.win), left, "exactly the rectangle, size included")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: shrinking, the first move is the corner of the rectangle itself", function()
        local r = bench({ at = { x = 300, y = 0 }, size = { x = 1200, y = 1200 } })
        local left = { 5, 5, 951, 1070 }
        T.eq(r.press("Left"), placed(left, false))
        T.eq(r.raw, { move(left), resize(left), move(left), LAYOUT })
        T.eq(geom(r.win), left)
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: the bench window, 640x400, ends exactly on every zone", function()
        for _, arrow in ipairs({ "Left", "Right", "Up" }) do
            local r = bench()
            local want = ({ Left = { 5, 5, 951, 1070 }, Right = { 964, 5, 951, 1070 }, Up = { 5, 5, 1910, 1070 } })[arrow]
            T.eq(r.press(arrow), placed(want, false), arrow)
            T.eq(geom(r.win), want, arrow)
        end
        local r = bench()
        T.eq(r.press("Left"), placed({ 5, 5, 951, 1070 }, false))
        T.eq(r.press("Up"), placed({ 5, 5, 951, 531 }, false))
        T.eq(geom(r.win), { 5, 5, 951, 531 }, "a quarter, from the half")
        T.eq(r.press("Right"), placed({ 964, 5, 951, 531 }, false))
        T.eq(geom(r.win), { 964, 5, 951, 531 })
        T.eq(r.press("Down"), placed({ 964, 5, 951, 1070 }, false), "back to the half, taller")
        T.eq(geom(r.win), { 964, 5, 951, 1070 })
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: the way back lands on the exact geometry it had, size included", function()
        local r = bench({ at = { x = 681, y = 501 }, size = { x = 641, y = 401 } })
        T.eq(r.press("Left"), placed({ 5, 5, 951, 1070 }, false))
        T.eq(geom(r.win), { 5, 5, 951, 1070 })
        T.eq(r.press("Right"), placed({ 681, 501, 641, 401 }, false))
        T.eq(geom(r.win), { 681, 501, 641, 401 })
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: a monitor on negative coordinates keeps the exact size too", function()
        local r = bench({ x = -1920, at = { x = -1500, y = 100 } })
        local left = { -1915, 5, 951, 1070 }
        T.eq(r.press("Left"), placed(left, false))
        T.eq(geom(r.win), left)
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap: a tiled window is placed from the size it has once floated", function()
        local r = bench()
        local sim, base = r.sim, r.win
        base.floating = false
        local n = #sim.dispatched()
        -- Floating gives the window its own size: a live read, 500x300 only after the toggle.
        r.win = setmetatable({}, { __index = function(_, k)
            if k == "size" then
                for i = n + 1, #sim.dispatched() do
                    if sim.dispatched()[i] == FLOAT then return { x = 500, y = 300 } end
                end
            end
            return base[k]
        end })
        sim.press("SUPER + ALT + Left")
        local out = {}
        for i = n + 1, #sim.dispatched() do out[#out + 1] = sim.dispatched()[i] end
        local left = { 5, 5, 951, 1070 }
        -- 451 wider (225.5 each side) and 770 taller: the corner is moved 226 and 385 first
        T.eq(out, { FLOAT, move({ 5 + 226, 5 + 385 }), resize(left), move(left), LAYOUT })
        T.eq(sim.runtime_errors(), {})
    end)
end
