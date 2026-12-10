global <const> *
-- Rescue bind for hidden windows (Lua-only, in no catalog): SUPER + SHIFT + H moves every window of
-- the special workspace the shell's dock hides windows in to the active workspace of the focused
-- screen. It runs inside Hyprland, with nothing from the shell, so it works with the shell dead,
-- which is when windows stay hidden. It never opens that workspace, and does nothing when it holds
-- no window. Where each window came from is in the shell's state file, which Lua must not read: the
-- exact way back stays the dock's job (its app menu's "Show hidden windows"). SUPER + H is kept for
-- voice dictation: this file never binds it.

local binds = hyprnux.lib.binds
local NAME = require(hyprnux.base .. "/lib/consumers").HIDDEN_WORKSPACE
local HIDDEN = "special:" .. NAME

-- Whether a workspace is the reserved one (Hyprland names a special workspace "special:<name>").
local function is_hidden(ws)
    return ws ~= nil and (ws.name == HIDDEN or (ws.special == true and ws.name == NAME))
end

-- How a move names a workspace: its number, or "name:<name>" for a named one; nil for none or a special one.
local function target_of(ws)
    if ws == nil or ws.special == true or type(ws.id) ~= "number" then return nil end
    local name = ws.name
    if ws.id > 0 and (name == nil or name == "" or name == tostring(ws.id)) then return ws.id end
    if type(name) == "string" and name ~= "" then return "name:" .. name end
    return nil
end

local function selector_of(window)
    local address = window.address
    if type(address) ~= "string" or address == "" then return nil end
    return "address:" .. (address:find("^0x") and address or "0x" .. address)
end

local function show_hidden()
    local found = {}
    for _, window in ipairs(hl.get_windows()) do
        if is_hidden(window.workspace) then
            local selector = selector_of(window)
            if selector then found[#found + 1] = selector end
        end
    end
    if #found == 0 then return end
    local target = target_of(hl.get_active_workspace())
    if target == nil then return end
    for _, selector in ipairs(found) do
        hl.dispatch(hl.dsp.window.move({ workspace = target, follow = false, window = selector }))
    end
end

binds.bind("hyprnux-configs/showHiddenWindows", "SUPER + SHIFT + H", show_hidden,
    { description = "Window: Show every hidden window" })
