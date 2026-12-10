global <const> *
-- Hyprnux default decoration options: rounding, blur, shadow, dim. Settings and custom.lua
-- override them.

-- Hyprland's own blur is the fallback for a desktop without hyprglass: with the plugin loaded (it
-- draws the glass, and blurs the shell's layers itself), it stays off. The plugin loads after the
-- first parse and Hyprland then parses again, so this sees it from that second parse on.
local hyprglass = hl.plugin and hl.plugin.hyprglass

hl.config({
    decoration = {
        rounding_power = 2.5,
        rounding = 18,

        blur = {
            enabled = hyprglass == nil,
            xray = true,
            special = false,
            new_optimizations = true,
            size = 10,
            passes = 3,
            brightness = 1,
            noise = 0.05,
            contrast = 0.89,
            vibrancy = 0.5,
            vibrancy_darkness = 0.5,
            popups = false,
            popups_ignorealpha = 0.6,
            input_methods = true,
            input_methods_ignorealpha = 0.8,
        },

        shadow = {
            enabled = true,
            range = 20,
            offset = { 0, 2 },
            -- Hyprland accepts 1..4 (a value outside it is rejected and the default 3 kept): 3 is what
            -- was rendered, the old 10 never applied.
            render_power = 3,
            color = "rgba(00000020)",
        },

        dim_inactive = true,
        dim_strength = 0.05,
        dim_special = 0.2,
    },
})
