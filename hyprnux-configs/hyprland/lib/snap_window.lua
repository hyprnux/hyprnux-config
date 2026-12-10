global <const> *
-- Putting a window in a zone of a monitor, for the two things that do it: SUPER + ALT + an arrow
-- (defaults/binds/snap.lua) and the release of a dragged floating window over a zone of the
-- screen's edge (defaults/binds/snap_preview.lua). One function reads the window and the monitor,
-- finds the rectangle in lib/zones.lua and places the window with the dispatchers below, and one
-- memory keeps the geometry a window had before its first snap: the keyboard, the drag preview
-- and the release give the same rectangle, and the way back from a zone is the same wherever the
-- window came from.
--
-- The usable area and the gaps are read at every call, never kept: a bar or a dock can change
-- side or size between two.
--
-- The geometry before the first snap is kept in a Lua table by window address. A reload builds a
-- new Lua state and empties it: a window still in a zone then comes back to the middle of its
-- monitor (zones.fallback). An entry goes when its window closes (forget). No timer, nothing
-- written.
--
-- Dispatchers (/usr/share/hypr/stubs/hl.meta.lua): window.float at line 1008, window.move at
-- 1012, window.resize at 1015. The stub gives their arguments as `...`: the tables { x, y, window }
-- of move and resize are the ones Hyprland's own error text names ("hl.window.move ...
-- x+y(+relative)", "hl.window.resize ... { x, y, relative?, window? }") and the shell already sends
-- (hyprnux-shell services/HyprlandData.qml, moveWindowTo). Without `relative` they are exact
-- pixels, and Hyprland animates the moves and the resize as for any other dispatch (how the three
-- look with animations on is not checked: the bench Hyprland has them off).

local zones = require(hyprnux.base .. "/lib/zones")
local area_of = require(hyprnux.base .. "/lib/monitor_area")
local read, pair = area_of.read, area_of.pair
local monitor_of, gaps_now = area_of.monitor_of, area_of.gaps_now

local M = {}

-- address -> { x, y, w, h }: where the window was before its first snap.
local before = {}

-- "address:0x..." for any window address Hyprland or the shell writes, with or without the 0x.
local function selector(address)
    local hex = tostring(address):lower():gsub("^0x", "")
    if not hex:match("^%x+$") then return nil end
    return "address:0x" .. hex
end

-- Gives the window the exact box `r`, whose size now is `cur` ({ w, h }). Three dispatches, because
-- an exact resize of a floating window keeps its CENTRE, not its corner, and Hyprland then rounds
-- the box edges away from zero: a window moved to the corner of `r` and resized there ends up
-- shifted by half the size change, with its left or top edge in negative coordinates, where the
-- rounding of the two edges adds one pixel to its size (observed in a bench Hyprland 0.57.2: a
-- 640x400 window sent to 49,13 925x1054 came out at -94,-314 926x1054). So the window is first
-- moved to where the centred resize brings its corner onto `r` (growing: half the growth further
-- down and right, rounded up; shrinking: the corner of `r`), then resized, then moved to the exact
-- corner. The first move keeps the box in positive coordinates, which keeps the size exact; the
-- last one gives the exact position, whatever the rounding did.
local function place(sel, r, cur)
    local px = r.x + math.max(0, math.ceil((r.w - cur.w) / 2))
    local py = r.y + math.max(0, math.ceil((r.h - cur.h) / 2))
    hl.dispatch(hl.dsp.window.move({ x = px, y = py, window = sel }))
    hl.dispatch(hl.dsp.window.resize({ x = r.w, y = r.h, window = sel }))
    hl.dispatch(hl.dsp.window.move({ x = r.x, y = r.y, window = sel }))
end

-- Forgets the geometry kept for `win` (a window object, or anything with an address): its window
-- closed. Anything that has no readable address forgets nothing.
function M.forget(win)
    local address = read(win, "address")
    local sel = address ~= nil and selector(address)
    if sel then before[sel] = nil end
end

-- Puts `win` in a zone of the monitor `mon` and tells the shell its layout changed. Both are
-- Hyprland's objects, read once here into plain numbers. `choose(current)` says where it goes:
-- `current` is the zone the window fills now (a name of zones.ZONES, or nil outside every zone and
-- for a tiled window); the answer is a zone's name, zones.FREE (the geometry before the first snap)
-- or nil (nothing happens). A tiled window is floated first, which acts on the active window: only
-- the keyboard binds, whose window is the active one, place a tiled one.
-- True when the window was placed; false, with nothing dispatched, when anything cannot be read.
function M.snap(win, mon, choose)
    local address, floating = read(win, "address"), read(win, "floating")
    local x, y = pair(read(win, "at"), { "x", "y" })
    local w, h = pair(read(win, "size"), { "x", "y" })
    if w == nil then w, h = pair(read(win, "size"), { "w", "h" }) end
    local sel = address ~= nil and selector(address)
    if not sel or type(floating) ~= "boolean" or x == nil or w == nil then return false end
    local view = mon ~= nil and monitor_of(mon)
    if not view then return false end

    -- Read now: the reserved area and the gaps of this very call.
    local area, gaps = zones.area(view), gaps_now()
    local rects = zones.rects(area, gaps)
    local geom = { x = x, y = y, w = w, h = h }
    -- A tiled window is in no zone, whatever its box.
    local current = floating and zones.detect(geom, rects) or nil
    local target = choose(current)
    if target == nil or (target ~= zones.FREE and rects[target] == nil) then return false end

    local rect
    if target == zones.FREE then
        rect = before[sel] or zones.fallback(area, gaps)
        before[sel] = nil
    else
        -- Outside every zone: this is the geometry to give back, whatever it was before.
        if current == nil then before[sel] = geom end
        rect = rects[target]
    end
    local cur = geom
    if not floating then
        hl.dispatch(hl.dsp.window.float({ action = "toggle" }))
        -- Floating gives the window its own size: read it again (the tiled one if that fails).
        local fw, fh = pair(read(win, "size"), { "x", "y" })
        if fw == nil then fw, fh = pair(read(win, "size"), { "w", "h" }) end
        if fw ~= nil and fh ~= nil then cur = { w = fw, h = fh } end
    end
    place(sel, rect, cur)
    if type(hl.dsp.event) == "function" then hl.dispatch(hl.dsp.event(hyprnux.lib.binds.LAYOUT_EVENT)) end
    return true
end

return M
