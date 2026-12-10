-- hl.gesture accepts a table action { start, update, finish } (the welcome tour's swipe), though
-- the installed stub types `action` as string|function; and action = "unset" removes a gesture
-- on the same fingers and direction, whichever kind of action is there. The tour relies on both:
-- it unsets the workspace swipe, adds its own table-action swipe, and swaps them back. A bad
-- spec raises here, and a config error is listed, which the runner reports as unexpected.
local function check(what, ok, detail)
    io.stderr:write(("PROBE gesture %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end
local function f() end

local function gesture(spec)
    local ok, err = pcall(hl.gesture, spec)
    return ok, err
end
local function spec(action) return { fingers = 4, direction = "horizontal", action = action } end

-- The tour's sequence. A gesture added over one on the same fingers and direction is listed as
-- "overshadowed", so a later add that loads clean also proves the unset before it removed the one there.
local ok, err = gesture(spec("workspace"))
check("the string action loads", ok, err)
ok, err = gesture(spec("unset"))
check("unset removes the string action", ok, err)
ok, err = gesture(spec({ start = f, update = f, finish = f }))
check("a table action { start, update, finish } loads, with no gesture left over it", ok, err)
ok, err = gesture(spec("unset"))
check("unset removes the table action", ok, err)
ok, err = gesture(spec("workspace"))
check("the string action loads again, with no gesture left over it", ok, err)
