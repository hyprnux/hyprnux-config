global <const> *
-- Hyprnux touchpad gestures and their options (lib/gestures): ~/.config/hypr/hyprnux/gestures.lua,
-- the file the Gestures settings write, else Hyprnux's defaults (lib/gestures DEFAULTS, or DEFAULTS_VERTICAL
-- when the desks are vertical: lib/modes M.vertical). Emitted
-- here, in layer 1, so a later layer's hl.gesture on the same fingers, direction and modifiers is
-- refused; a later layer's hl.config still wins on the options. hyprnux.gestures.apply() sends the
-- file again while Hyprland runs.

local gestures = require(hyprnux.base .. "/lib/gestures")
hyprnux.gestures = gestures.exports(hyprnux)
gestures.load(hyprnux)
