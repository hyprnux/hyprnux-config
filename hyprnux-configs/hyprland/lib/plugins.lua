global <const> *
-- Loading a Hyprland plugin only into the Hyprland, and with the libraries, it was built with.
-- A plugin that does not fit can take Hyprland down, so the packages that install one (hyprglass,
-- hyprnux-appmenu) load it through hyprnux.load_plugin (lib/core), which calls load() here.
--
-- Each of those packages installs, next to its plugin, a witness: <plugin dir>/stack, written when
-- the package is built, one `key=value` per line:
--   format=1
--   hyprland=0.57.2-1                        the package version of the Hyprland it was built with
--   hyprland-commit=<40 hex characters>      the commit of that Hyprland: its header's GIT_COMMIT_HASH
--   hyprland-tag=v0.57.2
--   soname=libhyprgraphics.so.6              one line per Hyprland library the plugin links
-- check() compares it to the Hyprland that runs this config (its commit is the head of
-- HYPRLAND_INSTANCE_SIGNATURE, which the compositor sets for itself) and looks for each library.
-- The same commit loads. Another commit loads too when the witness tag is an exact release
-- (v<major>.<minor>.<patch>) of the same <major>.<minor> line as the running Hyprland (hl.version()):
-- the plugin's own guard, which accepts another release of its line, decides then, and the step says
-- "delegated". A running line that cannot be read loads as well ("unchecked line"), and so does a
-- witness with no tag line or an empty one ("unchecked tag"): an unread fact never makes the check
-- stricter than no check. Another line is left out, and so is a tag that is read and is not a
-- release: the plugin's guard then compares two read commits, finds them different and pauses the
-- plugin. A missing library is left out in every case. A plugin that does not fit says so; one thing
-- that cannot be told (no witness, no readable commit) never keeps a plugin out: it loads, as it
-- did before this check.

local M = {}

-- Where the dynamic linker finds a library on this system's packages.
M.LIB_DIRS = { "/usr/lib", "/usr/lib64", "/lib", "/lib64" }

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

local function is_commit(s) return type(s) == "string" and #s == 40 and s:find("^%x+$") ~= nil end

