global <const> *
-- Hyprnux autostart: commands hl.exec_cmd()'d once when Hyprland starts, never on a reload, and the
-- session stop when it exits. The session's services are systemd user units started by
-- hyprnux-session.target (/usr/lib/systemd/user), not commands here; the secret store is started
-- on demand by gnome-keyring's own socket and D-Bus activation.

local env = hyprnux.lib.env

-- The cursor: desktop sync's choice (hyprnux/desktop.lua `cursor`, checked by lib/consumers; a bad
-- field falls back), else Hyprnux 24 (its own folder is the black cursor; desktop sync's block carries
-- the variant of the mode). Set in the environment from the load on, so the session start
-- exports it to the apps systemd and D-Bus start; the shell's desktop sync applies later changes.
local cursor = require(hyprnux.base .. "/lib/consumers").desktop_cursor((hyprnux.data("hyprnux/desktop") or {}).cursor)
hl.env("XCURSOR_THEME", cursor.theme or "Hyprnux")
hl.env("XCURSOR_SIZE", tostring(cursor.size or 24))

local function shell_quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

-- An app, not a service: it starts once the shell is up (hyprnux.autostart), so its window menu
-- reaches the bar.
hyprnux.autostart({ "easyeffects", "--hide-window", "--service-mode" })

hl.on("hyprland.start", function()
    -- Hyprland's own cursor, from the environment as the last layer left it (custom.lua may set it).
    hl.exec_cmd(("hyprctl setcursor %s %s"):format(shell_quote(os.getenv("XCURSOR_THEME") or ""),
        shell_quote(os.getenv("XCURSOR_SIZE") or "")))

    -- The session environment to systemd and D-Bus (names read now, after every layer loaded), then
    -- this target's own failed units cleared without gating the restart (";"), then the target
    -- restarted: see CONTRIBUTING.md, Session.
    hl.exec_cmd("dbus-update-activation-environment --systemd " .. table.concat(env.exported_names(), " ")
        .. " && { systemctl --user reset-failed hyprnux-session.target 'hyprnux-*.service' hypridle.service cliphist.service; "
        .. "systemctl --user restart hyprnux-session.target; }")
end)

-- An exit through hl.dsp.exit only (neither a crash nor a SIGTERM fires it): the target's units stop
-- with the session.
hl.on("hyprland.shutdown", function()
    hl.exec_cmd("systemctl --user --no-block stop hyprnux-session.target")
end)
