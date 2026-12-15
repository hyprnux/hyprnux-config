-- The bare keys hyprnux/mouse-buttons.lua binds (Settings' Mouse page, "Mouse buttons"): the
-- buttons by their evdev code, mouse:275 to mouse:279, and the horizontal scroll of the wheel,
-- mouse_left and mouse_right, with no modifier. hl.bind must take each one and hand back a live
-- bind. This proves the key text is accepted; that the compositor then sends these events to the
-- bind is for a session with a mouse. Only tostring() is used on the handles: calling a method on
-- an unbound handle crashes Hyprland.
local function check(what, ok, detail)
    io.stderr:write(("PROBE mouse-buttons %s: %s%s\n"):format(what, ok and "PASS" or "FAIL", detail and ("  (" .. tostring(detail) .. ")") or ""))
end

for _, key in ipairs({ "mouse:275", "mouse:276", "mouse:277", "mouse:278", "mouse:279", "mouse_left", "mouse_right" }) do
    local ok, handle = pcall(hl.bind, key, hl.dsp.window.close(), { description = "Mouse buttons: probe " .. key })
    local live = ok and handle ~= nil and tostring(handle) ~= "HL.Keybind(expired)"
    check(key .. " binds without a modifier", live, ok and tostring(handle) or handle)
end
