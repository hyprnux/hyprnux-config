global <const> *
-- Hyprnux default rules: one-off window rules, the tag classes (classes.lua), layer rules. What
-- each class gets is in policies.lua, loaded later by hyprland.lua. Every rule is named, so any of
-- them can be switched off with hyprnux.lib.rules.disable(name) or from Settings.
local rules = hyprnux.lib.rules
require(hyprnux.base .. "/defaults/rules/modes")   -- first: the later rules beat the desktop modes
require(hyprnux.base .. "/defaults/rules/oneoffs")
for _, entry in ipairs(require(hyprnux.base .. "/defaults/rules/classes")) do rules.classify(entry.class, entry) end
require(hyprnux.base .. "/defaults/rules/layers")
