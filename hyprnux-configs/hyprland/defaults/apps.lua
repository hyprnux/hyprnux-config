global <const> *
-- Registers the default app candidates. lib/apps resolves each role once per load, before the binds.
local prefs = require(hyprnux.base .. "/defaults/prefs")
local apps = prefs.apps or {}
for _, role in ipairs(hyprnux.lib.apps.ROLES) do
    hyprnux.lib.apps.register(role, apps[role] or {})
end
