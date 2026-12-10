global <const> *
-- Keybinds with an owner and a "Category: label" description (the shell's cheatsheet and
-- Settings › Shortcuts group by the category). Bind handles are never kept: using one after an
-- unbind crashes Hyprland. A bad bind is reported and skipped; the others still get bound.

local M = {}

-- One per Settings › Shortcuts group, in the order Settings shows them.
M.CATEGORIES = { "Window", "Workspace", "Group", "Monitor", "Screen", "Capture", "Session", "App", "Media", "Utilities",
    "Shell" }
M.FLAGS = { "repeating", "locked", "release", "non_consuming", "auto_consuming", "transparent", "ignore_mods",
    "dont_inhibit", "long_press", "submap_universal", "click", "drag", "allow_input_capture" }

-- Modifiers in the order Settings writes them, with the aliases Hyprland accepts.
local MODS = { { "SUPER", 64, "WIN", "LOGO", "MOD4", "META" }, { "CTRL", 4, "CONTROL" }, { "ALT", 8, "MOD1" },
    { "SHIFT", 1 }, { "CAPS", 2 }, { "MOD2", 16 }, { "MOD3", 32 }, { "MOD5", 128 } }
local MOD_OF, IS_CATEGORY, IS_FLAG = {}, {}, {}
for i, m in ipairs(MODS) do
    MOD_OF[m[1]] = i
    for j = 3, #m do MOD_OF[m[j]] = i end
end
for _, c in ipairs(M.CATEGORIES) do IS_CATEGORY[c] = true end
for _, f in ipairs(M.FLAGS) do IS_FLAG[f] = true end

