-- Hyprsim goldens (tier 2): every synthetic fixture home of tests/fixtures/ loaded in hyprsim, its
-- snapshot (after hyprland.start, plus what hyprland.shutdown runs) compared with
-- tests/golden/<name>.json, plus the gates a golden alone can't express:
--   * errors, failed steps and stderr lines exactly as tests/fixtures/<name>/expect says (none by default);
--   * no global set by a package file other than `hyprnux`; no option key set by two defaults files;
--     the desktop sync's three font keys never set by the base (decoration.rounding is exempt:
--     the base owns its own default, the desktop sync overrides it at layer 4);
--   * no file write, subprocess, timer, dofile or kept bind handle from package code;
--   * no bind conflict or failure; no emergency mode;
--   * the environment is the same after two reloads (the process environment survives them).
-- Self-contained: no Hyprland, no real config, nothing written unless --update.
--   lua tests/golden.lua [--update] [fixture...]

if _VERSION ~= "Lua 5.5" then
    io.stderr:write("golden: needs Lua 5.5 (found " .. _VERSION .. ")\n")
    os.exit(2)
end

local HERE = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local function sh(cmd)
    local h = io.popen(cmd)
    local out = h:read("a")
    h:close()
    return out
end
local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
if HERE:sub(1, 1) ~= "/" then HERE = sh("cd " .. q(HERE) .. " && pwd"):gsub("\n$", "") end
local PKG = HERE:match("^(.*)/[^/]*$")
local BASE = PKG .. "/hyprland"
local H = dofile(HERE .. "/hyprsim.lua")

local FIXTURES = { "empty", "user-shaped", "broken", "generated" }
local HOME = "/home/u"
local PROGRAMS = { "foot", "kitty", "dolphin", "firefox", "code", "libreoffice", "pavucontrol", "gnome-system-monitor" }
local DESKTOP_KEYS = { "group.groupbar.font_family", "group.groupbar.font_size", "misc.font_family" }

local update, only = false, {}
for _, a in ipairs(arg or {}) do
    if a == "--update" then update = true else only[a] = true end
end

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
end

-- The fixture's files as a virtual home, the entry that requires this package, a PATH with a few programs.
local function fixture_files(name)
    local dir = PKG .. "/tests/fixtures/" .. name
    local files = {}
    for rel in sh("cd " .. q(dir) .. " 2>/dev/null && find .config -type f 2>/dev/null | sort"):gmatch("[^\n]+") do
        files[HOME .. "/" .. rel] = read(dir .. "/" .. rel)
    end
    files[HOME .. "/.config/hypr/hyprland.lua"] = ('require("%s/hyprland")\n'):format(BASE)
    for _, p in ipairs(PROGRAMS) do files["/usr/bin/" .. p] = "" end
    local expect = { error = {}, failed = {}, print = {} }
    for line in (read(dir .. "/expect") or ""):gmatch("[^\n]+") do
        local kind, text = line:match("^(%a+) (.+)$")
        if kind and expect[kind] then table.insert(expect[kind], text) end
    end
    return files, expect
end

