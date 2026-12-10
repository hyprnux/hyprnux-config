-- The base's dev hook (package.preload[<dir>/<file>.lua] set before require("<dir>/*.lua")): the
-- wildcard require calls the plain require with each globbed file's full path, `.lua` included,
-- sorted, each in its own pcall; so a preload loader under that key answers INSTEAD of the file,
-- at the file's position. A loader that raises is listed, gives {} at that index, and the next
-- file still loads.
local function check(what, ok, detail)
    io.stderr:write(("PROBE preload %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end
local here = debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$")

-- a loader that answers: files 10-a, 20-b, 30-c each append their name to ORDER
ORDER, B_RAN = "", false
package.preload[here .. "/d/20-b.lua"] = function() ORDER = ORDER .. "preload,"; return "from preload" end
local list = require(here .. "/d/*.lua")
package.preload[here .. "/d/20-b.lua"] = nil
check("the loader runs instead of the file", not B_RAN and ORDER:find("preload", 1, true) ~= nil, ORDER)
check("the loader runs at the file's position", ORDER == "a,preload,c,", ORDER)
check("one result per file, the loader's value at its index", type(list) == "table" and #list == 3
    and list[1] == "a" and list[2] == "from preload" and list[3] == "c", #list)

-- a loader that raises: listed, {} at its index, the next file still runs
ORDER, B_RAN = "", false
package.preload[here .. "/raise/20-b.lua"] = function() error("preload loader raised", 0) end
local broken = require(here .. "/raise/*.lua")
package.preload[here .. "/raise/20-b.lua"] = nil
check("a raising loader gives an empty table at its index", type(broken) == "table" and #broken == 3
    and type(broken[2]) == "table" and next(broken[2]) == nil, type(broken[2]))
check("the raising loader replaces the file too", not B_RAN, ORDER)
check("the file after a raising loader still runs", ORDER == "a,c," and broken[3] == "c", ORDER)
