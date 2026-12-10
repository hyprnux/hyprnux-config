-- F3: require("<dir>/*.lua") loads the matching regular files sorted, each in its own pcall (a
-- failing file is listed with its path, the others still load), and caches the result; no match
-- raises "module ... not found: wildcard found no ...".
local function check(what, ok, detail)
    io.stderr:write(("PROBE f3 %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end
local here = debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$")

ORDER = ""
local list = require(here .. "/drop/*.lua")
check("files run sorted, a failing one doesn't stop the next", ORDER == "abc", ORDER)
check("one result per regular file (no directory, no dotfile)", type(list) == "table" and #list == 3, #list)
check("a failing file's result is an empty table", type(list[2]) == "table" and next(list[2]) == nil)
check("a file's return value is kept", list[3] == "c")
check("a file that returns nothing gives true (so {} means it failed)", list[1] == true, tostring(list[1]))
check("the result is cached", require(here .. "/drop/*.lua") == list and ORDER == "abc", ORDER)

local ok, err = pcall(require, here .. "/nolua/*.lua")
check("no match raises", not ok and tostring(err):find("wildcard found no", 1, true) ~= nil, tostring(err):match("[^:]*$"))
local ok2, err2 = pcall(require, here .. "/absent/*.lua")
check("a missing directory raises", not ok2 and tostring(err2):find("wildcard found no", 1, true) ~= nil)
