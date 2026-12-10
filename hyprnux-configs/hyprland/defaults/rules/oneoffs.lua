global <const> *
-- Hyprnux one-off window rules, each named hyprnux:<id>, and workspace rules (which have no name).
local rules = hyprnux.lib.rules

-- No blur behind window content: blur is for the shell's layers.
rules.named({ name = "hyprnux:no-blur", match = { class = ".*" }, no_blur = true })


-- Tearing for games (general.allow_tearing is on).
rules.named({ name = "hyprnux:tearing-exe", match = { title = ".*\\.exe" }, immediate = true })
rules.named({ name = "hyprnux:tearing-minecraft", match = { title = ".*[Mm]inecraft.*" }, immediate = true })
rules.named({ name = "hyprnux:tearing-steam", match = { class = "^(steam_app).*" }, immediate = true })

rules.named({ name = "hyprnux:no-shadow-tiled", match = { float = false }, no_shadow = true })

-- Hyprnux apps draw their own edge (iced leaves app_id empty, so they match by title).
rules.named({ name = "hyprnux:hyprnux-apps-no-border", match = { title = "^(Hyprnux .*)$" }, border_size = 0 })

hl.workspace_rule({ workspace = "special:special", gaps_out = 30 })
