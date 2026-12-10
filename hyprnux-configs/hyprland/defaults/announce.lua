global <const> *
-- The custom events the shell moves the wallpaper with (what they say, and their format, is in
-- lib/desk_announce.lua): the axis of the desks, the column of the active window, and the curve of the
-- `workspaces` and `windowsMove` animations, so the wallpaper slides with the windows (read from
-- hyprnux.animations, which defaults/animations.lua fills, and Hyprland's global animations switch).
--
--   hyprnux.announce()   publishes them all with the state of the moment (the motion lines after the other
--                        two); the shell calls it once at its start (`hyprctl eval`), it may have missed the
--                        events, and the config calls it once every phase has loaded, so the motion lines
--                        carry what desktop.lua's Reduce motion left of the animations
--   hl.on window.active, workspace.active   publish the scroll event again, only when its values changed, each
--                                           time with the axis event just before it (a shell that missed the
--                                           announcement learns the axis from the first change of desk or window)
--
-- Every call is protected: a value Hyprland gives that is not understood publishes nothing, never an error.

local announce = require(hyprnux.base .. "/lib/desk_announce")
local modes = require(hyprnux.base .. "/lib/modes")

local state = announce.new({
    vertical = function() return modes.vertical(hyprnux) end,
    workspace = function() return hl.get_active_workspace() end,
    window = function() return hl.get_active_window() end,
    windows = function(workspace) return hl.get_workspace_windows(workspace) end,
    publish = function(text) hl.dispatch(hl.dsp.event(text)) end,
    animations = function() return hyprnux.animations end,
    animations_enabled = function() return hl.get_config("animations:enabled") end,
})

function hyprnux.announce() pcall(state.announce) end

hyprnux.after_load(hyprnux.announce)

for _, event in ipairs({ "window.active", "workspace.active" }) do
    hl.on(event, function() pcall(state.refresh) end)
end
