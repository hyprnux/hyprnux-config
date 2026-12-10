global <const> *
-- Hyprnux default environment variables. custom.lua can set any of them again with hl.env().

-- Wayland: Electron/Chromium-Embedded apps pick the right backend on their own.
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")

-- Flatpak application discovery, prepended once per load so a reload never grows the list.
hyprnux.lib.env.prepend_path("XDG_DATA_DIRS", {
    (os.getenv("HOME") or "") .. "/.local/share/flatpak/exports/share",
    "/var/lib/flatpak/exports/share",
    "/usr/local/share",
    "/usr/share",
})

-- Qt/Wayland: XCB fallback for Qt apps without a working Wayland platform plugin.
hl.env("QT_QPA_PLATFORM", "wayland;xcb")

-- Qt theme, without KDE: the gtk3 platform theme (qt6-base's libqgtk3) reads the fonts, icons, cursor and
-- theme desktop-sync writes to settings.ini/gsettings, and the hyprnux Qt style paints the widgets.
-- No XDG_MENU_PREFIX: nothing that ships reads an applications.menu. Rollback while plasma-integration
-- is installed: "gtk3" -> "kde" in the QT_QPA_PLATFORMTHEME line below (never an automatic fallback).
hl.env("QT_QPA_PLATFORMTHEME", "gtk3")
hl.env("QT_STYLE_OVERRIDE", "hyprnux")
