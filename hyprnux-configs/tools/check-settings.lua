global <const> *
-- Checks a hyprnux/settings.lua the way the base reads it: loaded as text with an empty
-- environment, then the settings consumer of hyprland/lib/consumers.lua. No Hyprland needed.
--   lua tools/check-settings.lua FILE    print one problem per line; exit 0 clean, 1 problems, 2 unreadable

local file = ...
local HERE = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or "."
local PKG = HERE:match("^(.*)/[^/]*$") or (HERE == "." and "..") or "."

if not file then
    io.stderr:write("usage: lua tools/check-settings.lua FILE\n")
    os.exit(2)
end

local chunk, err = loadfile(file, "t", {})
local ok, value = chunk ~= nil, err
if chunk then ok, value = pcall(chunk) end
if not ok or type(value) ~= "table" then
    print(file .. ": " .. (ok and ("must return a table, not a " .. type(value)) or tostring(value)))
    os.exit(2)
end

local apps = assert(loadfile(PKG .. "/hyprland/lib/apps.lua"))()
local consumers = assert(loadfile(PKG .. "/hyprland/lib/consumers.lua", "t",
    setmetatable({ hl = { workspace_rule = function() end } }, { __index = _G })))()
local problems = consumers.settings(value, { lib = { apps = apps, rules = { classify = function() end } } })
for _, p in ipairs(problems) do print(p) end
os.exit(#problems == 0 and 0 or 1)
