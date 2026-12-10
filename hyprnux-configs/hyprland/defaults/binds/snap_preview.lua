global <const> *
-- The window snap by DRAG: while a floating window is dragged, the plugin hyprsnapedge says which
-- zone of the screen's edge the pointer is over, and this file turns that name into a rectangle and
-- hands it back for the shell to draw (the preview); when the button is released over a zone, the
-- window takes that very rectangle.
--
--   plugin  hyprsnapedge.zone(window, monitor, name)   the pointer's zone or monitor changed
--   here    zones.from_plugin(name)                    left right top tl tr bl br -> a zone; none -> nil
--           zones.rect(zone, area, gaps)               the rectangle, as the snap binds compute it
--   plugin  hl.plugin.hyprsnapedge.preview(monitor, x, y, w, h)    shows it
--           hl.plugin.hyprsnapedge.preview_off()                   hides it
--   plugin  hyprsnapedge.drop(window, monitor, name)   the drag ended, one turn of the loop later
--   here    lib/snap_window.lua snap(window, monitor)  the placement of SUPER + ALT + an arrow
--
-- lib/zones.lua stays the one place that knows the geometry: the plugin only names a band of the
-- edge, the sizes of the bands come from zones.BAND and zones.CORNER, and the rectangle is the one
-- SUPER + ALT + an arrow would give. The usable area and the gaps are read from the monitor at
-- every event, never kept: a bar or a dock can change side or size in the middle of a drag.
--
-- The release is the ordinary placement of the snap binds (a move, a resize and a move of the
-- window, see lib/snap_window.lua; Hyprland animates them as it does any dispatch), on the monitor
-- the event names, which is the
-- one the preview was on. The geometry the window had is kept as for a snap by the keyboard, so
-- SUPER + ALT + the opposite arrow gives it back. Released over no zone (none), nothing is placed
-- and nothing moves; a window that is not floating is never placed.
--
-- Active only when the plugin is there. Plugins load in the drop-in phase, after this file runs, so
-- the connection is made once every phase has loaded (hyprnux.after_load). Without the plugin
-- (not installed, built for another Hyprland and paused, or not loaded) nothing is subscribed and
-- nothing errors. Everything the plugin gets is checked on its side too, so a value this file gets
-- wrong cannot put anything on screen: anything not understood here turns the preview off.
--
-- The plugin holds no Lua reference across a reload: a reload builds a new Lua state, and this
-- file connects again in it.

local zones = require(hyprnux.base .. "/lib/zones")
local area_of = require(hyprnux.base .. "/lib/monitor_area")
local read, monitor_of, gaps_now = area_of.read, area_of.monitor_of, area_of.gaps_now
local snap_window = require(hyprnux.base .. "/lib/snap_window")

local PLUGIN, EVENT, DROP_EVENT = "hyprsnapedge", "hyprsnapedge.zone", "hyprsnapedge.drop"

-- The three functions of the plugin, or nil when it is not there or does not offer all three.
local function plugin_functions()
    local ok, found = pcall(function()
        local ns = hl.plugin and hl.plugin[PLUGIN]
        if ns == nil then return nil end
        return { configure = ns.configure, preview = ns.preview, preview_off = ns.preview_off }
    end)
    if not ok or type(found) ~= "table" then return nil end
    for _, name in ipairs({ "configure", "preview", "preview_off" }) do
        if type(found[name]) ~= "function" then return nil end
    end
    return found
end

-- The answer to one zone event: the rectangle of the zone on that monitor, or no preview.
local function show(api, monitor, name)
    local zone = zones.from_plugin(name)
    local view = zone ~= nil and monitor ~= nil and monitor_of(monitor) or nil
    local monitor_name = view and read(monitor, "name") or nil
    if not view or type(monitor_name) ~= "string" then return api.preview_off() end
    -- Read now: the reserved area and the gaps of this very event.
    local rect = zones.rect(zone, zones.area(view), gaps_now())
    if not rect then return api.preview_off() end
    return api.preview(monitor_name, rect.x, rect.y, rect.w, rect.h)
end

-- The answer to one drop event: the window takes the rectangle of the zone it was released over.
-- No zone, a name or a monitor not understood, or a window that is not floating: nothing is placed.
local function release(window, monitor, name)
    local zone = zones.from_plugin(name)
    if zone == nil or window == nil or monitor == nil or read(window, "floating") ~= true then return end
    snap_window.snap(window, monitor, function() return zone end)
end

hyprnux.after_load(function()
    local api = plugin_functions()
    if not api then return end
    -- The sizes of the bands: zones.lua's, so the plugin has no geometry of its own to drift.
    pcall(api.configure, zones.BAND, zones.CORNER)
    hl.on(EVENT, function(_, monitor, name)
        -- An error here must leave the preview off, not on the last zone.
        local ok = pcall(show, api, monitor, name)
        if not ok then pcall(api.preview_off) end
    end)
    hl.on(DROP_EVENT, function(window, monitor, name)
        -- An error here places nothing more and says nothing: the window stays where the drag left it.
        pcall(release, window, monitor, name)
    end)
end)
