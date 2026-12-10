-- F9: the rule shapes the base's tag classes rely on are accepted, registered in order and
-- switchable by name: a tagger (tag = "+<tag>"), a member rule registered with its match only and
-- filled in later by a named upsert with static and dynamic effects (the same rule, so it keeps
-- its place), and a toggle tag. What happens when a window maps (registration order, the static
-- re-check after a tag change, the dynamic re-evaluation) needs a running compositor: it is
-- pinned by hyprsim, modelled on WindowRuleApplicator.cpp (readStaticRules, recheckStaticRules,
-- propertiesChanged).
local function check(what, ok, detail)
    io.stderr:write(("PROBE f9 %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end
local tagger = hl.window_rule({ name = "probe:class:x:1", match = { class = "^(probe-x)$" }, tag = "+probe-x" })
local member = hl.window_rule({ name = "probe:policy:x:1", match = { class = "^(probe-x)$" } })
local later = hl.window_rule({ name = "probe:later", match = { class = "^(probe-x)$" }, opacity = 0.5 })
local filled = hl.window_rule({ name = "probe:policy:x:1", float = true, center = true, no_blur = true, keep_aspect_ratio = true,
    size = { "(monitor_w*0.45)", "(monitor_h*0.45)" } })
local toggle = hl.window_rule({ name = "probe:toggle", match = { title = "^(probe)$" }, tag = "probe-y" })
check("a tagger is accepted", tagger ~= nil and tagger:is_enabled())
check("a member rule with a match and no effect is accepted", member ~= nil and member:is_enabled())
check("the upsert filling it is the same rule", filled == member and filled ~= later and filled:is_enabled())
check("a toggle tag is accepted", toggle ~= nil and toggle:is_enabled())
hl.window_rule({ name = "probe:policy:x:1", enabled = false })
check("a member rule turns off by name, its tagger stays", not member:is_enabled() and tagger:is_enabled())
