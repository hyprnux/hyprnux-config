-- Synthetic test fixture, broken on purpose: a nested module fails, then this file fails.
require("custom.good")
require("custom.bad")
io.stderr:write("HYPRNUX-FIXTURE after custom.bad\n")
hl.config({ general = { gaps_out = 9 } })
error("broken on purpose")
