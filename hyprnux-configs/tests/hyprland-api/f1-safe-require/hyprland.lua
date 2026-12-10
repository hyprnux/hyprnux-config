-- F1: require is Hyprland's safe require. An error inside a module is listed and {} comes back
-- (cached); only "module not found" is raised; __require is Lua's raw require.
local function check(what, ok, detail)
    io.stderr:write(("PROBE f1 %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end

local broken = require("probe.broken")
check("a runtime error returns an empty table", type(broken) == "table" and next(broken) == nil, type(broken))
check("the empty table is cached", package.loaded["probe.broken"] == broken)

local syntax = require("probe.syntax")
check("a syntax error returns an empty table", type(syntax) == "table" and next(syntax) == nil)

local ok, err = pcall(require, "probe.missing")
check("module not found is raised", not ok and tostring(err):find("module 'probe.missing' not found", 1, true) ~= nil,
    tostring(err):match("^[^\n]*"))

check("__require exists", type(__require) == "function", type(__require))
local raw_ok, raw_err = pcall(__require, "probe.raw")
check("__require raises the module's error", not raw_ok and tostring(raw_err):find("raw require raises", 1, true) ~= nil,
    tostring(raw_err))

local good = require("probe.good")
check("a good module returns its value", type(good) == "table" and good.value == 42)
check("loading continues after the errors", true)
