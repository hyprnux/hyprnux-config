global <const> *
-- Hyprnux default binds: the catalog generated from shortcuts.d/hyprnux-configs.json, with the
-- combos changed in Settings › Shortcuts, then the binds written in Lua (the catalog's workspace
-- families, and zoom, snap (with its drag preview), the hidden-windows rescue, submaps and the lid, which
-- are in no catalog).
local catalog = require(hyprnux.base .. "/defaults/binds/catalog")
hyprnux.lib.binds.catalog(catalog, hyprnux.data("hyprnux/shortcut-overrides"))
require(hyprnux.base .. "/defaults/binds/workspaces")
require(hyprnux.base .. "/defaults/binds/zoom")
require(hyprnux.base .. "/defaults/binds/snap")
require(hyprnux.base .. "/defaults/binds/snap_preview")
require(hyprnux.base .. "/defaults/binds/hidden")
require(hyprnux.base .. "/defaults/binds/submaps")
require(hyprnux.base .. "/defaults/binds/lid")
