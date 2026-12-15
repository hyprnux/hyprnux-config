global <const> *
-- Hyprnux default general options: gaps, borders, resize and snap behavior. Border and background
-- colors are defaults/colors.lua's at this layer; the desktop sync overrides the border colors,
-- gaps_in, gaps_out and border_size in hyprnux/desktop.lua, and hyprnux/colors.lua is an optional
-- override of the colors. Settings and custom.lua override the rest. general.snap.window_gap and
-- monitor_gap stay as set here: they do not follow gaps_in and gaps_out.

hl.config({
    general = {
        gaps_in = 4,
        gaps_out = 5,
        gaps_workspaces = 50,

        border_size = 1,
        resize_on_border = true,

        no_focus_fallback = true,
        allow_tearing = true, -- lets the `immediate` window rules in rules/oneoffs.lua work

        snap = {
            enabled = true,
            window_gap = 4,
            monitor_gap = 5,
            respect_gaps = true,
        },
    },
})
