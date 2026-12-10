global <const> *
-- Hyprnux default animations: the enable flag, the curves, and the leaf speeds/styles that
-- reference them by name. Settings and custom.lua override them.
--
-- Windows, layers and workspaces move on springs: their duration comes from the physics alone
-- (Hyprland ignores `speed` for a spring), and a movement retargeted mid-way keeps its velocity
-- instead of restarting from rest. Exits, fades, borders and zoom stay on beziers: a spring on
-- an opacity would overshoot past 1, and an exit has nothing to settle on.
--
-- `hyprnux.animations` is the one table behind what Hyprland is given and what the shell is told:
-- every curve below (by name, as hl.curve takes it: `curves`) and the two leaves the wallpaper
-- moves with (`workspaces`, `windowsMove`, as hl.animation takes them). hyprnux.announce()
-- reads it to publish `hyprnux-motion` lines (lib/desk_announce), so the wallpaper slides on the
-- same curve as the windows and the desks, with nothing copied. A curve or a leaf changed by
-- another layer calling hl.curve or hl.animation itself is not seen there; change the table too.

hl.config({ animations = { enabled = true } })

-- ######## Curves ########
-- springMove: just under critical damping, no visible overshoot; 95 % of the way in ~210 ms.
-- springPop: underdamped, a ~4 % overshoot, within 2 % in ~340 ms: the spring the shell opens
-- its panels on, so windows and panels arrive alike. Its level follows the shell's Bounce setting
-- (desktop.lua, lib/consumers BOUNCE); "subtle" until that file says otherwise.
local curves = {}
hyprnux.animations = { curves = curves }
local function curve(name, spec)
    curves[name] = spec
    hl.curve(name, spec)
end
curve("springMove", { type = "spring", mass = 1, stiffness = 500, dampening = 44 })
curve("springPop", require(hyprnux.base .. "/lib/consumers").spring_pop("subtle"))
curve("expressiveFastSpatial", { type = "bezier", points = { { 0.42, 1.67 }, { 0.21, 0.90 } } })
curve("expressiveSlowSpatial", { type = "bezier", points = { { 0.39, 1.29 }, { 0.35, 0.98 } } })
curve("expressiveDefaultSpatial", { type = "bezier", points = { { 0.38, 1.21 }, { 0.22, 1.00 } } })
curve("emphasizedDecel", { type = "bezier", points = { { 0.05, 0.7 }, { 0.1, 1 } } })
curve("emphasizedAccel", { type = "bezier", points = { { 0.3, 0 }, { 0.8, 0.15 } } })
curve("standardDecel", { type = "bezier", points = { { 0, 0 }, { 0, 1 } } })
curve("menu_decel", { type = "bezier", points = { { 0.1, 1 }, { 0, 1 } } })
curve("menu_accel", { type = "bezier", points = { { 0.52, 0.03 }, { 0.72, 0.08 } } })
curve("stall", { type = "bezier", points = { { 1, -0.1 }, { 0.7, 0.85 } } })

-- ######## Leaves ########
-- windows
hl.animation({ leaf = "windowsIn", enabled = true, speed = 3, spring = "springPop", style = "popin 80%" }) -- speed: required, ignored for a spring
hl.animation({ leaf = "fadeIn", enabled = true, speed = 3, bezier = "emphasizedDecel" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 2, bezier = "emphasizedDecel", style = "popin 90%" })
hl.animation({ leaf = "fadeOut", enabled = true, speed = 2, bezier = "emphasizedDecel" })
local windows_move = { leaf = "windowsMove", enabled = true, speed = 3, spring = "springMove", style = "slide" } -- speed: required, ignored for a spring
hyprnux.animations.windowsMove = windows_move
hl.animation(windows_move)
hl.animation({ leaf = "border", enabled = true, speed = 10, bezier = "emphasizedDecel" })
-- layers
hl.animation({ leaf = "layersIn", enabled = true, speed = 2.7, spring = "springPop", style = "popin 93%" }) -- speed: required, ignored for a spring
hl.animation({ leaf = "layersOut", enabled = true, speed = 2.4, bezier = "menu_accel", style = "popin 94%" })
-- fade
hl.animation({ leaf = "fadeLayersIn", enabled = true, speed = 0.5, bezier = "menu_decel" })
hl.animation({ leaf = "fadeLayersOut", enabled = true, speed = 2.7, bezier = "stall" })
-- workspaces
-- The leaf's parameters are shared with lib/modes (hyprnux.animations.workspaces): a vertical axis of the desks (a
-- general Scrolling mode, or the setting "desks vertical") writes the leaf again, after this file, with style
-- "slidevert" (a workspace rule's `animation` is read only when the workspace is created, so it cannot follow it).
local workspaces = { leaf = "workspaces", enabled = true, speed = 7, spring = "springMove" } -- speed: required, ignored for a spring
hyprnux.animations.workspaces = workspaces
local slide = {}
for k, v in pairs(workspaces) do slide[k] = v end
slide.style = "slide"
hl.animation(slide)
-- specialWorkspace: up from the bottom and back down, until Settings' special-workspaces.lua picks
-- another side (lib/consumers SPECIAL_ANIMATIONS).
require(hyprnux.base .. "/lib/consumers").special_animation("bottom")
-- zoom
hl.animation({ leaf = "zoomFactor", enabled = true, speed = 3, bezier = "standardDecel" })
