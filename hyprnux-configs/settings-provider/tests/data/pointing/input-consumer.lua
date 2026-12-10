-- A stand-in for the Hyprnux base's `M.input` consumer, for Settings' own
-- tests (src/pointing/tests.rs): it reads a generated input.lua the way the
-- base reads a data file (as text, with an empty environment), checks each
-- key against the contract of Hyprnux Settings' config stores (« Mouse,
-- touchpad and pointer storage »), and prints what it would hand Hyprland,
-- one `name=value` per line in name order, then one `problem: …` line per
-- refused key:
--   - a global option by its Hyprland name (`input.sensitivity`,
--     `cursor.no_warps`);
--   - a touchpad block's field as `touchpad-block.<field>`;
--   - what is computed from several keys as `computed.<what>`.
-- The mouse's `custom` curve is scaled as the contract says: the step by
-- dpi / 1000, the points by 2^speed, four decimals.
--   lua input-consumer.lua FILE          exit 0 clean, 1 problems, 2 unreadable
--   lua input-consumer.lua --live FILE   FILE holds the chunk Settings hands
--                                        `hyprctl repl`: it runs with a
--                                        `hyprnux.input.live` that checks its
--                                        table the same way and answers as the
--                                        base does (`ok`, else its problems,
--                                        one per line); prints the reply.
--                                        Only there may a measurement be
--                                        false: forgotten
-- The real consumer belongs to hyprnux-configs; this one never runs there.

local mode, file = ...
if mode ~= "--live" then file = mode end

local function finite(v) return math.type(v) ~= nil and v == v and v ~= math.huge and v ~= -math.huge end
local function bool() return function(v)
    if type(v) ~= "boolean" then return nil, "expected true or false" end
    return v
end end
local function number(min, max) return function(v)
    if not finite(v) or v < min or v > max then
        return nil, ("expected a number from %s to %s"):format(min, max)
    end
    return v
end end
local function integer(min, max) return function(v)
    if math.type(v) == nil or not finite(v) or v ~= math.floor(v) or v < min or v > max then
        return nil, ("expected a whole number from %s to %s"):format(min, max)
    end
    return math.tointeger(v)
end end
local function choice(...) local words = { ... }; return function(v)
    for _, w in ipairs(words) do if v == w then return v end end
    return nil, "expected one of " .. table.concat(words, ", ")
end end
local function name() return function(v)
    if type(v) ~= "string" or #v < 1 or utf8.len(v) == nil or utf8.len(v) > 64 or v:find("%c") then
        return nil, "expected a name of 1 to 64 characters"
    end
    return v
end end
local PROFILES = { none = true, standard = true, soft = true, progressive = true, precise = true, custom = true }
local function curve(c)
    if type(c) ~= "table" then return nil, "expected a table" end
    if not finite(c.step) or c.step <= 0 or c.step > 10000 then return nil, "step: expected a number above 0, at most 10000" end
    if type(c.points) ~= "table" or #c.points < 2 or #c.points > 64 then return nil, "points: expected 2 to 64 numbers" end
    local last = -1
    for i, p in ipairs(c.points) do
        if not finite(p) or p < 0 or p > 10000 then return nil, "points: expected numbers from 0 to 10000" end
        if i == 1 and p ~= 0 then return nil, "points: the first is 0" end
        if p <= last then return nil, "points: expected rising numbers" end
        last = p
    end
    for k in pairs(c) do if k ~= "step" and k ~= "points" then return nil, "unknown key '" .. tostring(k) .. "'" end end
    return c
end
local function acceleration() return function(v)
    if type(v) ~= "table" then return nil, "expected a table" end
    if not PROFILES[v.profile] then return nil, "profile: expected none, standard, soft, progressive, precise or custom" end
    local hascurve = not (v.profile == "none" or v.profile == "standard")
    if hascurve then
        local ok, err = curve(v.curve)
        if not ok then return nil, "curve: " .. (err or "required") end
    elseif v.curve ~= nil then
        return nil, "curve: only with a curve's profile"
    end
    for k in pairs(v) do if k ~= "profile" and k ~= "curve" then return nil, "unknown key '" .. tostring(k) .. "'" end end
    return v
end end
-- In live() alone a touchpad's name may be false: its measurement forgotten (a file never says it).
local function resolutions() return function(v)
    if type(v) ~= "table" then return nil, "expected a table" end
    for pad, r in pairs(v) do
        if not name()(pad) then return nil, "expected touchpad names" end
        if r == false and mode == "--live" then
        elseif not finite(r) or r < 10 or r > 200 then return nil, "expected units per mm from 10 to 200" end
    end
    return v
end end

