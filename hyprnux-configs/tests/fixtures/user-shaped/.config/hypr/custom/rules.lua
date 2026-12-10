-- Synthetic fixture: personal window rules; special workspaces live in their own file.
hl.window_rule({ match = { float = 0, workspace = "special:right" }, float = true })
hl.window_rule({ match = { float = 0, workspace = "special:right" }, size = { "19%", "90%" } })
hl.window_rule({ match = { float = 0, workspace = "special:right" }, move = { "80%", "5%" } })
hl.window_rule({ match = { title = "^(Fixture PiP)$" }, float = true, pin = true, size = { 640, 360 } })
hl.window_rule({ match = { class = "^(org.fixture.Editor)$" }, center = false })
hl.window_rule({ match = { title = "^(Fixture .*)$" }, border_size = 0 })

require("custom.workspaces")
