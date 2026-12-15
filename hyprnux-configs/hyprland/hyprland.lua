global <const> *
global hyprnux
-- Hyprnux base Hyprland config, installed to /usr/share/hyprnux/hyprland/.
-- Loaded from ~/.config/hypr/hyprland.lua (or /etc/xdg/hypr/hyprland.lua) with the one line:
--   require("/usr/share/hyprnux/hyprland/hyprland")
-- This table IS the load order, in 5 layers; each layer beats the ones before it.
-- Options: the last write wins. Binds and rules add up.
--   pkg  = a module of this package          dir  = every *.lua in a directory, sorted
--   data = ~/.config/hypr/<p>.lua, a table a Hyprnux app generates (optional)
--   gen  = ~/.config/hypr/<p>.lua, code a Hyprnux app generates (optional)
--   cfg  = ~/.config/hypr/<p>.lua, your own file (optional)
-- Inside one phase the kinds run in the order pkg, dir, data, gen, cfg.

if hyprnux ~= nil then return end   -- already loaded by another path

local BASE = debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$")
hyprnux = require(BASE .. "/lib/core").new(BASE)

hyprnux.run({
    -- 1. Hyprnux defaults. Binds are built here and read hyprnux/settings.lua (apps) and
    --    hyprnux/shortcut-overrides.lua (combos) themselves: a bind is made once, so its
    --    final combo and command must be known when it is made.
    { "defaults", pkg = { "defaults/env", "defaults/monitors", "defaults/input", "defaults/general",
                          "defaults/decoration", "defaults/colors", "defaults/animations",
                          "defaults/layout", "defaults/misc", "defaults/ecosystem", "defaults/gestures",
                          "defaults/rules", "defaults/apps", "defaults/binds", "defaults/session",
                          "defaults/announce" } },
    -- 2. Packages: the shell, plugins, third parties.
    { "packages", dir = "/usr/share/hyprnux/hyprland.d" },
    -- 3. This machine: droplets, admin policy.
    { "machine",  dir = "/etc/hyprnux/hyprland.d" },
    -- 4. Settings: the files Hyprnux apps generate under ~/.config/hypr/hyprnux/, the Displays
    --    page's display.lua among them. hl.monitor merges per output: display.lua fills in
    --    fields on top of an output defaults/monitors.lua already touched, and a later layer's
    --    own hl.monitor call for the same output still wins on the fields it sets.
    --    hyprnux/desktop and hyprnux/glass join `data` once the shell stops loading them itself;
    --    hyprnux/desktop must then come BEFORE hyprnux/colors, so that colors.lua keeps winning.
    --    hyprnux/mouse-buttons (the Mouse page's extra buttons and the horizontal scroll of its
    --    wheel) is code like keybinds: bare mouse keys bound to catalog shortcuts, after the
    --    shortcuts' own binds.
    { "settings", data = { "hyprnux/colors", "hyprnux/settings", "hyprnux/locale", "hyprnux/input", "hyprnux/special-workspaces", "hyprnux/window-modes" },
                  gen = { "hyprnux/display", "hyprnux/keybinds", "hyprnux/mouse-buttons" } },
    -- End of layer 4: what each window class gets, after every tagger above; then the welcome
    --    tour's submap, which repeats the combos every layer above left bound.
    { "policies", pkg = { "defaults/rules/policies", "defaults/binds/tour" } },
    -- 5. You: ~/.config/hypr/custom.lua, loaded last.
    { "you",      cfg = "custom" },
})
