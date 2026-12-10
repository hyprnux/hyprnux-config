-- hl.unbind(text) removes every bind whose combo text is `text`, or the same once spaces are
-- removed and case is ignored, in every submap: the modifier order counts. The base therefore
-- binds each combo with the text it is written with. Only tostring() is used on the handles:
-- calling a method on an unbound handle crashes Hyprland.
local function check(what, ok, detail)
    io.stderr:write(("PROBE unbind %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end
local function expired(h) return tostring(h) == "HL.Keybind(expired)" end

local a = hl.bind("SUPER + CTRL + SHIFT + Right", hl.dsp.window.move({ workspace = "r+1" }), { description = "Window: probe a" })
local b = hl.bind("CTRL + SUPER + SHIFT + Left", hl.dsp.window.move({ workspace = "r-1" }), { description = "Window: probe b" })
local c
hl.define_submap("probe", function() c = hl.bind("SUPER + F9", hl.dsp.submap("reset")) end)
check("a new bind is live", not expired(a) and not expired(b) and not expired(c))

hl.unbind("CTRL + SUPER + SHIFT + Right")
hl.unbind("ctrl+super+shift+left")
hl.unbind("SUPER + F9")
check("another modifier order does not match", not expired(a), tostring(a))
check("spaces and case do not count", expired(b), tostring(b))
check("an unbind outside a submap reaches a bind inside it", expired(c), tostring(c))
