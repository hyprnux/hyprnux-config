global <const> *
-- Lid binds (Lua-only, in no catalog). With the lid closed, the built-in panel (eDP, LVDS, DSI)
-- follows the other screens: while one is on, the panel mirrors it, dark, so its workspaces move to
-- that screen and nothing (pointer, focus, a new window) can reach it; with none, the session locks
-- and the panel goes dark. Opening the lid brings the panel back, lit, with its own monitor rule.
-- Never unlocks anything.
--
-- A mirror, not a disabled output: when the last screen leaves, Hyprland gives the mirror back as an
-- output before it drops the screen, so there is never no output. With none, Hyprland would add a
-- stand-in output (FALLBACK) and drop it as soon as the panel came back: a client still reading
-- (one frozen by the sleep that follows) then binds an output that no longer exists, and the
-- compositor disconnects it (wl_output "is unavailable"), the shell holding the lock included.
-- For the same reason this file never withdraws an output clients have just been told about.

local binds = hyprnux.lib.binds
-- The kernel's ACPI lid (drivers/acpi/button.c), read at load: a reload or a start with the lid
-- closed gets no switch event.
local LID_STATE = { "/proc/acpi/button/lid/LID0/state", "/proc/acpi/button/lid/LID/state",
    "/proc/acpi/button/lid/LID1/state" }

local function read_lid()
    for _, path in ipairs(LID_STATE) do
        local f = io.open(path, "r")
        if f then
            local s = f:read("a") or ""
            f:close()
            if s:find("closed") then return true end
            if s:find("open") then return false end
        end
    end
    return false
end

local closed = read_lid()
local off = {} -- name -> the panel mirrored here, kept for its description
-- Panels given back at the lid opening and not laid out as themselves yet: one that comes back
-- dark (the DPMS state it had as a mirror) lights up then, or once listed if it was not.
local waking = {}
-- Panels Hyprland gave back while the lid is closed because the screen they mirrored left while
-- another one stays: dark outputs, mirrored again on the next output or lid change, or when the
-- focus reaches one (the pointer, a key), never at once (see the header).
local loose = {}

