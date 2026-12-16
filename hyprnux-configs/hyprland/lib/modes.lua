global <const> *
-- Desktop modes: how windows are laid out, in general and per workspace.
--
--   tiling     today's behaviour (the layout of general:layout, dwindle by default)
--   scrolling  Hyprland's own scrolling layout (general:layout = "scrolling")
--   floating   every window opens floating (window rules: there is no floating layout)
--
-- The choice comes from two files, both literals only (CONTRIBUTING.md rule 9). The person's own file,
-- ~/.config/hypr/hyprnux/window-modes.lua, is written by the Settings page of this package
-- (settings-provider/src/window_modes.rs) and carries what the person chose:
--
--   return {
--       mode = "tiling",                          -- the general mode; missing or unknown: tiling
--       workspaces = { ["2"] = "floating" },      -- per workspace id (1 to 99); missing or unknown: follow the general mode
--       floating_apps = { "pavucontrol" },        -- classes that always float, in every mode
--       scrolling_peek = 44,                      -- px of the neighboring windows seen on each side of a scrolling workspace (0 to 120)
--   }
--
-- The theme level, $XDG_STATE_HOME/hyprnux/theme/window-modes.lua (~/.local/state/... when that is unset),
-- is written by Hyprnux from the active desktop theme and may set two of those keys, `mode` and `scrolling_peek`
-- (the same values, each one optional). Each key follows, in this order, the person's file, then the theme
-- level, then the base's own value (tiling, M.PEEK_DEFAULT): a key the person's file carries, even with a bad
-- value, masks the theme level. `workspaces` and `floating_apps` are the person's file's alone.
-- M.settings gives the result; every reader goes through it.
--
-- Without either file nothing here does anything: no rule, no event, no option, the plain focus binds. The
-- same holds for a theme level that changes nothing without the person's file, which is one that says tiling
-- (its peek counts only on a scrolling workspace, and only the general mode makes one then): it registers
-- nothing. A person's file that does not load counts as no file: the theme level applies in full, and the
-- error is reported. The one thing that does not need them is the axis of the desks (M.vertical): the setting
-- `desks_vertical` of hyprnux/settings.lua alone makes the desks vertical (their animation and their keys).
-- An unknown value of the person's file is reported once (the consumer M.window_modes of lib/consumers.lua
-- returns the problems of parse) and counts as "follow the general mode" (workspaces) or tiling (general).
-- A bad value of the theme level is reported once too (M.new's config, under that file's name), and the
-- key is ignored: the base's own value applies. A key of the theme level this base does not know is ignored
-- without a report (a newer writer may add keys); the step of the file in report_text counts them.
--
-- What each part relies on (Hyprland 0.57.2, /usr/share/hypr/stubs/hl.meta.lua unless said):
--   * general:layout accepts "scrolling" (stub option "general.layout"), and hl.workspace_rule has `layout` (stub line 681).
--   * the window rule effects `float`, `tile` and `center` and the match `workspace` (the stub's
--     rule fields; consumers.lua's special workspaces already match on `workspace`).
--   * rules apply in registration order, last wins (F9): the mode rules are registered before every
--     other default rule (defaults/rules/modes.lua), so a class policy (a file dialog floats), the
--     `tiled` class and a rule of the user still win over a mode.
--   * UNPROVEN, to see on a real Hyprland: that a workspace lays its windows out again when its
--     layout rule changes on reload, that `workspace` matches at the moment a window maps, and that
--     the events below reach handlers of the NEW Lua state after a reload (F5 recreates the state).
--
-- The state that has to survive a reload lives on the windows, as permanent tags set by the
-- dispatcher `window.tag` (stub line 1019: tags set that way are not rules' dynamic ones):
--   hyprnux-wm-<mode>     the mode the window was last made to follow (no tag: tiling)
--   hyprnux-wm-floated    the window is floating because of a mode, not by choice
-- The work is driven by the change, never by a timer: a window is conformed when its recorded mode
-- differs from the wanted one (it opened, moved to another workspace, the config reloaded, or it
-- got focus: the last is the way out when config.reloaded does not reach the new state). Leaving
-- Floating tiles only the windows tagged hyprnux-wm-floated: a window the user floated, or a rule of
-- an app or a class floated, stays floating.

local M = {}

M.MODES = { "tiling", "scrolling", "floating" }
M.FILE = "hyprnux/window-modes"
-- The theme level, read from the state folder by api.state_data (header).
M.THEME_FILE = "hyprnux/theme/window-modes"
M.WORKSPACE_MAX = 99
M.APPS_MAX = 200
M.APP_LEN_MAX = 120
-- The peek of the neighboring windows on a scrolling workspace, in pixels: what applies when neither file says
-- anything, and the highest value (the lowest is 0: no margin, Hyprland's own layout).
M.PEEK_DEFAULT = 44
M.PEEK_MAX = 120
local IS_MODE = { tiling = true, scrolling = true, floating = true }
local KNOWN = { mode = true, workspaces = true, floating_apps = true, scrolling_peek = true }
-- The keys the theme level may carry.
local THEME_KNOWN = { mode = true, scrolling_peek = true }
local TAG_MODE, TAG_FLOATED = "hyprnux-wm-", "hyprnux-wm-floated"
M.TAG_FLOATED = TAG_FLOATED

-- What the scrolling layout (Hyprland 0.57.2) is told on a scrolling workspace. The words come from
-- a summary of ScrollingAlgorithm.cpp (the headers show a layoutMsg entry, not its words): they are
-- proved on a real Hyprland by tests/container-bench/scenarios/scroll of hyprnux-shell, not before.
-- hl.dsp.layout(msg) runs one.
--
-- A focus move by direction (l r u d): `l` and `r` go between columns (the view follows, the
-- layout option scrolling:follow_focus), `u` and `d` between the windows of a column.
M.SCROLLING_FOCUS = { l = "focus l", r = "focus r", u = "focus u", d = "focus d" }

-- Catalog actions (by id) that do something else on a scrolling workspace: the layout message that
-- replaces the action there. Elsewhere the action stays what the catalog says. Each changes the
-- layout, so it is followed by the hyprnux-layout event like the catalog's own layout binds.
M.SCROLLING_ACTIONS = {
    splitShrink = "colresize -0.1",    -- the column gets narrower (dwindle: the split ratio)
    splitGrow = "colresize +0.1",      -- the column gets wider
    windowMoveLeft = "swapcol l",      -- the column trades places with its left neighbour
    windowMoveRight = "swapcol r",
    windowColumnWidth = "colresize +conf", -- the next width of scrolling:explicit_column_widths
}
-- The actions of the table above that mean nothing outside a scrolling workspace: no effect there.
M.SCROLLING_ONLY = { windowColumnWidth = true }

-- Keys that mean something else on a scrolling workspace, by action id, then by the combo's identity
-- (lib/binds.lua normalize: SUPER = 64, CTRL = 4, the key in lower case). A text is a layout
-- message, a table the arguments of the focus dispatcher. No layout event: a focus move.
--   the wheel and CTRL + SUPER + the horizontal arrows: the columns, not the workspaces
--   CTRL + SUPER + up and down: the workspaces, one at a time like niri's vertical desktops
-- The other combos of those actions keep their meaning (CTRL + SUPER + the wheel, SUPER + Page up
-- and down change workspace on every desktop).
M.SCROLLING_KEYS = {
    workspacePreviousNumber = { ["64:mouse_down"] = "focus l" },
    workspaceNextNumber = { ["64:mouse_up"] = "focus r" },
    workspacePrevious = { ["68:left"] = "focus l" },
    workspaceNext = { ["68:right"] = "focus r" },
    workspaceJumpLeft = { ["68:up"] = { workspace = "r-1" } },
    workspaceJumpRight = { ["68:down"] = { workspace = "r+1" } },
}

-- The style of the global workspaces animation when the desks sit one above the other (the vertical axis, M.vertical).
M.SCROLLING_ANIMATION = "slidevert"

-- The axis of the desks (the workspaces): vertical when the general mode is Scrolling OR when the setting "desks
-- vertical" is on (hyprnux/settings.lua, the field `desks_vertical`, written by the Settings page: only the boolean
-- `true` counts, any other value or no field leaves the axis horizontal), else horizontal. The axis is global and does
-- not follow a workspace's own mode. One rule for all of it, on every desk, fixed when the config loads (a change
-- reloads it):
--   * the style of the global workspaces animation (slidevert or slide, apply_animation below);
--   * the CTRL + SUPER arrows (VERTICAL_KEYS below, scroll_action);
--   * the default touchpad gestures (lib/gestures.lua DEFAULTS_VERTICAL), when the user has saved no list.
-- It reads `api.data` and `api.state_data` (cached per load), so it can be asked from a layer that runs before the
-- modes' instance exists (defaults/gestures.lua).
M.SETTINGS_FILE = "hyprnux/settings"
-- Whether the setting "desks vertical" is on: `desks_vertical = true` in hyprnux/settings.lua, the boolean true only
-- (the setting alone, whatever the general mode; M.vertical adds the general Scrolling mode).
function M.desks_setting(api)
    if type(api) ~= "table" or type(api.data) ~= "function" then return false end
    local settings = api.data(M.SETTINGS_FILE)
    return type(settings) == "table" and settings.desks_vertical == true
end
function M.vertical(api)
    if M.desks_setting(api) then return true end
    return type(api) == "table" and type(api.data) == "function" and (M.settings(api)).mode == "scrolling"
end

-- CTRL + SUPER + the arrows follow the AXIS of the desks (M.vertical), on every desk whatever its own mode. On a
-- vertical axis: up and down are the previous and next workspace, left and right the window (the column, on a desk
-- that scrolls) on that side. On a horizontal axis these combos are the catalog's own (left and right the workspace,
-- up and down the jump of 5), also on a desk set to Scrolling. By action id, then combo identity, the arguments of the
-- focus dispatcher a vertical axis runs on a desk that does NOT scroll; a scrolling desk runs SCROLLING_KEYS (the same
-- up and down, and the columns as layout messages). The other combos of these actions, the wheel and the PAGE keys,
-- keep their own meaning. These are plain dispatcher arguments, never a layout message.
M.VERTICAL_KEYS = {
    workspacePrevious = { ["68:left"] = { direction = "l" } },
    workspaceNext = { ["68:right"] = { direction = "r" } },
    workspaceJumpLeft = { ["68:up"] = { workspace = "r-1" } },
    workspaceJumpRight = { ["68:down"] = { workspace = "r+1" } },
}