-- "shift+super + q" -> "SUPER + SHIFT + q", plus an identity for comparing combos
-- (modifier bits and the key, case-insensitive). Only for checks and reports: hl.bind gets the
-- combo as written, because hl.unbind("CTRL + SUPER + X") matches a bind by that text.
function M.normalize(combo)
    if type(combo) ~= "string" then return nil, "combo must be a string" end
    local mods, mask, key = {}, 0, nil
    for raw in (combo .. "+"):gmatch("([^+]*)%+") do
        local token = raw:match("^%s*(.-)%s*$")
        local i = MOD_OF[token:upper()]
        if i then
            if key then return nil, "modifier after the key in '" .. combo .. "'" end
            if not mods[i] then mods[i], mask = true, mask | MODS[i][2] end
        elseif token == "" or (token:find("%s") and not token:match("^switch:")) then
            return nil, "bad key in '" .. combo .. "'"
        elseif key then
            return nil, "two keys in '" .. combo .. "'"
        else
            key = token
        end
    end
    if not key then return nil, "no key in '" .. combo .. "'" end
    local parts = {}
    for i, m in ipairs(MODS) do
        if mods[i] then parts[#parts + 1] = m[1] end
    end
    parts[#parts + 1] = key
    return table.concat(parts, " + "), mask .. ":" .. key:lower()
end

function M.valid_description(d)
    if type(d) ~= "string" then return false end
    local category = d:match("^(%a+): %S")
    return category ~= nil and IS_CATEGORY[category] == true
end

-- Hyprland sends no event when a tiled window changes place or size inside its workspace, so a
-- catalog action that does it by keyboard sends "custom>>hyprnux-layout" right after (the shell
-- reads the windows again on it). Moving to another workspace has its own event, and a mouse drag
-- ends later, on its own: neither sends it.
M.LAYOUT_EVENT = "hyprnux-layout"
local LAYOUT_FNS = { layout = true, ["window.resize"] = true, ["window.center"] = true, ["window.swap"] = true }

-- The owner of one member of a family bound slot by slot (the workspace digits): "<family owner>/<n>",
-- e.g. slot_owner("hyprnux-configs/workspaceFocus", 3). The one place that format is written.
function M.slot_owner(family_owner, n)
    return tostring(family_owner) .. "/" .. tostring(n)
end

function M.changes_layout(dispatch, combo)
    if type(dispatch) ~= "table" or (type(combo) == "string" and combo:find("mouse:%d")) then return false end
    if LAYOUT_FNS[dispatch.fn] then return true end
    return dispatch.fn == "window.move" and type(dispatch.args) == "table" and dispatch.args.direction ~= nil
end

function M.new(api)
    local self = { CATEGORIES = M.CATEGORIES, FLAGS = M.FLAGS, normalize = M.normalize, valid_description = M.valid_description,
        slot_owner = M.slot_owner, LAYOUT_EVENT = M.LAYOUT_EVENT }
    local owners, conflicts, failures = {}, {}, {}
    local submap, bound = "", 0
    -- What each owner bound in the main submap, as bound: { combo, action, opts } in order. The
    -- user's effective combos, overrides included, for binds.combos and binds.mirror.
    local recorded, order = {}, {}
    -- Every action of a catalog given to self.catalog, bound or not (its keys turned off), by owner.
    local listed = {}

    local function fail(owner, combo, msg, listed)
        local text = ("%s (%s): %s"):format(tostring(combo), tostring(owner), msg)
        failures[#failures + 1] = text
        if not listed then api.report("binds", text) end
    end

    -- Binds `combo` to `action` (an hl.dsp dispatcher or a function) for `owner` ("source/id").
    -- opts: description (required) plus any of M.FLAGS and `device`. Returns nothing.
    function self.bind(owner, combo, action, opts)
        opts = opts or {}
        if type(owner) ~= "string" or not owner:match("^[%w_%-]+/.") then return fail(owner, combo, "owner must be 'source/id'") end
        local text, id = M.normalize(combo)
        if not text then return fail(owner, combo, id) end
        if not M.valid_description(opts.description) then
            return fail(owner, combo, "description must be 'Category: label', Category one of " .. table.concat(M.CATEGORIES, ", "))
        end
        local hl_opts = {}
        for k, v in pairs(opts) do
            if IS_FLAG[k] then
                if type(v) ~= "boolean" then return fail(owner, combo, "option '" .. k .. "' must be true or false") end
            elseif k == "device" then
                if type(v) ~= "table" then return fail(owner, combo, "option 'device' must be { list = {...}, inclusive = ... }") end
            elseif k ~= "description" then
                return fail(owner, combo, "unknown option '" .. tostring(k) .. "'")
            end
            hl_opts[k] = v
        end
        if action == nil then return fail(owner, combo, "no action") end
        local ok, handle = pcall(hl.bind, combo, action, hl_opts)
        if not ok then return fail(owner, combo, tostring(handle)) end
        if handle == nil then return fail(owner, combo, "rejected by Hyprland", true) end
        bound = bound + 1
        if submap == "" then
            local list = recorded[owner]
            if not list then
                list = {}
                recorded[owner], order[#order + 1] = list, owner
            end
            list[#list + 1] = { combo = combo, action = action, opts = hl_opts }
        end
        -- A non-consuming bind shares its combo on purpose (it lets the key reach the next bind):
        -- it neither conflicts nor claims the combo.
        if opts.non_consuming then return end
        local where = submap .. "\0" .. id
        if owners[where] then
            conflicts[#conflicts + 1] = ("%s%s: %s and %s"):format(submap ~= "" and (submap .. ": ") or "", text, owners[where], owner)
        else
            owners[where] = owner
        end
    end

    -- An owner's own binds in the main submap. Its non-consuming binds only listen beside the keys
    -- it claims (the launcher tap's cancel keys): they count only for an owner made of nothing else.
    local function own(owner)
        local list, claiming = recorded[owner] or {}, {}
        for _, e in ipairs(list) do
            if not e.opts.non_consuming then claiming[#claiming + 1] = e end
        end
        return #claiming > 0 and claiming or list
    end

    -- The combos `owner` bound in the main submap, as written (hl.unbind matches that text); empty
    -- when it bound none (no such owner, or the user turned the action off).
    function self.combos(owner)
        local out = {}
        for i, e in ipairs(own(owner)) do out[i] = e.combo end
        return out
    end

    -- The owners that bound something in the main submap, in the order they first did; with `flag`,
    -- only those whose own binds carry it (e.g. "locked").
    function self.owners(flag)
        local out = {}
        for _, o in ipairs(order) do
            local keep = flag == nil
            for _, e in ipairs(own(o)) do keep = keep or e.opts[flag] == true end
            if keep then out[#out + 1] = o end
        end
        return out
    end

    -- Binds `entries` (recorded binds of `owner`) again in the submap being defined, with the same
    -- options plus `extra` (a description at least), running `action`, or the original when nil.
    local function repeat_in_submap(who, owner, entries, action, extra)
        if submap == "" then return fail(owner, "-", who .. " only works inside binds.submap") end
        for _, e in ipairs(entries) do
            local opts = {}
            for k, v in pairs(e.opts) do opts[k] = v end
            for k, v in pairs(extra or {}) do opts[k] = v end
            self.bind(owner, e.combo, action == nil and e.action or action, opts)
        end
    end

    -- Binds `owner`'s main-submap combos again in the submap being defined, with the same options
    -- plus `extra` (a description at least), running `action`, or the original action when nil.
    -- An owner with no combo binds nothing. Its non-consuming listeners are left out (see own).
    function self.mirror(owner, action, extra)
        repeat_in_submap("mirror", owner, own(owner), action, extra)
    end

    -- Like mirror, but for ONLY the owner's non-consuming binds (the launcher tap's cancel keys),
    -- which keep their options, so the key still reaches the next bind. A submap that replaces
    -- the owner's action calls mirror for the keys the owner claims and this for the keys that
    -- only listen beside them, each with its own `action`. An owner with none binds nothing.
    function self.mirror_non_consuming(owner, action, extra)
        local listening = {}
        for _, e in ipairs(recorded[owner] or {}) do
            if e.opts.non_consuming then listening[#listening + 1] = e end
        end
        repeat_in_submap("mirror_non_consuming", owner, listening, action, extra)
    end

    -- hl.define_submap, with the binds made inside it recorded under that submap.
    function self.submap(name, reset_or_fn, fn)
        local body = type(reset_or_fn) == "function" and reset_or_fn or fn
        local prev = submap
        local function wrapped()
            submap = name
            local ok, err = pcall(body)
            submap = prev
            if not ok then error(err, 0) end
        end
        if type(reset_or_fn) == "string" then hl.define_submap(name, reset_or_fn, wrapped) else hl.define_submap(name, wrapped) end
        submap = prev
    end

    -- The action a catalog entry runs: { global = name } | { dispatch = { fn, args } } | { app = role }.
    function self.dispatcher(a)
        if a.global then return hl.dsp.global(a.global) end
        if a.app then return api.lib.apps.command(a.app) end
        if type(a.dispatch) == "table" and type(a.dispatch.fn) == "string" then
            local f = hl.dsp
            for part in a.dispatch.fn:gmatch("[^.]+") do f = f and f[part] end
            if f == nil then return nil, "unknown dispatcher " .. a.dispatch.fn end
            if a.dispatch.args == nil then return f() end
            return f(a.dispatch.args)
        end
        return nil, "no global, dispatch or app"
    end

    -- Binds every action of `cat` ({ source, actions }) on its combos: overrides[source][id] when
    -- set (a list of combos, or false for none), else the action's defaults. Returns the actions
    -- of a kind it doesn't bind (e.g. modifierTap), for their owner to handle.
    function self.catalog(cat, overrides)
        local skipped = {}
        -- Built once here: a Hyprland without hl.dsp.event keeps every bind, without the event.
        local layout_event
        if type(hl.dsp.event) == "function" then layout_event = hl.dsp.event(M.LAYOUT_EVENT) end
        if not layout_event then api.report("binds", "hl.dsp.event missing: layout binds send no " .. M.LAYOUT_EVENT) end
        if type(cat) ~= "table" or type(cat.source) ~= "string" or type(cat.actions) ~= "table" then
            api.report("binds", "catalog: expected { source = ..., actions = { ... } }")
            return skipped
        end
        local mine = type(overrides) == "table" and type(overrides[cat.source]) == "table" and overrides[cat.source] or {}
        for i, a in ipairs(cat.actions) do
            local owner = cat.source .. "/" .. tostring(type(a) == "table" and a.id or i)
            if type(a) ~= "table" or type(a.id) ~= "string" then
                api.report("binds", owner .. ": an action needs an id")
            elseif a.kind ~= nil then
                skipped[#skipped + 1] = a
            else
                listed[owner] = a
                local combos = mine[a.id]
                if combos ~= nil and combos ~= false and type(combos) ~= "table" then
                    api.report("binds", owner .. ": override must be a list of combos or false; defaults kept")
                    combos = nil
                end
                if combos == nil then combos = a.defaults end
                if type(combos) ~= "table" then combos = {} end
                local opts = { description = a.description }
                for _, flag in ipairs(type(a.flags) == "table" and a.flags or {}) do opts[flag] = true end
                for _, combo in ipairs(combos) do
                    local ok, action, err = pcall(self.dispatcher, a)
                    if not ok or action == nil then
                        fail(owner, combo, tostring(ok and err or action))
                    else
                        if layout_event and M.changes_layout(a.dispatch, combo) then
                            local d = action
                            action = function()
                                hl.dispatch(d)
                                hl.dispatch(layout_event)
                            end
                        end
                        -- The plain arrows (focus) snap the window on a floating workspace and move the
                        -- focus by layout message on a scrolling one (lib/modes.lua); without a floating
                        -- or scrolling workspace the bind stays the plain dispatcher.
                        local modes = api.lib.modes
                        if modes and type(a.dispatch) == "table" and a.dispatch.fn == "focus" and modes.wants_focus(a.dispatch.args) then
                            action = modes.focus_action(a.dispatch.args, action)
                        end
                        -- A few actions mean something else on a scrolling workspace: the wheel moves the
                        -- focus between columns, the width and window-move keys act on the column.
                        local scroll = modes and modes.scroll_action(a.id, select(2, M.normalize(combo)), action, layout_event)
                        if scroll then action = scroll end
                        self.bind(owner, combo, action, opts)
                    end
                end
            end
        end
        return skipped
    end

    -- What `owner`'s shortcut runs, for a gesture that triggers it: the action of its first own bind
    -- in the main submap, else, for an action of a catalog given to self.catalog whose keys are all
    -- turned off, its dispatcher; nil when this session has no such shortcut (a package's action
    -- bound outside self.catalog is known only by its binds).
    function self.action(owner)
        local mine = own(owner)
        if mine[1] then return mine[1].action end
        local a = listed[owner]
        if a then
            local ok, action = pcall(self.dispatcher, a)
            if ok then return action end
        end
        return nil
    end

    function self.conflicts() return table.move(conflicts, 1, #conflicts, 1, {}) end
    function self.failures() return table.move(failures, 1, #failures, 1, {}) end
    function self.count() return bound end

    function self.report_lines()
        local lines = { ("binds: %d bound, %d conflict(s), %d failure(s)"):format(bound, #conflicts, #failures) }
        for _, c in ipairs(conflicts) do lines[#lines + 1] = "  conflict " .. c end
        for _, f in ipairs(failures) do lines[#lines + 1] = "  failed " .. f end
        return lines
    end

    return self
end

return M
