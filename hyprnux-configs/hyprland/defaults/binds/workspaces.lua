global <const> *
-- Workspace digit binds (the catalog's families, bound here): SUPER + 1..0 goes to workspace 1-10
-- of the current group, SUPER + ALT + 1..0 sends the active window there without following it,
-- and the keypad digits do the same. The digit row binds by key code (code:10..19), so it works in
-- layouts where the digits need Shift (AZERTY). The combos are the catalog's families
-- (shortcuts.d/hyprnux-configs.json); a group is workspace_group_size workspaces wide
-- (defaults/prefs.lua). Each member has its own owner, binds.slot_owner(family, n)
-- ("hyprnux-configs/<family>/<n>"), so its combos can be found again (binds.combos, the welcome
-- tour's submap).

local binds = hyprnux.lib.binds
local catalog = require(hyprnux.base .. "/defaults/binds/catalog")
local size = require(hyprnux.base .. "/defaults/prefs").workspace_group_size or 10

-- Workspace `n` of the group the active workspace is in.
local function in_group(n)
    local ws = hl.get_active_workspace()
    local current = ws and ws.id or 1
    return math.floor((current - 1) / size) * size + n
end

local function go(n)
    return function() hl.dispatch(hl.dsp.focus({ workspace = in_group(n) })) end
end

local function send(n)
    return function() hl.dispatch(hl.dsp.window.move({ workspace = in_group(n), follow = false })) end
end

local ACTION = { workspaceFocus = go, workspaceFocusKeypad = go, workspaceSend = send, workspaceSendKeypad = send }

for _, family in ipairs(catalog.families or {}) do
    local owner = catalog.source .. "/" .. tostring(family.id)
    local make = ACTION[family.id]
    if not make then
        hyprnux.report("binds", owner .. ": no workspace action for this family")
    else
        for _, m in ipairs(family.members) do
            binds.bind(binds.slot_owner(owner, m.n), m.combo, make(m.n), { description = (family.description:gsub("{n}", tostring(m.n))) })
        end
    end
end
