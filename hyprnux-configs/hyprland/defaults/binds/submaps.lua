global <const> *
-- Submaps (Lua-only binds, in no catalog). virtual-machine: SUPER + ALT + F1 turns every other
-- Hyprland bind off, so a VM or remote desktop gets the keys; SUPER + ALT + F1 again turns them on.

local binds = hyprnux.lib.binds
local VM = "virtual-machine"

local function notify(title, body)
    hl.dispatch(hl.dsp.exec_cmd(("notify-send '%s' '%s' -a 'Hyprland'"):format(title, body)))
end

local function toggle_vm()
    local current = hl.get_current_submap()
    if current == VM then
        notify("Exited Virtual Machine submap", "Keybinds re-enabled")
        hl.dispatch(hl.dsp.submap("reset"))
    elseif current == "" then
        notify("Entered Virtual Machine submap", "Keybinds disabled. hit SUPER+ALT+F1 to escape")
        hl.dispatch(hl.dsp.submap(VM))
    end
end

binds.submap(VM, function()
    binds.bind("hyprnux-configs/virtualMachine", "SUPER + ALT + F1", toggle_vm,
        { submap_universal = true, description = "Utilities: Pass keys to a virtual machine" })
end)
