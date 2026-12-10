-- The snap drag, Lua side: defaults/binds/snap_preview.lua. The plugin hyprsnapedge names the zone
-- the pointer is over (event hyprsnapedge.zone(window, monitor, name)); the handler turns the name
-- into the rectangle lib/zones.lua gives and hands it to the plugin's preview(), or calls
-- preview_off(). When the drag ends (event hyprsnapedge.drop(window, monitor, name)) the window is
-- placed in that same rectangle with the dispatchers of the snap binds, or left alone when the
-- name is none. The geometry itself is test_zones.lua's, the snap binds' test_snap.lua's. The plugin
-- is the double of hyprsim (plugins = { "hyprsnapedge" }): every call on hl.plugin.hyprsnapedge is
-- recorded, and sim.emit plays the plugin's event. Written to run under tests/unit/run.lua (Lua 5.5).
return function(T)
    local Z = assert(loadfile(T.base .. "/lib/zones.lua"))()
    local PLUGIN = { "hyprsnapedge" }

    -- The rectangles of test_snap.lua: eDP-1 of the default setup, 3840x2400 at scale 1.6 =
    -- 2400x1500, the bar 44 wide on the left, gaps_out 5, gaps_in 4 (8 between two zones).
    local RECT = {
        left = { 49, 5, 1169, 1490 }, right = { 1226, 5, 1169, 1490 },
        top = { 49, 5, 2346, 1490 }, -- the maximized window
        tl = { 49, 5, 1169, 741 }, tr = { 1226, 5, 1169, 741 },
        bl = { 49, 754, 1169, 741 }, br = { 1226, 754, 1169, 741 },
    }

    -- A loaded config with the plugin there, and a monitor handle. `reserved` is a table the test
    -- may edit between two events: the handle reads it each time.
    local function rig(opts)
        opts = opts or {}
        local sim = T.sim({ plugins = opts.plugins })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        local r = { sim = sim, reserved = { left = 44, top = 0, right = 0, bottom = 0 } }
        r.mon = T.hyprsim.handle("monitor", {
            name = "eDP-1", x = 0, y = 0, width = 3840, height = 2400, scale = 1.6, reserved = r.reserved,
        })
        -- A floating window with a box, on that monitor: what the drop event and the arrows read.
        r.win = { address = "0xabc", floating = true, at = { x = 100, y = 80 }, size = { x = 900, y = 700 }, monitor = r.mon }
        return r
    end

    -- Every call made on hl.plugin.hyprsnapedge so far: { "preview", "eDP-1", x, y, w, h }.
    local function plugin_calls(sim)
        local out = {}
        for _, c in ipairs(sim.calls()) do
            if c.fn:find("^plugin%.hyprsnapedge%.") then
                out[#out + 1] = { c.fn:match("[^.]+$"), table.unpack(c.args) }
            end
        end
        return out
    end

    -- Plays one zone event, and returns what the handler called on the plugin because of it.
    local function emit(r, window, monitor, name)
        local before = #plugin_calls(r.sim)
        r.sim.emit("hyprsnapedge.zone", window, monitor, name)
        local all, out = plugin_calls(r.sim), {}
        for i = before + 1, #all do out[#out + 1] = all[i] end
        return out
    end

    local function preview_of(rect) return { "preview", "eDP-1", rect[1], rect[2], rect[3], rect[4] } end

    -- What was dispatched after the first `n` dispatches.
    local function since(r, n)
        local all, out = r.sim.dispatched(), {}
        for i = n + 1, #all do out[#out + 1] = all[i] end
        return out
    end

    -- What a placement dispatches, by the window's address, without the first move (the one that
    -- prepares the centred resize, proven by test_snap.lua): the resize, the exact move, then the
    -- layout event (as for a snap by key). Where the window ends is `geom(window)` after the event,
    -- through T.hyprland_apply, which models the centred resize of a real Hyprland.
    local SEL, LAYOUT = "address:0xabc", "event{hyprnux-layout}"
    local function placed(rect)
        return {
            ('window.resize{{window="%s",x=%d,y=%d}}'):format(SEL, rect[3], rect[4]),
            ('window.move{{window="%s",x=%d,y=%d}}'):format(SEL, rect[1], rect[2]),
            LAYOUT,
        }
    end
    local function geom(w) return { w.at.x, w.at.y, w.size.x, w.size.y } end

    -- Hyprland's part: the dispatchers change the window.
    local settle = T.hyprland_apply

    -- Plays one drop event, and returns what it dispatched (the first move left out), after Hyprland
    -- applied it to the window. `r.raw` keeps everything it dispatched.
    local function drop(r, window, monitor, name)
        local n = #r.sim.dispatched()
        r.sim.emit("hyprsnapedge.drop", window, monitor, name)
        local out = since(r, n)
        r.raw = out
        if type(window) == "table" then settle(window, out) end
        return T.without_premove(out)
    end

    -- Presses SUPER + ALT + `arrow` on the same window, likewise.
    local function press(r, arrow)
        local n = #r.sim.dispatched()
        r.sim.press("SUPER + ALT + " .. arrow)
        local out = since(r, n)
        r.raw = out
        settle(r.win, out)
        return T.without_premove(out)
    end

    ------------------------------------------------------------------ every name gives its rectangle
    for _, name in ipairs({ "left", "right", "top", "tl", "tr", "bl", "br" }) do
        T.test("snap preview: the name " .. name .. " previews the rectangle zones.rect gives its zone", function()
            local r = rig({ plugins = PLUGIN })
            T.eq(emit(r, r.win, r.mon, name), { preview_of(RECT[name]) })
            T.eq(r.sim.runtime_errors(), {})
            -- And it is the rectangle of the pure module, for the area and gaps of this monitor.
            local zone = Z.PLUGIN_ZONES[name]
            local rect = Z.rect(zone, Z.area({ x = 0, y = 0, w = 2400, h = 1500, reserved = r.reserved }),
                { left = 5, top = 5, right = 5, bottom = 5, inner_x = 8, inner_y = 8 })
            T.eq(RECT[name], { rect.x, rect.y, rect.w, rect.h })
        end)
    end

    T.test("snap preview: none turns the preview off and asks for no rectangle", function()
        local r = rig({ plugins = PLUGIN })
        T.eq(emit(r, r.win, r.mon, "none"), { { "preview_off" } })
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap preview: the monitor's name is the one the event gave, with its own box", function()
        local r = rig({ plugins = PLUGIN })
        local second = T.hyprsim.handle("monitor", {
            name = "HDMI-A-1", x = 2400, y = 0, width = 1920, height = 1080, scale = 1, reserved = {},
        })
        -- Layout pixels of the whole layout, as zones.rect gives them: the second screen starts at
        -- x 2400, nothing reserved, 1910 wide inside the gaps, 8 between the halves: 951 for the left.
        T.eq(emit(r, r.win, second, "left"), { { "preview", "HDMI-A-1", 2405, 5, 951, 1070 } })
        T.eq(r.sim.runtime_errors(), {})
    end)

    ------------------------------------------------------------------ read at the moment of the event
    T.test("snap preview: the reserved area is read at every event, never kept", function()
        local r = rig({ plugins = PLUGIN })
        T.eq(emit(r, r.win, r.mon, "left"), { preview_of(RECT.left) })
        -- The bar moves from the left to the top in the middle of the drag.
        r.reserved.left, r.reserved.top = 0, 40
        T.eq(emit(r, r.win, r.mon, "left"), { { "preview", "eDP-1", 5, 45, 1191, 1450 } })
        -- And back.
        r.reserved.left, r.reserved.top = 44, 0
        T.eq(emit(r, r.win, r.mon, "left"), { preview_of(RECT.left) })
    end)

    T.test("snap preview: the gaps are read at every event too", function()
        local r = rig({ plugins = PLUGIN })
        local gaps = 5
        r.sim.G.hl.get_config = function(key)
            if key == "general:gaps_out" then return gaps end
            if key == "general:gaps_in" then return 0 end
        end
        T.eq(emit(r, r.win, r.mon, "top"), { { "preview", "eDP-1", 49, 5, 2346, 1490 } })
        gaps = 0
        T.eq(emit(r, r.win, r.mon, "top"), { { "preview", "eDP-1", 44, 0, 2356, 1500 } })
    end)

    ------------------------------------------------------------------ what it does not understand
    T.test("snap preview: an unknown name, or a name that is not a text, turns the preview off", function()
        local r = rig({ plugins = PLUGIN })
        for _, name in ipairs({ "bogus", "", "LEFT", "left ", "top_left", "max", "free", "tl,tr", "0" }) do
            T.eq(emit(r, r.win, r.mon, name), { { "preview_off" } }, "name " .. ("%q"):format(name))
        end
        T.eq(emit(r, r.win, r.mon, nil), { { "preview_off" } }, "no name")
        T.eq(emit(r, r.win, r.mon, 5), { { "preview_off" } }, "a number")
        T.eq(emit(r, r.win, r.mon, true), { { "preview_off" } }, "a boolean")
        T.eq(emit(r, r.win, r.mon, {}), { { "preview_off" } }, "a table")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap preview: a missing, expired or unreadable monitor turns the preview off, with no error", function()
        local r = rig({ plugins = PLUGIN })
        T.eq(emit(r, r.win, nil, "left"), { { "preview_off" } }, "no monitor")
        T.eq(emit(r, r.win, "eDP-1", "left"), { { "preview_off" } }, "a text, not a monitor")
        T.eq(emit(r, r.win, {}, "left"), { { "preview_off" } }, "a table with nothing")
        local gone = T.hyprsim.handle("monitor", { name = "DP-9", x = 0, y = 0, width = 100, height = 100 })
        T.hyprsim.expire(gone)
        T.eq(emit(r, r.win, gone, "left"), { { "preview_off" } }, "an unplugged monitor")
        -- A monitor the object knows by name only: no box to compute on.
        local bare = T.hyprsim.handle("monitor", { name = "DP-8" })
        T.eq(emit(r, r.win, bare, "left"), { { "preview_off" } }, "a monitor with no size")
        T.eq(emit(r, nil, r.mon, "left"), { preview_of(RECT.left) }, "the window is not needed")
        T.eq(r.sim.runtime_errors(), {})
    end)

    ------------------------------------------------------------------ the plugin's own settings
    T.test("snap preview: the plugin gets the band and the corner of zones.lua, once, at load", function()
        local r = rig({ plugins = PLUGIN })
        T.eq(plugin_calls(r.sim), { { "configure", Z.BAND, Z.CORNER } })
        T.eq(Z.BAND, 16)
        T.eq(Z.CORNER, 96)
    end)

    T.test("snap preview: one subscription to the zone event and one to the drop", function()
        local r = rig({ plugins = PLUGIN })
        T.eq(#r.sim.events()["hyprsnapedge.zone"], 1)
        T.eq(#r.sim.events()["hyprsnapedge.drop"], 1)
    end)

    T.test("snap preview: a reload connects again in the new state, once", function()
        local r = rig({ plugins = PLUGIN })
        T.ok(r.sim.load())
        T.eq(#r.sim.events()["hyprsnapedge.zone"], 1, "one subscription after the reload, not two")
        T.eq(#r.sim.events()["hyprsnapedge.drop"], 1, "one drop subscription after the reload, not two")
        T.eq(plugin_calls(r.sim), { { "configure", Z.BAND, Z.CORNER } })
        T.eq(emit(r, r.win, r.mon, "right"), { preview_of(RECT.right) })
        -- The release works in the new state too: the window is where the zone event's rectangle is.
        T.eq(drop(r, r.win, r.mon, "right"), placed(RECT.right))
    end)

    ------------------------------------------------------------------ the release places the window
    for _, name in ipairs({ "left", "right", "top", "tl", "tr", "bl", "br" }) do
        T.test("snap preview: released over " .. name .. ", the window takes the rectangle the preview showed", function()
            local r = rig({ plugins = PLUGIN })
            local shown = emit(r, r.win, r.mon, name)
            T.eq(shown, { preview_of(RECT[name]) })
            -- A resize and a move of the window by its address, then the layout event, like a snap by key.
            T.eq(drop(r, r.win, r.mon, name), placed(RECT[name]))
            T.eq(#r.raw, 4, "a move to prepare the centred resize, the resize, the exact move, the layout event")
            -- After a Hyprland that keeps the centre in a resize, the box is exactly the rectangle.
            T.eq(geom(r.win), RECT[name], "the window ends on the rectangle, size included")
            -- And the rectangle is the one of the preview, number for number.
            local p = shown[1]
            T.eq({ p[3], p[4], p[5], p[6] }, RECT[name])
            T.eq(r.sim.runtime_errors(), {})
        end)
    end

    T.test("snap preview: released over none, nothing is dispatched and the window stays", function()
        local r = rig({ plugins = PLUGIN })
        T.eq(drop(r, r.win, r.mon, "none"), {})
        T.eq(r.sim.runtime_errors(), {})
        -- Not even after a drag that showed a zone first: none is the last word.
        emit(r, r.win, r.mon, "left")
        emit(r, r.win, r.mon, "none")
        T.eq(drop(r, r.win, r.mon, "none"), {})
    end)

    T.test("snap preview: the release is placed on the monitor of the event, with its own box", function()
        local r = rig({ plugins = PLUGIN })
        local second = T.hyprsim.handle("monitor", {
            name = "HDMI-A-1", x = 2400, y = 0, width = 1920, height = 1080, scale = 1, reserved = {},
        })
        -- The window's own monitor is the first one (rig): the event's decides, as for the preview.
        T.eq(drop(r, r.win, second, "left"), placed({ 2405, 5, 951, 1070 }))
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap preview: the area and the gaps are read at the release, never kept", function()
        local r = rig({ plugins = PLUGIN })
        T.eq(drop(r, r.win, r.mon, "left"), placed(RECT.left))
        r.reserved.left, r.reserved.top = 0, 40 -- the bar changes side between two drags
        T.eq(drop(r, r.win, r.mon, "left"), placed({ 5, 45, 1191, 1450 }))
        r.sim.G.hl.get_config = function(key)
            if key == "general:gaps_out" then return 0 end
            if key == "general:gaps_in" then return 0 end
        end
        T.eq(drop(r, r.win, r.mon, "top"), placed({ 0, 40, 2400, 1460 }))
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap preview: a window that is not floating is never placed, floated or moved", function()
        local r = rig({ plugins = PLUGIN })
        for _, floating in ipairs({ false, "yes", 1 }) do
            r.win.floating = floating
            T.eq(drop(r, r.win, r.mon, "left"), {}, "floating = " .. tostring(floating))
        end
        r.win.floating = nil
        T.eq(drop(r, r.win, r.mon, "left"), {}, "floating unknown")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap preview: an unknown name, or a name that is not a text, places nothing", function()
        local r = rig({ plugins = PLUGIN })
        for _, name in ipairs({ "bogus", "", "LEFT", "left ", "top_left", "max", "free", "tl,tr", "0" }) do
            T.eq(drop(r, r.win, r.mon, name), {}, "name " .. ("%q"):format(name))
        end
        T.eq(drop(r, r.win, r.mon, nil), {}, "no name")
        T.eq(drop(r, r.win, r.mon, 5), {}, "a number")
        T.eq(drop(r, r.win, r.mon, true), {}, "a boolean")
        T.eq(drop(r, r.win, r.mon, {}), {}, "a table")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap preview: a missing or unreadable monitor or window places nothing, with no error", function()
        local r = rig({ plugins = PLUGIN })
        T.eq(drop(r, r.win, nil, "left"), {}, "no monitor: the window's own (rig) is not used instead")
        T.eq(drop(r, r.win, "eDP-1", "left"), {}, "a text, not a monitor")
        T.eq(drop(r, r.win, {}, "left"), {}, "a table with nothing")
        local gone = T.hyprsim.handle("monitor", { name = "DP-9", x = 0, y = 0, width = 100, height = 100 })
        T.hyprsim.expire(gone)
        T.eq(drop(r, r.win, gone, "left"), {}, "an unplugged monitor")
        T.eq(drop(r, r.win, T.hyprsim.handle("monitor", { name = "DP-8" }), "left"), {}, "a monitor with no size")
        T.eq(drop(r, nil, r.mon, "left"), {}, "no window")
        T.eq(drop(r, "0xabc", r.mon, "left"), {}, "a text, not a window")
        T.eq(drop(r, {}, r.mon, "left"), {}, "a window with nothing")
        T.eq(drop(r, { address = "0xabc", floating = true, size = { x = 3, y = 4 } }, r.mon, "left"), {}, "no position")
        T.eq(drop(r, { address = "0xabc", floating = true, at = { x = 3, y = 4 } }, r.mon, "left"), {}, "no size")
        T.eq(drop(r, { address = "not an address", floating = true, at = { x = 1, y = 2 }, size = { x = 3, y = 4 } },
            r.mon, "left"), {}, "an address that cannot be a selector")
        T.eq(drop(r, { floating = true, at = { x = 1, y = 2 }, size = { x = 3, y = 4 } }, r.mon, "left"), {}, "no address")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap preview: a dispatcher that fails in the release leaves no error behind", function()
        local r = rig({ plugins = PLUGIN })
        r.sim.G.hl.dispatch = function() error("gone") end
        r.sim.emit("hyprsnapedge.drop", r.win, r.mon, "left")
        T.eq(r.sim.runtime_errors(), {})
    end)

    ------------------------------------------------------------------ the way back, shared with the keyboard
    T.test("snap preview: the geometry before a release is the one the arrows give back", function()
        local r = rig({ plugins = PLUGIN })
        r.sim.G.hl.get_active_window = function() return r.win end
        local free = { 100, 80, 900, 700 }
        T.eq(drop(r, r.win, r.mon, "tl"), placed(RECT.tl))
        T.eq(geom(r.win), RECT.tl)
        -- Down from the top-left quarter is the left half, Up from it the half again, and the way
        -- back is the geometry from before the drop: one memory for the drag and the keys.
        T.eq(press(r, "Down"), placed(RECT.left))
        T.eq(press(r, "Right"), placed(free), "back to where the window was dropped from, not to the right half")
        T.eq(geom(r.win), free)
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap preview: released from a zone into another the memory stays; a window moved by hand gives its own place", function()
        local r = rig({ plugins = PLUGIN })
        r.sim.G.hl.get_active_window = function() return r.win end
        T.eq(drop(r, r.win, r.mon, "left"), placed(RECT.left))
        -- Dragged and released over the right half: the window is outside every zone while it is
        -- dragged, so its geometry then is what comes back.
        r.win.at, r.win.size = { x = 1500, y = 300 }, { x = 640, y = 480 }
        T.eq(drop(r, r.win, r.mon, "right"), placed(RECT.right))
        T.eq(press(r, "Left"), placed({ 1500, 300, 640, 480 }), "the last place before the zone")
        -- A window that fills a zone is in it: released over another zone it keeps the older memory.
        T.eq(drop(r, r.win, r.mon, "bl"), placed(RECT.bl))
        r.win.at, r.win.size = { x = RECT.bl[1], y = RECT.bl[2] }, { x = RECT.bl[3], y = RECT.bl[4] }
        T.eq(drop(r, r.win, r.mon, "br"), placed(RECT.br))
        T.eq(press(r, "Left"), placed(RECT.bl))
        T.eq(press(r, "Up"), placed(RECT.left))
        T.eq(press(r, "Right"), placed({ 1500, 300, 640, 480 }), "the geometry before the first zone, kept through two releases")
        T.eq(r.sim.runtime_errors(), {})
    end)

    T.test("snap preview: a closed window leaves no entry for the release either", function()
        local r = rig({ plugins = PLUGIN })
        r.sim.G.hl.get_active_window = function() return r.win end
        T.eq(drop(r, r.win, r.mon, "left"), placed(RECT.left))
        r.sim.emit("window.close", { address = "0xabc" })
        -- The way back is then the middle of the monitor (zones.fallback), three fifths of the area.
        T.eq(press(r, "Right"), placed({ 518, 303, 1407, 894 }))
        T.eq(r.sim.runtime_errors(), {})
    end)

    ------------------------------------------------------------------ without the plugin
    T.test("snap preview: without the plugin nothing is subscribed, nothing is called, nothing errors", function()
        local r = rig()
        T.eq(r.sim.events()["hyprsnapedge.zone"], nil)
        T.eq(r.sim.events()["hyprsnapedge.drop"], nil)
        T.eq(plugin_calls(r.sim), {})
        r.sim.emit("hyprsnapedge.zone", r.win, r.mon, "left") -- an event nobody listens to
        T.eq(plugin_calls(r.sim), {})
        T.eq(r.sim.runtime_errors(), {})
        T.eq(r.sim.errors(), {})
    end)

    T.test("snap preview: another plugin loaded is not this one", function()
        local r = rig({ plugins = { "hyprglass" } })
        T.eq(r.sim.events()["hyprsnapedge.zone"], nil)
        T.eq(plugin_calls(r.sim), {})
        T.eq(r.sim.errors(), {})
    end)

    ------------------------------------------------------------------ the names, against the plugin's source
    -- The plugin's names, its default bands and its enum are read as text from components/hyprsnapedge
    -- (skipped when that component is not there): a name added on one side only fails here.
    T.test("snap preview: the names of zones.lua are the plugin's, in the same order", function()
        local source = T.sibling("hyprsnapedge", "src/zone_band.hpp")
        if not source then return end
        local list = T.ok(source:match("NAMES%s*=%s*{([^}]*)}"), "the NAMES line of zone_band.hpp")
        local names = {}
        for n in list:gmatch('"([^"]*)"') do names[#names + 1] = n end
        T.eq(Z.PLUGIN_NAMES, names)
        -- The enum has the same names, in the same order (the plugin indexes NAMES by it).
        local enum = T.ok(source:match("enum class EZone[^{]*{([^}]*)}"), "the EZone enum of zone_band.hpp")
        local members = {}
        for m in enum:gmatch("%a+") do
            if m ~= "Count" then members[#members + 1] = m:lower() end
        end
        T.eq(members, names)
        -- The default bands are zones.lua's.
        local band, corner = source:match("DEFAULT_BANDS%s*{%s*(%d+)%s*,%s*(%d+)%s*}")
        T.eq({ tonumber(band), tonumber(corner) }, { Z.BAND, Z.CORNER })
    end)

    T.test("snap preview: every name but none is a zone of zones.lua, and none is not", function()
        local seen = {}
        for _, name in ipairs(Z.PLUGIN_NAMES) do
            local zone = Z.from_plugin(name)
            if name == "none" then
                T.eq(zone, nil)
            else
                T.ok(zone, "a zone for " .. name)
                local known = false
                for _, z in ipairs(Z.ZONES) do known = known or z == zone end
                T.ok(known, zone .. " is a zone of zones.ZONES")
                T.eq(seen[zone], nil, "two names for " .. zone)
                seen[zone] = true
            end
        end
        -- Every zone of the snap binds is reachable by a drag, as the corners, the halves and the top.
        for _, z in ipairs(Z.ZONES) do T.ok(seen[z], "no name leads to " .. z) end
        T.eq(Z.PLUGIN_ZONES.top, "max", "top is the maximized window")
        T.eq(Z.from_plugin(nil), nil)
        T.eq(Z.from_plugin(3), nil)
        T.eq(Z.from_plugin({}), nil)
        T.eq(Z.from_plugin("none"), nil)
        T.eq(Z.from_plugin("__index"), nil)
    end)

    ------------------------------------------------------------------ the drop-in
    local DIR = "/usr/share/hyprnux/hyprland.d"
    local RUNNING = "11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947"
    local OTHER = ("2"):rep(40)
    local SO = "/usr/lib/hyprsnapedge/hyprsnapedge.so"

    -- The drop-in the recipe of hyprsnapedge writes (hyprnux-packages/hyprsnapedge/PKGBUILD), the same
    -- shape as hyprglass's: the plugin's own repository holds none, since hyprnux.load_plugin is Hyprnux's.
    local DROPIN = table.concat({
        "if hyprnux and hyprnux.load_plugin then",
        "    hyprnux.load_plugin({ name = 'hyprsnapedge', path = '" .. SO .. "' })",
        "else",
        "    hl.plugin.load('" .. SO .. "')",
        "end",
    }, "\n") .. "\n"

    local function witness(commit)
        return table.concat({ "format=1", "hyprland=0.57.2-1", "hyprland-commit=" .. commit, "hyprland-tag=v0.57.2" }, "\n") .. "\n"
    end

    -- The drop-in as the package installs it, the plugin's witness, and a Hyprland one release line
    -- after the one the witness is built for (an update the plugin has not been rebuilt for yet).
    local function load_dropin(source, commit)
        local sim = T.sim({
            files = {
                [DIR .. "/10-running-version.lua"] = 'global <const> *\nhl.version = function() return "0.58.0" end\n',
                [DIR .. "/32-hyprsnapedge.lua"] = source,
                ["/usr/lib/hyprsnapedge/stack"] = witness(commit),
            },
            env = { HYPRLAND_INSTANCE_SIGNATURE = RUNNING .. "_1764590000_123456" },
            dirs = { DIR },
        })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.runtime_errors(), {})
        return sim
    end

    local function loads(sim)
        local out = {}
        for _, c in ipairs(sim.calls()) do
            if c.fn == "plugin.load" then out[#out + 1] = c.args[1] end
        end
        return out
    end

    T.test("snap preview: the drop-in only loads the plugin, through the stack check", function()
        T.has(DROPIN, "hyprnux.load_plugin({ name = 'hyprsnapedge', path = '" .. SO .. "' })")
        T.has(DROPIN, "hl.plugin.load('" .. SO .. "')", "the fallback")
        for _, other in ipairs({ "hl.on", "hl.bind", "hl.config", "hl.dispatch", "hl.exec_cmd", "hl.timer" }) do
            T.hasnt(DROPIN, other .. "(", "the drop-in does nothing but load: " .. other)
        end
    end)

    T.test("snap preview: the drop-in loads on the same Hyprland, and stays out on another", function()
        local sim = load_dropin(DROPIN, RUNNING)
        T.eq(loads(sim), { SO })
        T.eq(sim.notifications(), {})

        sim = load_dropin(DROPIN, OTHER)
        T.eq(loads(sim), {})
        T.eq(#sim.notifications(), 1)
        T.has(sim.notifications()[1].text, "hyprsnapedge")
        T.eq(T.step(sim, SO).status, "paused")
    end)
end
