global <const> *
-- Settings' Mouse, Touchpad and Pointer pages: ~/.config/hypr/hyprnux/input.lua (only the settings a
-- person changed, `version = 1`), applied at load by lib/consumers' input consumer, then while
-- Hyprland runs by hyprnux.input.live(t) (a partial file, Settings' changes) and
-- hyprnux.input.rescan() (a device plugged or unplugged; nothing before the session has input
-- settings, see M.new). custom.lua beats all three.
-- Mouse values go to the global input.* options, except a custom curve and its scroll_points: the
-- curve's step follows each mouse's DPI, so the global input.accel_profile stays adaptive or flat
-- and every mouse gets an hl.device block with its own curve (a device value is free text and beats
-- the global one; Hyprland 0.57.0 refused "custom ..." in the global option, 0.57.1 takes it as the
-- choice "custom*"). Every touchpad gets an hl.device
-- block with the touchpad values, a pointing stick a block that never has a custom curve. A key of
-- the wrong type or out of range is reported and left out, the others still apply; an unknown key
-- is reported and ignored; a missing or wrong version applies nothing. Hyprland keeps no bounds on
-- Lua options, so every bound is checked here. Cases: docs/input-vectors.json.
-- A device udev has no data for is a note: it stays listed unclassified and in the text live and
-- rescan return, and is never reported as a configuration error (see is_note).
-- Nothing here spawns or writes: it reads /proc, /sys and /run/udev (lib/pointing) and the text of
-- custom.lua (lib/custom), and a runtime call stays far below Hyprland's 250 ms.

local M = {}

-- lib/validate's checks and helpers, and KEYS built with them: set by bind(), which M.new calls
-- (the base's path comes with the api), so only an instance validates.
local finite, number, integer, boolean, text, enum, sorted_keys, show, nest, BOOL
local KEYS

local FOCUS = { hover = 1, click = 2 }
local SECONDARY = { two_fingers = true, corner = false }
local TAP_MAP = { secondary = "lrm", middle = "lmr" }
-- scroll_button: Hyprland's scroll_method and the evdev button (BTN_MIDDLE, BTN_SIDE, BTN_EXTRA).
-- none sends the button only: Hyprland 0.57.1 refuses an empty scroll_method (2fg, edge,
-- on_button_down or no_scroll), and leaving it unset keeps each device's own method.
local SCROLL_BUTTON = { none = { button = 0 }, middle = { method = "on_button_down", button = 274 },
    back = { method = "on_button_down", button = 275 }, forward = { method = "on_button_down", button = 276 } }
local TOUCHPAD_SCROLL = { two_fingers = "2fg", edge = "edge" }
local PROFILES = { none = true, standard = true, soft = true, progressive = true, precise = true, custom = true }
local CURVED = { soft = true, progressive = true, precise = true, custom = true }   -- need a curve

-- Every plain key, by section: its check, what a problem says it expects, and the Hyprland option it
-- sets (`to`, through `map`). Keys without `to` feed the blocks and curves (derive below).
-- Hyprland's Lua option names use underscores where its config docs show hyphens (tap_to_click).
local SECTIONS = { "pointer", "cursor", "mouse", "touchpad" }
local function keys() return {
    pointer = {
        focus = { ok = enum(FOCUS), expect = "hover or click", to = "input.follow_mouse", map = function(v) return FOCUS[v] end },
        focus_threshold = { ok = number(0, 100), expect = "a number from 0 to 100", to = "input.follow_mouse_threshold" },
        refocus = { ok = boolean, expect = BOOL, to = "input.mouse_refocus" },
        warp = { ok = boolean, expect = BOOL, to = "cursor.no_warps", map = function(v) return not v end },
        warp_remember = { ok = boolean, expect = BOOL, to = "cursor.persistent_warps" },
        warp_back = { ok = boolean, expect = BOOL, to = "cursor.warp_back_after_non_mouse_input" },
        warp_on_workspace = { ok = integer(0, 2), expect = "0, 1 or 2", to = "cursor.warp_on_change_workspace", map = math.tointeger },
        warp_on_special = { ok = integer(0, 2), expect = "0, 1 or 2", to = "cursor.warp_on_toggle_special", map = math.tointeger },
        default_monitor = { ok = text(64), expect = "a name of 1 to 64 characters, without control characters", to = "cursor.default_monitor" },
        hotspot_padding = { ok = integer(0, 20), expect = "a whole number from 0 to 20", to = "cursor.hotspot_padding", map = math.tointeger },
    },
    cursor = {
        hide_after = { ok = number(0, 20), expect = "a number from 0 to 20", to = "cursor.inactive_timeout" },
        hide_while_typing = { ok = boolean, expect = BOOL, to = "cursor.hide_on_key_press" },
        hide_on_touch = { ok = boolean, expect = BOOL, to = "cursor.hide_on_touch" },
        hide_on_tablet = { ok = boolean, expect = BOOL, to = "cursor.hide_on_tablet" },
    },
    mouse = {
        speed = { ok = number(-1, 1), expect = "a number from -1 to 1" },
        acceleration = { table = true },
        dpi = { ok = integer(100, 32000), expect = "a whole number from 100 to 32000", map = math.tointeger },
        wheel_acceleration = { ok = number(0, 1), expect = "a number from 0 to 1" },
        natural_scroll = { ok = boolean, expect = BOOL, to = "input.natural_scroll" },
        scroll_speed = { ok = number(0.1, 2), expect = "a number from 0.1 to 2", to = "input.scroll_factor" },
        scroll_button = { ok = enum(SCROLL_BUTTON), expect = "none, middle, back or forward" },
        scroll_button_lock = { ok = boolean, expect = BOOL, to = "input.scroll_button_lock" },
        discrete_scroll = { ok = integer(0, 2), expect = "0, 1 or 2", to = "input.emulate_discrete_scroll", map = math.tointeger },
        left_handed = { ok = boolean, expect = BOOL, to = "input.left_handed" },
        -- Hyprland reads it under touchpad: but applies it to every mouse; touchpads get false in their block.
        middle_emulation = { ok = boolean, expect = BOOL, to = "input.touchpad.middle_button_emulation" },
    },
    touchpad = {
        enabled = { ok = boolean, expect = BOOL },
        disable_with_mouse = { ok = boolean, expect = BOOL },
        disable_with_external_touchpad = { ok = boolean, expect = BOOL },
        speed = { ok = number(-1, 1), expect = "a number from -1 to 1" },
        acceleration = { table = true },
        resolution = { table = true },
        left_handed = { ok = boolean, expect = BOOL },
        tap_to_click = { ok = boolean, expect = BOOL, to = "input.touchpad.tap_to_click" },
        tap_and_drag = { ok = boolean, expect = BOOL, to = "input.touchpad.tap_and_drag" },
        disable_while_typing = { ok = boolean, expect = BOOL, to = "input.touchpad.disable_while_typing" },
        natural_scroll = { ok = boolean, expect = BOOL, to = "input.touchpad.natural_scroll" },
        drag_lock = { ok = integer(0, 2), expect = "0, 1 or 2", to = "input.touchpad.drag_lock", map = math.tointeger },
        secondary_click = { ok = enum(SECONDARY), expect = "two_fingers or corner", to = "input.touchpad.clickfinger_behavior",
            map = function(v) return SECONDARY[v] end },
        tap_button_map = { ok = enum(TAP_MAP), expect = "secondary or middle", to = "input.touchpad.tap_button_map",
            map = function(v) return TAP_MAP[v] end },
        scroll_speed = { ok = number(0.1, 2), expect = "a number from 0.1 to 2", to = "input.touchpad.scroll_factor" },
        scroll_method = { ok = enum(TOUCHPAD_SCROLL), expect = "two_fingers or edge" },
        drag_3fg = { ok = integer(0, 2), expect = "0, 1 or 2", to = "input.touchpad.drag_3fg", map = math.tointeger },
    },
} end

local function bind(base)
    if KEYS then return end
    local V = require(base .. "/lib/validate")
    finite, number, integer, boolean, text, enum = V.finite, V.number, V.integer, V.boolean, V.text, V.enum
    sorted_keys, show, nest, BOOL = V.sorted_keys, V.show, V.nest, V.BOOL
    KEYS = keys()
end

------------------------------------------------------------------------------
-- Curves. The one formula (docs/input-vectors.json `curves`, read by the unit tests and by the two
-- copies of curve.rs, the Settings utility's settings-provider/src/curve.rs and Settings'
-- src/hyprland_input/curve.rs; a change to it must run settings-provider's tests and refresh the
-- frozen copy Hyprnux Settings' tests replay):
-- every number is written string.format("%.4f"), one space apart. A curve's points are scaled by
-- 2^speed (libinput ignores the speed with a custom curve) and capped at 10000; its step is the
-- file's step times dpi / 1000 (mouse, curve given at 1000 dpi) or times the touchpad's resolution
-- in u/mm (curve given in mm/ms), kept within 0.0001 to 10000. Operations run left to right as
-- written.
------------------------------------------------------------------------------

local function fmt(n) return ("%.4f"):format(n) end
local function points_text(step, points)
    local out = { fmt(math.min(10000, math.max(0.0001, step))) }
    for i, p in ipairs(points) do out[i + 1] = fmt(math.min(10000, p)) end
    return table.concat(out, " ")
end
M.points_text = points_text

local function scaled(points, speed)
    local out = {}
    for i, p in ipairs(points) do out[i] = p * 2 ^ speed end
    return out
end
function M.mouse_curve(curve, speed, dpi) return "custom " .. points_text(curve.step * dpi / 1000, scaled(curve.points, speed)) end
function M.touchpad_curve(curve, speed, resolution) return "custom " .. points_text(curve.step * resolution, scaled(curve.points, speed)) end

-- No acceleration with an accelerated wheel: the custom curve of a constant factor, what the flat
-- profile does on a mouse's raw counts.
function M.none_wheel_curve(speed) return "custom " .. points_text(1, { 0, math.max(0.005, 1 + speed) }) end

-- libinput's adaptive mouse profile at `speed` (filter-mouse.c), sampled every 0.05 u/ms over 64
-- points on raw counts, without its velocity averaging: Standard with an accelerated wheel.
function M.standard_curve(speed)
    local threshold = math.max(0.2, 0.4 - 0.25 * speed)
    local max_accel = 2 + 1.5 * speed
    local incline = 1.1 + 0.75 * speed
    local points = {}
    for i = 0, 63 do
        local v = i * 0.05
        local f
        if v < 0.07 then f = 10 * v + 0.3
        elseif v < threshold then f = 1
        else f = 1 + incline * (v - threshold) end
        points[i + 1] = v * math.min(max_accel, f)
    end
    return "custom " .. points_text(0.05, points)
end

-- The wheel's scroll_points at intensity a: gain 1 up to 18 u/ms (the first notch after a pause
-- reads 120 / 7 ms), then 1 + 3a(1 - e^(-(v - 18) / 30)); 32 points every 6 u/ms.
function M.wheel_points(a)
    local points = {}
    for i = 0, 31 do
        local v = i * 6
        local g = 1
        if v > 18 then g = 1 + 3 * a * (1 - math.exp(-(v - 18) / 30)) end
        points[i + 1] = v * g
    end
    return points_text(6, points)
end

-- A touchpad with a custom curve scrolls with two fingers at the adaptive profile's speed:
-- factor k = 0.9 * 0.2968 * 39.37 / resolution.
function M.touchpad_scroll_points(resolution) return points_text(1, { 0, 0.9 * 0.2968 * 39.37 / resolution }) end

------------------------------------------------------------------------------
-- Validation: a file (or live()'s partial file) into the values it holds, problems aside.
------------------------------------------------------------------------------

local CURVE_EXPECT = "a table { step = a number above 0, at most 10000, points = 2 to 64 numbers from 0 to 10000 }"

local function curve_of(c, where, problem)
    if type(c) ~= "table" then return problem(where .. ": expected " .. CURVE_EXPECT) end
    for _, k in ipairs(sorted_keys(c)) do
        if k ~= "step" and k ~= "points" then problem("unknown key '" .. where .. "." .. show(k) .. "' ignored") end
    end
    local ok = true
    if not (finite(c.step) and c.step > 0 and c.step <= 10000) then
        problem(where .. ".step: expected a number above 0, at most 10000")
        ok = false
    end
    local p, n = c.points, type(c.points) == "table" and #c.points or 0
    local count = 0
    for _ in pairs(type(p) == "table" and p or {}) do count = count + 1 end
    local bad = type(p) ~= "table" or n < 2 or n > 64 or count ~= n
    for i = 1, bad and 0 or n do
        if not (finite(p[i]) and p[i] >= 0 and p[i] <= 10000) then bad = true end
    end
    if bad then
        problem(where .. ".points: expected a list of 2 to 64 numbers from 0 to 10000")
        return nil
    end
    if p[1] ~= 0 then
        problem(where .. ".points: the first point must be 0")
        return nil
    end
    for i = 2, n do
        if p[i] < p[i - 1] then
            problem(("%s.points: point %d is below the one before"):format(where, i))
            return nil
        end
    end
    if not ok then return nil end
    return { step = c.step, points = table.move(p, 1, n, 1, {}) }
end

local function acceleration_of(t, where, problem)
    if type(t) ~= "table" then return problem(where .. ": expected a table { profile, curve }") end
    local out = {}
    for _, k in ipairs(sorted_keys(t)) do
        if k == "profile" then
            if enum(PROFILES)(t.profile) then out.profile = t.profile
            else problem(where .. ".profile: expected none, standard, soft, progressive, precise or custom") end
        elseif k == "curve" then
            out.curve = curve_of(t.curve, where .. ".curve", problem)
        else
            problem("unknown key '" .. where .. "." .. show(k) .. "' ignored")
        end
    end
    return out
end

-- `forget` (live() only): a name may be false, which forgets that touchpad's measure (kept as false
-- here, merge removes it); the file has no such word, an unmeasured touchpad is absent from it.
local function resolution_of(t, problem, forget)
    if type(t) ~= "table" then return problem("touchpad.resolution: expected a table of touchpad name = u/mm") end
    local out = {}
    for _, name in ipairs(sorted_keys(t)) do
        if not text(255)(name) then
            problem("touchpad.resolution['" .. show(name) .. "']: the key is not a touchpad name; ignored")
        elseif forget and t[name] == false then
            out[name] = false
        elseif not number(10, 200)(t[name]) then
            problem("touchpad.resolution['" .. show(name) .. "']: expected a number from 10 to 200")
        else
            out[name] = t[name]
        end
    end
    return out
end

-- The values of `t`, problems through problem(msg); nil when its version is not 1. `base` is the state
-- the values merge into: a profile that needs a curve is kept when either holds one. `live` is true
-- for a live() table: touchpad.resolution may then forget a touchpad (name = false).
local function validate(t, problem, base, live)
    if type(t) ~= "table" then
        problem("expected a table { version = 1, ... }")
        return nil
    end
    local top = { version = true }
    for _, s in ipairs(SECTIONS) do top[s] = true end
    for _, k in ipairs(sorted_keys(t)) do
        if not top[k] then problem("unknown key '" .. show(k) .. "' ignored") end
    end
    if t.version ~= 1 then
        problem("version: expected 1")
        return nil
    end
    local values = {}
    for _, section in ipairs(SECTIONS) do
        local s = t[section]
        if s ~= nil and type(s) ~= "table" then
            problem(section .. ": expected a table")
        elseif s ~= nil then
            local out = {}
            for _, k in ipairs(sorted_keys(s)) do
                local spec, key, v = KEYS[section][k], section .. "." .. show(k), s[k]
                if not spec then
                    problem("unknown key '" .. key .. "' ignored")
                elseif k == "acceleration" then
                    out.acceleration = acceleration_of(v, key, problem)
                elseif k == "resolution" then
                    out.resolution = resolution_of(v, problem, live)
                elseif not spec.ok(v) then
                    problem(key .. ": expected " .. spec.expect)
                else
                    out[k] = v   -- the file's word: derive maps it to Hyprland's value
                end
            end
            local acc = out.acceleration
            if acc and CURVED[acc.profile] and not acc.curve
                and not (base and base[section] and base[section].acceleration and base[section].acceleration.curve) then
                problem(("%s.acceleration.profile: %s needs a curve; ignored"):format(section, acc.profile))
                acc.profile = nil
            end
            values[section] = out
        end
    end
    return values
end

local function merge(state, values)
    for section, t in pairs(values) do
        local s = state[section] or {}
        state[section] = s
        for k, v in pairs(t) do
            if k == "acceleration" then
                s.acceleration = s.acceleration or {}
                for ak, av in pairs(v) do s.acceleration[ak] = av end
            elseif k == "resolution" then
                s.resolution = s.resolution or {}
                for name, r in pairs(v) do s.resolution[name] = r or nil end   -- false: forgotten
            else
                s[k] = v
            end
        end
    end
end

------------------------------------------------------------------------------
-- Derivation: the state and the devices into Hyprland options and blocks.
------------------------------------------------------------------------------

-- The DPI curves assume when the file has none: MOUSE_DPI of the first mouse udev gives one for,
-- an external mouse first; else libinput's own assumption, 1000.
local function device_dpi(devices, P)
    for pass = 1, 2 do
        for _, d in ipairs(devices) do
            if P.is_mouse(d) and d.dpi and (pass == 2 or d.external_mouse) then
                return d.dpi
            end
        end
    end
    return 1000
end

-- Whether a touchpad is on: touchpad.enabled false turns every touchpad off; with
-- disable_with_mouse, an internal touchpad goes off while an external mouse (libinput's rule, see
-- lib/pointing) is there, or, with disable_with_external_touchpad too, an external touchpad.
local function touchpad_on(d, devices, tp)
    if tp.enabled == false then return false end
    if not tp.disable_with_mouse or d.integration ~= "internal" then return true end
    for _, o in ipairs(devices) do
        if o ~= d and o.external_mouse then return false end
        if o ~= d and tp.disable_with_external_touchpad and o.touchpad and o.integration == "external" then return false end
    end
    return true
end

local function copy(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

-- { config = { ["input.x"] = v }, blocks = { { name, fields }, ... } } for `state` on `devices`.
-- `prev` is what was emitted per block ({ name = { field = v } }): a mouse that got a curve keeps its
-- block, with the global profile, once there is no curve to give it, else its old curve would stay.
local function derive(state, devices, P, problem, prev)
    local config, blocks = {}, {}
    for _, section in ipairs(SECTIONS) do
        local s = state[section] or {}
        for k, spec in pairs(KEYS[section]) do
            if spec.to and s[k] ~= nil then
                local v = s[k]
                if spec.map then v = spec.map(v) end
                config[spec.to] = v
            end
        end
    end

    local mouse, tp = state.mouse or {}, state.touchpad or {}
    if mouse.scroll_button ~= nil then
        local b = SCROLL_BUTTON[mouse.scroll_button]
        config["input.scroll_method"], config["input.scroll_button"] = b.method, b.button
    end
    local s = mouse.speed
    if s ~= nil then config["input.sensitivity"] = s end
    local acc = mouse.acceleration or {}
    local a = mouse.wheel_acceleration
    local mouse_profile = acc.profile or "standard"
    -- The mouse's curve and scroll_points, for the blocks (see below), when the profile or an
    -- accelerated wheel needs one; the global profile is the fallback of a pointer without a block.
    local mouse_curve
    if acc.profile ~= nil or a ~= nil then
        local speed, wheel = s or 0, (a or 0) > 0
        local p
        config["input.accel_profile"] = mouse_profile == "none" and "flat" or "adaptive"
        if CURVED[mouse_profile] then p = M.mouse_curve(acc.curve, speed, mouse.dpi or device_dpi(devices, P))
        elseif mouse_profile == "none" then p = wheel and M.none_wheel_curve(speed) or nil
        else p = wheel and M.standard_curve(speed) or nil end
        -- scroll_points counts only with a custom curve; "" leaves the wheel as it comes.
        if p then mouse_curve = { accel_profile = p, scroll_points = wheel and M.wheel_points(a) or "" } end
    end

    -- Homonyms share their blocks (name, name-1 ...): the first of them writes them, once. A mouse
    -- counts apart: lib/pointing refuses a mouse named like a touchpad, and says so for each.
    local tacc, done = tp.acceleration or {}, { mouse = {}, other = {} }
    for _, d in ipairs(devices) do
        local kind = P.is_mouse(d) and done.mouse or done.other
        if kind[d.name] then
            -- already written under this name
        elseif d.touchpad then
            kind[d.name] = true
            local names, why = P.block_names(d, devices)
            local on = touchpad_on(d, devices, tp)
            local fields = { sensitivity = tp.speed or 0, scroll_method = TOUCHPAD_SCROLL[tp.scroll_method or "two_fingers"],
                middle_button_emulation = false }
            local profile = tacc.profile or "standard"
            if profile == "none" then fields.accel_profile = "flat"
            elseif profile == "standard" then fields.accel_profile = "adaptive"
            else
                local r = tp.resolution and tp.resolution[d.name]
                if r then
                    fields.accel_profile = M.touchpad_curve(tacc.curve, tp.speed or 0, r)
                    fields.scroll_points = M.touchpad_scroll_points(r)
                else
                    fields.accel_profile = "adaptive"
                    if names then problem("touchpad.resolution: " .. show(d.name) .. " is not measured; Standard applies until it is") end
                end
            end
            if tp.left_handed ~= nil then fields.left_handed = tp.left_handed end
            if not names then problem("touchpad " .. show(d.name) .. ": " .. tostring(why) .. "; it keeps the mouse settings") end
            if P.is_unique(d) then
                fields.enabled = on
            elseif not on then
                problem("touchpad " .. show(d.name) .. ": cannot be turned off, its name is not unique")
            end
            for _, n in ipairs(names or {}) do blocks[#blocks + 1] = { name = n, fields = copy(fields) } end
        elseif P.is_mouse(d) then
            local names, why = P.block_names(d, devices)
            local fields = mouse_curve
            for _, n in ipairs(names or {}) do
                if not fields and prev[n] and prev[n].accel_profile then
                    fields = { accel_profile = config["input.accel_profile"] or "adaptive", scroll_points = "" }
                end
            end
            if fields then
                kind[d.name] = true
                if names then
                    for _, n in ipairs(names) do blocks[#blocks + 1] = { name = n, fields = copy(fields), mouse = true } end
                else
                    problem("mouse " .. show(d.name) .. ": " .. tostring(why) .. "; it follows the global profile")
                end
            end
        elseif d.pointingstick and (s ~= nil or config["input.accel_profile"] ~= nil) then
            -- libinput reads a custom curve on a stick's raw units, without its trackpoint multiplier.
            kind[d.name] = true
            local names, why = P.block_names(d, devices)
            if names then
                local fields = { sensitivity = s }
                if config["input.accel_profile"] ~= nil then fields.accel_profile = mouse_profile == "none" and "flat" or "adaptive" end
                for _, n in ipairs(names) do blocks[#blocks + 1] = { name = n, fields = copy(fields) } end
            else
                problem("pointing stick " .. show(d.name) .. ": " .. tostring(why) .. "; it follows the mouse settings")
            end
        end
    end
    return { config = config, blocks = blocks }
end

------------------------------------------------------------------------------
-- The instance: one per base (api), holding the state, the devices and what was emitted.
------------------------------------------------------------------------------

-- Whether a problem is only a note, not a configuration error: lib/pointing's line for a device udev
-- has no data for (just plugged, going away, a container). A note stays in the text live and rescan
-- return, and never reaches api.report, so it is no banner and no entry of hyprctl configerrors.
local function is_note(msg) return msg:find("^no udev data for ") ~= nil end

-- opts.read(path, max) replaces lib/pointing's file reader (tests); opts.pointing the device module.
function M.new(api, opts)
    opts = opts or {}
    bind(api.base)
    local custom = require(api.base .. "/lib/custom")
    local P = opts.pointing or require(api.base .. "/lib/pointing")
    local read = opts.read or (type(P) == "table" and P.read_file)
    local state, devices = {}, nil
    -- What this instance gave Hyprland: { config = { key = v }, blocks = { name = { field = v } } }.
    local emitted = { config = {}, blocks = {} }
    -- Whether this session has input settings: input.lua with version 1 at load, or a live() table
    -- with version 1 (Settings writes input.lua before it calls live, so the next load applies
    -- them too). Until then rescan sends nothing: a reload would send nothing either, and a block
    -- would beat the global input.* that custom.lua and hyprland.d set for the touchpads.
    local applied = false
    local guards
    local inst = {}

    local function scan(problem)
        if type(P) ~= "table" or type(P.scan) ~= "function" then
            problem("lib/pointing is missing: no device is classified")
            devices = {}
            return
        end
        local list, problems = P.scan(read)
        devices = list
        for _, p in ipairs(problems or {}) do problem(p) end
    end
    local function guard()
        -- Without a reader (lib/pointing missing, which scan reports), custom.lua counts as setting everything.
        guards = guards or custom.read_guard(read, api.config)
        return guards
    end

    -- Whether custom.lua sets field `f` of block `b`. `g` is nil at load: custom.lua runs later and wins by
    -- itself, except over a mouse block, which would beat the global accel_profile it sets (a device
    -- value beats the global one), so a mouse block's curve and points give way to it, the points to
    -- input.scroll_points too.
    local function held(b, f, g)
        if g and g.field(b.name, f) then return true end
        if not b.mouse then return false end
        local o = g or guard()
        return o.option("input.accel_profile") or (f == "scroll_points" and o.option("input.scroll_points"))
    end

    -- Sends `out`, leaving out what `skip` says and, with `diff`, what Hyprland already has from here.
    local function send(out, diff, g)
        local cfg = {}
        for k, v in pairs(out.config) do
            if not (diff and emitted.config[k] == v) and not (g and g.option(k)) then
                cfg[k], emitted.config[k] = v, v
            end
        end
        if next(cfg) then hl.config(nest(cfg)) end
        for _, b in ipairs(out.blocks) do
            local rec = emitted.blocks[b.name] or {}
            local want = b.fields
            -- A touchpad turned off while alone under its name, and the name shared now: the block
            -- may reach the newcomer, and off is never written under a shared name (lib/pointing
            -- is_unique), so it goes back on.
            if want.enabled == nil and rec.enabled == false then
                want = copy(want)
                want.enabled = true
            end
            local fields = {}
            for f, v in pairs(want) do
                if not (diff and rec[f] == v) and not held(b, f, g) then fields[f], rec[f] = v, v end
            end
            emitted.blocks[b.name] = rec
            if next(fields) then
                fields.name = b.name
                hl.device(fields)
            end
        end
    end

    -- At load (the consumer): the file's values, every block. custom.lua runs later and wins.
    function inst.load(d)
        local problems = {}
        local function problem(msg) problems[#problems + 1] = msg end
        local values = validate(d, problem, nil)
        if not values then return problems end
        applied = true
        state = {}
        merge(state, values)
        scan(problem)
        send(derive(state, devices, P, problem, emitted.blocks), false, nil)
        -- The loader reports what this returns: the notes stay out.
        local errors = {}
        for _, msg in ipairs(problems) do
            if not is_note(msg) then errors[#errors + 1] = msg end
        end
        return errors
    end

    local function finish(where, problems)
        for _, msg in ipairs(problems) do
            if not is_note(msg) and api.once("input:" .. where .. ":" .. msg) then api.report(where, msg) end
        end
        return #problems == 0 and "ok" or table.concat(problems, "\n")
    end

    -- Settings' changes while Hyprland runs: `t` has the shape of input.lua with only the changed
    -- keys. Sends what differs from what this base already gave Hyprland, never a key custom.lua sets.
    -- Returns "ok" when there is no problem (an empty answer is "unknown request" to hyprctl repl),
    -- else the problems and notes, one per line (report_text lists the problems only).
    -- repl emptied Hyprland's error list: the base's problems are listed again first.
    function inst.live(t)
        api.relist_errors()
        local problems = {}
        local function problem(msg) problems[#problems + 1] = msg end
        local values = validate(t, problem, state, true)
        if values then
            applied = true
            merge(state, values)
            if not devices then scan(problem) end
            send(derive(state, devices, P, problem, emitted.blocks), true, guard())
        end
        return finish("hyprnux.input.live", problems)
    end

    -- A device came or went: classify again, give a full block to a device that never had one, and
    -- otherwise only what changed (`enabled`, or a curve following a new mouse's DPI). Nothing for a
    -- device custom.lua names in an hl.device, and nothing at all before the session has input
    -- settings (`applied`, which returns "ok" too: no problem). Same return as live. repl emptied Hyprland's error list: the base's problems are listed again
    -- first, whatever rescan sends.
    function inst.rescan()
        api.relist_errors()
        if not applied then return "ok" end
        local problems = {}
        local function problem(msg) problems[#problems + 1] = msg end
        scan(problem)
        local out = derive(state, devices, P, problem, emitted.blocks)
        local g = guard()
        local blocks = {}
        for _, b in ipairs(out.blocks) do
            if not g.named(b.name) then
                if emitted.blocks[b.name] and not b.mouse then
                    blocks[#blocks + 1] = { name = b.name, fields = { enabled = b.fields.enabled } }
                else
                    blocks[#blocks + 1] = b
                end
            end
        end
        send({ config = out.config, blocks = blocks }, true, g)
        return finish("hyprnux.input.rescan", problems)
    end

    function inst.state() return state end
    function inst.emitted() return emitted end
    return inst
end

local instances = setmetatable({}, { __mode = "k" })
local function instance(api)
    instances[api] = instances[api] or M.new(api)
    return instances[api]
end

-- The consumer of hyprnux/input.lua (lib/consumers).
function M.consume(d, api) return instance(api).load(d) end

-- hyprnux.input, set by defaults/input.lua whether or not the file exists: Settings calls
-- `hyprctl repl 'return hyprnux.input.live({ version = 1, ... })'`, the input watch service
-- `hyprctl repl 'return hyprnux.input.rescan()'`. Each returns "ok" when there is no problem, else its problems as text, one per line.
function M.exports(api)
    local inst = instance(api)
    return { live = function(t) return inst.live(t) end, rescan = function() return inst.rescan() end }
end

return M
