global <const> *
-- Desktop modes (lib/modes.lua): the layout options and the window rules of the general mode, of
-- the per-workspace modes and of the apps that always float, read from the data file
-- hyprnux/window-modes.lua and, for the general mode and the scrolling peek, from the theme level under it
-- (lib/modes.lua header). This runs before every other default rule on purpose: rules apply in
-- registration order and the last wins (F9), so a class policy (a file dialog floats), the `tiled`
-- class and the user's own rules beat a mode. Without either file it does nothing at all.
local modes = require(hyprnux.base .. "/lib/modes").new(hyprnux)
hyprnux.lib.modes = modes
modes.apply_config()
modes.install()
