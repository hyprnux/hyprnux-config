-- Synthetic fixture: Settings › Displays' file, layer 4 (loads before custom.lua). Same output as
-- custom/general.lua and monitors.lua, to check that hl.monitor merges per output and the later layer wins.
hl.monitor({ output = "desc:Fixture External 0x0002", mode = "3840x2160@60", position = "1600x-200", scale = 1 })
