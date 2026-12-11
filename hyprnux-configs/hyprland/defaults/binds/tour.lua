global <const> *
-- The welcome tour's practice submap, "hyprnux-tour". Only the shell enters it
-- (hl.dsp.submap("hyprnux-tour")); there, only the actions the tour teaches work, on the combos the
-- user really has: it runs at the end of layer 4, so the shell's drop-in and Settings' overrides
-- are already bound, and binds.mirror repeats them. The lock-screen keys, the lid and the lock
-- shortcut keep working; every other key does nothing; Escape always leaves (see below). While it
-- is active, a 4-finger horizontal swipe tells the shell which way the fingers went, whatever
-- 4-finger gestures the user set on that axis (see below). An action the user turned off, or whose
-- package is not installed, is not in it.
--
-- KEPT (the combo runs its own action): focus left/right/up/down, window drag, and the
-- power menu and the power key (the panic keys). REPLACED (the combo sends the shell a quickshell:tour* global, so
-- the real windows and workspaces stay as they are): the launcher (Super tap and SUPER + Space),
-- close, float, pin, maximize and fullscreen the window, and the clipboard history (a real window
-- may have focus during the tour: the real action would leave it floating, pinned or fullscreen
-- afterwards, so the shell plays the effect on a practice app only), go to and send to workspaces
-- 1 and 2 (digit row and keypad). Fake fullscreen and the mixer are not in it. The Super tap's
-- cancel keys are mirrored beside the tap as non-consuming binds telling the shell
-- (quickshell:tourLauncherInterrupt), so a chord started with Super is not taken for a tap. Kept
-- besides: the lid, the lock screen's keys and the lock shortcut.
--
-- Known limits:
--   * A shortcut added or removed with a raw hl.bind / hl.unbind (the "added in Settings" lines,
--     custom.lua) is not seen by binds' recorder: the tour mirrors only what binds.bind made.
--   * A Hyprland reload during the tour builds the gestures again and this file borrows the swipe
--     at load; the submap itself stays, and the shell resets it at its start.
--   * A 4-finger gesture without modifiers that a package or custom.lua added with hl.gesture is
--     not borrowed, and Hyprland tells Lua nothing when it refuses a gesture, so this file cannot
--     check that its swipe went in. Until the next reload (tests/unit/test_tour.lua, "limit"):
--     - any direction (`swipe`): Hyprland refuses the tour's swipe, and a horizontal swipe runs
--       that gesture. Leaving, the unset of the tour's swipe fails and Hyprland refuses the list's
--       4-finger left, right and horizontal gestures back (the `swipe` one now comes before them):
--       the workspace swipe is lost. An error banner each: 3 with Hyprnux's own list.
--     - horizontal (it went in only if the list has no 4-finger horizontal or any-direction
--       gesture): the tour's swipe is refused, and leaving, its unset takes that gesture off.
--     - left or right: the tour's swipe goes in, but that direction still runs the other gesture.

local binds = hyprnux.lib.binds
local TOUR = "hyprnux-tour"
local GESTURES = hyprnux.gestures
local FAMILY = require(hyprnux.base .. "/defaults/binds/catalog").source .. "/"

-- Practised as they are: the user's combo runs its own action.
local KEPT = {
    { "hyprnux-configs/focusLeft", "focus the window on the left" },
    { "hyprnux-configs/focusRight", "focus the window on the right" },
    { "hyprnux-configs/focusUp", "focus the window above" },
    { "hyprnux-configs/focusDown", "focus the window below" },
    { "hyprnux-configs/windowDrag", "move a window with the mouse" },
    { "hyprnux-configs/powerMenu", "open the power menu" },
    { "hyprnux-configs/powerKey", "open the power menu" },
}

