-- F5: a load starts from a fresh Lua state: only Lua's standard globals, hl and __require, and
-- options at Hyprland's defaults. The process environment is not part of that state: hl.env is
-- seen by os.getenv at once (and survives reloads, F11), which is why lib/env.prepend_path is
-- idempotent. A --verify-config run is one load: that a reload rebuilds the state is pinned by
-- hyprsim (ConfigManager.cpp reinitLuaState), not observable here.
local function check(what, ok, detail)
    io.stderr:write(("PROBE f5 %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end
local STANDARD = {}
for name in ([[_G _VERSION assert collectgarbage coroutine debug dofile error getmetatable io ipairs load loadfile
    math next os package pairs pcall print rawequal rawget rawlen rawset require select setmetatable string table
    tonumber tostring type utf8 warn xpcall hl __require]]):gmatch("%S+") do STANDARD[name] = true end
local extra = {}
for k in pairs(_G) do if not STANDARD[k] then extra[#extra + 1] = tostring(k) end end
table.sort(extra)
check("no global but the standard ones, hl and __require", #extra == 0, table.concat(extra, " "))
check("no hyprnux global before the base runs", rawget(_G, "hyprnux") == nil)
check("the Lua version is 5.5", _VERSION == "Lua 5.5", _VERSION)
check("options start at Hyprland's defaults", hl.get_config("decoration.rounding") == 0, hl.get_config("decoration.rounding"))
hl.config({ decoration = { rounding = 7 } })
check("an option set in this load reads back", hl.get_config("decoration.rounding") == 7, hl.get_config("decoration.rounding"))
hl.env("HYPRNUX_PROBE_F5", "seen")
check("hl.env changes the process environment at once", os.getenv("HYPRNUX_PROBE_F5") == "seen")
