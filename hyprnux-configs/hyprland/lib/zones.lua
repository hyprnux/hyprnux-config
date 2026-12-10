global <const> *
-- Window zones: the rectangles of the left and right halves, the four quarters and the maximized
-- window inside a monitor's usable area, and which zone an arrow key leads to. Pure: no hl call,
-- numbers in and numbers out, so it is tested without Hyprland (tests/unit/test_zones.lua).
-- defaults/binds/snap.lua reads the monitor and the gaps, and places the window;
-- defaults/binds/snap_preview.lua asks for a zone's rectangle to show it while a window is dragged.
--
-- Zones: left, right, top_left, top_right, bottom_left, bottom_right, max.
-- An arrow's target is a zone, "free" (the window gets back the geometry it had before its first
-- snap) or nil (nothing happens: the window stays where it is).
--
--   from          Left          Right         Up            Down
--   none          left          right         max           nil
--   left          nil           free          top_left      bottom_left
--   right         free          nil           top_right     bottom_right
--   top_left      nil           top_right     nil           left
--   top_right     top_left      nil           nil           right
--   bottom_left   nil           bottom_right  left          nil
--   bottom_right  bottom_left   nil           right         nil
--   max           left          right         nil           free
--
-- "none" is a window outside every zone (a tiled window included). A nil in a quarter's outward
-- direction (the screen's edge): with several monitors it could move the window to the next one,
-- it stays put for now. Down from "none" or from a bottom quarter would hide the window, which
-- is not this file's job.

local M = {}

M.ZONES = { "left", "right", "top_left", "top_right", "bottom_left", "bottom_right", "max" }
M.FREE = "free"

local NONE, STAY = "none", "stay"
local TABLE = {
    [NONE]       = { left = "left",        right = "right",        up = "max",       down = STAY },
    left         = { left = STAY,          right = M.FREE,         up = "top_left",  down = "bottom_left" },
    right        = { left = M.FREE,        right = STAY,           up = "top_right", down = "bottom_right" },
    top_left     = { left = STAY,          right = "top_right",    up = STAY,        down = "left" },
    top_right    = { left = "top_left",    right = STAY,           up = STAY,        down = "right" },
    bottom_left  = { left = STAY,          right = "bottom_right", up = "left",      down = STAY },
    bottom_right = { left = "bottom_left", right = STAY,           up = "right",     down = STAY },
    max          = { left = "left",        right = "right",        up = STAY,        down = M.FREE },
}

-- Where `arrow` ("left", "right", "up", "down") leads from `zone` (a name of M.ZONES, or nil for
-- a window in no zone): a zone name, M.FREE, or nil (stay). An unknown zone counts as none.
function M.next(zone, arrow)
    local row = TABLE[zone == nil and NONE or zone] or TABLE[NONE]
    local target = row[arrow]
    if target == nil or target == STAY then return nil end
    return target
end

-- Whole pixels: Hyprland takes integers for a position and a size, and a test reads them exactly.
local function whole(n) return math.floor(n) end

local function side(t, key) return t and tonumber(t[key]) or 0 end

-- The usable area of a monitor, as { x, y, w, h } in layout pixels: its own box minus what a bar
-- or a dock reserved on each side. `mon` = { x, y, w, h, reserved = { left, top, right, bottom } };
-- a missing side reserves nothing. The caller reads `reserved` at every use: a bar can change
-- side or size at any time.
function M.area(mon)
    local r = mon.reserved
    local left, top, right, bottom = side(r, "left"), side(r, "top"), side(r, "right"), side(r, "bottom")
    return {
        x = whole(mon.x + left), y = whole(mon.y + top),
        w = math.max(1, whole(mon.w - left - right)), h = math.max(1, whole(mon.h - top - bottom)),
    }
end

-- The rectangle { x, y, w, h } of `zone` inside `area`, or nil for an unknown zone. `gaps` (all
-- optional, 0 when missing): left, top, right, bottom = the margin kept to the area's edges
-- (general:gaps_out), inner_x and inner_y = the space between two zones side by side or one above
-- the other (what two tiled windows keep: the facing gaps_in of both). The left and top zones take
-- the rounded-down half, the right and bottom ones the rest, so an odd size loses no pixel.
function M.rect(zone, area, gaps)
    local g = gaps or {}
    local ox, oy = area.x + side(g, "left"), area.y + side(g, "top")
    local ow = math.max(1, area.w - side(g, "left") - side(g, "right"))
    local oh = math.max(1, area.h - side(g, "top") - side(g, "bottom"))
    local ix, iy = side(g, "inner_x"), side(g, "inner_y")
    local lw = math.max(1, whole((ow - ix) / 2))
    local rw = math.max(1, ow - ix - lw)
    local th = math.max(1, whole((oh - iy) / 2))
    local bh = math.max(1, oh - iy - th)
    local col = { left = { ox, lw }, right = { ox + lw + ix, rw } }
    local row = { top = { oy, th }, bottom = { oy + th + iy, bh } }
    local function box(c, r) return { x = whole(c[1]), y = whole(r[1]), w = whole(c[2]), h = whole(r[2]) } end
    local whole_height, whole_width = { oy, oh }, { ox, ow }
    if zone == "left" then return box(col.left, whole_height) end
    if zone == "right" then return box(col.right, whole_height) end
    if zone == "top_left" then return box(col.left, row.top) end
    if zone == "top_right" then return box(col.right, row.top) end
    if zone == "bottom_left" then return box(col.left, row.bottom) end
    if zone == "bottom_right" then return box(col.right, row.bottom) end
    if zone == "max" then return box(whole_width, whole_height) end
    return nil
end

-- Every zone's rectangle, by name.
function M.rects(area, gaps)
    local out = {}
    for _, zone in ipairs(M.ZONES) do out[zone] = M.rect(zone, area, gaps) end
    return out
end

-- The zone whose rectangle `geom` ({ x, y, w, h }) fills, every number within `tol` pixels (2 when
-- omitted: Hyprland rounds a size, and a client can refuse a size by a pixel), or nil.
function M.detect(geom, rects, tol)
    tol = tol or 2
    for _, zone in ipairs(M.ZONES) do
        local r = rects[zone]
        if r and math.abs(geom.x - r.x) <= tol and math.abs(geom.y - r.y) <= tol
            and math.abs(geom.w - r.w) <= tol and math.abs(geom.h - r.h) <= tol then
            return zone
        end
    end
    return nil
end

-- The drag preview (components/hyprsnapedge, defaults/binds/snap_preview.lua). The plugin only
-- finds which band of the screen's edge the pointer is in and says its name; this file stays the
-- one place that knows the geometry: the sizes it hands the plugin, and which zone a name is.
--
-- BAND is how far from the screen's edge the pointer has to be to count as on it, CORNER how far
-- along an edge a corner zone reaches, both in layout pixels (the plugin keeps them within its
-- own limits and the defaults below, 16 and 96, are also its own: tests/unit/test_snap_preview.lua
-- keeps both equal).
M.BAND, M.CORNER = 16, 96

-- The names the plugin gives (the NAMES line of components/hyprsnapedge/src/zone_band.hpp, in its
-- order; tests/unit/test_snap_preview.lua keeps both lists equal), and the zone each one is.
-- "top" is the maximized window; "none" is no zone, so it is not in the second table.
M.PLUGIN_NAMES = { "left", "right", "top", "tl", "tr", "bl", "br", "none" }
M.PLUGIN_ZONES = {
    left = "left", right = "right", top = "max",
    tl = "top_left", tr = "top_right", bl = "bottom_left", br = "bottom_right",
}

-- The zone of a name the plugin gave, or nil: "none", a name this file does not know, or anything
-- that is not a text (the caller then shows no preview).
function M.from_plugin(name)
    if type(name) ~= "string" then return nil end
    return M.PLUGIN_ZONES[name]
end

-- Where a window goes when it must come back from a zone and nothing remembers where it was (a
-- reload empties the memory): the middle of the area, three fifths of its width and height.
function M.fallback(area, gaps)
    local g = gaps or {}
    local ox, oy = area.x + side(g, "left"), area.y + side(g, "top")
    local ow = math.max(1, area.w - side(g, "left") - side(g, "right"))
    local oh = math.max(1, area.h - side(g, "top") - side(g, "bottom"))
    local w, h = math.max(1, whole(ow * 3 / 5)), math.max(1, whole(oh * 3 / 5))
    return { x = whole(ox + (ow - w) / 2), y = whole(oy + (oh - h) / 2), w = w, h = h }
end

return M
