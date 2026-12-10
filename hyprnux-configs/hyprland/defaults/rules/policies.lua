global <const> *
-- What each Hyprnux window class gets. Loaded at the end of the Settings layer, once every layer
-- has added its members; each member's rule keeps the place where the member joined the class.
-- Then the rules named in Settings (rules_off) are switched off, and names no layer created are
-- reported.
local rules = hyprnux.lib.rules
rules.policies({
    { class = "file-dialog", float = true, center = true },
    { class = "utility", float = true },   -- no member by default: Settings adds small tools that float at their own size
    { class = "utility-md", float = true, size = { "(monitor_w*0.45)", "(monitor_h*0.45)" }, center = true },
    { class = "progress-dialog", move = { 40, 80 } },
    { class = "tiled", tile = true },   -- no member by default: Settings adds apps that must tile
    { class = "pip", float = true, keep_aspect_ratio = true, pin = true,
      size = { "(monitor_w*0.25)", "(monitor_h*0.25)" }, move = { "(monitor_w*0.73)", "(monitor_h*0.72)" } },
    { class = "sharing-indicator", float = true, pin = true,
      move = { "(monitor_w*.5-window_w*.5)", "(monitor_h-window_h-12)" } },
})
local off = (hyprnux.data("hyprnux/settings") or {}).rules_off
for _, name in ipairs(type(off) == "table" and off or {}) do
    if type(name) == "string" then rules.disable(name) end
end
rules.settle()
