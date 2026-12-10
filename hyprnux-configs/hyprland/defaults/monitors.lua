global <const> *
-- Hyprnux default monitor rule, for any output: its preferred mode, and a scale Hyprland picks
-- from its size and resolution, so a 4K screen is not tiny. Settings › Displays and custom.lua
-- refine it per output.

hl.monitor({
    output = "",
    mode = "preferred",
    position = "auto",
    scale = "auto",
})

-- An output with no physical size (virtual, headless, some adapters and projectors) makes "auto"
-- pick 2: it gets scale 1 instead, unless a later layer decides. Hyprland tries rules newest
-- first, and hl.monitor on a name already ruled merges into that rule and moves it last. So an
-- output already there (a config reload) gets scale 1 now, before the later layers, whose rules
-- then win. An output that arrives later (and every output at first start) gets it from
-- monitor.added, after every rule, so only when no later rule names it with a scale or by
-- description (a desc: rule is a separate rule, which a later rule by name would beat).
local function sizeless(m) return m.physical_width == 0 and m.physical_height == 0 end

for _, m in ipairs(hl.get_monitors() or {}) do
    if sizeless(m) then hl.monitor({ output = m.name, scale = 1 }) end
end
local own = #hyprnux.monitor_rules()

local function decided_later(m)
    local rules = hyprnux.monitor_rules()
    for i = own + 1, #rules do
        local sel = rules[i].output
        if hyprnux.monitor_matches(sel, m) and (sel:sub(1, 5) == "desc:" or rules[i].scale ~= nil) then
            return true
        end
    end
    return false
end

hl.on("monitor.added", function(m)
    if sizeless(m) and not decided_later(m) then hl.monitor({ output = m.name, scale = 1 }) end
end)