-- Each key: its check.
local KEYS = {
    pointer = {
        focus = choice("hover", "click"), focus_threshold = number(0, 100), refocus = bool(),
        warp = bool(), warp_remember = bool(), warp_back = bool(),
        warp_on_workspace = integer(0, 2), warp_on_special = integer(0, 2),
        default_monitor = name(), hotspot_padding = integer(0, 20),
    },
    cursor = {
        hide_after = number(0, 20), hide_while_typing = bool(), hide_on_touch = bool(), hide_on_tablet = bool(),
    },
    mouse = {
        speed = number(-1, 1), acceleration = acceleration(), dpi = integer(100, 32000),
        wheel_acceleration = number(0, 1), natural_scroll = bool(), scroll_speed = number(0.1, 2),
        scroll_button = choice("none", "middle", "back", "forward"), scroll_button_lock = bool(),
        discrete_scroll = integer(0, 2), left_handed = bool(), middle_emulation = bool(),
    },
    touchpad = {
        enabled = bool(), disable_with_mouse = bool(), disable_with_external_touchpad = bool(),
        speed = number(-1, 1), acceleration = acceleration(), resolution = resolutions(),
        left_handed = bool(), tap_to_click = bool(), tap_and_drag = bool(), disable_while_typing = bool(),
        natural_scroll = bool(), drag_lock = integer(0, 2), secondary_click = choice("two_fingers", "corner"),
        tap_button_map = choice("secondary", "middle"), scroll_speed = number(0.1, 2),
        scroll_method = choice("two_fingers", "edge"), drag_3fg = integer(0, 2),
    },
}

-- What each kept key becomes.
local OPTION = {
    ["pointer.focus"] = function(v) return "input.follow_mouse", v == "hover" and 1 or 2 end,
    ["pointer.focus_threshold"] = "input.follow_mouse_threshold",
    ["pointer.refocus"] = "input.mouse_refocus",
    ["pointer.warp"] = function(v) return "cursor.no_warps", not v end,
    ["pointer.warp_remember"] = "cursor.persistent_warps",
    ["pointer.warp_back"] = "cursor.warp_back_after_non_mouse_input",
    ["pointer.warp_on_workspace"] = "cursor.warp_on_change_workspace",
    ["pointer.warp_on_special"] = "cursor.warp_on_toggle_special",
    ["pointer.default_monitor"] = "cursor.default_monitor",
    ["pointer.hotspot_padding"] = "cursor.hotspot_padding",
    ["cursor.hide_after"] = "cursor.inactive_timeout",
    ["cursor.hide_while_typing"] = "cursor.hide_on_key_press",
    ["cursor.hide_on_touch"] = "cursor.hide_on_touch",
    ["cursor.hide_on_tablet"] = "cursor.hide_on_tablet",
    ["mouse.natural_scroll"] = "input.natural_scroll",
    ["mouse.scroll_speed"] = "input.scroll_factor",
    ["mouse.scroll_button_lock"] = "input.scroll_button_lock",
    ["mouse.discrete_scroll"] = "input.emulate_discrete_scroll",
    ["mouse.left_handed"] = "input.left_handed",
    ["mouse.middle_emulation"] = "input.touchpad.middle_button_emulation",
    ["mouse.scroll_button"] = function(v)
        local button = ({ middle = 274, back = 275, forward = 276 })[v]
        return "input.scroll_button", button or 0
    end,
    ["touchpad.tap_to_click"] = "input.touchpad.tap_to_click",
    ["touchpad.tap_and_drag"] = "input.touchpad.tap_and_drag",
    ["touchpad.disable_while_typing"] = "input.touchpad.disable_while_typing",
    ["touchpad.natural_scroll"] = "input.touchpad.natural_scroll",
    ["touchpad.drag_lock"] = "input.touchpad.drag_lock",
    ["touchpad.secondary_click"] = function(v) return "input.touchpad.clickfinger_behavior", v == "two_fingers" end,
    ["touchpad.tap_button_map"] = function(v) return "input.touchpad.tap_button_map", v == "middle" and "lmr" or "lrm" end,
    ["touchpad.scroll_speed"] = "input.touchpad.scroll_factor",
    ["touchpad.drag_3fg"] = "input.touchpad.drag_3fg",
    ["touchpad.enabled"] = "touchpad-block.enabled",
    ["touchpad.disable_with_mouse"] = "computed.disable_with_mouse",
    ["touchpad.disable_with_external_touchpad"] = "computed.disable_with_external_touchpad",
    ["touchpad.speed"] = "touchpad-block.sensitivity",
    ["touchpad.left_handed"] = "touchpad-block.left_handed",
    ["touchpad.scroll_method"] = function(v) return "touchpad-block.scroll_method", v == "edge" and "edge" or "2fg" end,
    ["mouse.wheel_acceleration"] = "computed.wheel_acceleration",
    ["mouse.dpi"] = "computed.dpi",
}

