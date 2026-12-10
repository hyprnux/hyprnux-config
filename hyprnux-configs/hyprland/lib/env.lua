global <const> *
-- Environment helpers. Hyprland's process environment survives reloads, so a value built from
-- os.getenv() must come out the same on every reload instead of growing.

local M = {}

-- Exported to systemd user units and D-Bus activation at session start, with every variable a
-- layer sets through hl.env and the ones export() adds. Never the whole login environment.
local SESSION = { "DISPLAY", "WAYLAND_DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "XDG_CURRENT_DESKTOP",
    "XDG_SESSION_TYPE", "XDG_SESSION_DESKTOP", "PATH", "XDG_DATA_DIRS" }

local function valid(name) return type(name) == "string" and name:match("^[%a_][%w_]*$") ~= nil end

function M.new(api)
    local self = {}
    local extra = {}

    -- Sets `name` to `entries` followed by the entries it already has, each one once.
    function self.prepend_path(name, entries, sep)
        sep = sep or ":"
        if not valid(name) then return api.report("env", "prepend_path: bad variable name " .. tostring(name)) end
        local seen, out = {}, {}
        local function add(e)
            if e ~= "" and not seen[e] then seen[e], out[#out + 1] = true, e end
        end
        for _, e in ipairs(entries) do add(e) end
        for e in (os.getenv(name) or ""):gmatch("[^" .. sep:gsub("%p", "%%%0") .. "]+") do add(e) end
        local value = table.concat(out, sep)
        hl.env(name, value)
        return value
    end

    -- Exports a variable this config does not set itself (one inherited from the login).
    function self.export(name)
        if not valid(name) then return api.report("env", "export: bad variable name " .. tostring(name)) end
        extra[#extra + 1] = name
    end

    -- The value `name` had when Hyprland started, whatever hl.env set since: /proc/self/environ
    -- keeps the environment the process began with. Read once per load.
    local login
    function self.login(name)
        if not login then
            login = {}
            local f = io.open("/proc/self/environ", "rb")
            local s = f and f:read("a") or ""
            if f then f:close() end
            for entry in s:gmatch("[^\0]+") do
                local k, v = entry:match("^([^=]+)=(.*)$")
                if k then login[k] = v end
            end
        end
        return login[name]
    end

    -- What the session start exports: the session variables, the ones set with hl.env during the
    -- load, then the exported ones; each once, only valid names, only variables that are set.
    function self.exported_names()
        local out, seen = {}, {}
        for _, list in ipairs({ SESSION, api.env_names(), extra }) do
            for _, name in ipairs(list) do
                if not seen[name] and valid(name) and os.getenv(name) then
                    seen[name], out[#out + 1] = true, name
                end
            end
        end
        return out
    end

    return self
end

return M