local function starts(s, p) return type(s) == "string" and s:sub(1, #p) == p end
local function builtin(m)
    return starts(m.name, "eDP-") or starts(m.name, "LVDS-") or starts(m.name, "DSI-")
end
-- A screen someone sees: on, with a physical size, not a virtual output (headless, nested), not
-- a mirror.
local function seen(m)
    return not builtin(m) and not m.is_mirror and not starts(m.name, "HEADLESS-")
        and not starts(m.name, "WAYLAND-") and not starts(m.name, "X11-") and m.dpms_status == true
        and (m.physical_width or 0) > 0 and (m.physical_height or 0) > 0
end

-- Hyprland hands monitors and workspaces as userdata, not tables: a field reads through a
-- metatable (nil when unknown or the handle expired), and type, pairs and next do not see a table.
-- Each handle is read once, here, into a plain table; the rest of the file only sees those.
local function read(h, key)
    if type(h) ~= "table" and type(h) ~= "userdata" then return nil end
    local ok, v = pcall(function() return h[key] end)
    if ok then return v end
end

-- The outputs as plain tables, mirrors included (`is_mirror`), or nil when Hyprland cannot list
-- them.
local function read_monitors()
    local ok, list = pcall(hl.get_monitors, { all = true })
    if not ok or type(list) ~= "table" then return nil end
    local out = {}
    for _, m in ipairs(list) do
        out[#out + 1] = { name = read(m, "name"), description = read(m, "description"),
            dpms_status = read(m, "dpms_status"), physical_width = read(m, "physical_width"),
            physical_height = read(m, "physical_height"), is_mirror = read(m, "is_mirror") == true,
            x = read(m, "x"), y = read(m, "y"), width = read(m, "width"), height = read(m, "height"),
            scale = read(m, "scale") }
    end
    return out
end

-- The workspaces as plain tables, their output by name; an empty list when Hyprland cannot list them.
local function read_workspaces()
    local ok, list = pcall(hl.get_workspaces)
    local out = {}
    for _, w in ipairs(ok and type(list) == "table" and list or {}) do
        out[#out + 1] = { id = read(w, "id"), name = read(w, "name"), special = read(w, "special"),
            monitor = read(read(w, "monitor"), "name") }
    end
    return out
end

-- The rule Hyprland applies to `m`, rebuilt from the load's hl.monitor calls: a call on a
-- selector already ruled merges into it and moves it last; the newest rule naming the output
-- (or a prefix of its description) wins, else the catch-all "" one.
local function rule_for(m)
    local order, merged = {}, {}
    for _, r in ipairs(hyprnux.monitor_rules()) do
        local sel = r.output
        if merged[sel] then
            for i, s in ipairs(order) do
                if s == sel then table.remove(order, i) break end
            end
        else
            merged[sel] = {}
        end
        for k, v in pairs(r) do merged[sel][k] = v end
        order[#order + 1] = sel
    end
    for i = #order, 1, -1 do
        if hyprnux.monitor_matches(order[i], m) then return merged[order[i]] end
    end
    return merged[""] or {}
end

-- The panel's own rule under its name, as a mirror of `screen` or, without one, as itself: the
-- newest rule, so it wins either way. "" is no mirror: a rule merges into the one it replays.
local function set_output(m, screen)
    local rule = {}
    for k, v in pairs(rule_for(m)) do rule[k] = v end
    rule.output, rule.disabled, rule.mirror = m.name, false, screen or ""
    hl.monitor(rule)
end

-- The shell's lock shortcut (as SUPER + L), then logind's lock request for anything else that
-- listens to it; locking twice is harmless. Each step on its own, so an API change that breaks
-- one still runs the other.
local function lock()
    pcall(function() hl.dispatch(hl.dsp.global("quickshell:lock")) end)
    pcall(function() hl.dispatch(hl.dsp.exec_cmd("loginctl lock-session")) end)
end

local function dpms(name, action) hl.dispatch(hl.dsp.dpms({ action = action, monitor = name })) end

-- The screens back on after the idle screen-off must leave the panels mirrored here dark. A mirror
-- keeps its DPMS state, but "every output on" lights it too, and it cannot be darkened alone
-- afterwards: a DPMS request naming a mirror reaches every output (the screen blinks). So, with
-- the lid closed and a panel mirrored here:
--   * hl.dsp.dpms({ action = "on" }) without an output (hypridle's on-resume, the lock screen's
--     key) lights each output by name instead, the panels mirrored here left out; one naming such
--     a panel does nothing. Hyprland has no DPMS event to catch it any other way.
--   * Hyprland's own wake on a key or a pointer move (misc.*_enables_dpms), which lights every
--     output, mirrors included, is off: the same input resumes hypridle, whose on-resume is the
--     dispatcher above. The values are given back when no panel mirrors any more.
-- A reload builds a new Lua state, so this wraps Hyprland's own factory each time.
local real_dpms = hl.dsp.dpms

hl.dsp.dpms = function(args, ...)
    local d = real_dpms(args, ...)
    local action = type(args) == "table" and args.action or nil
    local target = type(args) == "table" and args.monitor or nil
    if not closed or next(off) == nil or action ~= "on" then return d end
    if target ~= nil then
        if off[target] then return function() end end
        return d
    end
    return function()
        local ok, list = pcall(hl.get_monitors)
        for _, m in ipairs(ok and type(list) == "table" and list or {}) do
            local name = read(m, "name")
            if type(name) == "string" and not off[name] then
                hl.dispatch(real_dpms({ action = "on", monitor = name }))
            end
        end
    end
end

local WAKE = { "mouse_move_enables_dpms", "key_press_enables_dpms" }
local held -- misc.*_enables_dpms as they were before a panel mirrored here, while one does

local function hold_wake(hold)
    if hold and not held then
        held = {}
        local misc = {}
        for _, k in ipairs(WAKE) do
            local ok, v = pcall(hl.get_config, "misc." .. k)
            if ok then held[k] = v end
            misc[k] = false
        end
        hl.config({ misc = misc })
    elseif not hold and held then
        local misc = {}
        for _, k in ipairs(WAKE) do
            if held[k] == nil then misc[k] = true else misc[k] = held[k] end
        end
        held = nil
        hl.config({ misc = misc })
    end
end

-- Workspaces of the panels mirrored here. Hyprland moves a mirrored output's workspaces to another
-- output, which can be a virtual one (a bench's headless output) rather than the screen someone
-- sees; once the panel mirrors, those that landed on such an output move to the first seen
-- screen. Special workspaces stay where Hyprland puts them. Only a workspace still on a panel, or
-- on no output yet, stays parked: one found anywhere else is settled (moved, or already on a seen
-- screen), so a workspace the user puts on a virtual output later is never taken back.
local parked = {}

local function selector(w)
    if type(w.id) == "number" and w.id >= 1 then return tostring(w.id) end
    if type(w.name) == "string" and w.name ~= "" then return "name:" .. w.name end
end

local function park(panel)
    for _, w in ipairs(read_workspaces()) do
        local sel = selector(w)
        if sel and not w.special and w.monitor == panel then parked[sel] = true end
    end
end

local function rehome(list)
    local screen, shown = nil, {}
    for _, m in ipairs(list) do
        if seen(m) then
            screen = screen or m.name
            shown[m.name] = true
        end
    end
    if next(parked) == nil then return end
    local waiting = {}
    for _, w in ipairs(read_workspaces()) do
        local sel = selector(w)
        if sel and parked[sel] then
            if type(w.monitor) ~= "string" or builtin({ name = w.monitor }) then
                waiting[sel] = true
            elseif screen ~= nil and not shown[w.monitor] then
                hl.dispatch(hl.dsp.workspace.move({ workspace = sel, monitor = screen }))
            end
        end
    end
    parked = waiting
end

-- Workspaces Hyprland put on a loose panel (those of the screen that left, a new one) go to the
-- screen. Special workspaces stay where Hyprland puts them.
local function evict(panel, screen)
    for _, w in ipairs(read_workspaces()) do
        local sel = selector(w)
        if sel and not w.special and w.monitor == panel then
            hl.dispatch(hl.dsp.workspace.move({ workspace = sel, monitor = screen }))
        end
    end
end

local function focus(name) pcall(function() hl.dispatch(hl.dsp.focus({ monitor = name })) end) end

-- A panel given back as the only output left: the focus goes to it once Hyprland has dropped the
-- screen (on the next layout change). Hyprland drops the focus with the screen it was on, and
-- then ignores a focus request; the pointer moved onto the panel gives it back.
local refocus

local function focus_panel(name)
    focus(name)
    local ok, active = pcall(hl.get_active_monitor)
    if ok and active ~= nil then return end
    for _, m in ipairs(read_monitors() or {}) do
        local x, y, w, h, s = m.x, m.y, m.width, m.height, m.scale
        if m.name == name and type(x) == "number" and type(y) == "number" and type(w) == "number"
            and type(h) == "number" then
            if type(s) ~= "number" or s <= 0 then s = 1 end
            local cx, cy = math.floor(x + w / s / 2), math.floor(y + h / s / 2)
            pcall(function() hl.dispatch(hl.dsp.cursor.move({ x = cx, y = cy })) end)
        end
    end
end

-- Lid closed: the panels follow the other screens. `must_lock` when the session locks if none
-- is left (the lid closing, a screen leaving), and when the outputs cannot be read. `gone`, the
-- output that just left (still listed while it leaves): a panel listed as itself again then is
-- one Hyprland gave back, which stays loose.
local function settle(must_lock, gone)
    local monitors = read_monitors()
    if not monitors then
        if must_lock then lock() end
        return
    end
    local panels, screen, kept = {}, nil, {}
    for _, m in ipairs(monitors) do
        if m.name ~= gone then
            kept[#kept + 1] = m
            if builtin(m) then panels[#panels + 1] = m elseif seen(m) then screen = screen or m.name end
        end
    end
    if screen then
        for _, m in ipairs(panels) do
            if m.is_mirror and off[m.name] then
                -- Still mirrors a screen that stays.
            elseif gone and off[m.name] then
                loose[m.name] = true
                evict(m.name, screen)
                dpms(m.name, "off")
            else
                loose[m.name] = nil
                off[m.name] = { name = m.name, description = m.description }
                park(m.name)
                set_output(m, screen)
                -- Already a mirror (a reload): dark since it became one, and darkening it by name
                -- now would darken every output.
                if not m.is_mirror then dpms(m.name, "off") end
            end
        end
        if next(loose) then focus(screen) end
        hold_wake(next(off) ~= nil)
        rehome(kept)
        return
    end
    -- Nothing else to show on: lock first, then darken the panels. A panel mirrored here is
    -- already listed again (Hyprland gave it back before dropping the screen): its own rule comes
    -- back without the mirror, and the focus goes to it, the only output left.
    if must_lock then lock() end
    for _, m in ipairs(panels) do dpms(m.name, "off") end
    parked, loose = {}, {}
    for name, m in pairs(off) do
        off[name] = nil
        set_output(m)
        refocus = refocus or name
    end
    hold_wake(false)
    if refocus then focus(refocus) end
end

binds.bind("hyprnux-configs/lidClosed", "switch:on:Lid Switch", function()
    closed, waking = true, {}
    settle(true)
end, { locked = true, description = "Screen: Lid closed" })

-- The panels mirrored here come back as themselves, lit. Hyprland announces no new output for
-- that, so one still dark once laid out lights up then (monitor.layout_changed).
binds.bind("hyprnux-configs/lidOpened", "switch:off:Lid Switch", function()
    closed = false
    parked, loose, refocus = {}, {}, nil
    hold_wake(false)
    for name, m in pairs(off) do
        off[name] = nil
        waking[name] = true
        set_output(m)
    end
    for _, m in ipairs(read_monitors() or {}) do
        if builtin(m) then dpms(m.name, "on") end
    end
end, { locked = true, description = "Screen: Lid opened" })

-- A reload or a start with the lid closed, once every layer's monitor rules are in, so the
-- panel's rule replayed is the whole of it. On a reload the panel still mirrors: its mirror rule
-- goes back in before Hyprland applies the rules, so it never comes back as an output.
hyprnux.after_load(function()
    if closed then settle(false) end
end)

hl.on("monitor.added", function(m)
    local name = read(m, "name")
    if closed then
        settle(false)
    elseif waking[name] then
        waking[name] = nil
        dpms(name, "on")
    end
end)
hl.on("monitor.removed", function(m)
    if closed then settle(true, read(m, "name")) end
end)
hl.on("monitor.focused", function(m)
    if closed and loose[read(m, "name")] then settle(false) end
end)
-- Hyprland lays the outputs out again after each change (a mirror set or dropped, an output gone)
-- and says nothing else for a mirror: the panel's parked workspaces go to the screen then. After a
-- screen left: the focus on the panel left alone, and the workspaces Hyprland puts on a loose
-- panel moved to the screen. After the lid opened: a panel given back still dark lights up.
hl.on("monitor.layout_changed", function()
    if refocus then
        local name = refocus
        refocus = nil
        focus_panel(name)
    end
    if next(waking) == nil and not (closed and (next(loose) or next(parked))) then return end
    local monitors = read_monitors()
    if not monitors then return end
    local screen
    for _, m in ipairs(monitors) do
        if waking[m.name] and not m.is_mirror then
            waking[m.name] = nil
            if m.dpms_status ~= true then dpms(m.name, "on") end
        end
        if seen(m) then screen = screen or m.name end
    end
    if closed and screen then
        for name in pairs(loose) do evict(name, screen) end
        rehome(monitors)
    end
end)