-- The layout options of a scrolling workspace: columns of half a screen, so the strip overflows from
-- the third window on, and the widths the width bind cycles through (1/3, 1/2, 2/3, full).
M.SCROLLING_OPTIONS = { column_width = 0.5, explicit_column_widths = "0.333, 0.5, 0.667, 1.0" }

-- The peek: Hyprland's scrolling layout has no margin option, but it clips nothing to its work area, so
-- the column next to the active one shows in the outer margin of the workspace (gaps_out) on each side. A
-- full-width active column fills the work area; its window starts `column.left` after the margin (the gaps_in
-- of its left side and the border), and the window of the column before it ends `column.right` before that
-- margin (its own right side): so the margin of the left side is the peek plus `column.right`, and the
-- margin of the right side the peek plus `column.left`, and exactly `peek` pixels of each neighbour show
-- (measured in Hyprland 0.57.2 by the bench scenario `snap/peek-struts`, with gaps_in 4 and a border of 1:
-- 56 gives 56 px, 120 gives 120 px). The top and the bottom keep the config's gaps_out. `gaps` is
-- lib/monitor_area's gaps_now() and `column` its column_gaps(); the result is the gaps_out of a workspace rule.
--
-- The peek gives way where it is of no use. A maximized window or one in fake fullscreen is laid out in all of the work
-- area, so it would lose the peek on each side for neighbours that are not shown. Nor is there a neighbor to show while
-- every column fits the work area (a lone window, two columns of half, three of a third): the columns must OVERFLOW it
-- (`neighbors`). The tiled windows (mapped, not floating) are grouped by their x into columns (windows stacked in one
-- column count once, with the widest of them), and what the columns ask, their window widths plus the edges a column
-- keeps (`column`), is compared with the work area: the monitor less its reserved area and less the margins in force
-- on that desk. A column of the fraction f has a window of f x work area less its edges, in the four states of the
-- margins (M.side_struts below), so that ratio is the same whichever margins are on: no flapping, unlike a comparison
-- of pixels with the screen. The desk overflows above M.PEEK_OVERFLOW. The margin is then set PER SIDE: on the left
-- when a column starts before the left edge of the usable area of the screen (the monitor less its reserved area, a
-- reference the margins do not move), on the right when one ends after its right edge; at the edge of the strip a side
-- has the ordinary margin. As the columns are fractions of the work area, they widen a little (the margin given back)
-- when the view reaches an edge of the strip, and narrow again on leaving it. A desk with at most one tiled window has
-- the plain margins without a measure (a lone window has no neighbor; a desk with no window too, so that its first
-- window does not open narrow); when the monitor or a box cannot be read (a window not laid out yet) the desk stays
-- as it is until the next event. While the ACTIVE window of a desk fills it (maximized or in fake fullscreen), the
-- margins are the plain ones (M.plain_struts, the user's gaps_out) whatever the columns. The decision is made again
-- when a window opens, closes, moves, becomes the active one or changes state, and right after each layout message
-- this file sends (scroll_action and focus_action: focus, swapcol, colresize), when the layout may not be redone yet:
-- window.update_rules, which follows every refresh, is then the one that corrects it, and the next focus change
-- otherwise. A resize by the mouse has no event of its own: the same. A focus EVENT (a click) comes before Hyprland
-- scrolls the strip, so the boxes it reads are the old ones: when the active column is cut and less of it shows than
-- scrolling:follow_min_visible, with scrolling:focus_fit_method 1, the event predicts the sides the strip will have
-- with that column against the edge it was cut at (forecast) instead of measuring; window.update_rules, which the
-- rule it writes fires, predicts too, so that it does not undo that before the scroll (once the strip is scrolled the
-- column is whole and forecast leaves it to the measure). An option that does not read has Hyprland's default
-- (M.FOCUS_FIT_DEFAULT, M.FOLLOW_MIN_VISIBLE_DEFAULT). The touchpad scrolls the strip natively, with no event at
-- all: only the next focus corrects that. It is a workspace rule again, at runtime (install, sync_desk): only that
-- desk, only with a peek, never another mode. A margin moves and resizes the windows, which fires the events again:
-- while the order of a desk (the active window, the columns by x, their fractions to a twentieth) does not change,
-- its margins are written twice at most (the correction after a layout, and no endless alternation). In fake
-- fullscreen the layout does not change the column, so the window fills the work area only in a column of the full
-- width. The geometry that follows is proved on a real Hyprland by the bench scenario snap/peek-fullscreen, not before.
function M.struts(peek, gaps, column)
    return { top = gaps.top, right = peek + column.left, bottom = gaps.bottom, left = peek + column.right }
end

-- The margins of a desk that shows no neighbour: the user's own gaps_out on the four sides, as a desk without a peek
-- has them. A desk takes them while its active window fills it (maximized or in fake fullscreen, `fills` below): that
-- window then covers the work area, so the peek would only narrow it for neighbours nobody sees. A workspace rule
-- cannot be unset, so these are written out, and the peek's again as soon as the window leaves that state.
function M.plain_struts(gaps)
    return { top = gaps.top, right = gaps.right, bottom = gaps.bottom, left = gaps.left }
end

-- The margins of a desk whose peek is on one side only, on both, or on none (left and right: whether that side has
-- the peek): the side with it has M.struts' margin, the other the ordinary one (gaps.left, gaps.right); the top and
-- the bottom are the user's. With both false these are M.plain_struts, with both true M.struts.
function M.side_struts(peek, gaps, column, left, right)
    local both = M.struts(peek, gaps, column)
    return {
        top = gaps.top, bottom = gaps.bottom,
        left = left and both.left or gaps.left,
        right = right and both.right or gaps.right,
    }
end

-- The defaults of Hyprland's scrolling:focus_fit_method (1, "fit") and scrolling:follow_min_visible (0.4), taken by
-- the prediction of a click (forecast) when the option does not read: this config sets neither of them.
M.FOCUS_FIT_DEFAULT = 1
M.FOLLOW_MIN_VISIBLE_DEFAULT = 0.4

-- A desk overflows when the columns ask for more than this times the work area. Above 1 on purpose: the sizes
-- are whole pixels, and a few pixels of rounding must not count as a column out of the screen.
M.PEEK_OVERFLOW = 1.02

local ARROW_OF = { l = "left", r = "right", u = "up", d = "down" }

local function printable(s)
    return type(s) == "string" and s ~= "" and #s <= M.APP_LEN_MAX and utf8.len(s) ~= nil and not s:find("[%c]")
end

-- The validated settings of a data file value (nil: no file) and the problems found. Never raises.
function M.parse(d)
    local cfg, problems = { mode = "tiling", workspaces = {}, apps = {}, peek = M.PEEK_DEFAULT }, {}
    local function problem(msg) problems[#problems + 1] = msg end
    if d == nil then return cfg, problems end
    if type(d) ~= "table" then return cfg, { "expected a table" } end
    for k in pairs(d) do
        if not KNOWN[k] then problem("unknown key '" .. tostring(k) .. "' ignored") end
    end
    if d.scrolling_peek ~= nil then
        local v = d.scrolling_peek
        if type(v) ~= "number" or v ~= v then
            problem("scrolling_peek: expected a whole number from 0 to " .. M.PEEK_MAX .. "; " .. M.PEEK_DEFAULT .. " used")
        elseif v < 0 then
            cfg.peek = 0
            problem("scrolling_peek: expected a whole number from 0 to " .. M.PEEK_MAX .. "; 0 used")
        elseif v > M.PEEK_MAX then
            cfg.peek = M.PEEK_MAX
            problem("scrolling_peek: expected a whole number from 0 to " .. M.PEEK_MAX .. "; " .. M.PEEK_MAX .. " used")
        else
            cfg.peek = math.floor(v + 0.5)
            if cfg.peek ~= v then problem("scrolling_peek: expected a whole number; " .. cfg.peek .. " used") end
        end
    end
    if d.mode ~= nil then
        if type(d.mode) == "string" and IS_MODE[d.mode] then cfg.mode = d.mode
        else problem("mode: expected tiling, scrolling or floating; tiling used") end
    end
    if d.workspaces ~= nil then
        if type(d.workspaces) ~= "table" then
            problem("workspaces: expected a table; every workspace follows the general mode")
        else
            for k, v in pairs(d.workspaces) do
                local n = type(k) == "string" and k:match("^%d+$") and tonumber(k)
                if not n or n < 1 or n > M.WORKSPACE_MAX or tostring(n) ~= k then
                    problem("workspaces: key " .. tostring(k) .. " must be a workspace number from 1 to " .. M.WORKSPACE_MAX .. "; ignored")
                elseif v == "follow" then
                    -- explicit "follow the general mode"
                elseif type(v) == "string" and IS_MODE[v] then
                    cfg.workspaces[k] = v
                else
                    problem("workspaces." .. k .. ": expected tiling, scrolling or floating; follows the general mode")
                end
            end
        end
    end
    if d.floating_apps ~= nil then
        if type(d.floating_apps) ~= "table" then
            problem("floating_apps: expected a list of classes; ignored")
        else
            local seen = {}
            for i, app in ipairs(d.floating_apps) do
                if #cfg.apps >= M.APPS_MAX then
                    problem("floating_apps: more than " .. M.APPS_MAX .. "; the rest is ignored")
                    break
                elseif not printable(app) then
                    problem("floating_apps[" .. i .. "]: expected 1 to " .. M.APP_LEN_MAX .. " printable characters; ignored")
                elseif not seen[app] then
                    seen[app] = true
                    cfg.apps[#cfg.apps + 1] = app
                end
            end
        end
    end
    return cfg, problems
end

-- The validated values of a theme level (nil: no file), as { mode = ?, scrolling_peek = ? } with the keys that
-- are good, the problems found (a bad value of a known key: the key is ignored, so the base's own value applies,
-- nothing is bounded) and the names of the keys this base does not know, sorted (not problems: a newer writer
-- may add keys). Never raises.
function M.parse_theme(d)
    local values, problems, unknown = {}, {}, {}
    if d == nil then return values, problems, unknown end
    if type(d) ~= "table" then return values, { "expected a table" }, unknown end
    for k in pairs(d) do
        if not THEME_KNOWN[k] then unknown[#unknown + 1] = tostring(k) end
    end
    table.sort(unknown)
    if d.mode ~= nil then
        if type(d.mode) == "string" and IS_MODE[d.mode] then values.mode = d.mode
        else problems[#problems + 1] = "mode: expected tiling, scrolling or floating; ignored" end
    end
    local peek = d.scrolling_peek
    if peek ~= nil then
        if type(peek) == "number" and peek >= 0 and peek <= M.PEEK_MAX and peek == math.floor(peek) then
            values.scrolling_peek = math.floor(peek)
        else
            problems[#problems + 1] = "scrolling_peek: expected a whole number from 0 to " .. M.PEEK_MAX .. "; ignored"
        end
    end
    return values, problems, unknown
end

-- The settings in force, from the person's file and the theme level (header): the validated settings as
-- parse gives them (the person's `mode` and `scrolling_peek`, else the theme level's good value, else the
-- base's own), whether anything acts, and what was found in the theme level: { values, problems, unknown,
-- present, err }. Never raises. An api without `data` or `state_data` has no such file; a file that does not
-- load (api.data gives no value and an error) is no file either, so the theme level then applies in full.
-- Something acts when the person's file is there, or when the theme level alone makes the general mode something
-- else than the base's own tiling: without a person's file there is no per-workspace mode, so a theme level that
-- says tiling (with or without a peek, which only counts on a scrolling workspace) changes nothing, and nothing
-- is registered for it.
function M.settings(api)
    local person, theme_value, theme_err
    if type(api) == "table" then
        if type(api.data) == "function" then person = api.data(M.FILE) end
        if type(api.state_data) == "function" then theme_value, theme_err = api.state_data(M.THEME_FILE) end
    end
    local cfg = M.parse(person)
    local values, problems, unknown = M.parse_theme(theme_value)
    local said = type(person) == "table" and person or {}
    if said.mode == nil and values.mode ~= nil then cfg.mode = values.mode end
    if said.scrolling_peek == nil and values.scrolling_peek ~= nil then cfg.peek = values.scrolling_peek end
    local info = { values = values, problems = problems, unknown = unknown, present = theme_value ~= nil, err = theme_err }
    return cfg, person ~= nil or cfg.mode ~= "tiling", info
end

-- A field of a Hyprland object (userdata through a metatable): nil when unknown or expired.
local function read(h, key)
    if type(h) ~= "table" and type(h) ~= "userdata" then return nil end
    local ok, v = pcall(function() return h[key] end)
    if ok then return v end
end

-- The tags of a window as a set of names: Hyprland gives a string or a table (stub field `tags`).
local function tags_of(win)
    local raw, set = read(win, "tags"), {}
    local function add(s)
        for name in tostring(s):gmatch("[^%s,]+") do set[(name:gsub("[%*%+]$", ""))] = true end
    end
    if type(raw) == "string" then add(raw)
    elseif type(raw) == "table" then for _, v in pairs(raw) do add(v) end end
    return set
end

local function selector(win)
    local address = read(win, "address")
    if address == nil then return nil end
    local hex = tostring(address):lower():gsub("^0x", "")
    if not hex:match("^%x+$") then return nil end
    return "address:0x" .. hex
end

-- The id of the ordinary workspace of a window or workspace object; nil for none or a special one.
local function workspace_id(ws)
    if ws == nil or read(ws, "special") == true then return nil end
    local id = read(ws, "id")
    if type(id) == "number" and id > 0 then return id end
end

-- Whether a window takes the whole work area of its desk by itself, so that the margins of the peek only narrow
-- it: maximized (the compositor's state, field `fullscreen` = 1), or in fake fullscreen, the state where the
-- window believes it is fullscreen and the compositor does not (`fullscreen` = 0, the client's `fullscreen_client`
-- = 2: what the bind SUPER + ALT + F sets with window.fullscreen_state client = 3, internal = 0). Real fullscreen
-- (`fullscreen` = 2) covers the whole monitor whatever the margins, so it is not one of them. Hyprland has no event
-- for the client's state alone: window.update_rules is the one that carries it (see install).
local FS_NONE, FS_MAXIMIZED, FS_FULLSCREEN = 0, 1, 2
local function fills(win)
    if type(win) ~= "table" and type(win) ~= "userdata" then return false end
    if read(win, "mapped") == false then return false end
    local internal = read(win, "fullscreen")
    if internal == FS_MAXIMIZED then return true end
    return internal == FS_NONE and read(win, "fullscreen_client") == FS_FULLSCREEN
end

-- Whether two window objects are the same window (their addresses: two handles of one window may be two objects).
local function same_window(a, b)
    local x, y = read(a, "address"), read(b, "address")
    if x ~= nil and y ~= nil then return x == y end
    return a ~= nil and a == b
end

function M.new(api)
    local self = { SCROLLING_FOCUS = M.SCROLLING_FOCUS }
    local cfg, loaded, snap
    -- The desks that carry the margins of the peek (id → true); the sides of each that have the peek right now
    -- (id → { left, right }, absent: both, what the load writes); and per desk the guard against an endless
    -- alternation (id → { sig, n }, see sync_desk). All belong to this run of the config: a reload starts from the
    -- peek everywhere and config.reloaded looks again.
    local peek_ids, sides, guard = {}, {}, {}
    local BOTH = { left = true, right = true }

    -- What the theme level said, once per run: each bad value is reported under the file's name, and a step
    -- of report_text tells how it went (only for a file that is there). A key this base does not know only
    -- counts in the step's detail.
    local function note_theme(info)
        if type(api.state_file) ~= "function" then return end
        local file = api.state_file(M.THEME_FILE)
        local where = type(api.short) == "function" and api.short(file) or file
        if type(api.report) == "function" then
            for _, msg in ipairs(info.problems) do api.report(where, msg) end
        end
        if type(api.note) ~= "function" or not (info.present or info.err) then return end
        local detail = {}
        if info.err then detail[#detail + 1] = info.err end
        if #info.problems > 0 then detail[#detail + 1] = #info.problems .. " problem(s)" end
        if #info.unknown > 0 then
            detail[#detail + 1] = ("%d key(s) this base does not know, ignored: %s"):format(#info.unknown, table.concat(info.unknown, ", "))
        end
        local status = info.err and "failed" or (#info.problems > 0 and "warn" or "ok")
        api.note("defaults", "state", file, status, #detail > 0 and table.concat(detail, "; ") or nil)
    end

    -- The settings of this run (M.settings): read once from the data files (cached by api.data and
    -- api.state_data in any layer). `loaded` is whether anything is there to act on: the person's file, or a
    -- theme level that sets a general mode other than tiling (M.settings). Only then does anything here act.
    function self.config()
        if not cfg then
            local info
            cfg, loaded, info = M.settings(api)
            note_theme(info)
        end
        return cfg, loaded
    end

    -- The mode of a workspace id: its own, else the general one.
    function self.mode_for(id)
        local c = self.config()
        return c.workspaces[tostring(id)] or c.mode
    end

    -- The mode of the workspace a window is on; nil when it is on none or a special one.
    function self.mode_of_window(win)
        local id = workspace_id(read(win, "workspace"))
        return id and self.mode_for(id) or nil
    end

    -- Whether some workspace floats: only then do the plain arrows have to look at the mode.
    function self.floats_somewhere()
        local c = self.config()
        if c.mode == "floating" then return true end
        for _, m in pairs(c.workspaces) do
            if m == "floating" then return true end
        end
        return false
    end

    -- Whether some workspace scrolls: only then do the focus, wheel and window binds look at the mode.
    function self.scrolls_somewhere()
        local c = self.config()
        if c.mode == "scrolling" then return true end
        for _, m in pairs(c.workspaces) do
            if m == "scrolling" then return true end
        end
        return false
    end

    -- Whether the desks are vertical for this run: the general mode or the setting (M.vertical).
    function self.vertical() return M.vertical(api) end

    -- The layout the base uses where a workspace is asked for "tiling" while the general mode is scrolling.
    local function base_layout()
        local ok, v = pcall(hl.get_config, "general:layout")
        if ok and type(v) == "string" and v ~= "" and v ~= "scrolling" then return v end
        return "dwindle"
    end

    -- The desks of a vertical axis (M.vertical: a general Scrolling mode, or the setting) sit one above the
    -- other: their animation goes vertical. The global leaf, written again after defaults/animations.lua
    -- (this runs in the rules layer, on every load): a workspace rule's `animation` is read once, when the
    -- workspace is created, so it cannot follow the axis. A horizontal axis keeps the defaults' `slide`,
    -- even when one workspace is set to Scrolling. Needs no window-modes file: the setting alone suffices.
    function self.apply_animation()
        local shared = api.animations and api.animations.workspaces
        if shared and self.vertical() then
            local vertical = {}
            for k, v in pairs(shared) do vertical[k] = v end
            vertical.style = M.SCROLLING_ANIMATION
            hl.animation(vertical)
        end
    end

    -- The ids of the workspaces (1 to WORKSPACE_MAX) that lay out as scrolling: all of them but the ones set to
    -- another mode under a general Scrolling mode, only the ones set to Scrolling otherwise.
    function self.scrolling_ids()
        local c = self.config()
        local ids = {}
        for id = 1, M.WORKSPACE_MAX do
            local m = c.workspaces[tostring(id)]
            if m == "scrolling" or (m == nil and c.mode == "scrolling") then ids[#ids + 1] = id end
        end
        return ids
    end

    -- The peek (M.struts): a workspace rule on each scrolling workspace, never on another one, and none at all
    -- for a peek of 0, which leaves the workspaces exactly as Hyprland lays them out. The gaps are read once every
    -- layer has loaded, so a gaps_out or a gaps_in of the user's own custom.lua is the one the margins are made of.
    function self.apply_struts()
        local c, present = self.config()
        if not present or c.peek <= 0 then return end
        local ids = self.scrolling_ids()
        if #ids == 0 then return end
        for _, id in ipairs(ids) do peek_ids[id] = true end
        local function put()
            local area = require(api.base .. "/lib/monitor_area")
            local gaps, column = area.gaps_now(), area.column_gaps()
            for _, id in ipairs(ids) do
                hl.workspace_rule({ workspace = tostring(id), gaps_out = M.struts(c.peek, gaps, column) })
            end
        end
        if type(api.after_load) == "function" then api.after_load(put) else put() end
    end

    -- The margins of one desk again, at runtime: the peek on the sides `left` and `right` say, the ordinary margin on
    -- the others (M.side_struts). A workspace rule of an id already ruled merges into it (Hyprland's replaceOrAdd), so
    -- the layout rule of the desk stays, and the layout is made again by the refresh the rule asks for (a moment later,
    -- never inside this call). The gaps are read now: they are the ones the config loaded with.
    local function put_margins(id, left, right)
        local area = require(api.base .. "/lib/monitor_area")
        local out = M.side_struts(self.config().peek, area.gaps_now(), area.column_gaps(), left, right)
        hl.workspace_rule({ workspace = tostring(id), gaps_out = out })
    end

    -- The windows of a desk that are in its layout: mapped and not floating, `ignore` (a window that is closing and
    -- may still be listed) left out. nil when Hyprland cannot list the windows.
    local function tiled_windows(id, ignore)
        local ok, list = pcall(hl.get_windows)
        if not ok or type(list) ~= "table" then return nil end
        local out = {}
        for _, w in ipairs(list) do
            if workspace_id(read(w, "workspace")) == id and read(w, "mapped") ~= false and read(w, "floating") ~= true
                and not (ignore ~= nil and same_window(w, ignore)) then
                out[#out + 1] = w
            end
        end
        return out
    end

    -- The sides the desk will have once Hyprland has scrolled to the active column, for a focus EVENT: it comes before
    -- the scroll (a click), so the boxes read are still the ones from before it. Hyprland scrolls (scrolling:focus_fit_method
    -- 1, "fit") only when less than scrolling:follow_min_visible of the column's width shows in the work area x0 to x1
    -- (the usable area less the margins in force), and puts the column against the edge it was cut at: the left edge
    -- has a neighbor when a column comes before it, the right edge when the columns from it on overflow `work`
    -- (the sum of their fractions), and the other way round. `cols` come sorted by x, each with its fraction `f` in
    -- pixels; `address` is the active window's. An option that does not read has Hyprland's default (M.FOCUS_FIT_DEFAULT,
    -- M.FOLLOW_MIN_VISIBLE_DEFAULT: this config sets neither). nil (the caller measures) when the fit method read is not
    -- 1, the column shows enough, is whole in the work area, is cut on both sides, or is not found.
    local function forecast(area, cols, address, x0, x1, work, column)
        local function option(key, default) -- an option that does not read (nil, an error, no number) has Hyprland's default
            local ok, v = pcall(hl.get_config, key)
            local n = ok and area.num(v) or nil
            if n == nil then return default end
            return n
        end
        if option("scrolling:focus_fit_method", M.FOCUS_FIT_DEFAULT) ~= 1 then return nil end
        local follow = option("scrolling:follow_min_visible", M.FOLLOW_MIN_VISIBLE_DEFAULT)
        local k
        for i, c in ipairs(cols) do
            for _, id in ipairs(c.ids) do
                if id == address then k = i end
            end
        end
        if k == nil then return nil end
        local box_l, box_r = cols[k].x - column.left, cols[k].x + cols[k].width + column.right
        local cut_left, cut_right = box_l < x0 - 1, box_r > x1 + 1
        if cut_left == cut_right then return nil end
        if math.max(0, math.min(box_r, x1) - math.max(box_l, x0)) / (box_r - box_l) >= follow then return nil end
        local function share(from, to)
            local sum = 0
            for i = from, to do sum = sum + cols[i].f end
            return sum / work > M.PEEK_OVERFLOW
        end
        if cut_left then return k > 1, share(k, #cols) end
        return share(1, k), k < #cols
    end

    -- The sides of desk `id` (ws) that have a neighbor to show, from the tiled windows `wins`: left, right (booleans) and
    -- the order of the desk, a text (see sync_desk); nil when it cannot be told (the monitor, or the box of a window not
    -- laid out yet, does not read). The work area is the monitor less its reserved area and less the margins in force
    -- on the desk (sides[id]); a column of the fraction f is f x that wide, its window less the edges `column` keeps, so
    -- the ratio (the widths + one pair of edges per column) / work area is the same sum of fractions in the four states
    -- of the margins. When the columns overflow it, a column whose window starts before the left edge of the usable
    -- area (the monitor less its reserved area: the margins do not move it) has a neighbor on the left, one that ends
    -- after its right edge has one on the right, a pixel of rounding apart. The monitor is the desk's, else the one of
    -- a window of it. `active` is the desk's active window, or false. With `predict` (a focus event, see forecast) the
    -- sides are the ones the strip will have once Hyprland has scrolled to the active column, not the measured ones.
    local function neighbors(ws, id, wins, active, predict)
        local area = require(api.base .. "/lib/monitor_area")
        local view = area.monitor_of(read(ws, "monitor"))
        for _, w in ipairs(wins) do
            if view then break end
            view = area.monitor_of(read(w, "monitor"))
        end
        if not view then return nil end
        local column, now = area.column_gaps(), sides[id] or BOTH
        local out = M.side_struts(self.config().peek, area.gaps_now(), column, now.left, now.right)
        local usable = require(api.base .. "/lib/zones").area(view)
        local work = usable.w - out.left - out.right
        if work <= 0 then return nil end
        local cols = {} -- one per x (to a pixel): windows stacked in a column are one, as wide as the widest
        for _, w in ipairs(wins) do
            local x = area.pair(read(w, "at"), { "x", "y" })
            local size = read(w, "size")
            local width = area.pair(size, { "x", "y" })
            if width == nil then width = area.pair(size, { "w", "h" }) end
            if x == nil or width == nil or width <= 0 then return nil end
            local col
            for _, c in ipairs(cols) do
                if math.abs(c.x - x) <= 1 then col = c; break end
            end
            if not col then col = { x = x, width = width, ids = {} }; cols[#cols + 1] = col end
            col.width = math.max(col.width, width)
            col.ids[#col.ids + 1] = tostring(read(w, "address"))
        end
        table.sort(cols, function(p, q) return p.x < q.x end)
        local asked, left, right, order = 0, false, false, { tostring(read(active, "address")) }
        for _, c in ipairs(cols) do
            c.f = c.width + column.left + column.right
            asked = asked + c.f
            table.sort(c.ids)
            order[#order + 1] = table.concat(c.ids, ",") .. ":" .. math.floor(c.f / work * 20 + 0.5)
            if c.x < usable.x - 1 then left = true end
            if c.x + c.width > usable.x + usable.w + 1 then right = true end
        end
        if asked / work <= M.PEEK_OVERFLOW then
            left, right = false, false
        elseif predict then
            local l, r = forecast(area, cols, tostring(read(active, "address")), usable.x + out.left,
                usable.x + usable.w - out.right, work, column)
            if l ~= nil then left, right = l, r end
        end
        return left, right, table.concat(order, "|")
    end

    -- Sets the peek of a desk on the sides that have a neighbor (`neighbors`): none while its active window fills it
    -- (`fills`) or while its columns fit the work area (none or one window needs no measure). `active` is the desk's
    -- active window (the one a window.active event brings), false for none, and nil to ask the desk for its last
    -- focused one; `ignore` is a window that is closing. A desk with no window at all has no peek, so that its first
    -- window does not open narrow and then widen. When what the desk lays out cannot be read, nothing changes. Writes
    -- a rule only when the state changes: Hyprland's events that tell of a state (window.update_rules) come in numbers,
    -- and every rule asks for a refresh that fires them again.
    -- A margin moves and resizes the windows, so it can start an alternation. The guard: the order of a desk (the
    -- active window, the columns by x, their fractions to a twentieth: nothing a margin changes) is its signature;
    -- while it stays the same the state is written twice at most (guard[id].n), and a new signature starts again.
    -- A floating window (a dialog, a menu) is not in the layout: its focus changes nothing, the desk keeps the margins
    -- of the window it lays out, and it is not counted. No timer.
    -- `predict` is set by the focus events (window.active, window.open) and by window.update_rules, which the rule of a
    -- prediction fires: see forecast. The ways that follow our own dispatch (sync_active) measure.
    function self.sync_desk(ws, active, ignore, predict)
        local id = workspace_id(ws)
        if not id or not peek_ids[id] then return end
        if active == nil then active = read(ws, "last_window") end
        if active and read(active, "floating") == true then return end
        local left, right, order = false, false, nil
        if not fills(active) then
            local wins = tiled_windows(id, ignore)
            if wins == nil then return end
            if #wins > 1 then
                left, right, order = neighbors(ws, id, wins, active, predict)
                if left == nil then return end
            end
        end
        local g = guard[id]
        if g == nil or g.order ~= order then
            g = { order = order, n = 0 }
            guard[id] = g
        end
        local now = sides[id] or BOTH
        if now.left == left and now.right == right then return end
        if order ~= nil then
            if g.n >= 2 then return end
            g.n = g.n + 1
        end
        sides[id] = { left = left, right = right }
        put_margins(id, left, right)
    end

    -- A window whose state may have changed: it counts when it is the active window of its desk (a window behind
    -- another one has no say; its turn comes with its window.active).
    -- `predict` as in sync_desk.
    function self.sync_window(win, predict)
        local ws = read(win, "workspace")
        local id = workspace_id(ws)
        if not id or not peek_ids[id] then return end
        if not same_window(read(ws, "last_window"), win) then return end
        self.sync_desk(ws, win, nil, predict)
    end

    -- The desk of the active window, again: after a layout message of ours (scroll_action, focus_action: the focus of
    -- a column, swapcol, colresize), which may return before the columns are laid out again, so that the boxes read now
    -- can be the old ones (see the header).
    function self.sync_active()
        local ok, win = pcall(hl.get_active_window)
        if ok and win ~= nil then self.sync_desk(read(win, "workspace"), win) end
    end

    -- Every desk with a peek, from what its last focused window is now (the reload, a window that moved desk).
    function self.sync_all()
        local ok, list = pcall(hl.get_workspaces)
        if not ok or type(list) ~= "table" then return end
        for _, ws in ipairs(list) do self.sync_desk(ws) end
    end

    -- A window of a desk closes, and it may still be listed: it is left out of the count. When it is the active
    -- window the desk has none until the focus moves on (a window.active follows).
    function self.window_closed(win)
        local ws = read(win, "workspace")
        local id = workspace_id(ws)
        if not id or not peek_ids[id] then return end
        local active = nil -- the desk's last focused window, unless it is the one that closes
        if same_window(read(ws, "last_window"), win) then active = false end
        self.sync_desk(ws, active, win)
    end

    -- Layout options and window rules of the config. Called by defaults/rules/modes.lua before every
    -- other default rule (see the header for why).
    function self.apply_config()
        local c, present = self.config()
        if not present then return self.apply_animation() end
        local ids = {}
        for k in pairs(c.workspaces) do ids[#ids + 1] = tonumber(k) end
        table.sort(ids)

        if c.mode == "scrolling" then hl.config({ general = { layout = "scrolling" } }) end
        if self.scrolls_somewhere() then hl.config({ scrolling = M.SCROLLING_OPTIONS }) end
        local base = c.mode == "scrolling" and base_layout() or nil
        for _, id in ipairs(ids) do
            local m = c.workspaces[tostring(id)]
            if m == "scrolling" and c.mode ~= "scrolling" then
                hl.workspace_rule({ workspace = tostring(id), layout = "scrolling" })
            elseif m ~= "scrolling" and c.mode == "scrolling" then
                hl.workspace_rule({ workspace = tostring(id), layout = base })
            end
        end
        self.apply_animation()
        self.apply_struts()

        local rules = api.lib.rules
        if c.mode == "floating" then
            rules.named({ name = "hyprnux:mode:floating", match = { class = ".*" }, float = true, center = true })
        end
        for _, id in ipairs(ids) do
            local m = c.workspaces[tostring(id)]
            if m == "floating" and c.mode ~= "floating" then
                rules.named({ name = "hyprnux:mode:ws:" .. id, match = { workspace = tostring(id) }, float = true, center = true })
            elseif m ~= "floating" and c.mode == "floating" then
                rules.named({ name = "hyprnux:mode:ws:" .. id, match = { workspace = tostring(id) }, tile = true })
            end
        end
        -- The per-app rule, after the mode rules: an app that always floats floats in a tiling
        -- workspace and in a floating one alike.
        local literal = require(api.base .. "/lib/consumers").re2_literal
        for i, app in ipairs(c.apps) do
            rules.named({ name = "hyprnux:mode:app:" .. i, match = { class = literal(app) }, float = true })
        end
    end

    -- Dispatchers: the float toggle only when the window is not already in the wanted state (the
    -- toggle is the one proved form: `set` and `unset` of window.float are not).
    local function toggle_float(sel)
        hl.dispatch(hl.dsp.window.float({ action = "toggle", window = sel }))
    end
    local function retag(sel, add, remove)
        if type(hl.dsp.window.tag) ~= "function" then return end
        if remove then hl.dispatch(hl.dsp.window.tag({ tag = "-" .. remove, window = sel })) end
        if add then hl.dispatch(hl.dsp.window.tag({ tag = "+" .. add, window = sel })) end
    end

    local function is_app(win, c)
        local class = read(win, "class")
        for _, app in ipairs(c.apps) do
            if app == class then return true end
        end
        return false
    end

    -- Whether a floating window just opened was floated by a rule of a class or an app (not by the
    -- mode): the class rules tag their windows hyprnux-<class> (lib/rules.lua).
    local function floated_by_other(win, c, tags)
        if is_app(win, c) then return true end
        for name in pairs(tags) do
            if name:find("^hyprnux%-") and not name:find("^hyprnux%-wm%-") then return true end
        end
        return false
    end

    -- Brings one window to the mode of its workspace: see the header. `opened`: the window has just
    -- opened, so a floating one was floated by the rules of its workspace's mode.
    function self.conform(win, opened)
        local c, present = self.config()
        if not present then return end
        local sel = selector(win)
        local id = workspace_id(read(win, "workspace"))
        if not sel or not id then return end
        local wanted = self.mode_for(id)
        local tags = tags_of(win)
        local recorded = "tiling"
        for _, m in ipairs(M.MODES) do
            if tags[TAG_MODE .. m] then recorded = m end
        end
        if recorded == wanted then return end

        local floating = read(win, "floating") == true
        local add, remove = TAG_MODE .. wanted, recorded ~= "tiling" and (TAG_MODE .. recorded) or nil
        if wanted == "floating" then
            if floating then
                if opened and not floated_by_other(win, c, tags) then add = { add, TAG_FLOATED } end
            else
                toggle_float(sel)
                add = { add, TAG_FLOATED }
            end
        elseif recorded == "floating" and tags[TAG_FLOATED] then
            if floating then toggle_float(sel) end
            remove = { remove, TAG_FLOATED }
        end
        local adds = type(add) == "table" and add or { add }
        local removes = type(remove) == "table" and remove or { remove }
        for _, t in ipairs(removes) do retag(sel, nil, t) end
        for _, t in ipairs(adds) do retag(sel, t, nil) end
    end

    -- Every window of the new config: the live switch.
    function self.sweep()
        local ok, list = pcall(hl.get_windows)
        if not ok or type(list) ~= "table" then return end
        for _, win in ipairs(list) do
            if read(win, "mapped") ~= false then self.conform(win, false) end
        end
    end

    -- The handlers; none while there is no file to act on (see the header).
    function self.install()
        local _, present = self.config()
        if not present then return end
        hl.on("window.open", function(win) self.conform(win, true) end)
        hl.on("window.move_to_workspace", function(win) self.conform(win, false) end)
        hl.on("window.active", function(win) self.conform(win, false) end)
        hl.on("config.reloaded", function() self.sweep() end)
        -- The margins of the peek give way while the active window of a desk fills it: only with a peek to give way.
        --   window.open          a window joins the desk: its columns may now overflow and bring the peek back
        --   window.active        another window is now the desk's active one (it fills the desk or it does not)
        --   window.fullscreen   the compositor's state changed (maximized, real fullscreen), not the client's alone
        --   window.update_rules  the only event that follows the client's state (fake fullscreen); it fires for
        --                        every window at every refresh, so sync_window leaves at once when nothing changed;
        --                        it predicts too (forecast), so as not to undo the prediction of a click before the scroll
        --   window.close         a window of a desk closed (not counted, whether or not it is still listed)
        --   window.move_to_workspace and config.reloaded: the desks are read again
        if next(peek_ids) == nil then return end
        hl.on("window.open", function(win) self.sync_desk(read(win, "workspace"), win, nil, true) end)
        hl.on("window.active", function(win) self.sync_desk(read(win, "workspace"), win, nil, true) end)
        hl.on("window.fullscreen", function(win) self.sync_window(win) end)
        hl.on("window.update_rules", function(win) self.sync_window(win, true) end)
        hl.on("window.close", function(win) self.window_closed(win) end)
        hl.on("window.move_to_workspace", function() self.sync_all() end)
        hl.on("config.reloaded", function() self.sync_all() end)
    end

    -- snap(arrow): the handler of SUPER + ALT + the arrows (defaults/binds/snap.lua gives it).
    function self.set_snap(fn) snap = fn end

    -- Whether the catalog's focus action `args` ({ direction = "l" }) has to look at the mode.
    function self.wants_focus(args)
        return type(args) == "table" and ARROW_OF[args.direction] ~= nil and (self.floats_somewhere() or self.scrolls_somewhere())
    end

    -- The mode that counts for a press: the one of the workspace of the focused window, else (an empty
    -- workspace has no focused window) the one of the active workspace; nil on a special workspace.
    function self.active_mode()
        local ok, win = pcall(hl.get_active_window)
        if ok and win ~= nil then return self.mode_of_window(win) end
        local ok2, ws = pcall(hl.get_active_workspace)
        local id = ok2 and workspace_id(ws) or nil
        return id and self.mode_for(id) or nil
    end

    -- The scrolling meaning of a catalog action, as a bind function; nil when the action has none
    -- here (SCROLLING_ACTIONS, SCROLLING_KEYS) or no workspace scrolls (and it is not scrolling-only).
    -- `id`: the action's id; `key`: the combo's identity (binds.normalize's second value); `plain`: the
    -- action as bound otherwise (a dispatcher or a function); `event`: the layout event dispatcher, or nil.
    -- The mode that counts is decided at the press (active_mode); elsewhere than scrolling, `plain`
    -- runs (nothing, if scrolling-only). The CTRL + SUPER arrows (VERTICAL_KEYS) follow the AXIS of the desks
    -- (M.vertical), not the mode of the desk: on a vertical axis they exist on every desk (a desk that does not scroll
    -- runs VERTICAL_KEYS, so the hook exists without any scrolling workspace), on a horizontal axis they have no
    -- scrolling meaning at all, a desk set to Scrolling included (nil: the catalog's own action). A general Scrolling
    -- mode, whose desks scroll, runs exactly what it ran before the axis existed. Each layout message it sends (the
    -- focus of a column, swapcol, colresize) moves the strip or its columns, which the sides of the peek follow, so
    -- the decision of the desk is made again right after the dispatch (sync_active), not only at the focus event.
    function self.scroll_action(id, key, plain, event)
        local keys = M.SCROLLING_KEYS[id]
        local what, layout = M.SCROLLING_ACTIONS[id], true
        if not what then what, layout = keys and keys[key], false end
        if not what then return nil end
        local only = M.SCROLLING_ONLY[id] == true
        local axis = M.VERTICAL_KEYS[id] and M.VERTICAL_KEYS[id][key] or nil
        if axis then
            if not self.vertical() then return nil end
        elseif not only and not self.scrolls_somewhere() then
            return nil
        end
        return function()
            if self.active_mode() == "scrolling" then
                if type(what) == "table" then
                    hl.dispatch(hl.dsp.focus(what))
                elseif type(hl.dsp.layout) == "function" then
                    hl.dispatch(hl.dsp.layout(what))
                    if layout and event then hl.dispatch(event) end
                    self.sync_active()
                end
            elseif axis then
                hl.dispatch(hl.dsp.focus(axis))
            elseif not only then
                if type(plain) == "function" then plain() else hl.dispatch(plain) end
            end
        end
    end

    -- The action of a plain arrow bind (`plain` is its dispatcher): on a floating workspace the
    -- arrow snaps the focused window (like SUPER + ALT + the arrow), anywhere else it focuses as
    -- before, between columns and inside a column on a scrolling workspace. The mode that counts is
    -- the one of the workspace of the focused window at this press; with no window, the plain focus.
    function self.focus_action(args, plain)
        local direction = args.direction
        return function()
            local ok, win = pcall(hl.get_active_window)
            local mode = ok and win ~= nil and self.mode_of_window(win) or nil
            if mode == "floating" and snap then return snap(ARROW_OF[direction]) end
            local msg = mode == "scrolling" and M.SCROLLING_FOCUS[direction] or nil
            if msg and type(hl.dsp.layout) == "function" then
                hl.dispatch(hl.dsp.layout(msg))
                return self.sync_active() -- the strip moved: the sides of the peek again
            end
            hl.dispatch(plain)
        end
    end

    return self
end

return M
