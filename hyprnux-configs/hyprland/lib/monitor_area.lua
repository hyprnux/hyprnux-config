global <const> *
-- What the snap binds (defaults/binds/snap.lua) and the drag preview (defaults/binds/snap_preview.lua)
-- both read from Hyprland: a monitor's size and reserved area as plain numbers, and the gaps the
-- config keeps. Moved here from snap.lua unchanged, so the two ask the same way and zones.lua stays
-- the only place that knows the geometry. Nothing is kept: the caller reads at every use, because a
-- bar or a dock can change side or size at any time.

local M = {}

-- What hl.general options say when they cannot be read: defaults/general.lua's own values.
local DEFAULT_GAPS_OUT, DEFAULT_GAPS_IN = 5, 4

-- Hyprland hands windows, monitors and vectors as userdata: a field reads through a metatable
-- (nil when unknown or expired). Read once, in a pcall, into plain values.
local function read(h, key)
    if type(h) ~= "table" and type(h) ~= "userdata" then return nil end
    local ok, v = pcall(function() return h[key] end)
    if ok then return v end
end

local function num(v)
    if type(v) == "number" then return v end
    if type(v) == "string" then return tonumber(v) end
end

-- A vector as two numbers: { x, y } or { [1], [2] }, and for a size also { w, h } or
-- { width, height }.
local function pair(v, names)
    if type(v) ~= "table" and type(v) ~= "userdata" then return nil end
    local a, b = num(read(v, names[1])), num(read(v, names[2]))
    if a == nil or b == nil then a, b = num(read(v, 1)), num(read(v, 2)) end
    if a == nil or b == nil then return nil end
    return a, b
end

-- The reserved area of a monitor, { left, top, right, bottom } (hyprctl lists it in that order:
-- the bar of the default shell config is on the left). Hyprland's Lua object gives a table whose
-- shape the stub does not describe: names first, then the four numbers in that order.
local function reserved_of(mon)
    local r = read(mon, "reserved")
    if num(r) then return { left = num(r), top = num(r), right = num(r), bottom = num(r) } end
    local out = {
        left = num(read(r, "left")), top = num(read(r, "top")),
        right = num(read(r, "right")), bottom = num(read(r, "bottom")),
    }
    if out.left == nil and out.top == nil and out.right == nil and out.bottom == nil then
        out = { left = num(read(r, 1)), top = num(read(r, 2)), right = num(read(r, 3)), bottom = num(read(r, 4)) }
    end
    return out
end

-- The usable area input of zones.area for `mon`: layout pixels (the monitor's pixel size over its
-- scale, like the lid binds), or nil when the monitor cannot be read. Rounded to the nearest
-- pixel: a division like 3840 / 1.6 can land a hair under 2400, and the zone code floors.
local function monitor_of(mon)
    local x, y = num(read(mon, "x")), num(read(mon, "y"))
    local w, h = num(read(mon, "width")), num(read(mon, "height"))
    if x == nil or y == nil or w == nil or h == nil then return nil end
    local scale = num(read(mon, "scale"))
    if scale == nil or scale <= 0 then scale = 1 end
    return { x = x, y = y, w = math.floor(w / scale + 0.5), h = math.floor(h / scale + 0.5), reserved = reserved_of(mon) }
end

-- The four sides of a gap option: a number, a CSS table { top, right, bottom, left } or its
-- list of 1 to 4 numbers, or the text "5 5 5 5".
local function gap_sides(v, default)
    if type(v) == "string" then
        local list = {}
        for n in v:gmatch("%S+") do list[#list + 1] = tonumber(n) end
        v = list
    end
    local n = num(v)
    if n then return { top = n, right = n, bottom = n, left = n } end
    local t = {
        top = num(read(v, "top")), right = num(read(v, "right")),
        bottom = num(read(v, "bottom")), left = num(read(v, "left")),
    }
    if t.top == nil and t.right == nil and t.bottom == nil and t.left == nil then
        local a, b, c, d = num(read(v, 1)), num(read(v, 2)), num(read(v, 3)), num(read(v, 4))
        if a == nil then return { top = default, right = default, bottom = default, left = default } end
        -- CSS order: 1 value = all; 2 = vertical, horizontal; 3 = top, horizontal, bottom; 4 = t r b l.
        t = { top = a, right = b or a, bottom = c or a, left = d or b or a }
    end
    for _, k in ipairs({ "top", "right", "bottom", "left" }) do
        if t[k] == nil then t[k] = default end
    end
    return t
end

local function option(key)
    local ok, v = pcall(hl.get_config, key)
    if ok then return v end
end

-- The gaps for zones.rect, from the config's own options: the margin to the screen edge is
-- general:gaps_out (what a tiled window keeps), the space between two zones is what two tiled
-- windows keep, the facing gaps_in of both. float_gaps is not used: its default says nothing here.
local function gaps_now()
    local out = gap_sides(option("general:gaps_out"), DEFAULT_GAPS_OUT)
    local inner = gap_sides(option("general:gaps_in"), DEFAULT_GAPS_IN)
    return {
        left = out.left, top = out.top, right = out.right, bottom = out.bottom,
        inner_x = inner.left + inner.right, inner_y = inner.top + inner.bottom,
    }
end

-- What a scrolling column keeps between its box and its window on each side: the gaps_in of
-- that side and the border (general:border_size). Measured in Hyprland 0.57.2 (bench `snap/peek-struts`,
-- gaps_in 4, border 1): a full-width column's window starts 5 px after the margin of the workspace and the
-- window of the column before it ends 5 px before that margin, so a margin of 64 shows 59 px of a
-- neighbour (and 5 shows none, 128 shows 123). That 5 is read here as gaps_in + border: it matches the
-- vertical offset of 6 (gaps_out 5 + border 1) of the same run, but only the default values were measured.
local DEFAULT_BORDER = 1
local function column_gaps()
    local inner = gap_sides(option("general:gaps_in"), DEFAULT_GAPS_IN)
    local border = num(option("general:border_size")) or DEFAULT_BORDER
    return { left = inner.left + border, right = inner.right + border }
end

M.read, M.num, M.pair = read, num, pair
M.monitor_of, M.gaps_now, M.column_gaps = monitor_of, gaps_now, column_gaps

return M
