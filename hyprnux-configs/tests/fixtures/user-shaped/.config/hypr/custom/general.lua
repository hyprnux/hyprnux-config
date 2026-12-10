-- Synthetic fixture: monitors, input, looks, and an optional plugin block.
hl.monitor({ output = "desc:Fixture Display 0x0001", mode = "2560x1600@120", position = "0x0", scale = 1.6, bitdepth = 10 })
hl.monitor({ output = "desc:Fixture External 0x0002", mode = "3840x2160@60", position = "1600x0", scale = 1 })

hl.config({
    input = { kb_layout = "fr", follow_mouse = 1, sensitivity = 0.2, touchpad = { natural_scroll = true } },
    general = {
        gaps_in = 4,
        gaps_out = 8,
        border_size = 2,
        col = { active_border = { colors = { "rgba(ff5f5fee)", "rgba(5fafffee)" }, angle = 45 } },
    },
    decoration = { rounding = 14, blur = { enabled = false }, shadow = { enabled = true, range = 20 } },
    cursor = { no_hardware_cursors = true },
    render = { cm_auto_hdr = 0 },
})

local glass = hl.plugin.fixtureglass
if glass then
    glass.layer("quickshell:bar", { preset = "ui" })
end
