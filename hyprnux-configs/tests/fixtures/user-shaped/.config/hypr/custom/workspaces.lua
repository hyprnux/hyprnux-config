-- Synthetic fixture: special workspaces, each starting an app when first shown.
hl.workspace_rule({ workspace = "1", monitor = "desc:Fixture Display 0x0001" })
hl.workspace_rule({ workspace = "special:right", gaps_in = 2, gaps_out = 10, on_created_empty = browserWork .. " --new-window" })
hl.workspace_rule({ workspace = "special:notes", gaps_in = 2, gaps_out = 10, on_created_empty = "fixture-notes" })
hl.window_rule({ match = { class = "^(org.fixture.Notes)$" }, workspace = "special:notes", float = true })