local function sorted(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

-- The `custom` profile a curve gives: the step scaled, the points by 2^speed.
local function custom(c, step_scale, speed)
    local out = { "custom", ("%.4f"):format(c.step * step_scale) }
    for _, p in ipairs(c.points) do out[#out + 1] = ("%.4f"):format(p * 2 ^ speed) end
    return table.concat(out, " ")
end

-- Checks `data` and returns its options and problems.
local function check(data)
    local options, problems = {}, {}
    if type(data) ~= "table" or data.version ~= 1 then
        return options, { "version: expected 1" }
    end
    local kept = {}
    for _, group in ipairs(sorted(data)) do
        local known, fields = KEYS[group], data[group]
        if group == "version" then
        elseif not known then
            problems[#problems + 1] = "unknown key '" .. tostring(group) .. "' ignored"
        elseif type(fields) ~= "table" then
            problems[#problems + 1] = group .. ": expected a table"
        else
            for _, field in ipairs(sorted(fields)) do
                local test = known[field]
                if not test then
                    problems[#problems + 1] = "unknown key '" .. group .. "." .. tostring(field) .. "' ignored"
                else
                    local value, err = test(fields[field])
                    if value == nil then problems[#problems + 1] = group .. "." .. field .. ": " .. err
                    else kept[group .. "." .. field] = value end
                end
            end
        end
    end
    for key, value in pairs(kept) do
        local to = OPTION[key]
        if type(to) == "function" then
            local option, v = to(value)
            options[option] = v
        elseif to then
            options[to] = value
        end
    end
    -- The accelerations: the mouse's global, the touchpad's in its block.
    local speed = kept["mouse.speed"] or 0
    local accel = kept["mouse.acceleration"]
    if accel then
        if accel.curve then
            options["input.accel_profile"] = custom(accel.curve, (kept["mouse.dpi"] or 1000) / 1000, speed)
        else
            options["input.accel_profile"] = accel.profile == "none" and "flat" or "adaptive"
            if kept["mouse.speed"] then options["input.sensitivity"] = speed end
        end
    elseif kept["mouse.speed"] then
        options["input.sensitivity"] = speed
    end
    local pad = kept["touchpad.acceleration"]
    if pad then
        options["touchpad-block.accel_profile"] = pad.curve and "custom" or (pad.profile == "none" and "flat" or "adaptive")
        if pad.curve then
            for padname, r in pairs(kept["touchpad.resolution"] or {}) do
                if r then
                    options["touchpad-block[" .. padname .. "].accel_profile"] =
                        custom(pad.curve, r, kept["touchpad.speed"] or 0)
                end
            end
        end
    end
    for padname, r in pairs(kept["touchpad.resolution"] or {}) do
        if r then options["computed.resolution[" .. padname .. "]"] = r
        else options["computed.forgotten[" .. padname .. "]"] = true end
    end
    return options, problems
end

local function show(options, problems)
    for _, option in ipairs(sorted(options)) do
        local value = options[option]
        if type(value) == "string" then value = ("%q"):format(value) end
        print(option .. "=" .. tostring(value))
    end
    for _, problem in ipairs(problems) do print("problem: " .. problem) end
end

if mode == "--live" then
    local f = assert(io.open(file, "r"))
    local text = f:read("a")
    f:close()
    local env = {
        tostring = tostring,
        hyprnux = { input = { live = function(t)
            local options, problems = check(t)
            show(options, {})
            -- As the base answers: exactly "ok", else one problem per line.
            return #problems == 0 and "ok" or table.concat(problems, "\n")
        end } },
    }
    local chunk, err = load(text, "live", "t", env)
    if not chunk then
        print("unreadable: " .. tostring(err))
        os.exit(2)
    end
    local ok, reply = pcall(chunk)
    if not ok then
        print("unreadable: " .. tostring(reply))
        os.exit(2)
    end
    print("reply: " .. tostring(reply))
    os.exit(0)
end

local chunk, err = loadfile(file, "t", {})
local ok, data = chunk ~= nil, err
if chunk then ok, data = pcall(chunk) end
if not ok or type(data) ~= "table" then
    print("unreadable: " .. (ok and ("must return a table, not a " .. type(data)) or tostring(data)))
    os.exit(2)
end
local options, problems = check(data)
show(options, problems)
os.exit(#problems == 0 and 0 or 1)
