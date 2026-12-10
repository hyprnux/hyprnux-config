global <const> *
-- Touchpad gestures: ~/.config/hypr/hyprnux/gestures.lua, the file the Gestures settings write (only
-- what a person changed, `version = 1`). defaults/gestures.lua emits it in layer 1, Hyprnux's own
-- list when there is none; hyprnux.gestures.apply() emits it again while Hyprland runs. A later layer
-- adds its own gestures with hl.gesture: Hyprland refuses one that a gesture of this list already
-- shadows (its error banner says so).
-- No file: Hyprnux's defaults, nothing reported. A missing or wrong version: the defaults, reported.
-- `gestures` absent: the default list; `{}`: no gesture. A bad entry is reported and skipped, the
-- others still apply; an unknown key is reported and ignored; of two entries on the same fingers,
-- direction and modifiers, the later one is removed and reported. A bad option is reported and left
-- out. Hyprland keeps no bounds on Lua values, so every bound is checked here. Cases:
-- docs/gesture-vectors.json.
-- The list goes out sorted (one direction, then an axis, then any direction; one pinch direction,
-- then both): Hyprland then refuses nothing but an exact duplicate, which is never sent.
-- Native actions follow the fingers. A shortcut, a page or a command runs once, when the fingers
-- lift, if the gesture went far enough and was not cancelled; a volume or brightness adjustment
-- takes a step every STEP units. Each callback does one table lookup and at most one hl.dispatch
-- (a command is hl.dsp.exec_cmd, which Hyprland runs asynchronously); nothing here spawns or writes.

local M = {}

