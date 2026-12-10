-- F8: named window and layer rules are upserts: a later call with the same name returns the same
-- rule and sets `enabled` (default true), so { name = X, enabled = false } turns a rule off
-- without its handle. Workspace rules have no name.
local function check(what, ok, detail)
    io.stderr:write(("PROBE f8 %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end
local r1 = hl.window_rule({ name = "probe:upsert", match = { class = "^(probe)$" }, float = true })
check("a named window rule starts enabled", r1 ~= nil and r1:is_enabled() == true)
local r2 = hl.window_rule({ name = "probe:upsert", enabled = false })
check("the same name returns the same rule", r2 == r1)
check("enabled = false turns it off", r1:is_enabled() == false)
hl.window_rule({ name = "probe:upsert", match = { title = "^(probe)$" }, center = true })
check("a later call without enabled turns it back on", r1:is_enabled() == true)

local l1 = hl.layer_rule({ name = "probe:layer", match = { namespace = "^(probe)$" }, no_anim = true })
hl.layer_rule({ name = "probe:layer", enabled = false })
check("layer rules upsert the same way", l1:is_enabled() == false)

local other = hl.window_rule({ name = "probe:other", match = { class = "^(other)$" }, float = true })
check("another name is another rule", other ~= r1 and other:is_enabled() == true)
hl.workspace_rule({ workspace = "99", name = "probe:ws", gaps_in = 1 })
check("loading continues after a named workspace rule", true)
