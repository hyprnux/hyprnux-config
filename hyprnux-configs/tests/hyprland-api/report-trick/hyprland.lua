-- The report trick (lib/core.lua): a module that raises our message, required through the safe
-- require, lists `require("hyprnux: <where>"): <message>` in Hyprland's error list without
-- stopping the load, and can be listed again once its cache entry is cleared.
local function check(what, ok, detail)
    io.stderr:write(("PROBE report %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end
local function report(where, msg)
    local id = "hyprnux: " .. where
    package.preload[id] = function() error(msg, 0) end
    local ok, r = pcall(require, id)
    package.preload[id], package.loaded[id] = nil, nil
    return ok, r
end
local ok, r = report("probe", "listed by the report trick")
check("the safe require does not raise", ok)
check("it returns an empty table", type(r) == "table" and next(r) == nil)
check("the cache entry is cleared", package.loaded["hyprnux: probe"] == nil and package.preload["hyprnux: probe"] == nil)
report("probe", "listed a second time")
check("loading continues", true)
