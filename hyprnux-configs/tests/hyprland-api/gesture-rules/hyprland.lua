-- hl.gesture's rules that lib/gestures and hyprsim rely on, each a config error, never a Lua error:
-- added from the most precise direction to the most general, nothing is refused; a general one
-- shadows a later precise one on the same fingers and modifiers (an axis its directions, any
-- direction every swipe, pinch both pinch directions), and an exact duplicate is refused whatever
-- its scale; "unset" compares the modifiers as a mask (not their text), the scale and
-- disable_inhibit; a callback table needs start, update or finish ("end" is not read); hl.gesture
-- gives Lua nothing back, added or refused. The errors listed in `expect` must each appear as many
-- times as they are listed, and nothing else.
local function check(what, ok, detail)
    io.stderr:write(("PROBE gesture-rules %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end
local function f() end
local function gesture(spec) return pcall(hl.gesture, spec) end
local function all(...)
    for _, spec in ipairs({ ... }) do
        local ok, err = gesture(spec)
        if not ok then return false, err end
    end
    return true
end

check("precise to general on 3 fingers", all(
    { fingers = 3, direction = "left", action = "move" },
    { fingers = 3, direction = "horizontal", action = "workspace" },
    { fingers = 3, direction = "up", action = "close" },
    { fingers = 3, direction = "swipe", action = "resize" },
    { fingers = 3, direction = "pinchin", action = "float" },
    { fingers = 3, direction = "pinch", action = "fullscreen" }))
-- error: Previous HORIZONTAL shadows new RIGHT
check("general before precise on 4 fingers", all(
    { fingers = 4, direction = "horizontal", action = "workspace" },
    { fingers = 4, direction = "right", action = "move" }))
-- Other modifiers are another gesture; unset with the same modifiers in another order removes it,
-- so adding it again loads clean.
check("modifiers compared as a mask", all(
    { fingers = 4, direction = "right", action = "close", mods = "SUPER ALT" },
    { fingers = 4, direction = "right", action = "unset", mods = "ALT SUPER" },
    { fingers = 4, direction = "right", action = "close", mods = "SUPER ALT" }))
-- error: Can't remove a non-existent gesture (the scale differs)
check("unset compares the scale", all(
    { fingers = 5, direction = "down", action = "close", scale = 1.5 },
    { fingers = 5, direction = "down", action = "unset" },
    { fingers = 5, direction = "down", action = "unset", scale = 1.5 },
    { fingers = 5, direction = "down", action = { start = f, update = f, finish = f } }))
-- error: action callback table must define at least one of start, update, end, or finish
check("a callback table with only end", all({ fingers = 5, direction = "up", action = { ["end"] = f } }))

-- error: Previous SWIPE shadows new LEFT
-- error: Previous SWIPE shadows new VERTICAL
check("any direction before a direction or an axis", all(
    { fingers = 3, direction = "swipe", action = "move", mods = "CTRL" },
    { fingers = 3, direction = "left", action = "close", mods = "CTRL" },
    { fingers = 3, direction = "vertical", action = "resize", mods = "CTRL" }))
-- error: Previous PINCH shadows new PINCH_IN
-- error: Previous PINCH shadows new PINCH_OUT
check("both pinch directions before one", all(
    { fingers = 3, direction = "pinch", action = "fullscreen", mods = "SHIFT" },
    { fingers = 3, direction = "pinchin", action = "float", mods = "SHIFT" },
    { fingers = 3, direction = "pinchout", action = "float", mods = "SHIFT" }))
-- error: Previous LEFT shadows new LEFT (an exact duplicate, though its scale and action differ)
local function returned(spec)
    local r = table.pack(pcall(hl.gesture, spec))
    return r[1] and r.n - 1 or -1
end
local added = returned({ fingers = 4, direction = "left", action = "close", mods = "SHIFT" })
local refused = returned({ fingers = 4, direction = "left", action = "move", mods = "SHIFT", scale = 2 })
check("hl.gesture returns nothing, added or refused", added == 0 and refused == 0, ("%d and %d values"):format(added, refused))
-- error: Can't remove a non-existent gesture (disable_inhibit differs)
check("unset compares disable_inhibit", all(
    { fingers = 4, direction = "up", action = "close", mods = "SHIFT", disable_inhibit = true },
    { fingers = 4, direction = "up", action = "unset", mods = "SHIFT" },
    { fingers = 4, direction = "up", action = "unset", mods = "SHIFT", disable_inhibit = true },
    { fingers = 4, direction = "up", action = "close", mods = "SHIFT" }))