-- Practised on the shell's own desktops: the user's combo sends the shell a global instead, so the
-- real workspaces and windows stay as they are. The digit row and the keypad both count. Closing
-- is the shell's too: the active window can be a real one, only a demo app is closed. Likewise
-- float, pin, maximize and fullscreen touch only a practice app, and the clipboard is the shell's.
local REPLACED = {
    { "hyprnux-shell/launcherTap", "quickshell:tourLauncher", "open the launcher" },
    { "hyprnux-shell/launcherToggle", "quickshell:tourLauncherChord", "open the launcher" },
    { "hyprnux-configs/windowClose", "quickshell:tourClose", "close the window" },
    { "hyprnux-configs/windowFloat", "quickshell:tourFloat", "float or tile the window" },
    { "hyprnux-configs/windowPin", "quickshell:tourPin", "pin the window" },
    { "hyprnux-configs/windowMaximize", "quickshell:tourMaximize", "maximize the window" },
    { "hyprnux-configs/windowFullscreen", "quickshell:tourFullscreen", "make the window fullscreen" },
    { "hyprnux-shell/clipboardToggle", "quickshell:tourClipboard", "toggle the clipboard history" },
}
-- The launcher tap's cancel keys: bound beside the tap, non-consuming, by the shell.
local TAP = "hyprnux-shell/launcherTap"
local TAP_INTERRUPT = "quickshell:tourLauncherInterrupt"
for _, family in ipairs({
    { "workspaceFocus", "quickshell:tourGo%d", "go to workspace %d" },
    { "workspaceFocusKeypad", "quickshell:tourGo%d", "go to workspace %d" },
    { "workspaceSend", "quickshell:tourSend%d", "send the window to workspace %d" },
    { "workspaceSendKeypad", "quickshell:tourSend%d", "send the window to workspace %d" },
}) do
    for n = 1, 2 do
        REPLACED[#REPLACED + 1] = { binds.slot_owner(FAMILY .. family[1], n), family[2]:format(n), family[3]:format(n) }
    end
end

-- Never switched off by the tour: what works even on the lock screen (the lid, volume,
-- brightness, media and suspend keys: every main-submap bind marked locked, whoever made it) and the
-- lock shortcut, with their own action and description. The shell must never leave someone
-- unable to lock, or with a lid that does nothing.
local LOCK = "hyprnux-shell/lock"

-- Escape is always bound, so the submap always exists (Hyprland enters only a submap with binds).
-- It is two plain dispatcher binds, in this order: the shell is told (a non-consuming global, so
-- the key goes on to the next bind), then the submap is reset. Never one Lua function doing both:
-- Hyprland re-runs a function bind when the key is released if it dispatched a global, which
-- would reset and tell the shell a second time, and the shell re-enters the submap in between.
-- Two binds also fail on their own: a missing shell never keeps the user in.
binds.submap(TOUR, function()
    for _, k in ipairs(KEPT) do
        binds.mirror(k[1], nil, { description = "Shell: Tour: " .. k[2] })
    end
    for _, r in ipairs(REPLACED) do
        binds.mirror(r[1], hl.dsp.global(r[2]), { description = "Shell: Tour: " .. r[3] })
    end
    -- Whatever the recorder has: none when the tap is off or the shell is not installed.
    binds.mirror_non_consuming(TAP, hl.dsp.global(TAP_INTERRUPT), { description = "Shell: Tour: cancel the launcher tap" })
    binds.bind("hyprnux-configs/tourExitNotify", "Escape", hl.dsp.global("quickshell:tourExit"),
        { non_consuming = true, description = "Shell: Tour: tell the shell the tour is over" })
    binds.bind("hyprnux-configs/tourExit", "Escape", hl.dsp.submap("reset"), { description = "Shell: Tour: leave the tour" })
    local done = {}
    for _, k in ipairs(KEPT) do done[k[1]] = true end
    for _, r in ipairs(REPLACED) do done[r[1]] = true end
    local always = binds.owners("locked")
    always[#always + 1] = LOCK
    for _, owner in ipairs(always) do
        if not done[owner] then
            done[owner] = true
            binds.mirror(owner)
        end
    end
end)

-- ── The 4-finger horizontal swipe ────────────────────────────────────────────
-- A gesture is no bind, so the submap does not switch it off. Entering the tour borrows the 4
-- fingers from hyprnux.gestures (lib/gestures take_over): every gesture it sent on 4 fingers to
-- the left, the right, left or right, or any direction comes off, with any modifiers, whatever the
-- user set there (possibly none), and one swipe goes in that sends quickshell:tourSwipeLeft or
-- quickshell:tourSwipeRight once per completed swipe, by the direction the fingers moved (the shell
-- applies natural scrolling). Leaving gives them back: the tour's swipe comes off and the same
-- gestures go back in, or the list an apply() validated during the tour. Its callbacks are
-- hyprnux.gestures.on_release's, those of an on-release gesture: once, when the fingers lift, after
-- swipe_min units left or right, never when cancelled (see the limits above).

local TOUR_SWIPE = { fingers = 4, direction = "horizontal", action = GESTURES.on_release("horizontal", function(dx)
    hl.dispatch(hl.dsp.global(dx < 0 and "quickshell:tourSwipeLeft" or "quickshell:tourSwipeRight"))
end) }

-- Both are once only: entering twice borrows once, leaving twice gives back once.
local function follow(submap)
    if submap == TOUR then GESTURES.take_over(TOUR_SWIPE) else GESTURES.give_back() end
end

hl.on("keybinds.submap", follow)
-- A reload keeps the current submap but builds the gestures again.
if hl.get_current_submap() == TOUR then follow(TOUR) end
