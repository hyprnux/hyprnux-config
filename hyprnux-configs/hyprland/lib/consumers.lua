global <const> *
-- Consumers of the data files Hyprnux apps write under ~/.config/hypr/hyprnux/. Each one gets the
-- file's table (loaded with no environment, so it holds data only), turns it into hl calls, and
-- returns the problems it found; the loader reports them and keeps going.

local M = {}

-- The keys of `t` in a stable order, whatever their types: lib/validate's sorted_keys, which the
-- modules built with an api (lib/rules, lib/input, lib/gestures) require; this module's functions
-- get no base path to require it with.
local function sorted_keys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

local function color(v, gradient)
    if type(v) == "string" and v ~= "" then return v end
    if not gradient or type(v) ~= "table" or type(v.colors) ~= "table" or #v.colors == 0 then return nil end
    if v.angle ~= nil and type(v.angle) ~= "number" then return nil end
    local colors = {}
    for i, c in ipairs(v.colors) do
        if type(c) ~= "string" or c == "" then return nil end
        colors[i] = c
    end
    return { colors = colors, angle = v.angle }
end

-- Each key of `t` that `known` does not list, as "unknown key 'k' ignored" problems.
local function unknown_keys(t, known, problems)
    for _, k in ipairs(sorted_keys(t)) do
        if not known[k] then problems[#problems + 1] = "unknown key '" .. tostring(k) .. "' ignored" end
    end
end

-- hyprnux/colors.lua: border and background colors, a layer 4 override nobody writes by default
-- (the desktop sync writes the border colors, the active one derived from the accent, in
-- hyprnux/desktop.lua); custom.lua runs after it. Any other key is reported and ignored.
local COLORS_KEYS = { active_border = true, inactive_border = true, background = true }

function M.colors(c)
    local problems = {}
    unknown_keys(c, COLORS_KEYS, problems)
    local function pick(key, gradient)
        if c[key] == nil then return nil end
        local v = color(c[key], gradient)
        if v == nil then problems[#problems + 1] = key .. ": expected a color" .. (gradient and " or a gradient" or "") end
        return v
    end
    local active, inactive, background = pick("active_border", true), pick("inactive_border", true), pick("background", false)
    local cfg = {}
    if active or inactive then cfg.general = { col = { active_border = active, inactive_border = inactive } } end
    if background then cfg.misc = { background_color = background } end
    if next(cfg) then hl.config(cfg) end
    return problems
end

-- desktop.lua's `cursor` (desktop sync): { theme = name, size = 16..64 }, each field optional.
-- Returns the valid fields and the problems. defaults/session.lua applies them; the desktop
-- consumer only checks them, so the cursor has one owner.
local CURSOR_SIZE_MIN, CURSOR_SIZE_MAX = 16, 64

function M.desktop_cursor(c)
    local out, problems = {}, {}
    if c == nil then return out, problems end
    if type(c) ~= "table" then return out, { "cursor: expected a table" } end
    for _, k in ipairs(sorted_keys(c)) do
        local v = c[k]
        if k == "theme" then
            if type(v) == "string" and v ~= "" and #v <= 128 and not v:find("[%c/]") then out.theme = v
            else problems[#problems + 1] = "cursor.theme: expected a theme name" end
        elseif k == "size" then
            local n = type(v) == "number" and math.tointeger(v)
            if n and n >= CURSOR_SIZE_MIN and n <= CURSOR_SIZE_MAX then out.size = n
            else problems[#problems + 1] = ("cursor.size: expected a size from %d to %d"):format(CURSOR_SIZE_MIN, CURSOR_SIZE_MAX) end
        else
            problems[#problems + 1] = "unknown key 'cursor." .. tostring(k) .. "' ignored"
        end
    end
    return out, problems
end

-- desktop.lua's `motion.bounce` (the shell's Bounce setting, passed on by desktop sync): how far a
-- window or layer opening springs past its rest, the overshoot the shell's panels open with. A
-- closed set of levels, not numbers: Hyprland's spring is not Qt's, the visible overshoot is what
-- matches (none 0 %, subtle ~4 %, strong ~7 %). Moves and workspaces keep springMove whatever the
-- level, like the shell's fast profile. defaults/animations.lua starts on "subtle", so no file, no
-- key or an unknown level leaves the "subtle" curve.
M.BOUNCE = {
    none = { mass = 1, stiffness = 300, dampening = 35 },
    subtle = { mass = 1, stiffness = 300, dampening = 25 },
    strong = { mass = 1, stiffness = 300, dampening = 22.5 },
}

-- The springPop curve of a Bounce level, as hl.curve takes it.
function M.spring_pop(level)
    local s = M.BOUNCE[level]
    return { type = "spring", mass = s.mass, stiffness = s.stiffness, dampening = s.dampening }
end

-- hyprnux/desktop.lua (desktop sync): the desktop fonts and window rounding, the window frame
-- (border size and colors, gaps, shadow, blur), the Bounce level, the Reduce motion setting, GTK3
-- title bars, and the cursor (checked here, applied by defaults/session.lua). It owns exactly the
-- keys of DESKTOP_KEYS below plus `cursor`. A known key with a bad value is a problem (the key is
-- ignored, never its neighbors). A key this base does not know is ignored WITHOUT a problem and
-- returned in a second list: a newer desktop sync may write keys an older base has not learned
-- yet, and that must not raise Hyprland's error banner. The frame keys are all optional:
-- general.border_size, gaps_in and gaps_out, general.col.active_border and inactive_border (a
-- color string, no gradient), decoration.shadow.enabled, range and color, decoration.blur.size
-- and passes.
-- `motion.reduce = true` turns Hyprland's animations off, as the shell makes its own instant;
-- false or absent leaves them to defaults/animations.lua. `appmenu.gtk3_titlebars` is the
-- hyprnux-appmenu plugin's option (false while Appearance hides the window controls), set only
-- once the plugin is loaded: Hyprland parses again after loading it. The base defaults of the
-- window keys stay in layer 1 (defaults/general.lua, defaults/decoration.lua and, for the border
-- colors, defaults/colors.lua); this data file overrides them. The shell loads it itself, in
-- layer 2 today (the phase table does not list it yet), so hyprnux/colors.lua (a layer 4 override
-- nobody writes by default) and custom.lua still win over it.
-- A rounding Hyprland would reject (corrupt data, a sign flip) is refused here with our own message
-- rather than handed to it: decoration:rounding is an Int 0..100 in Hyprland 0.57 (ConfigValues.cpp),
-- and no real window corner is anywhere near that many logical pixels.
local ROUNDING_MAX = 100
-- The same for the group bar's font size: group:groupbar:font_size is an Int 2..64 in Hyprland 0.57.1.
local FONT_SIZE_MIN, FONT_SIZE_MAX = 2, 64
-- What each key of desktop.lua takes. `int = { min, max }` is a bounded integer, `bool` a boolean,
-- `color` the exact form the desktop sync writes (see RGBA8: no gradient, no other notation),
-- `what` the end of the problem message; the other kinds have their own branch in M.desktop. The
-- bounds of the font size and the rounding are Hyprland's own (see above). The window frame's
-- bounds, read in Hyprland 0.57.2 (ConfigValues.cpp):
-- general:border_size is an Int 0..20; ours is 0..10, a narrower Hyprnux product choice.
-- general:gaps_in and general:gaps_out are a CssGap with no minimum or maximum; ours is one integer
-- from 0 to 64 (not the four-side form), a Hyprnux product choice.
-- decoration:shadow:enabled is a Bool; decoration:shadow:range is an Int 0..100, ours as well.
-- decoration:blur:size is an Int 0..100 and decoration:blur:passes an Int 0..10; ours are 1..20 and
-- 1..6, narrower Hyprnux product choices.
-- general:col.active_border, general:col.inactive_border and decoration:shadow:color are a Gradient;
-- we take only a plain color of the exact form rgba(RRGGBBAA), a Hyprnux product choice.
local RGBA8 = "^rgba%(%x%x%x%x%x%x%x%x%)$"
local DESKTOP_KEYS = {
    ["group.groupbar.font_family"] = "string",
    ["group.groupbar.font_size"] = { int = { FONT_SIZE_MIN, FONT_SIZE_MAX }, what = "a size in pixels" },
    ["misc.font_family"] = "string",
    ["decoration.rounding"] = { int = { 0, ROUNDING_MAX }, what = "a corner radius in pixels" },
    ["general.border_size"] = { int = { 0, 10 }, what = "a border width from 0 to 10 pixels" },
    ["general.gaps_in"] = { int = { 0, 64 }, what = "a gap from 0 to 64 pixels" },
    ["general.gaps_out"] = { int = { 0, 64 }, what = "a gap from 0 to 64 pixels" },
    ["general.col.active_border"] = { color = true },
    ["general.col.inactive_border"] = { color = true },
    ["decoration.shadow.enabled"] = { bool = true },
    ["decoration.shadow.range"] = { int = { 0, 100 }, what = "a shadow range from 0 to 100 pixels" },
    ["decoration.shadow.color"] = { color = true },
    ["decoration.blur.size"] = { int = { 1, 20 }, what = "a blur size from 1 to 20 pixels" },
    ["decoration.blur.passes"] = { int = { 1, 6 }, what = "a number of blur passes from 1 to 6" },
    ["motion.bounce"] = "bounce",
    ["motion.reduce"] = "reduce",
    ["appmenu.gtk3_titlebars"] = "gtk3_titlebars",
}
local DESKTOP_SECTIONS = { group = true, ["group.groupbar"] = true, misc = true, decoration = true, motion = true,
    appmenu = true, general = true, ["general.col"] = true, ["decoration.shadow"] = true, ["decoration.blur"] = true }

function M.desktop(d)
    local problems, unknown, cfg, bounce = {}, {}, {}, nil
    local function set(key, value)
        local t = cfg
        local parts = {}
        for part in key:gmatch("[^.]+") do parts[#parts + 1] = part end
        for i = 1, #parts - 1 do
            t[parts[i]] = t[parts[i]] or {}
            t = t[parts[i]]
        end
        t[parts[#parts]] = value
    end
    local function walk(t, prefix)
        for _, k in ipairs(sorted_keys(t)) do
            local v, key = t[k], prefix .. tostring(k)
            if key == "cursor" then
                for _, p in ipairs(select(2, M.desktop_cursor(v))) do problems[#problems + 1] = p end
            elseif DESKTOP_SECTIONS[key] then
                if type(v) == "table" then walk(v, key .. ".") else problems[#problems + 1] = key .. ": expected a table" end
            elseif type(DESKTOP_KEYS[key]) == "table" then
                local spec = DESKTOP_KEYS[key]
                if spec.int then
                    local n = type(v) == "number" and math.tointeger(v)
                    if n and n >= spec.int[1] and n <= spec.int[2] then set(key, n)
                    else problems[#problems + 1] = key .. ": expected " .. spec.what end
                elseif spec.bool then
                    if type(v) == "boolean" then set(key, v) else problems[#problems + 1] = key .. ": expected true or false" end
                elseif spec.color then
                    if type(v) == "string" and v:match(RGBA8) then set(key, v)
                    else problems[#problems + 1] = key .. ": expected a color" end
                else
                    error("consumers: unknown kind for " .. key)
                end
            elseif DESKTOP_KEYS[key] == "string" then
                if type(v) == "string" and v ~= "" then set(key, v) else problems[#problems + 1] = key .. ": expected a font name" end
            elseif DESKTOP_KEYS[key] == "bounce" then
                if type(v) == "string" and M.BOUNCE[v] then bounce = v
                else problems[#problems + 1] = key .. ": expected none, subtle or strong" end
            elseif DESKTOP_KEYS[key] == "reduce" then
                if v == true then set("animations.enabled", false)
                elseif v ~= false then problems[#problems + 1] = key .. ": expected true or false" end
            elseif DESKTOP_KEYS[key] == "gtk3_titlebars" then
                if type(v) ~= "boolean" then problems[#problems + 1] = key .. ": expected true or false"
                elseif hl.plugin and hl.plugin.hyprnux_appmenu then set("plugin.hyprnux_appmenu.gtk3_titlebars", v) end
            else
                unknown[#unknown + 1] = key
            end
        end
    end
    walk(d, "")
    if next(cfg) then hl.config(cfg) end
    if bounce then hl.curve("springPop", M.spring_pop(bounce)) end
    return problems, unknown
end

-- hyprnux/locale.lua (Settings › Language and region): the account's language and formats, as the
-- environment every app Hyprland starts from now on gets; the session start also exports them to
-- systemd and D-Bus (lib/env). A variable the file does not set gets its login value back, or is
-- emptied (the same as unset for LANG, LANGUAGE and LC_*) when the login had none. LC_ALL is not
-- accepted: it would override every category the page sets one by one.
local LOCALE_KEYS = { "LANG", "LANGUAGE", "LC_ADDRESS", "LC_COLLATE", "LC_CTYPE", "LC_IDENTIFICATION",
    "LC_MEASUREMENT", "LC_MESSAGES", "LC_MONETARY", "LC_NAME", "LC_NUMERIC", "LC_PAPER", "LC_TELEPHONE", "LC_TIME" }
-- A locale name (fr_FR.UTF-8, sr_RS.UTF-8@latin, C.UTF-8), or LANGUAGE's list of them (fr:en).
local LOCALE_VALUE = "^[%w_.@:%-]+$"

function M.locale(l, api)
    local problems, known = {}, {}
    for _, k in ipairs(LOCALE_KEYS) do known[k] = true end
    unknown_keys(l, known, problems)
    for _, k in ipairs(LOCALE_KEYS) do
        local v = l[k]
        if v ~= nil and (type(v) ~= "string" or not v:match(LOCALE_VALUE)) then
            problems[#problems + 1] = k .. ": expected a locale name"
            v = nil
        end
        local login = api.lib.env.login(k)
        if v then
            hl.env(k, v)
        elseif login then
            hl.env(k, login)   -- set even when unchanged, so the session start exports it again
        elseif (os.getenv(k) or "") ~= "" then
            hl.env(k, "")
        end
    end
    return problems
end

-- hyprnux/settings.lua (Settings' window manager pages). `apps` is read by lib/apps and
-- `rules_off` by defaults/rules/policies when they run; both are checked here once.
-- `window_classes` adds windows to Hyprnux tag classes. `workspace_pins` puts workspaces on outputs.
-- `desks_vertical` (only ever `true`, written only when the setting is on) is read by lib/modes (M.vertical): the
-- desks' animation, keys and default gestures follow it; any value but `true` leaves them horizontal, unreported.
-- Any other key is reported and ignored.
local SETTINGS_KEYS = { apps = true, rules_off = true, window_classes = true, workspace_pins = true, desks_vertical = true }

-- `workspace_pins`: { ["<id>"] = "<output>" }, a workspace from 1 to 99 (written as Hyprland names
-- it, so "3", never "03") on a fixed output: `desc:<description>` (a prefix of the output's
-- description: never empty, which would match every output) or a connector name. Never a virtual
-- output (the bench's HEADLESS-*, FALLBACK, a cast output) nor a relative selector (current, a
-- direction, a number, +N/-N). Why a pin is refused, or nil. Its cases are in
-- docs/settings-vectors.json. custom.lua runs later: its own rule for the same workspace wins.
local VIRTUAL_OUTPUTS = { "^HEADLESS%-", "^FALLBACK$", "^HYPRNUX%-CAST%-" }
local function pin_problem(sel)
    if type(sel) ~= "string" or #sel > 200 then return "expected desc:<description> or an output name, at most 200 bytes" end
    if sel:sub(1, 5) == "desc:" then
        local d = sel:sub(6)
        if d:match("^%s*$") or d:find("%c") or d:find(",", 1, true) then
            return "desc: needs a description: printable, without commas"
        end
        return nil
    end
    if #sel > 64 or not sel:match("^[A-Za-z0-9._-]+$") then return "expected desc:<description> or an output name" end
    for _, pattern in ipairs(VIRTUAL_OUTPUTS) do
        if sel:match(pattern) then return "a virtual output is never pinned" end
    end
    if sel == "current" or sel:match("^[lrud]$") or sel:match("^-?%d+$") then
        return "expected a fixed output, not a relative selector"
    end
    return nil
end

-- One rule per pinned workspace (a range would not bind at creation), and the lowest workspace of
-- each output its default, the one a newly connected output shows first. Rules a later layer sets
-- for the same workspace (custom.lua) merge into these and win field by field.
local function workspace_pins(pins, problem)
    if type(pins) ~= "table" then return problem("workspace_pins: expected a table of workspace = output") end
    local ids, first = {}, {}
    for _, k in ipairs(sorted_keys(pins)) do
        if type(k) ~= "string" or not k:match("^[1-9][0-9]?$") then
            problem("workspace_pins: '" .. tostring(k) .. "' is not a workspace from 1 to 99")
        else
            local why = pin_problem(pins[k])
            if why then problem("workspace_pins." .. k .. ": " .. why)
            else ids[#ids + 1] = tonumber(k) end
        end
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local sel = pins[tostring(id)]
        local rule = { workspace = tostring(id), monitor = sel }
        if not first[sel] then first[sel], rule.default = true, true end
        hl.workspace_rule(rule)
    end
end

function M.settings(s, api)
    local problems = {}
    local function problem(msg) problems[#problems + 1] = msg end
    unknown_keys(s, SETTINGS_KEYS, problems)
    if s.apps ~= nil then
        if type(s.apps) ~= "table" then problem("apps: expected a table of role = command")
        else
            for _, role in ipairs(sorted_keys(s.apps)) do
                local why = api.lib.apps.problem(role, s.apps[role])
                if why then problem("apps." .. tostring(role) .. ": " .. why) end
            end
        end
    end
    if s.rules_off ~= nil then
        if type(s.rules_off) ~= "table" then problem("rules_off: expected a list of rule names")
        else
            for i, name in ipairs(s.rules_off) do
                if type(name) ~= "string" then problem("rules_off[" .. i .. "]: expected a rule name") end
            end
        end
    end
    if s.workspace_pins ~= nil then workspace_pins(s.workspace_pins, problem) end
    if s.window_classes ~= nil then
        if type(s.window_classes) ~= "table" then
            problem("window_classes: expected a table")
            return problems
        end
        for _, class in ipairs(sorted_keys(s.window_classes)) do
            local list, matches = s.window_classes[class], {}
            local ok = type(class) == "string" and type(list) == "table"
            for i, m in ipairs(ok and list or {}) do
                if type(m) ~= "table" then ok = false; break end
                local copy = {}
                for k, v in pairs(m) do
                    local tv = type(v)
                    if type(k) ~= "string" or (tv ~= "string" and tv ~= "number" and tv ~= "boolean") then ok = false end
                    copy[k] = v
                end
                matches[i] = copy
            end
            if ok then api.lib.rules.classify(class, matches)
            else problem("window_classes." .. tostring(class) .. ": expected a list of match tables") end
        end
    end
    return problems
end

-- hyprnux/input.lua (Settings' Mouse, Touchpad and Pointer pages): lib/input validates it and
-- gives Hyprland the global options and the per-touchpad blocks. Cases: docs/input-vectors.json.
function M.input(d, api)
    return require(api.base .. "/lib/input").consume(d, api)
end

-- Special workspaces' open and close animation, one for all of them (Hyprland ignores a
-- workspace rule's `animation` for a special workspace): each side names where the workspace
-- comes from and goes back to on screen. Hyprland starts a special workspace's In with left=true
-- and its Out with left=false, and a style's side overrides that (WorkspaceAnimationController:
-- "top" = left false, "bottom" = left true, "left" = left false, "right" = left true; In starts
-- at +size when left, Out ends at -size when left), hence In and Out with opposite sides.
-- defaults/animations.lua starts on "bottom", the plain slidevert both ways.
M.SPECIAL_ANIMATIONS = {
    bottom = { inn = "slidevert", out = "slidevert" },
    top = { inn = "slidevert top", out = "slidevert bottom" },
    left = { inn = "slide left", out = "slide right" },
    right = { inn = "slide right", out = "slide left" },
    fade = { inn = "fade", out = "fade" },
}

-- The two leaves of a side, with the curves the base gives them.
function M.special_animation(side)
    local a = M.SPECIAL_ANIMATIONS[side]
    hl.animation({ leaf = "specialWorkspaceIn", enabled = true, speed = 2.8, spring = "springMove", style = a.inn }) -- speed: required, ignored for a spring
    hl.animation({ leaf = "specialWorkspaceOut", enabled = true, speed = 1.2, bezier = "emphasizedAccel", style = a.out })
end

-- One word for `sh -c`, single-quoted: nothing inside is special to the shell, and the first word
-- of a command starts with ', so Hyprland never reads it as a "[rules]" prefix.
function M.sh_quote(word)
    return "'" .. word:gsub("'", "'\\''") .. "'"
end

-- One string as a Lua literal ("%q"): for code Hyprland evaluates, as in `hyprctl dispatch`. A word
-- never holds a control character here (refused before), so %q's escapes of " and \ are all it needs.
function M.lua_quote(s)
    return ("%q"):format(s)
end

-- A literal window class as an RE2 pattern: every character but letters, digits and _ escaped.
-- Hyprland matches a whole class (FullMatch), so no anchors.
function M.re2_literal(text)
    return (text:gsub("[^%w_\128-\255]", "\\%0"))
end

local SPECIAL_MAX = 97         -- Hyprland's special workspace ids, -99..-2 (-99 is special:special)
local SPECIAL_NAME = "^[a-z][a-z0-9-]*$"
-- The special workspace the shell hides windows in (hyprnux-shell's services/hyprland/special.mjs
-- names it too): never a scratchpad, so it is refused as a name here.
M.HIDDEN_WORKSPACE = "hyprnux-hidden"
local LABEL_MAX = 40
local LAUNCH_MAX = 8           -- commands in one launch
local SIDES = { "top", "right", "bottom", "left" }
-- An output name that can sit in a workspace selector's m[...] as it is.
local OUTPUT_NAME = "^[%w._-]+$"

local function percent(v, lo, hi)
    local n = type(v) == "number" and math.tointeger(v)
    return n and n >= lo and n <= hi and n or nil
end

local function printable(v) return type(v) == "string" and v ~= "" and not v:find("%c") end

-- A fraction as Hyprland's expressions take it: 0.9, 0.05, 0.
local function fraction(n) return (("%.4f"):format(n):gsub("0+$", ""):gsub("%.$", "")) end

-- A workspace's margins, { top, right, bottom, left } in % of the output's logical size (height for
-- top and bottom, width for left and right): each from 0 to 90 in steps of 0.5, at most 90 on each
-- axis. The table back, or nil and why not.
local function margins_of(m)
    if type(m) ~= "table" then return nil, "expected { top, right, bottom, left }" end
    for k in pairs(m) do
        if not ({ top = true, right = true, bottom = true, left = true })[k] then return nil, "unknown key '" .. tostring(k) .. "'" end
    end
    local out = {}
    for _, side in ipairs(SIDES) do
        local v = m[side]
        if type(v) ~= "number" or v < 0 or v > 90 or math.type(v * 2) == "float" and v * 2 ~= math.floor(v * 2) then
            return nil, side .. ": expected 0 to 90, in steps of 0.5"
        end
        out[side] = v
    end
    if out.top + out.bottom > 90 or out.left + out.right > 90 then return nil, "at most 90 % on each axis" end
    return out
end

-- The logical pixels of `margins` on output `o` (from hl.get_monitors), rounded, as a CSS gap table.
function M.margins_px(margins, o)
    local w, h = o.width, o.height
    if (o.transform or 0) % 2 == 1 then w, h = h, w end
    local scale = (type(o.scale) == "number" and o.scale > 0) and o.scale or 1
    w, h = w / scale, h / scale
    local function px(pct, size) return math.floor(pct / 100 * size + 0.5) end
    return { top = px(margins.top, h), right = px(margins.right, w), bottom = px(margins.bottom, h), left = px(margins.left, w) }
end

-- One workspace rule per (workspace, output) with margins: Hyprland's gaps are pixels, a % needs each
-- output's own size. Outputs whose name could not sit in m[...] are left out. A rule set again for the
-- same selector replaces it (one per output in workspacerules after many layout changes).
local function apply_margins(list)
    for _, o in ipairs(hl.get_monitors() or {}) do
        if type(o.name) == "string" and o.name:match(OUTPUT_NAME) and type(o.width) == "number" and type(o.height) == "number" then
            for _, w in ipairs(list) do
                local gaps = M.margins_px(w.margins, o)
                hl.workspace_rule({ workspace = ("s[true]n[e:special:%s]m[%s]"):format(w.name, o.name),
                    gaps_out = gaps, float_gaps = gaps })
            end
        end
    end
end

-- Why one command (an argv) cannot start, or nil: a list of words without control characters, the
-- program (first word) one word and on PATH.
local function launch_problem(argv, api)
    local ok = type(argv) == "table" and #argv > 0
    for _, word in ipairs(ok and argv or {}) do
        if type(word) ~= "string" or word:find("%c") then ok = false end
    end
    if not ok then return "expected a list of words, without control characters" end
    if argv[1] == "" or argv[1]:find("%s") then return "the program (first word) must be one word" end
    if not api.lib.apps.on_path(argv[1]) then return argv[1] .. " is not installed" end
end

-- The command a special workspace runs when it is created empty, for checked commands. Hyprland
-- spawns it once (hl.exec_cmd), through `sh -c`, and its "[workspace ... silent]" rule goes to the
-- FIRST window only (so would a plain `a & b` put b on the current workspace). One command: the
-- rule and its quoted words. Several: the first command carries the rule and runs in the background
-- (`&`) so the others do not wait for it; each other is `hyprctl dispatch` of hl.dsp.exec_cmd, which
-- makes Hyprland spawn it with a rule of its own, and they follow one by one (`;`: a failing hyprctl
-- must not stop the next). The Lua expression is one sh_quote'd argument, holding the command's own
-- quoted words as a Lua literal.
local function launch_command(ws, commands)
    local rule = "[workspace " .. ws .. " silent] "
    local lines = {}
    for i, argv in ipairs(commands) do
        local words = {}
        for j, word in ipairs(argv) do words[j] = M.sh_quote(word) end
        local cmd = table.concat(words, " ")
        lines[i] = i == 1 and cmd or "hyprctl dispatch " .. M.sh_quote("hl.dsp.exec_cmd(" .. M.lua_quote(rule .. cmd) .. ")")
    end
    local run = lines[1]
    if #lines > 1 then run = run .. " & " .. table.concat(lines, " ; ", 2) end
    return rule .. run
end

-- hyprnux/special-workspaces.lua (Settings › Special workspaces), checked here before anything
-- reaches Hyprland: each workspace's toggle (a catalog action with no default combo: its keys
-- come from shortcut-overrides only), its look (full screen, or margins in % of the screen it opens
-- on; an opacity), the apps it starts when it is opened empty (one argv, or a list of up to
-- LAUNCH_MAX argvs, each quoted word by word for `sh -c`), and the window classes that always open in it (literal, escaped for RE2). A bad name
-- skips its workspace; any other bad field is reported and left out.
-- Margins are pixels per output, set now and again on monitor.layout_changed and monitor.added: an
-- output's size changes only through those. A workspace shown while its output changes keeps its old
-- area until it is shown again.
-- Launches run from one workspace.created handler, not the workspace rule's on_created_empty (a
-- deprecated field in Hyprland 0.57.1, which warns on every load). Hyprland sends that event once the
-- new workspace holds what it was created for, so a workspace made by moving or opening a window into
-- it is not empty there and starts nothing, as with on_created_empty.
function M.special_workspaces(d, api)
    local problems = {}
    local function problem(msg) problems[#problems + 1] = msg end
    unknown_keys(d, { version = true, animation = true, workspaces = true }, problems)
    if d.version ~= 1 then
        problem("version: expected 1")
        return problems
    end
    if d.animation ~= nil then
        if M.SPECIAL_ANIMATIONS[d.animation] then M.special_animation(d.animation)
        else problem("animation: expected bottom, top, left, right or fade") end
    end
    if d.workspaces == nil then return problems end
    if type(d.workspaces) ~= "table" then
        problem("workspaces: expected a list")
        return problems
    end
    local KNOWN = { name = true, label = true, layout = true, margins = true, opacity = true, launch = true, always = true }
    local actions, seen, with_margins, launches = {}, {}, {}, {}
    for i, w in ipairs(d.workspaces) do
        local where = "workspaces[" .. i .. "]"
        local name = type(w) == "table" and w.name
        if type(w) ~= "table" then
            problem(where .. ": expected a table")
        elseif type(name) ~= "string" or #name > 24 or not name:match(SPECIAL_NAME) or name == "special" then
            problem(where .. ": name must be 1 to 24 of a-z, 0-9 and -, starting with a letter, not \"special\"")
        elseif name == M.HIDDEN_WORKSPACE then
            -- The shell's dock parks hidden windows there; a scratchpad of that name would show them all.
            problem(where .. ": name \"" .. name .. "\" is kept for hidden windows")
        elseif seen[name] then
            problem(where .. ": name '" .. name .. "' twice")
        elseif #actions >= SPECIAL_MAX then
            problem(where .. ": more than " .. SPECIAL_MAX .. " special workspaces")
        else
            seen[name] = true
            where = "workspaces." .. name
            for k in pairs(w) do
                if not KNOWN[k] then problem(where .. ": unknown key '" .. tostring(k) .. "' ignored") end
            end
            local ws = "special:" .. name
            local label = name
            if printable(w.label) and utf8.len(w.label) and utf8.len(w.label) <= LABEL_MAX then label = w.label
            elseif w.label ~= nil then problem(where .. ".label: expected 1 to " .. LABEL_MAX .. " printable characters") end
            actions[#actions + 1] = { id = name, description = "Workspace: Show or hide " .. label,
                dispatch = { fn = "workspace.toggle_special", args = name }, defaults = {} }

            local layout = w.layout == nil and "full" or w.layout
            if layout == "margins" then
                local m, why = margins_of(w.margins)
                if m then with_margins[#with_margins + 1] = { name = name, margins = m }
                else problem(where .. ".margins: " .. why) end
            elseif layout == "full" then
                if w.margins ~= nil then problem(where .. ".margins: only with layout margins; ignored") end
            else
                problem(where .. ".layout: expected full or margins")
            end

            local rules = api.lib.rules
            if w.opacity ~= nil then
                local o = percent(w.opacity, 30, 100)
                if not o then problem(where .. ".opacity: expected 30 to 100")
                elseif o < 100 then
                    rules.named({ name = "hyprnux:sw:" .. name .. ":opacity", match = { workspace = ws }, opacity = fraction(o / 100) })
                end
            end

            if w.launch ~= nil then
                local l = w.launch
                if type(l) == "table" and type(l[1]) == "table" then
                    -- A list of commands: every bad one is reported, then none starts.
                    if #l > LAUNCH_MAX then
                        problem(where .. ".launch: at most " .. LAUNCH_MAX .. " commands")
                    else
                        local bad = false
                        for j = 1, #l do
                            local why = launch_problem(l[j], api)
                            if why then
                                bad = true
                                problem(where .. ".launch[" .. j .. "]: " .. why)
                            end
                        end
                        if not bad then launches[ws] = launch_command(ws, l) end
                    end
                else
                    local why = launch_problem(l, api)
                    if why then problem(where .. ".launch: " .. why) else launches[ws] = launch_command(ws, { l }) end
                end
            end

            if w.always ~= nil then
                if type(w.always) ~= "table" then problem(where .. ".always: expected a list of window classes") end
                for j, class in ipairs(type(w.always) == "table" and w.always or {}) do
                    if not printable(class) or class == ".*" then
                        problem(where .. ".always[" .. j .. "]: expected a window class (not empty, not .*)")
                    else
                        rules.named({ name = ("hyprnux:sw:%s:always:%d"):format(name, j),
                            match = { class = M.re2_literal(class) }, workspace = ws .. " silent" })
                    end
                end
            end
        end
    end
    if #with_margins > 0 then
        apply_margins(with_margins)
        hl.on("monitor.layout_changed", function() apply_margins(with_margins) end)
        hl.on("monitor.added", function() apply_margins(with_margins) end)
    end
    if next(launches) then
        hl.on("workspace.created", function(w)
            local cmd = w.special and w.is_empty and launches[w.addressable_name]
            if cmd then hl.exec_cmd(cmd) end
        end)
    end
    if #actions > 0 then
        api.lib.binds.catalog({ source = "hyprnux-special-workspaces", actions = actions },
            api.data("hyprnux/shortcut-overrides"))
    end
    return problems
end

-- hyprnux/window-modes.lua (the desktop modes, lib/modes.lua): the rules, the layout and the events
-- are set up in layer 1 by defaults/rules/modes.lua (a rule must come before the other default
-- rules to lose to them); this only validates the person's file and reports each problem once (the theme
-- level under it is validated and reported by lib/modes.lua, which reads it).
function M.window_modes(d, api)
    local _, problems = require(api.base .. "/lib/modes").parse(d)
    return problems
end

return M
