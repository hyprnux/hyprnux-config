global <const> *
-- Hyprnux layer rules, one per namespace, named hyprnux:layer:<namespace>. The shell's own
-- namespaces get theirs from the shell's drop-in in /usr/share/hyprnux/hyprland.d.
local rules = hyprnux.lib.rules

rules.layer({ name = "hyprnux:layer:all", match = { namespace = ".*" }, xray = true })

-- No open/close animation: region selection, indicators, on-screen keyboard, color picker.
rules.layer({ name = "hyprnux:layer:selection", match = { namespace = "selection" }, no_anim = true })
rules.layer({ name = "hyprnux:layer:indicator", match = { namespace = "indicator.*" }, no_anim = true })
rules.layer({ name = "hyprnux:layer:osk", match = { namespace = "osk" }, no_anim = true })
rules.layer({ name = "hyprnux:layer:hyprpicker", match = { namespace = "hyprpicker" }, no_anim = true })
rules.layer({ name = "hyprnux:layer:noanim", match = { namespace = "noanim" }, no_anim = true })
rules.layer({ name = "hyprnux:layer:gtk4-layer-shell", match = { namespace = "gtk4-layer-shell" }, no_anim = true })

-- Blurred panels from other layer-shell tools.
rules.layer({ name = "hyprnux:layer:gtk-layer-shell", match = { namespace = "gtk-layer-shell" }, blur = true, ignore_alpha = 0 })
rules.layer({ name = "hyprnux:layer:launcher", match = { namespace = "launcher" }, blur = true, ignore_alpha = 0.5 })
rules.layer({ name = "hyprnux:layer:notifications", match = { namespace = "notifications" }, blur = true, ignore_alpha = 0.69 })
