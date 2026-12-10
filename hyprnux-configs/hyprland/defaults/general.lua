global <const> *
-- Hyprnux default general options: gaps, borders, resize and snap behavior. Border and background
-- colors are colors.lua's alone (so an accent change has one writer); Settings and custom.lua
-- override the rest.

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
