-- Synthetic fixture: some Hyprnux defaults replaced, personal binds, and a submap.
hl.unbind("SUPER + W")
hl.bind("SUPER + W", hl.dsp.exec_cmd(browserWork), { description = "App: Browser (work)" })
hl.bind("SUPER + SHIFT + W", hl.dsp.exec_cmd(browserPerso), { description = "App: Browser (personal)" })
hl.unbind("SUPER + Return")
hl.bind("SUPER + SHIFT + T", hl.dsp.exec_cmd("foot tmux new-session -A -s main"), { description = "App: Terminal (tmux)" })
hl.bind("SUPER + F2", hl.dsp.workspace.toggle_special("right"), { description = "Workspace: Toggle right" })
hl.bind("SUPER + F3", hl.dsp.workspace.toggle_special("notes"), { description = "Workspace: Toggle notes" })
hl.bind("ALT + Tab", hl.dsp.window.cycle_next())

-- A Hyprnux default replaced by its text as the base writes it (modifier order included).
hl.unbind("CTRL + SUPER + SHIFT + Right")
hl.bind("CTRL + SUPER + SHIFT + Right", hl.dsp.exec_cmd("hyprctl dispatch movecurrentworkspacetomonitor +1"),
    { description = "Workspace: Move to next monitor" })

hl.bind("CTRL + Control_R", function()
    hl.dispatch(hl.dsp.workspace.toggle_special("vm"))
    hl.dispatch(hl.dsp.submap("vm"))
end)
hl.define_submap("vm", function()
    hl.bind("CTRL + ALT + Escape", hl.dsp.submap("reset"))
end)
