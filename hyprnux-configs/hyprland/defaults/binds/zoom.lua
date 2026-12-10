global <const> *
-- Cursor zoom binds (Lua-only, in no catalog): SUPER + the keys right of 0 (code:20 / code:21, minus
-- and equal on a US keyboard) zoom out / in around the cursor, in steps of 0.3 between 1x and 3x.
-- Held keys repeat. Keys that are not letters bind by key code, so they sit at the same place in
-- every keyboard layout.

local binds = hyprnux.lib.binds
local STEP, MIN, MAX = 0.3, 1.0, 3.0

local function zoom(delta)
    local current = tonumber(hl.get_config("cursor:zoom_factor")) or MIN
    hl.config({ cursor = { zoom_factor = math.max(MIN, math.min(MAX, current + delta)) } })
end

binds.bind("hyprnux-configs/zoomOut", "SUPER + code:20", function() zoom(-STEP) end,
    { repeating = true, description = "Screen: Zoom out" })
binds.bind("hyprnux-configs/zoomIn", "SUPER + code:21", function() zoom(STEP) end,
    { repeating = true, description = "Screen: Zoom in" })
