global <const> *
-- Pointing devices of the machine, and the names Hyprland gives them. Read from the kernel and
-- udev, never from a program: /proc/bus/input/devices, /sys/class/input/eventN/dev (major:minor),
-- /run/udev/data/c<major>:<minor> (the E: lines). Lua has no directory listing, so /proc is the
-- list. Nothing here writes or spawns.

local M = {}

local PROC = "/proc/bus/input/devices"

-- Hyprland's deviceNameToInternalString: space, newline and comma become '-', every other byte is
-- lowercased as the C locale does (ASCII letters only: UTF-8 bytes, dots, slashes and colons stay).
function M.hypr_name(kernel_name)
    return (kernel_name:gsub("[ \n,A-Z]", function(c)
        if c == " " or c == "\n" or c == "," then return "-" end
        return c:lower()
    end))
end

-- The text of `path`, its first `max` bytes when given; nil when it cannot be read (lib/input
-- reads custom.lua with it too).
function M.read_file(path, max)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read(max or "a")
    f:close()
    return s
end

-- The E: KEY=VALUE lines of a udev database file.
local function udev_props(text)
    local props = {}
    for k, v in ("\n" .. text):gmatch("\nE:([^=\n]+)=([^\n]*)") do props[k] = v end
    return props
end

local function integration(props)
    for _, key in ipairs({ "ID_INTEGRATION", "ID_INPUT_TOUCHPAD_INTEGRATION" }) do
        local v = props[key]
        if v == "internal" or v == "external" then return v end
    end
    return nil
end

-- libinput's "external mouse" (evdev.c): a mouse or pointing stick on USB or Bluetooth, or a
-- pointing stick marked external. A virtual device has no bus, so it never is one.
local function external_mouse(d)
    if (d.mouse or d.pointingstick) and (d.bus == "usb" or d.bus == "bluetooth") then return true end
    return d.pointingstick and d.integration == "external" or false
end

local function is_pointer(d) return d.touchpad or d.mouse or d.pointingstick end

-- The /proc blocks that have an event node: { kernel, event, mouse_handler }.
local function proc_nodes(text)
    local nodes = {}
    for chunk in (text .. "\n\n"):gmatch("(.-)\n%s*\n") do
        local block = "\n" .. chunk
        local name = block:match("\nN: Name=\"(.*)\"")
        local handlers = block:match("\nH: Handlers=([^\n]*)")
        local event, mouse
        for word in (handlers or ""):gmatch("%S+") do
            if word:match("^event%d+$") then event = event or word end
            if word:match("^mouse%d+$") then mouse = true end
        end
        if name and event then nodes[#nodes + 1] = { kernel = name, event = event, mouse_handler = mouse } end
    end
    return nodes
end

-- Every pointer, touchscreen and tablet node in /proc order, and the problems met. `read(path)`
-- returns the file's content or nil.
function M.scan(read)
    read = read or M.read_file
    local text = read(PROC)
    if not text then return {}, { "cannot read " .. PROC } end

    local nodes, problems, devices, counts = proc_nodes(text), {}, {}, {}
    local function name_of(n)
        local name = M.hypr_name(n.kernel)
        return name == "" and "unknown-device" or name
    end

    for _, n in ipairs(nodes) do
        n.name = name_of(n)
        local dev = read("/sys/class/input/" .. n.event .. "/dev")
        local major, minor = (dev or ""):match("^(%d+):(%d+)")
        local udev = major and read(("/run/udev/data/c%s:%s"):format(major, minor))
        n.props = udev and udev_props(udev) or {}
        n.known = udev ~= nil
        n.count = 1
        -- A node that is also a keyboard is two Hyprland devices: the keyboard takes the name, the
        -- pointer the next free suffix.
        if n.props.ID_INPUT_KEY == "1" and (n.props.ID_INPUT_MOUSE == "1" or n.props.ID_INPUT_TOUCHPAD == "1"
            or n.props.ID_INPUT_POINTINGSTICK == "1") then n.count = 2 end
        counts[n.name] = (counts[n.name] or 0) + n.count
    end

    for _, n in ipairs(nodes) do
        local p = n.props
        local d = {
            name = n.name, kernel = n.kernel, event = n.event,
            touchpad = p.ID_INPUT_TOUCHPAD == "1", mouse = p.ID_INPUT_MOUSE == "1",
            pointingstick = p.ID_INPUT_POINTINGSTICK == "1", touchscreen = p.ID_INPUT_TOUCHSCREEN == "1",
            tablet = p.ID_INPUT_TABLET == "1", key = p.ID_INPUT_KEY == "1",
            integration = integration(p), bus = p.ID_BUS or "",
            width_mm = tonumber(p.ID_INPUT_WIDTH_MM), dpi = tonumber((p.MOUSE_DPI or ""):match("^%*?(%d+)")),
            group = p.LIBINPUT_DEVICE_GROUP, count = counts[n.name],
        }
        d.external_mouse = external_mouse(d)
        if is_pointer(d) or d.touchscreen or d.tablet then
            devices[#devices + 1] = d
        elseif not n.known and n.mouse_handler then
            -- No udev data yet: listed unclassified rather than lost. The line is a note, not a
            -- configuration error: lib/input returns it in its answers and never reports it.
            devices[#devices + 1] = d
            problems[#problems + 1] = "no udev data for " .. n.event .. " (" .. n.kernel .. ")"
        end
    end
    return devices, problems
end

-- A mouse for the curve and its blocks: not a touchpad, not a pointing stick (a stick keeps flat or adaptive).
function M.is_mouse(d) return d.mouse and not d.touchpad and not d.pointingstick or false end

-- What a per-device block is for: the touchpads' blocks and the mice's. A device that is neither has none.
local function block_kind(d)
    if d.touchpad then return "touchpad" end
    return M.is_mouse(d) and "mouse" or nil
end

-- The names a per-device block is written under: the exact name for one device, name, name-1 ...
-- name-(N-1) (the suffixes Hyprland gives a second, third ... device of one name) when every
-- homonym that is a pointer is of the device's own kind (touchpad or mouse). nil and a reason otherwise.
function M.block_names(device, devices)
    if device.count == 1 then return { device.name } end
    local kind = block_kind(device)
    for _, d in ipairs(devices) do
        if d.name == device.name and is_pointer(d) and (kind == nil or block_kind(d) ~= kind) then
            return nil, ("%d devices are named %q and one of them is a pointer that is not a %s (%s)")
                :format(device.count, device.name, kind or "touchpad", d.event)
        end
    end
    local names = { device.name }
    for i = 1, device.count - 1 do names[#names + 1] = device.name .. "-" .. i end
    return names
end

-- Alone under its name and not a keyboard too: a block under that name reaches only this device.
function M.is_unique(device) return device.count == 1 and not device.key end

return M
