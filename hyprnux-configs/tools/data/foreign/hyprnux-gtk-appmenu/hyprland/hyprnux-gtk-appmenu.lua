global <const> *
-- Hyprnux GTK3 global menus: GTK3 apps of this session load the module. Installed as
-- /usr/share/hyprnux/hyprland.d/30-hyprnux-gtk-appmenu.lua, so only while the package is; the
-- session start exports it to systemd and D-Bus activation, nothing system-wide. Any modules
-- already listed stay, after it.
hyprnux.lib.env.prepend_path("GTK_MODULES", { "hyprnux-gtk-appmenu" })
