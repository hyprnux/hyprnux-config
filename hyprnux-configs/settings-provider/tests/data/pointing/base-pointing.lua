-- Runs the Hyprnux base's own device reading (hyprnux-configs' hyprland/lib/pointing.lua, as it is
-- in the checkout) over a fake machine, for Settings' tests (src/pointing/tests.rs): what it lists,
-- to compare with Settings' own reading. Nothing is written, nothing runs but Lua.
--   lua5.5 base-pointing.lua BASE FILES
-- BASE: the base's hyprland/ folder. FILES: a Lua data file returning { [path] = text }, the
-- machine's /proc/bus/input/devices, /sys/class/input/eventN/dev and /run/udev/data files. Prints
-- one line per device the base lists, in its order: `device <event> <kind> <unique> <name>`, the
-- kind the first of touchpad, pointingstick, touchscreen, tablet and mouse that holds (else
-- other), unique `M.is_unique`'s answer, the name the one Hyprland gives it.
-- The reading belongs to hyprnux-configs; Settings' tests only run it.

local base, files_path = arg[1], arg[2]
local files = assert(loadfile(files_path, "t", {}))()
local P = dofile(base .. "/lib/pointing.lua")

local function kind(d)
    for _, k in ipairs({ "touchpad", "pointingstick", "touchscreen", "tablet", "mouse" }) do
        if d[k] then return k end
    end
    return "other"
end

local devices = P.scan(function(path) return files[path] end)
for _, d in ipairs(devices) do
    print(("device %s %s %s %s"):format(d.event, kind(d), tostring(P.is_unique(d)), d.name))
end
