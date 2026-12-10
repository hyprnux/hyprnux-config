global <const> *
-- Window snap binds (Lua-only, in no catalog): SUPER + ALT + the arrows place the focused window
-- in a zone of its monitor: left or right half, the four quarters, maximized (lib/zones.lua holds
-- the geometry and the table of which arrow leads where). They work on a tiled window too: it is
-- floated first, then placed. Left from nowhere gives the left half, Up the maximized window; the
-- way back (the opposite arrow from a half, Down from maximized) gives the window the geometry it
-- had before its first snap.
--
-- lib/snap_window.lua reads the window and the monitor, places the window and keeps that geometry
-- (by window address, emptied by a reload, an entry goes when its window closes): the release of a
-- dragged window over a zone of the screen's edge (snap_preview.lua) places it the same way.
--
-- Maximized is a computed rectangle (the usable area minus gaps_out), not Hyprland's maximize
-- toggle: the zone then follows the same rules as the others, a window maximized by the toggle
-- (SUPER + D) is just a window outside every zone, and Down has one way back for every zone.

local binds = hyprnux.lib.binds
local zones = require(hyprnux.base .. "/lib/zones")
local snap_window = require(hyprnux.base .. "/lib/snap_window")
local read = require(hyprnux.base .. "/lib/monitor_area").read

local function snap(arrow)
    local ok, win = pcall(hl.get_active_window)
    if not ok or win == nil then return end
    -- The window's own monitor decides, else the active one.
    local mon = read(win, "monitor")
    if mon == nil then
        local got, active = pcall(hl.get_active_monitor)
        mon = got and active or nil
    end
    snap_window.snap(win, mon, function(current) return zones.next(current, arrow) end)
end

-- The plain arrows of a floating workspace run this same handler (lib/modes.lua focus_action).
if hyprnux.lib.modes then hyprnux.lib.modes.set_snap(snap) end

hl.on("window.close", snap_window.forget)
hl.on("window.destroy", snap_window.forget)

-- One owner per key, "source/id", like the catalog's actions; the description is the identifier
-- Settings and the cheatsheet know the bind by.
local KEYS = { { "Left", "left" }, { "Right", "right" }, { "Up", "up" }, { "Down", "down" } }
for _, k in ipairs(KEYS) do
    binds.bind("hyprnux-configs/windowSnap" .. k[1], "SUPER + ALT + " .. k[1], function() snap(k[2]) end,
        { description = "Window: Snap " .. k[2] })
end