local function under_base(owner) return tostring(owner):sub(1, #BASE + 1) == BASE .. "/" end
local function norm(s) return (tostring(s):gsub(BASE:gsub("%p", "%%%0"), "<base>")) end

local function snapshot(sim)
    local s = sim.snapshot()
    s.steps = {}
    for _, st in ipairs(sim.G.hyprnux.steps) do
        s.steps[#s.steps + 1] = ("%s %s %s %s"):format(st.phase, st.kind, st.status, norm(st.id))
    end
    s.apps = {}
    for _, a in ipairs(sim.G.hyprnux.lib.apps.sources()) do
        s.apps[#s.apps + 1] = ("%s=%s (%s)%s"):format(a.role, a.command or "-", a.source, a.note and (" [" .. a.note .. "]") or "")
    end
    s.rule_names = sim.G.hyprnux.lib.rules.names()
    s.stderr = sim.stderr()
    return s
end

-- One element per line, so a golden diff reads like a list of changes.
local function pretty(snap)
    local keys = H.sorted_keys(snap)
    local lines = { "{" }
    for i, k in ipairs(keys) do
        local v, comma = snap[k], i < #keys and "," or ""
        if type(v) == "table" and #v > 0 then
            lines[#lines + 1] = ("  %s: ["):format(H.to_json(k))
            for j, e in ipairs(v) do lines[#lines + 1] = "    " .. norm(H.to_json(e)) .. (j < #v and "," or "") end
            lines[#lines + 1] = "  ]" .. comma
        else
            lines[#lines + 1] = ("  %s: %s%s"):format(H.to_json(k), norm(H.to_json(v)), comma)
        end
    end
    lines[#lines + 1] = "}"
    return table.concat(lines, "\n") .. "\n"
end

local function line_diff(want, got)
    local out, w, g = {}, {}, {}
    for l in want:gmatch("[^\n]+") do w[#w + 1] = l end
    for l in got:gmatch("[^\n]+") do g[#g + 1] = l end
    local in_w, in_g = {}, {}
    for _, l in ipairs(w) do in_w[l] = (in_w[l] or 0) + 1 end
    for _, l in ipairs(g) do in_g[l] = (in_g[l] or 0) + 1 end
    for _, l in ipairs(w) do if (in_g[l] or 0) < in_w[l] then out[#out + 1] = "  - " .. l; in_g[l] = (in_g[l] or 0) + 1 end end
    for _, l in ipairs(g) do if (in_w[l] or 0) < in_g[l] then out[#out + 1] = "  + " .. l; in_w[l] = (in_w[l] or 0) + 1 end end
    return out
end

local failures, checked = 0, 0
local function check(name, problems)
    checked = checked + 1
    if #problems == 0 then
        print("PASS " .. name)
    else
        failures = failures + 1
        print("FAIL " .. name)
        for _, p in ipairs(problems) do print("  " .. p) end
    end
end

for _, name in ipairs(FIXTURES) do
    if next(only) == nil or only[name] then
        local files, expect = fixture_files(name)
        local sim = H.new({ env = { HOME = HOME, PATH = "/usr/bin" }, files = files, real = { BASE },
            dirs = {}, main = HOME .. "/.config/hypr/hyprland.lua" })
        local problems = {}
        local function bad(fmt, ...) problems[#problems + 1] = fmt:format(...) end
        if not sim.load() and not sim.G then bad("did not load: %s", H.serialize(sim.errors())) end
        if sim.G and sim.G.hyprnux then
            sim.emit("hyprland.start")

            -- errors, failed steps and stderr lines: exactly what `expect` lists
            local claimed = {}
            for _, want in ipairs(expect.error) do
                local hits = 0
                for i, e in ipairs(sim.errors()) do
                    if e:find(want, 1, true) then hits, claimed[i] = hits + 1, true end
                end
                if hits ~= 1 then bad("expected one error containing %q, found %d", want, hits) end
            end
            for i, e in ipairs(sim.errors()) do if not claimed[i] then bad("unexpected error: %s", norm(e)) end end
            local failed_ok = {}
            for _, st in ipairs(sim.G.hyprnux.steps) do
                if st.status == "failed" then
                    local listed = false
                    for _, want in ipairs(expect.failed) do
                        if st.id:sub(-#want) == want then listed, failed_ok[want] = true, true end
                    end
                    if not listed then bad("step failed: %s %s %s", st.phase, st.kind, norm(st.id)) end
                end
            end
            for _, want in ipairs(expect.failed) do if not failed_ok[want] then bad("step %s did not fail", want) end end
            local err_text = table.concat(sim.stderr(), "")
            for _, want in ipairs(expect.print) do
                if not err_text:find(want, 1, true) then bad("stderr lacks %q", want) end
            end

            -- package code: globals, option owners, side effects
            for g, owner in pairs(sim.globals()) do
                if under_base(owner) and g ~= "hyprnux" then bad("stray global '%s' set by %s", g, norm(owner)) end
            end
            -- one owner per key among the defaults (layer 4's consumers write on behalf of a data file)
            for key, writers in pairs(sim.option_writes()) do
                local mine = {}
                for _, w in ipairs(writers) do if tostring(w):sub(1, #BASE + 10) == BASE .. "/defaults/" then mine[w] = true end end
                local list = H.sorted_keys(mine)
                if #list > 1 then bad("option %s has %d owners in the package: %s", key, #list, norm(table.concat(list, ", "))) end
            end
            for _, key in ipairs(DESKTOP_KEYS) do
                for _, w in ipairs(sim.option_writes()[key] or {}) do
                    if under_base(w) then bad("the base sets %s, owned by the desktop sync (%s)", key, norm(w)) end
                end
            end
            for _, v in ipairs(sim.violations()) do
                if under_base(v.owner) then bad("%s in %s: %s", v.kind, norm(v.owner), norm(v.detail)) end
            end
            local lib = sim.G.hyprnux.lib.binds
            for _, c in ipairs(lib.conflicts()) do bad("bind conflict: %s", c) end
            for _, f in ipairs(lib.failures()) do bad("bind failure: %s", f) end
            if sim.emergency() then bad("emergency mode") end

            local snap = snapshot(sim)
            -- a clean exit (hyprland.shutdown), after the start: what the session runs to stop
            local started = #sim.execs()
            sim.emit("hyprland.shutdown")
            snap.execs_at_shutdown = {}
            for i = started + 1, #sim.execs() do snap.execs_at_shutdown[#snap.execs_at_shutdown + 1] = sim.execs()[i].cmd end
            local text = pretty(snap)

            -- reloads: same environment every time
            local env1 = H.to_json(snap.env)
            sim.reload()
            sim.reload()
            local env3 = H.to_json(sim.snapshot().env)
            if env1 ~= env3 then bad("the environment changes across reloads:\n    %s\n    %s", env1, env3) end

            local golden = PKG .. "/tests/golden/" .. name .. ".json"
            if update then
                local f = assert(io.open(golden, "w"))
                f:write(text)
                f:close()
                print("wrote " .. golden:sub(#PKG + 2))
            else
                local want = read(golden)
                if not want then
                    bad("no golden %s (run: lua tests/golden.lua --update %s)", golden:sub(#PKG + 2), name)
                elseif want ~= text then
                    bad("snapshot differs from %s (lua tests/golden.lua --update %s after review):", golden:sub(#PKG + 2), name)
                    local d = line_diff(want, text)
                    for i = 1, math.min(#d, 60) do problems[#problems + 1] = d[i] end
                    if #d > 60 then bad("... %d more line(s)", #d - 60) end
                end
            end
        end
        check("golden " .. name, problems)
    end
end

print(("%d passed, %d failed"):format(checked - failures, failures))
os.exit(failures == 0 and 0 or 1)
