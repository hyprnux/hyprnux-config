global <const> *
-- What the shell cannot read from Hyprland: the axis of the desks and where the active window sits among
-- the columns of a scrolling desk. Hyprland 0.57 has no query for the first and no scroll event for the
-- second, so the config publishes them as custom events (hl.dsp.event), which the shell reads on the event
-- socket as `custom>>DATA` and uses to move the wallpaper (the parallax).
--
--   hyprnux-desks,<axis>                       <axis> = vertical | horizontal, as lib/modes M.vertical says
--   hyprnux-scroll,<desk>,<index>,<count>      <desk> = id of the active desk, <index> = the active window's
--                                              column (from 0), <count> = the columns of that desk. A desk that
--                                              does not scroll, or has no active window in a column: 0,0.
--
-- The axis line goes out WITH every scroll line, just before it (a shell that was not listening when the config
-- announced itself, or whose own ask failed, learns the axis from the first line it gets, not only from an
-- announcement it may have missed).
--
-- The wallpaper also slides WITH the windows: it moves on the same curve and for the same time as the Hyprland
-- animation it follows (the `workspaces` leaf for a change of desk, `windowsMove` for a change of column), so
-- the config tells the shell those two leaves, from the table of defaults/animations.lua (`env.animations`):
--
--   hyprnux-motion,<leaf>,<on>,<speed>,spring,<mass>,<stiffness>,<damping>
--   hyprnux-motion,<leaf>,<on>,<speed>,bezier,<x1>,<y1>,<x2>,<y2>
--   hyprnux-motion,<leaf>,0                    a leaf that is off whose curve is not understood
--
--   <leaf>  = workspaces | windowsMove         <on> = 1, or 0 when the leaf or Hyprland's animations are off
--   <speed> = the leaf's `speed` (a bezier lasts 100 ms x speed; a spring ignores it, Hyprland's physics decide)
--   numbers = plain decimals (%.9g, never an exponent, nan or inf): a leaf with a number that is not one is not
--             published. The bezier points are the curve's two control points, as hl.curve takes them.
--
-- These two lines go out only on `announce` (the load, and the shell's own ask), after the axis and scroll lines:
-- they do not change with the focus. A leaf, or a curve it names, that is not understood publishes no line, and
-- the shell keeps the motion it had.
--
-- Pure: every Hyprland call comes in through `env`, so it is tested without Hyprland
-- (tests/unit/test_desk_announce.lua). defaults/announce.lua builds the instance, subscribes to the events
-- and defines hyprnux.announce(). Nothing here raises: a value that is not understood publishes nothing.
--
--   env.vertical()      -> boolean       the axis of the desks
--   env.workspace()     -> workspace     the active workspace of the focused screen
--   env.window()        -> window        the active window
--   env.windows(ws)     -> { window }    the windows of a workspace
--   env.publish(text)                    sends `text` as a custom event
--   env.animations()    -> table         optional: { curves = { [name] = hl.curve spec }, workspaces = leaf,
--                                        windowsMove = leaf }, the leaves as hl.animation takes them
--   env.animations_enabled() -> boolean  optional: the global animations:enabled (true when it fails or is absent)

local M = {}

M.DESKS_EVENT = "hyprnux-desks"
M.SCROLL_EVENT = "hyprnux-scroll"
M.MOTION_EVENT = "hyprnux-motion"
M.MOTION_LEAVES = { "workspaces", "windowsMove" }

-- obj[key], or nil when obj is not indexable or the field is not there (a Hyprland object may raise).
local function field(obj, key)
    if obj == nil or type(obj) == "boolean" or type(obj) == "number" or type(obj) == "string" then return nil end
    local ok, value = pcall(function() return obj[key] end)
    if ok then return value end
    return nil
end

-- A whole number (an integer, or a float with no fraction), else nil.
local function whole(v)
    if type(v) ~= "number" then return nil end
    return math.tointeger(v)
end

-- The column index of a window (its `layout.column.index`), or nil when it is in none.
local function column_of(window)
    local index = whole(field(field(field(window, "layout"), "column"), "index"))
    if index == nil or index < 0 then return nil end
    return index
end

-- The id of the desk, the index of the active window's column and the number of columns, or nil when what
-- Hyprland gave is not understood. A desk that is not scrolling, or without an active window in a column, is
-- (id, 0, 0).
function M.scroll(env)
    local ok, id, index, count = pcall(function()
        local ws = env.workspace()
        local id = whole(field(ws, "id"))
        if id == nil then return nil end
        if field(ws, "tiled_layout") ~= "scrolling" then return id, 0, 0 end
        local window = env.window()
        local own = whole(field(field(window, "workspace"), "id"))
        local index = own == id and column_of(window) or nil
        if index == nil then return id, 0, 0 end
        -- No counter in the API: the columns are the highest index among the desk's windows, plus one.
        local count = index + 1
        local listed, list = pcall(env.windows, ws)
        if listed and type(list) == "table" then
            for _, w in ipairs(list) do
                local i = column_of(w)
                if i ~= nil and i + 1 > count then count = i + 1 end
            end
        end
        return id, index, count
    end)
    if not ok or id == nil then return nil end
    return id, index, count
end

local function scroll_text(env)
    local id, index, count = M.scroll(env)
    if id == nil then return nil end
    return ("%s,%d,%d,%d"):format(M.SCROLL_EVENT, id, index, count)
end

function M.desks_text(vertical)
    return M.DESKS_EVENT .. "," .. (vertical == true and "vertical" or "horizontal")
end

-- A finite number as the plain decimal the shell reads (nine significant digits, never an exponent), else nil.
local function number_text(v)
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
    local text = ("%.9g"):format(v)
    if not text:match("^%-?%d+%.?%d*$") then return nil end
    return text
end

-- The numbers of a list of fields of `obj`, as text, or nil when one is not a number the line can carry.
local function numbers(obj, keys)
    local out = {}
    for i, key in ipairs(keys) do
        local text = number_text(field(obj, key))
        if text == nil then return nil end
        out[i] = text
    end
    return out
end

-- The curve a leaf names (`spring` or `bezier`) as the part of the line after the speed, or nil.
local function curve_text(animations, leaf)
    local curves = field(animations, "curves")
    local spring, bezier = field(leaf, "spring"), field(leaf, "bezier")
    local name = spring ~= nil and spring or bezier
    if type(name) ~= "string" then return nil end
    local curve = field(curves, name)
    local kind = field(curve, "type")
    if spring ~= nil and kind == "spring" then
        local n = numbers(curve, { "mass", "stiffness", "dampening" })
        return n and ("spring,%s,%s,%s"):format(n[1], n[2], n[3])
    elseif spring == nil and kind == "bezier" then
        local points = field(curve, "points")
        local p1, p2 = field(points, 1), field(points, 2)
        local a, b = numbers(p1, { 1, 2 }), numbers(p2, { 1, 2 })
        return a and b and ("bezier,%s,%s,%s,%s"):format(a[1], a[2], b[1], b[2])
    end
    return nil
end

-- The motion line of one leaf of `animations` (see the header), or nil when it is not understood. `enabled` is
-- Hyprland's global animations switch: off, every leaf is off.
function M.motion_text(animations, name, enabled)
    local ok, text = pcall(function()
        local leaf = field(animations, name)
        local own = field(leaf, "enabled")
        if type(own) ~= "boolean" then return nil end
        local on = own and enabled ~= false
        local speed, curve = number_text(field(leaf, "speed")), curve_text(animations, leaf)
        local head = M.MOTION_EVENT .. "," .. name .. "," .. (on and "1" or "0")
        if speed and curve then return head .. "," .. speed .. "," .. curve end
        if not on then return head end
        return nil
    end)
    if ok then return text end
    return nil
end

-- Whether Hyprland's animations are on: an answer that is false, 0 or "false" is off, any other (or none) is on.
local function animations_on(env)
    if env.animations_enabled == nil then return true end
    local ok, v = pcall(env.animations_enabled)
    return not (ok and (v == false or v == 0 or v == "false" or v == "0"))
end

-- An instance: `refresh` publishes the scroll event (after the axis one) when it changed since this instance last
-- published it, `announce` publishes both and then the motion lines, always.
function M.new(env)
    local self = {}
    local last   -- the last scroll line published, kept for this load only

    local function publish(text)
        pcall(env.publish, text)
    end

    -- The axis line, with the state of the moment; an axis the environment fails to give is horizontal.
    local function publish_axis()
        local ok, vertical = pcall(env.vertical)
        publish(M.desks_text(ok and vertical or false))
    end

    function self.refresh()
        local text = scroll_text(env)
        if text == nil or text == last then return end
        last = text
        publish_axis()
        publish(text)
    end

    -- The motion lines of the two leaves the wallpaper follows, when the environment has them.
    local function publish_motion()
        if env.animations == nil then return end
        local ok, animations = pcall(env.animations)
        if not ok or type(animations) ~= "table" then return end
        local enabled = animations_on(env)
        for _, name in ipairs(M.MOTION_LEAVES) do
            local text = M.motion_text(animations, name, enabled)
            if text ~= nil then publish(text) end
        end
    end

    function self.announce()
        publish_axis()
        local text = scroll_text(env)
        if text ~= nil then
            last = text
            publish(text)
        end
        publish_motion()
    end

    return self
end

return M
