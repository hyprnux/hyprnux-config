-- Synthetic fixture: a daemon started once with Hyprland.
hl.on("hyprland.start", function()
    hl.exec_cmd(startDaemon)
end)