-- The witness text as { format, hyprland, commit, tag, sonames }, or nil and why it is not usable.
function M.parse(text)
    local w = { sonames = {} }
    for line in text:gmatch("[^\r\n]+") do
        local key, value = line:match("^([%w%-]+)=(.*)$")
        if key then
            value = trim(value)
            if key == "format" then w.format = value
            elseif key == "hyprland" then w.hyprland = value
            elseif key == "hyprland-commit" then w.commit = value:lower()
            elseif key == "hyprland-tag" then w.tag = value
            elseif key == "soname" and value:find("^[%w%._+%-]+$") then w.sonames[#w.sonames + 1] = value
            end
        end
    end
    if w.format ~= "1" then return nil, "format " .. tostring(w.format) .. " is not one this base reads" end
    if not is_commit(w.commit) then return nil, "no commit" end
    return w
end

-- The commit of the Hyprland that runs this config, or nil when it cannot be told.
function M.running_commit()
    local signature = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
    local commit = type(signature) == "string" and signature:match("^(%x+)_") or nil
    if is_commit(commit) then return commit:lower() end
    return nil
end

local function present(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end

-- Whether a library of this soname is installed in one of `dirs`.
function M.library_present(soname, dirs)
    for _, dir in ipairs(dirs or M.LIB_DIRS) do
        if present(dir .. "/" .. soname) then return true end
    end
    return false
end

local function short(commit) return commit:sub(1, 12) end

-- The { major, minor } of an exact release tag "v<major>.<minor>.<patch>", nil for any other text.
local function release_line(tag)
    if type(tag) ~= "string" then return nil end
    local major, minor, patch = tag:match("^v(%d+)%.(%d+)%.(%d+)$")
    if not major or #major > 9 or #minor > 9 or #patch > 9 then return nil end
    return { tonumber(major), tonumber(minor) }
end

-- The { major, minor } of the running Hyprland, from hl.version() ("0.57.2"), or nil when it cannot
-- be read (no such function, an error, any other form).
local function running_line()
    local ok, version = pcall(hl.version)
    if not ok or type(version) ~= "string" then return nil end
    local major, minor, patch = version:match("^(%d+)%.(%d+)%.(%d+)$")
    if not major or #major > 9 or #minor > 9 or #patch > 9 then return nil end
    return { tonumber(major), tonumber(minor) }
end

local function refusal(w, running)
    local ok, version = pcall(hl.version)
    local now = ok and type(version) == "string" and version ~= "" and (version .. ", ") or ""
    return ("built for Hyprland %s (commit %s), not the running one (%scommit %s)")
        :format(w.hyprland or w.tag or "?", short(w.commit), now, short(running))
end

-- true when the plugin may load, then a note for the report when the plugin's own guard decides
-- (another commit of the same line, or a line that cannot be read); false and the reason when it
-- may not. Nothing it cannot read keeps a plugin out. `spec.witness` is the witness path (default:
-- "stack" next to the plugin).
function M.check(spec)
    local witness = spec.witness or ((spec.path:match("^(.*)/[^/]*$") or ".") .. "/stack")
    local f = io.open(witness, "r")
    if not f then return true end
    local text = f:read("a")
    f:close()
    local w = text and M.parse(text)
    if not w then return true end

    local note
    local running = M.running_commit()
    if running and running ~= w.commit then
        if w.tag == nil or w.tag == "" then
            note = "unchecked tag: the witness names no Hyprland tag, the plugin's guard decides"
        else
            local built = release_line(w.tag)
            if not built then return false, refusal(w, running) end
            local now = running_line()
            if not now then
                note = "unchecked line: the running version cannot be read, the plugin's guard decides"
            elseif now[1] ~= built[1] or now[2] ~= built[2] then
                return false, refusal(w, running)
            else
                note = ("delegated: same release line %d.%d, other commit, the plugin's guard decides"):format(now[1], now[2])
            end
        end
    end

    local missing = {}
    for _, soname in ipairs(w.sonames) do
        if not M.library_present(soname, spec.lib_dirs) then missing[#missing + 1] = soname end
    end
    if #missing > 0 then
        return false, ("needs %s, which is not installed (built for Hyprland %s)"):format(table.concat(missing, ", "), w.hyprland or w.tag or "?")
    end
    return true, note
end

-- Whether a plugin of this name is loaded in the running Hyprland.
local function loaded(name)
    if type(name) ~= "string" then return false end
    local ok, list = pcall(hl.get_loaded_plugins)
    if not ok or type(list) ~= "table" then return false end
    for _, plugin in ipairs(list) do
        if type(plugin) == "table" and plugin.name == name then return true end
    end
    return false
end

local function step(api, spec, status, detail)
    local steps = type(api) == "table" and api.steps
    if type(steps) ~= "table" then return end
    steps[#steps + 1] = { phase = "packages", kind = "plugin", id = spec.path, status = status, detail = detail }
end

local function say(spec, why)
    local text = ("%s: not loaded, %s"):format(spec.name or spec.path, why)
    -- An icon name that Hyprland does not know makes the call raise: the notice goes without one then.
    if not pcall(hl.notification.create, { text = text, timeout = 10000, icon = "warning" }) then
        pcall(hl.notification.create, { text = text, timeout = 10000 })
    end
end

-- hyprnux.load_plugin: hl.plugin.load(spec.path) unless the check says the plugin was built for
-- another Hyprland line or with libraries that are gone. spec = { path = "/usr/lib/<x>/<x>.so", name =
-- "<the name Hyprland lists it under>" }. A plugin of that name that is already loaded stays
-- registered, so a reload (pacman's, after an update) does not unload a copy that works.
-- The check is never allowed to stop the load: an error in it loads the plugin as before.
function M.load(spec, api)
    if type(spec) ~= "table" or type(spec.path) ~= "string" or spec.path == "" then
        error("hyprnux.load_plugin: expects { path = \"/path/to/plugin.so\", name = ... }", 2)
    end
    local ran, fits, why = pcall(M.check, spec)
    if not ran then fits = true end
    if fits then
        if why then step(api, spec, "ok", why) end
        return hl.plugin.load(spec.path)
    end

    if loaded(spec.name) then
        step(api, spec, "kept", "the loaded copy stays: " .. tostring(why))
        return hl.plugin.load(spec.path)
    end
    step(api, spec, "paused", why)
    say(spec, why)
end

return M
