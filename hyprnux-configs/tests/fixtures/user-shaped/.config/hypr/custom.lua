-- Synthetic test fixture: a custom.lua shaped like a migrated personal setup (not a real config).
require("custom.env")
require("custom.variables")
pcall(require, "hyprland.colors")   -- skipped when absent (absent here)
require("custom.execs")
require("custom.general")
require("custom.rules")
require("custom.keybinds")
pcall(require, "monitors")          -- skipped when absent