-- At scale 1: the swipe units (the touchpad's swipe delta, those of workspace_swipe_distance) an
-- on-release swipe must travel on its axis, the |ln(scale)| an on-release pinch must reach, and the
-- units of one adjustment step. A gesture's `scale` divides each. The welcome tour's swipe counts
-- with SWIPE_MIN too.
M.SWIPE_MIN = 120
M.PINCH_MIN = 0.2
M.STEP = 60

-- Hyprnux's list when the file has none (or no `gestures`); docs/gesture-vectors.json `defaults`
-- writes it as it goes out, with the options' base values. A list the user saved replaces all of it.
-- Which of the two applies depends on the axis of the desks (lib/modes M.vertical: a general Scrolling mode, or the
-- setting "desks vertical"):
--   horizontal (DEFAULTS):         3 fingers horizontal switch desk, 3 fingers vertical do nothing,
--                                  4 fingers any way move the window, 3 fingers pinch toggle fullscreen
--   vertical (DEFAULTS_VERTICAL):  3 fingers vertical switch desk, 3 fingers horizontal scroll the columns
--                                  (the native scroll_move: no effect outside a scrolling workspace),
--                                  4 fingers any way move the window, 3 fingers pinch toggle fullscreen
M.DEFAULTS = {
    { fingers = 3, direction = "horizontal", action = "workspace" },
    { fingers = 4, direction = "any", action = "move" },
    { fingers = 3, direction = "pinch", action = "fullscreen" },
}
M.DEFAULTS_VERTICAL = {
    { fingers = 3, direction = "vertical", action = "workspace" },
    { fingers = 3, direction = "horizontal", action = "scroll_move" },
    { fingers = 4, direction = "any", action = "move" },
    { fingers = 3, direction = "pinch", action = "fullscreen" },
}

-- Shortcuts that no longer exist, read as their successor when a file entry names them. This exists only for
-- gestures files written before the shell's overview was removed, and is to be removed later. File entries
-- only: the defaults and every other source name the successor already.
local REMOVED_SHORTCUTS = { ["hyprnux-shell/overviewToggle"] = "hyprnux-shell/launcherToggle" }

-- lib/validate's checks and helpers, and the option tables built with them: set by bind(), which
-- M.new calls (the base's path comes with the api), so only an instance validates.
local finite, number, integer, boolean, text, is_list, sorted_keys, show, nest, BOOL
local OPTIONS, CLOSE_MAX_TIMEOUT, ALL_OPTIONS

------------------------------------------------------------------------------
-- Options: the file's sections and what they set under hl.config{ gestures = ... }.
------------------------------------------------------------------------------

-- `to` is the option under gestures., `base` Hyprnux's default (sent at load), `hyprland` the value a
-- key goes back to when the file no longer sets it and Hyprnux has no default of its own.
local function option_specs() return {
    swipe = {
        distance = { to = "workspace_swipe_distance", ok = integer(0, 2000), expect = "a whole number from 0 to 2000", base = 700, hyprland = 300 },
        cancel_ratio = { to = "workspace_swipe_cancel_ratio", ok = number(0, 1), expect = "a number from 0 to 1", base = 0.2, hyprland = 0.5 },
        min_speed_to_force = { to = "workspace_swipe_min_speed_to_force", ok = integer(0, 200), expect = "a whole number from 0 to 200", base = 5, hyprland = 30 },
        invert = { to = "workspace_swipe_invert", ok = boolean, expect = BOOL, hyprland = true },
        create_new = { to = "workspace_swipe_create_new", ok = boolean, expect = BOOL, base = true, hyprland = true },
        forever = { to = "workspace_swipe_forever", ok = boolean, expect = BOOL, hyprland = false },
        direction_lock = { to = "workspace_swipe_direction_lock", ok = boolean, expect = BOOL, base = true, hyprland = true },
        direction_lock_threshold = { to = "workspace_swipe_direction_lock_threshold", ok = integer(0, 200), expect = "a whole number from 0 to 200", base = 10, hyprland = 10 },
        use_r = { to = "workspace_swipe_use_r", ok = boolean, expect = BOOL, hyprland = false },
    },
    touch = {
        enabled = { to = "workspace_swipe_touch", ok = boolean, expect = BOOL, hyprland = false },
        invert = { to = "workspace_swipe_touch_invert", ok = boolean, expect = BOOL, hyprland = false },
    },
    scrolling = {
        snap_to_grid = { to = "scrolling.move_snap_to_grid", ok = boolean, expect = BOOL, hyprland = true },
        snap_cursor = { to = "scrolling.move_snap_cursor", ok = boolean, expect = BOOL, hyprland = true },
    },
} end
local SECTIONS = { "swipe", "touch", "close_max_timeout", "scrolling" }

local function bind(base)
    if OPTIONS then return end
    local V = require(base .. "/lib/validate")
    finite, number, integer, boolean, text, is_list = V.finite, V.number, V.integer, V.boolean, V.text, V.is_list
    sorted_keys, show, nest, BOOL = V.sorted_keys, V.show, V.nest, V.BOOL
    OPTIONS = option_specs()
    CLOSE_MAX_TIMEOUT = { to = "close_max_timeout", ok = integer(10, 2000), expect = "a whole number from 10 to 2000", hyprland = 1000 }
    ALL_OPTIONS = {}   -- every option spec, by `to`
    for _, section in pairs(OPTIONS) do
        for _, spec in pairs(section) do ALL_OPTIONS[spec.to] = spec end
    end
    ALL_OPTIONS[CLOSE_MAX_TIMEOUT.to] = CLOSE_MAX_TIMEOUT
end

local function option_value(spec, v) return spec.ok == boolean and v or (math.tointeger(v) or v) end

------------------------------------------------------------------------------
-- Gesture entries.
------------------------------------------------------------------------------

-- The file's direction, Hyprland's word for it, and its rank in the sort.
local DIRECTIONS = {
    up = { "up", 0 }, down = { "down", 0 }, left = { "left", 0 }, right = { "right", 0 },
    horizontal = { "horizontal", 1 }, vertical = { "vertical", 1 }, any = { "swipe", 2 },
    pinch_close = { "pinchout", 0 }, pinch_open = { "pinchin", 0 }, pinch = { "pinch", 1 },
}
local DIRECTION_EXPECT = "up, down, left, right, horizontal, vertical, any, pinch_close, pinch_open or pinch"
local PINCH = { pinch_close = true, pinch_open = true, pinch = true }
local AXIS = { horizontal = true, vertical = true }

-- Each action: its Hyprland name (nil: callbacks), the parameters it takes, and the directions it
-- allows (nil: all).
local ACTIONS = {
    move = { native = "move", params = {} },
    resize = { native = "resize", params = {} },
    fullscreen = { native = "fullscreen", params = { mode = true } },
    float = { native = "float", params = { mode = true } },
    close = { native = "close", params = {} },
    workspace = { native = "workspace", params = {}, axis = true },
    special = { native = "special", params = { workspace = true } },
    scroll_move = { native = "scroll_move", params = {} },
    zoom = { native = "cursor_zoom", params = { mode = true, level = true } },
    shortcut = { params = { shortcut = true } },
    page = { params = { target = true } },
    adjust = { params = { target = true }, axis = true },
    command = { params = { command = true } },
}
local ACTION_EXPECT = "move, resize, fullscreen, float, close, workspace, special, scroll_move, zoom, shortcut, page, adjust or command"
local MODES = {
    fullscreen = { { fullscreen = true, maximize = true }, "fullscreen or maximize" },
    float = { { toggle = true, float = true, tile = true }, "toggle, float or tile" },
    zoom = { { toggle = true, mult = true, live = true }, "toggle, mult or live" },
}
local TARGETS = {
    page = { { back = { mods = "ALT", key = "Left" }, forward = { mods = "ALT", key = "Right" } }, "back or forward" },
    adjust = { { volume = { "hyprnux-configs/volumeUp", "hyprnux-configs/volumeDown" },
        brightness = { "hyprnux-configs/brightnessUp", "hyprnux-configs/brightnessDown" } }, "volume or brightness" },
}
local MOD_ORDER = { "SUPER", "CTRL", "ALT", "SHIFT" }
local MOD_RANK = { SUPER = 1, CTRL = 2, ALT = 3, SHIFT = 4 }
local KNOWN = { fingers = true, direction = true, action = true, mods = true, scale = true, any_app = true, enabled = true,
    mode = true, level = true, workspace = true, shortcut = true, target = true, command = true }
local PARAM_ORDER = { "mode", "level", "workspace", "shortcut", "target", "command" }
local SHORTCUT_EXPECT = 'a shortcut "<source>/<id>"'

-- "ALT super" -> "SUPER ALT" (Settings' order), nil when a word is not a modifier or comes twice.
local function canonical_mods(v)
    if type(v) ~= "string" then return nil end
    if v == "" then return "" end
    local seen = {}
    for word in (v .. " "):gmatch("([^ ]*) ") do   -- one space apart: an empty word is a stray space
        if not MOD_RANK[word] or seen[word] then return nil end
        seen[word] = true
    end
    local out = {}
    for _, m in ipairs(MOD_ORDER) do
        if seen[m] then out[#out + 1] = m end
    end
    return table.concat(out, " ")
end

-- One entry of the file (or of DEFAULTS) into a gesture, problems through problem(msg); nil when it
-- is skipped. `known(owner)` says whether a shortcut exists; nil leaves that check to settle().
local function entry_of(t, i, problem, known)
    local at = ("gestures[%d]"):format(i)
    if type(t) ~= "table" then
        problem(at .. ": expected a table { fingers, direction, action, ... }; skipped")
        return nil
    end
    local action = ACTIONS[t.action]
    for _, k in ipairs(sorted_keys(t)) do
        if not KNOWN[k] then
            problem("unknown key '" .. at .. "." .. show(k) .. "' ignored")
        elseif action and (k == "mode" or k == "level" or k == "workspace" or k == "shortcut" or k == "target" or k == "command")
            and not action.params[k] then
            problem(("%s.%s: not used by %s; ignored"):format(at, k, t.action))
        end
    end
    local ok = true
    local function bad(key, msg)
        problem(("%s.%s: %s; skipped"):format(at, key, msg))
        ok = false
    end
    local e = { index = i }

    local dir = DIRECTIONS[t.direction]
    if t.fingers == nil then bad("fingers", "missing")
    elseif not integer(2, 5)(t.fingers) then bad("fingers", "expected 3, 4 or 5 (2 with a pinch)")
    elseif t.fingers == 2 and dir and not PINCH[t.direction] then bad("fingers", "2 fingers only with a pinch direction")
    else e.fingers = math.tointeger(t.fingers) end

    if t.direction == nil then bad("direction", "missing")
    elseif not dir then bad("direction", "expected " .. DIRECTION_EXPECT)
    else e.direction, e.hdir, e.rank = t.direction, dir[1], dir[2] end

    if t.action == nil then bad("action", "missing")
    elseif not action then bad("action", "expected " .. ACTION_EXPECT)
    else
        e.action = t.action
        if action.axis and dir and not AXIS[t.direction] then bad("direction", t.action .. " needs horizontal or vertical") end
    end

    if action then
        local p = action.params
        if p.mode and t.mode ~= nil then
            local m = MODES[t.action]
            if m[1][t.mode] then e.mode = t.mode else bad("mode", "expected " .. m[2]) end
        end
        if t.action == "zoom" then
            local mode = e.mode or (t.mode == nil and "toggle") or nil
            if mode == "live" and dir and not PINCH[t.direction] then bad("direction", "zoom live needs a pinch direction") end
            if t.level == nil then
                if mode ~= nil and mode ~= "live" then bad("level", "missing") end
            elseif number(1.1, 10)(t.level) then e.level = t.level
            else bad("level", "expected a number from 1.1 to 10") end
        end
        if p.workspace then
            if t.workspace == nil then bad("workspace", "missing")
            elseif text(64)(t.workspace) then e.workspace = t.workspace
            else bad("workspace", "expected a name of 1 to 64 characters, without control characters") end
        end
        if p.shortcut then
            if t.shortcut == nil then bad("shortcut", "missing")
            elseif type(t.shortcut) ~= "string" or #t.shortcut > 128 or not t.shortcut:find("^[%w_%-]+/[%w_%-]+$") then
                bad("shortcut", "expected " .. SHORTCUT_EXPECT)
            elseif known and not known(t.shortcut) then
                bad("shortcut", "no shortcut '" .. t.shortcut .. "' in this session")
            else e.shortcut = t.shortcut end
        end
        if p.target then
            local targets = TARGETS[t.action]
            if t.target == nil then bad("target", "missing")
            elseif type(t.target) == "string" and targets[1][t.target] then e.target = t.target
            else bad("target", "expected " .. targets[2]) end
        end
        if p.command then
            if t.command == nil then bad("command", "missing")
            elseif text(512)(t.command) then e.command = t.command
            else bad("command", "expected a command of 1 to 512 characters, without control characters") end
        end
    end

    if t.mods ~= nil then
        local m = canonical_mods(t.mods)
        if m == nil then bad("mods", "expected SUPER, CTRL, ALT or SHIFT, each once, one space apart")
        elseif m ~= "" then e.mods = m end
    end
    if t.scale ~= nil then
        if number(0.5, 2)(t.scale) then e.scale = t.scale else bad("scale", "expected a number from 0.5 to 2") end
    end
    if t.any_app ~= nil then
        if boolean(t.any_app) then e.any_app = t.any_app else bad("any_app", "expected " .. BOOL) end
    end
    if t.enabled ~= nil and not boolean(t.enabled) then bad("enabled", "expected " .. BOOL) end
    e.enabled = t.enabled ~= false
    if not ok then return nil end
    return e
end

-- `entries` sorted for emission (stable: rank, then their order), exact duplicates removed.
local function arrange(entries, problem)
    local order = {}
    for i, e in ipairs(entries) do order[i] = { e = e, i = i } end
    table.sort(order, function(a, b)
        if a.e.rank ~= b.e.rank then return a.e.rank < b.e.rank end
        return a.i < b.i
    end)
    local out, taken = {}, {}
    for _, o in ipairs(order) do
        local e = o.e
        local key = ("%d|%s|%s"):format(e.fingers, e.hdir, e.mods or "")
        local first = taken[key]
        if first then
            problem(("gestures[%d]: same fingers, direction and modifiers as gestures[%d]; removed"):format(e.index, first.index))
        else
            taken[key], out[#out + 1] = e, e
        end
    end
    return out
end

-- The file's table (nil: no file) into { list = gestures to emit, in order, options = { to = value } }.
-- `known` as in entry_of. `vertical`: nil, or a function that says whether the desks are vertical; asked
-- only when the defaults are needed (no file, no `gestures`, a bad version), so a saved list never reads
-- the axis. Without it the horizontal defaults apply.
local function parse(d, problem, known, vertical)
    local function defaults_list(mark)
        local list = {}
        local source = vertical and vertical() == true and M.DEFAULTS_VERTICAL or M.DEFAULTS
        for i, t in ipairs(source) do
            local e = entry_of(t, i, problem, nil)
            if e then
                e.default = mark
                list[#list + 1] = e
            end
        end
        return list
    end
    local options = {}
    for to, spec in pairs(ALL_OPTIONS) do
        if spec.base ~= nil then options[to] = spec.base end
    end
    local function drop_unknown_default_shortcuts(list)
        if not known then return list end
        local out = {}
        for _, e in ipairs(list) do
            if not (e.shortcut and not known(e.shortcut)) then out[#out + 1] = e end
        end
        return out
    end
    if d == nil then return { list = drop_unknown_default_shortcuts(arrange(defaults_list(true), problem)), options = options } end

    local top = { version = true, gestures = true }
    for _, s in ipairs(SECTIONS) do top[s] = true end
    for _, k in ipairs(sorted_keys(d)) do
        if not top[k] then problem("unknown key '" .. show(k) .. "' ignored") end
    end
    if d.version ~= 1 then
        problem("version: expected 1; the default gestures apply")
        return { list = drop_unknown_default_shortcuts(arrange(defaults_list(true), problem)), options = options }
    end

    local list
    if d.gestures == nil then
        list = defaults_list(true)
    elseif not is_list(d.gestures) then
        problem("gestures: expected a list; the default gestures apply")
        list = defaults_list(true)
    else
        list = {}
        for i, t in ipairs(d.gestures) do
            if type(t) == "table" and type(t.shortcut) == "string" and REMOVED_SHORTCUTS[t.shortcut] then
                local renamed = {}
                for k, v in pairs(t) do renamed[k] = v end
                renamed.shortcut, t = REMOVED_SHORTCUTS[t.shortcut], renamed
            end
            local e = entry_of(t, i, problem, known)
            if e and e.enabled then list[#list + 1] = e end
        end
    end
    list = drop_unknown_default_shortcuts(arrange(list, problem))

    for _, section in ipairs(SECTIONS) do
        local v = d[section]
        if section == "close_max_timeout" then
            if v ~= nil then
                if CLOSE_MAX_TIMEOUT.ok(v) then options[CLOSE_MAX_TIMEOUT.to] = option_value(CLOSE_MAX_TIMEOUT, v)
                else problem("close_max_timeout: expected " .. CLOSE_MAX_TIMEOUT.expect) end
            end
        elseif v ~= nil and type(v) ~= "table" then
            problem(section .. ": expected a table")
        elseif v ~= nil then
            for _, k in ipairs(sorted_keys(v)) do
                local spec, key = OPTIONS[section][k], section .. "." .. show(k)
                if not spec then problem("unknown key '" .. key .. "' ignored")
                elseif not spec.ok(v[k]) then problem(key .. ": expected " .. spec.expect)
                else options[spec.to] = option_value(spec, v[k]) end
            end
        end
    end
    return { list = list, options = options }
end
M.parse = parse

------------------------------------------------------------------------------
-- Emission: an entry into hl.gesture's spec.
------------------------------------------------------------------------------

-- Whether an on-release gesture went far enough: dx, dy the swipe's sums, s the pinch's last scale.
local function reached(direction, dx, dy, s, scale)
    local min = M.SWIPE_MIN / scale
    if direction == "up" then return -dy >= min end
    if direction == "down" then return dy >= min end
    if direction == "left" then return -dx >= min end
    if direction == "right" then return dx >= min end
    if direction == "horizontal" then return math.abs(dx) >= min end
    if direction == "vertical" then return math.abs(dy) >= min end
    if direction == "any" then return math.max(math.abs(dx), math.abs(dy)) >= min end
    if not (finite(s) and s > 0) then return false end
    local l, pmin = math.log(s), M.PINCH_MIN / scale
    if direction == "pinch_open" then return l >= pmin end
    if direction == "pinch_close" then return -l >= pmin end
    return math.abs(l) >= pmin   -- pinch
end
M.reached = reached

local function delta(ev)
    local d = type(ev) == "table" and type(ev.delta) == "table" and ev.delta or {}
    local x, y = tonumber(d.x) or 0, tonumber(d.y) or 0
    return finite(x) and x or 0, finite(y) and y or 0
end

-- Runs a shortcut's action: a dispatcher, or a function bind's own function.
local function run(action)
    if type(action) == "function" then action()
    elseif action ~= nil then hl.dispatch(action) end
end

-- { start, update, finish } that runs `fire(dx, dy, s)` once, at the end, when the gesture went far
-- enough and was not cancelled (dx, dy, s as reached() takes them). Hyprland calls start with the
-- first update's event, then update with that same event and each later one: only update counts.
-- e = { direction (the file's word), scale? }.
local function on_release(e, fire)
    local dx, dy, s = 0, 0, 1
    return {
        start = function() dx, dy, s = 0, 0, 1 end,
        update = function(ev)
            local x, y = delta(ev)
            dx, dy = dx + x, dy + y
            local p = type(ev) == "table" and tonumber(ev.scale)
            if p then s = p end
        end,
        finish = function(ev)
            local go = not (type(ev) == "table" and ev.cancelled) and reached(e.direction, dx, dy, s, e.scale or 1)
            local x, y, p = dx, dy, s
            dx, dy, s = 0, 0, 1
            if go then fire(x, y, p) end
        end,
    }
end

-- { start, update, finish } that runs up() or down() once per STEP / scale units on the axis
-- (up and right count up), as the fingers move.
local function stepping(e, up, down)
    local acc, step = 0, M.STEP / (e.scale or 1)
    return {
        start = function() acc = 0 end,
        update = function(ev)
            local x, y = delta(ev)
            acc = acc + (e.direction == "vertical" and -y or x)
            while acc >= step do
                acc = acc - step
                up()
            end
            while acc <= -step do
                acc = acc + step
                down()
            end
        end,
        finish = function() acc = 0 end,
    }
end

-- The fields Hyprland compares to remove a gesture (unset), as they were sent.
local function match_of(e)
    return { fingers = e.fingers, direction = e.hdir, mods = e.mods, scale = e.scale, disable_inhibit = e.any_app or nil }
end

-- hl.gesture's spec for `e`; `binds` resolves a shortcut when it first runs (every layer has
-- bound its keys by then).
local function spec_of(e, binds)
    local spec = match_of(e)
    local a = ACTIONS[e.action]
    if a.native then
        spec.action, spec.mode, spec.workspace_name = a.native, e.mode, e.workspace
        if e.level then spec.zoom_level = ("%g"):format(e.level) end
    elseif e.action == "shortcut" then
        local resolved, action = false, nil
        spec.action = on_release(e, function()
            if not resolved then resolved, action = true, binds and binds.action(e.shortcut) end
            run(action)
        end)
    elseif e.action == "page" then
        local d = hl.dsp.send_shortcut(TARGETS.page[1][e.target])
        spec.action = on_release(e, function() hl.dispatch(d) end)
    elseif e.action == "command" then
        local d = hl.dsp.exec_cmd(e.command)
        spec.action = on_release(e, function() hl.dispatch(d) end)
    else   -- adjust
        local owners, cache = TARGETS.adjust[1][e.target], {}
        local function step(i)
            return function()
                if cache[i] == nil then cache[i] = binds and binds.action(owners[i]) or false end
                run(cache[i] or nil)
            end
        end
        spec.action = stepping(e, step(1), step(2))
    end
    return spec
end

-- What was sent for `e`, as docs/gesture-vectors.json writes it.
local function describe(e)
    local d = match_of(e)
    local a = ACTIONS[e.action]
    if a.native then
        d.action, d.mode, d.workspace_name = a.native, e.mode, e.workspace
        if e.level then d.zoom_level = ("%g"):format(e.level) end
    elseif e.action == "adjust" then
        local owners = TARGETS.adjust[1][e.target]
        d.callbacks, d.step, d.runs = "steps", M.STEP / (e.scale or 1), { up = owners[1], down = owners[2] }
    else
        d.callbacks = "on_release"
        d.threshold = (PINCH[e.direction] and M.PINCH_MIN or M.SWIPE_MIN) / (e.scale or 1)
        if e.action == "shortcut" then d.runs = { shortcut = e.shortcut }
        elseif e.action == "page" then
            local s = TARGETS.page[1][e.target]
            d.runs = { send_shortcut = { mods = s.mods, key = s.key } }
        else d.runs = { exec_cmd = e.command } end
    end
    return d
end
M.describe = describe

-- Hyprland's swipe directions that a gesture on `direction` would share fingers with.
local OVERLAP = {
    horizontal = { horizontal = true, left = true, right = true, swipe = true },
    vertical = { vertical = true, up = true, down = true, swipe = true },
    left = { left = true, horizontal = true, swipe = true }, right = { right = true, horizontal = true, swipe = true },
    up = { up = true, vertical = true, swipe = true }, down = { down = true, vertical = true, swipe = true },
    swipe = { swipe = true, horizontal = true, vertical = true, left = true, right = true, up = true, down = true },
}

------------------------------------------------------------------------------
-- The instance: one per base (api), holding what it sent.
------------------------------------------------------------------------------

-- opts.guard(option) replaces the scan of custom.lua (tests): true when custom.lua sets that option.
function M.new(api, opts)
    opts = opts or {}
    bind(api.base)
    local FILE = "hyprnux/gestures"
    local where = api.short and api.short(api.config .. "/" .. FILE .. ".lua") or (FILE .. ".lua")
    local binds = api.lib and api.lib.binds
    local function known(owner) return binds ~= nil and binds.action(owner) ~= nil end
    -- Whether the desks are vertical, for the defaults only (lib/modes M.vertical reads the data files through
    -- api.data, cached per load, so a repl apply() answers as the load did: a change of the setting reloads).
    -- opts.vertical (a function or a boolean) replaces it in tests. Horizontal when lib/modes cannot be loaded.
    local function vertical()
        if opts.vertical ~= nil then
            if type(opts.vertical) == "function" then return opts.vertical() == true end
            return opts.vertical == true
        end
        local ok, modes = pcall(require, api.base .. "/lib/modes")
        return ok and type(modes) == "table" and type(modes.vertical) == "function" and modes.vertical(api) == true
    end
    -- What is in Hyprland now from here, in sending order; what a borrower took off (held); the
    -- borrower's own spec; a list apply() validated while it was there (pending).
    local sent, held, borrowed, pending = {}, nil, nil, nil
    local sent_options = {}
    local guard, unread   -- custom.lua's option guard (lib/custom), and why custom.lua is not read
    local inst = {}

    local function emit(e)
        hl.gesture(spec_of(e, binds))
        sent[#sent + 1] = e
    end
    local function unset(e)
        local spec = match_of(e)
        spec.action = "unset"
        hl.gesture(spec)
    end
    local function unset_all()
        for i = #sent, 1, -1 do unset(sent[i]) end
        sent = {}
    end

    -- Whether custom.lua sets `option`, from one scan of its text with lib/pointing's reader.
    -- Without that reader custom.lua counts as setting every option (`unread` says why).
    local function custom_sets(option)
        if opts.guard then return opts.guard(option) end
        if not guard then
            local ok, P = pcall(require, api.base .. "/lib/pointing")
            local read = ok and type(P) == "table" and P.read_file or nil
            local g
            g, unread = require(api.base .. "/lib/custom").read_guard(read, api.config)
            guard = g.option
        end
        return guard(option)
    end

    -- At load, every option; later (`problem` given) only what changed, never one custom.lua sets:
    -- when custom.lua cannot be read, a changed option is held back and that is a problem.
    local function send_options(values, problem)
        local out, held_back = {}, false
        if not problem then
            for to, v in pairs(values) do out[to] = v end
        else
            for to, spec in pairs(ALL_OPTIONS) do
                local want = values[to]
                if want == nil and sent_options[to] ~= nil then
                    want = spec.base
                    if want == nil then want = spec.hyprland end
                end
                if want ~= nil and want ~= sent_options[to] then
                    if not custom_sets("gestures." .. to) then out[to] = want
                    elseif unread then held_back = true end
                end
            end
        end
        if held_back then problem(unread .. "; the options are not sent") end
        for to, v in pairs(out) do sent_options[to] = v end
        if next(out) then hl.config({ gestures = nest(out) }) end
    end

    -- Once every layer has loaded: a shortcut no layer bound is taken back off and reported, in
    -- the file's order, after the load's other problems (a default one without a word: its
    -- package is not installed).
    function inst.settle()
        local missing = {}
        local function keep(e)
            if not e.shortcut or known(e.shortcut) then return true end
            if not e.default then missing[#missing + 1] = e end
            return false
        end
        local still = {}
        for _, e in ipairs(sent) do
            if keep(e) then still[#still + 1] = e else unset(e) end
        end
        sent = still
        if held then
            local h = {}
            for _, e in ipairs(held) do if keep(e) then h[#h + 1] = e end end
            held = h
        end
        table.sort(missing, function(a, b) return a.index < b.index end)
        for _, e in ipairs(missing) do
            api.report(where, ("gestures[%d].shortcut: no shortcut '%s' in this session; skipped"):format(e.index, e.shortcut))
        end
    end

    -- At load (defaults/gestures.lua): the file, or the defaults. Shortcuts are checked by settle().
    function inst.load()
        local problems = {}
        local function problem(msg) problems[#problems + 1] = msg end
        local d = api.data(FILE)   -- a broken file is reported by data() itself: the defaults apply
        local out = parse(d, problem, nil, vertical)
        send_options(out.options, nil)
        for _, e in ipairs(out.list) do emit(e) end
        for _, msg in ipairs(problems) do api.report(where, msg) end
        if api.after_load then api.after_load(inst.settle) end
        return problems
    end

    -- After the file changed (hyprctl repl): takes this base's gestures off (last sent first),
    -- reads the file again and sends its list and changed options. Returns "ok" when there
    -- is no problem (an empty answer is "unknown request" to hyprctl repl), else the problems, one
    -- per line, the texts report_text lists. While a borrower holds some fingers (the welcome
    -- tour), the answer is the same and comes now, the options apply now, and the list goes out
    -- when the borrower gives them back. repl emptied Hyprland's error list: the base's problems
    -- are listed again first.
    function inst.apply()
        api.relist_errors()
        local problems = {}
        local function problem(msg) problems[#problems + 1] = msg end
        local d, err = api.data(FILE, true)
        if err then problem(err) end
        local out = parse(not err and d or nil, problem, known, vertical)
        send_options(out.options, problem)
        if borrowed then
            pending = out.list
        else
            unset_all()
            for _, e in ipairs(out.list) do emit(e) end
        end
        for _, msg in ipairs(problems) do
            if api.once("gestures:apply:" .. msg) then api.report("hyprnux.gestures.apply", msg) end
        end
        return #problems == 0 and "ok" or table.concat(problems, "\n")
    end

    -- Lends some fingers to `spec` (a swipe hl.gesture spec without modifiers): every gesture of
    -- this list on its fingers whose direction it would share (any modifiers) is taken off, then
    -- `spec` goes in. Once only until give_back().
    function inst.take_over(spec)
        if borrowed then return end
        local over = OVERLAP[spec.direction] or {}
        local keep = {}
        held = {}
        for _, e in ipairs(sent) do
            if e.fingers == spec.fingers and over[e.hdir] then held[#held + 1] = e else keep[#keep + 1] = e end
        end
        for i = #held, 1, -1 do unset(held[i]) end
        sent = keep
        hl.gesture(spec)
        borrowed = spec
    end

    -- Takes the borrower's gesture off and puts back what take_over took, or the whole list an
    -- apply() validated meanwhile.
    function inst.give_back()
        if not borrowed then return end
        hl.gesture({ fingers = borrowed.fingers, direction = borrowed.direction, mods = borrowed.mods, scale = borrowed.scale,
            disable_inhibit = borrowed.disable_inhibit, action = "unset" })
        borrowed = nil
        if pending then
            unset_all()
            for _, e in ipairs(pending) do emit(e) end
        else
            for _, e in ipairs(held or {}) do emit(e) end
        end
        held, pending = nil, nil
    end

    -- What this base sent and has not taken off, in sending order, as docs/gesture-vectors.json
    -- writes a gesture.
    function inst.emitted()
        local out = {}
        for i, e in ipairs(sent) do out[i] = describe(e) end
        return out
    end
    function inst.options() return sent_options end
    return inst
end

local instances = setmetatable({}, { __mode = "k" })
local function instance(api)
    instances[api] = instances[api] or M.new(api)
    return instances[api]
end

-- At load: emits the file's list (defaults/gestures.lua).
function M.load(api) return instance(api).load() end

-- hyprnux.gestures, set by defaults/gestures.lua: `hyprctl repl 'return hyprnux.gestures.apply()'`
-- sends the file again; the welcome tour borrows the 4-finger swipe and counts it with on_release.
function M.exports(api)
    local inst = instance(api)
    return {
        apply = function() return inst.apply() end,
        emitted = function() return inst.emitted() end,
        take_over = function(spec) return inst.take_over(spec) end,
        give_back = function() return inst.give_back() end,
        -- The callbacks of an on-release gesture in `direction` (the file's word) at scale 1.
        on_release = function(direction, fire) return on_release({ direction = direction }, fire) end,
        swipe_min = M.SWIPE_MIN,
    }
end

return M
