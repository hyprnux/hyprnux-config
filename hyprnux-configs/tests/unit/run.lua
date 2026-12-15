-- Unit tests for the Hyprnux base (tier 1). Self-contained: no Hyprland, no real config, no files
-- written (fixtures live in hyprsim's virtual filesystem).
--   lua tests/unit/run.lua [pattern]     (Lua 5.5, the interpreter Hyprland links)
-- Each tests/unit/test_*.lua returns function(T) and declares its cases with T.test(name, fn).

if _VERSION ~= "Lua 5.5" then
    io.stderr:write("tests/unit: needs Lua 5.5 (found " .. _VERSION .. ")\n")
    os.exit(2)
end

local HERE = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local function abs(p)
    if p:sub(1, 1) == "/" then return p end
    local h = io.popen("cd " .. ("'" .. p:gsub("'", "'\\''") .. "'") .. " && pwd")
    local out = h:read("l")
    h:close()
    return out
end
HERE = abs(HERE)
local TESTS = HERE:match("^(.*)/[^/]*$")
local PKG = TESTS:match("^(.*)/[^/]*$")
local filter = arg and arg[1]

local hyprsim = dofile(TESTS .. "/hyprsim.lua")

-- The root of the checkout around this package, or nil when there is none: the folder that holds
-- packages/hyprnux-shell, two folders up (packages/hyprnux-configs of a checkout, a build tree) and then three
-- (hyprnux-configs/ of the hyprnux-config component, which is components/hyprnux-config of a checkout or stands
-- alone). The same recognition as layout_root of tests/layout.sh.
local function checkout_root()
    local two = PKG:match("^(.*)/[^/]+/[^/]+$")
    local three = two and two:match("^(.*)/[^/]+$")
    for _, root in ipairs({ two or false, three or false }) do
        local d = root and (io.open(root .. "/packages/hyprnux-shell", "r")   -- opening a directory succeeds on Linux
            or io.open(root .. "/components/hyprnux-shell/hyprnux-shell", "r"))
        if d then
            d:close()
            return root
        end
    end
    return nil
end

local T = { pkg = PKG, base = PKG .. "/hyprland", tests = TESTS, hyprsim = hyprsim, repo = checkout_root() }
local cases = {}

function T.test(name, fn) cases[#cases + 1] = { name = name, fn = fn, file = T.current } end

local function show(v) return type(v) == "string" and string.format("%q", v) or hyprsim.serialize(v) end
local function equal(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not equal(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
function T.eq(actual, expected, msg)
    if not equal(actual, expected) then
        error(("%sexpected %s, got %s"):format(msg and (msg .. ": ") or "", show(expected), show(actual)), 2)
    end
end
function T.ok(v, msg)
    if not v then error(msg or "expected a true value", 2) end
    return v
end
-- `hay` is a string (plain find) or a list of strings (any element containing `needle`).
function T.has(hay, needle, msg)
    local found = false
    if type(hay) == "string" then found = hay:find(needle, 1, true) ~= nil
    else for _, s in ipairs(hay) do if tostring(s):find(needle, 1, true) then found = true; break end end end
    if not found then error(("%s%s not found in %s"):format(msg and (msg .. ": ") or "", show(needle), show(hay)), 2) end
end
function T.hasnt(hay, needle, msg)
    local ok = pcall(T.has, hay, needle)
    if ok then error(("%s%s unexpectedly found in %s"):format(msg and (msg .. ": ") or "", show(needle), show(hay)), 2) end
end

function T.read(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("a")
    f:close()
    return s
end

-- Runs `fn` as a case: true, or false and the message. A case that read a key the real Hyprland
-- monitor or workspace does not have fails whatever else it did, even when a pcall swallowed the
-- error (lid.lua reads its handles inside one): hyprsim's handles record every such read. The reads
-- are taken off the list, so a case may run another through here to watch it fail.
function T.run_case(fn)
    local reads = hyprsim.unknown_reads
    local before = #reads
    local ok, err = xpcall(fn, debug.traceback)
    local left = {}
    while #reads > before do table.insert(left, 1, table.remove(reads)) end
    if #left == 0 then return ok, err end
    local lines, at = {}, {}   -- one line per read place, with how many times it was read
    for _, r in ipairs(left) do
        local id = r.kind .. "\0" .. r.key .. "\0" .. r.where
        if not at[id] then
            at[id] = { r = r, n = 0 }
            lines[#lines + 1] = at[id]
        end
        at[id].n = at[id].n + 1
    end
    for i, l in ipairs(lines) do
        lines[i] = ("%s has no key '%s' in Hyprland %s (the real object answers nil), read at %s%s"):format(
            l.r.kind, l.r.key, hyprsim.VERSION, l.r.where, l.n > 1 and (" (x" .. l.n .. ")") or "")
    end
    return false, (ok and "" or tostring(err) .. "\n") .. table.concat(lines, "\n")
end

-- Skips are counted and listed: an input that is missing must show, never pass in silence.
-- `return T.skip(why)` in a case counts that case as skipped, not passed; while a file loads, it
-- skips the whole file (which then declares no case).
local skips, running = {}, nil
function T.skip(why)
    skips[#skips + 1] = { label = running and running.label or T.current:gsub("%.lua$", ""), why = why }
    if running then running.skipped = true end
end

-- A subject that lives in a sibling package (packages/<package>/<rel>): its source and path, or nil,
-- skipped, when that package is not next to this one. A sibling package that is there but lacks the
-- file fails: a rename must not turn the test into an empty green one.
-- A toolkit folder (hyprnux-keylabels, hyprnux-gtk-theme...) is beside this package or, once that is a component,
-- in components/hyprnux-toolkit/ of the checkout, and so is a pets folder (hyprnux-pet) in components/hyprnux-pets/:
-- the first place that has the file. A component that is a project of its own (hyprsnapedge) is
-- components/<package> itself. This package is packages/hyprnux-configs of the checkout, or hyprnux-configs/ of the
-- hyprnux-config component, one folder deeper (the component is at components/hyprnux-config of the checkout, or
-- stands alone): the checkout's root is looked for two folders up and then three, and the components folders are
-- searched under each, after the packages/ folder of that root: what stays in packages/ once this package is a
-- component (the shell, the app menu folders) is there.
function T.sibling(package, rel)
    local dirs = { T.pkg .. "/../" .. package }
    for _, up in ipairs({ T.pkg .. "/../..", T.pkg .. "/../../.." }) do
        dirs[#dirs + 1] = up .. "/packages/" .. package
        for _, place in ipairs({ "components/hyprnux-toolkit/", "components/hyprnux-pets/", "components/" }) do
            dirs[#dirs + 1] = up .. "/" .. place .. package
        end
    end
    for _, dir in ipairs(dirs) do
        local path = dir .. "/" .. rel
        local f = io.open(path, "rb")
        if f then
            local s = f:read("a")
            f:close()
            return s, path
        end
    end
    for _, dir in ipairs(dirs) do
        local d = io.open(dir, "r")   -- opening a directory succeeds on Linux; reading it is what fails
        if d then
            d:close()
            error(("packages/%s is here but has no %s"):format(package, rel), 2)
        end
    end
    io.stderr:write(("skipped: packages/%s/%s is not in this repository\n"):format(package, rel))
    T.skip("packages/" .. package .. " is not next to this package")
    return nil
end

-- The key of a combo when it is not one every layout has under that name, nil otherwise. Allowed: a
-- Latin letter, code:NN, a named key outside the main block (below, F1-F35, XF86*), the mouse and
-- switches. Anything else (a digit, punctuation, `eacute`) is the keysym of one layout: it never
-- fires where that key types something else or needs Shift (AZERTY digits), so defaults use code:NN.
local NAMED = {}
for name in ([[return tab escape space backspace delete insert home end page_up page_down prior next
    left right up down print pause scroll_lock menu caps_lock num_lock super_l super_r alt_l alt_r
    control_l control_r shift_l shift_r]]):gmatch("%S+") do NAMED[name] = true end
function T.layout_bound_key(combo)
    local key = combo:match("([^+]*)$"):match("^%s*(.-)%s*$")
    local k = key:lower()
    if k:match("^%a$") or k:match("^code:%d+$") or NAMED[k] or k:match("^f%d%d?$") or k:match("^xf86%w+$")
        or k:match("^mouse:%d+$") or k:match("^mouse_%a+$") or k:match("^switch:") then
        return nil
    end
    return key
end

-- Code binds that, in one of the layouts of keymaps.lua, land on a letter bound with the same
-- modifiers (both would fire), as "layout: code combo = letter combo", sorted.
local KEYMAPS = dofile(TESTS .. "/unit/keymaps.lua")
function T.layout_conflicts(binds)
    local function split(combo)
        local parts = {}
        for p in combo:gmatch("[^+]+") do parts[#parts + 1] = p:match("^%s*(.-)%s*$") end
        local key = table.remove(parts)
        for i, m in ipairs(parts) do parts[i] = m:upper() end
        table.sort(parts)
        return table.concat(parts, "+"), key
    end
    local letters, codes, out = {}, {}, {}
    for _, b in ipairs(binds) do
        local mods, key = split(b.combo)
        local code = tonumber(key:match("^code:(%d+)$"))
        if key:match("^%a$") then letters[mods .. "|" .. key:lower()] = b.combo end
        if code then codes[#codes + 1] = { mods = mods, code = code, combo = b.combo } end
    end
    for layout, map in pairs(KEYMAPS) do
        for _, c in ipairs(codes) do
            local other = map[c.code] and letters[c.mods .. "|" .. map[c.code]]
            if other then out[#out + 1] = ("%s: %s = %s"):format(layout, c.combo, other) end
        end
    end
    table.sort(out)
    return out
end

-- The accepted conflicts of tests/unit/layout_exceptions.lua, one sorted list, and the conflicts of
-- `binds` that are not among them.
T.layout_exceptions = {}
for _, group in ipairs(dofile(TESTS .. "/unit/layout_exceptions.lua")) do
    assert(type(group.reason) == "string" and group.reason ~= "", "layout_exceptions.lua: every group gives its reason")
    for _, line in ipairs(group) do T.layout_exceptions[#T.layout_exceptions + 1] = line end
end
table.sort(T.layout_exceptions)
function T.unaccepted_layout_conflicts(binds)
    local accepted, out = {}, {}
    for _, line in ipairs(T.layout_exceptions) do accepted[line] = true end
    for _, line in ipairs(T.layout_conflicts(binds)) do
        if not accepted[line] then out[#out + 1] = line end
    end
    return out
end

T.HOME = "/home/u"
T.CONFIG = T.HOME .. "/.config/hypr"
-- The state folder of the virtual account (XDG_STATE_HOME unset): where a data file for api.state_data goes.
T.STATE = T.HOME .. "/.local/state"

-- A hyprsim over the real package tree (read-only) with a virtual home. `opts.files` adds
-- virtual files; the entry is ~/.config/hypr/hyprland.lua requiring this package's hyprland.lua
-- unless `opts.main`/`opts.files` say otherwise.
function T.sim(opts)
    opts = opts or {}
    local files = {}
    files[T.CONFIG .. "/hyprland.lua"] = ('require("%s/hyprland")\n'):format(T.base)
    for p, c in pairs(opts.files or {}) do files[p] = c end
    local env = { HOME = T.HOME, PATH = "/usr/bin" }
    for k, v in pairs(opts.env or {}) do env[k] = v end
    local real = { T.base }
    for _, r in ipairs(opts.real or {}) do real[#real + 1] = r end
    return hyprsim.new({ env = env, files = files, dirs = opts.dirs, real = real, main = opts.main or (T.CONFIG .. "/hyprland.lua"), stubs = opts.stubs, plugins = opts.plugins, outputs = opts.outputs, workspaces = opts.workspaces, windows = opts.windows, active_workspace = opts.active_workspace })
end

-- A synthetic base at /sbase: the real lib/*.lua copied into the virtual filesystem, with a
-- hyprland.lua running `phases` (Lua source of the table) and any `modules` { [rel] = source }.
-- opts: files, env, dirs, real, main, prelude (Lua put before the entry's global declarations).
function T.synthetic(phases, modules, opts)
    opts = opts or {}
    local files = {}
    for _, lib in ipairs({ "core", "env", "apps", "rules", "binds", "consumers", "validate" }) do
        files["/sbase/lib/" .. lib .. ".lua"] = T.read(T.base .. "/lib/" .. lib .. ".lua")
    end
    files["/sbase/hyprland.lua"] = (opts.prelude or "") .. "global <const> *\nglobal hyprnux\n"
        .. 'hyprnux = require("/sbase/lib/core").new("/sbase")\nhyprnux.run(' .. phases .. ")\n"
    for rel, src in pairs(modules or {}) do files["/sbase/" .. rel] = src end
    files[T.CONFIG .. "/hyprland.lua"] = 'require("/sbase/hyprland")\n'
    for p, c in pairs(opts.files or {}) do files[p] = c end
    local env = { HOME = T.HOME, PATH = "/usr/bin" }
    for k, v in pairs(opts.env or {}) do env[k] = v end
    return hyprsim.new({ env = env, files = files, dirs = opts.dirs, real = opts.real or {}, main = opts.main or (T.CONFIG .. "/hyprland.lua") })
end

-- The step recorded for `id` (a path suffix) in the last load.
function T.step(sim, id)
    for _, s in ipairs(sim.G.hyprnux.steps) do
        if s.id:sub(-#id) == id then return s end
    end
    error("no step for " .. id, 2)
end

-- Hyprland's part for a window placed by dispatchers: applies the dispatches (the texts hyprsim
-- records) to `win`, a plain table { floating, at = { x, y }, size = { x, y } }. A float toggle flips
-- `floating`; a move sets `at`; an exact resize does what a bench Hyprland 0.57.2 does (the
-- drop-geometry scenario of the container bench): it keeps the CENTRE of the window, then rounds
-- the box edges half away from zero, so a box that straddles zero gains a pixel (a 640x400 window
-- at 49,13 resized to 925x1054 came out at -94,-314 926x1054).
local function round_away(v) return v < 0 and -math.floor(-v + 0.5) or math.floor(v + 0.5) end
function T.hyprland_apply(win, dispatched)
    for _, d in ipairs(dispatched) do
        if d == 'window.float{{action="toggle"}}' then
            win.floating = not win.floating
        elseif d:find("^window%.move") or d:find("^window%.resize") then
            local x, y = d:match("x=(-?%d+),y=(-?%d+)")
            x, y = tonumber(x), tonumber(y)
            if d:find("^window%.move") then
                win.at = { x = x, y = y }
            else
                local left, top = win.at.x + (win.size.x - x) / 2, win.at.y + (win.size.y - y) / 2
                local l, t = round_away(left), round_away(top)
                win.at = { x = l, y = t }
                win.size = { x = round_away(left + x) - l, y = round_away(top + y) - t }
            end
        end
    end
end

-- The same dispatches without the move that prepares the centred resize (a move, a resize, a
-- move: the first one goes): what a test that only cares where the window ends reads.
function T.without_premove(out)
    local res = {}
    for i, d in ipairs(out) do
        local pre = d:find("^window%.move") and out[i + 1] and out[i + 1]:find("^window%.resize")
            and out[i + 2] and out[i + 2]:find("^window%.move")
        if not pre then res[#res + 1] = d end
    end
    return res
end

local list = io.popen("ls -1 " .. ("'" .. HERE:gsub("'", "'\\''") .. "'") .. "/test_*.lua 2>/dev/null")
local files = {}
for line in list:lines() do files[#files + 1] = line end
list:close()
table.sort(files)

-- A file that fails to load, or declares no case without skipping, is one failure of its own.
local passed, failed, broken = 0, 0, {}
for _, f in ipairs(files) do
    T.current = f:match("[^/]+$")
    local before, skipped = #cases, #skips
    local ok, err = T.run_case(function() assert(loadfile(f))()(T) end)
    if not ok then
        broken[#broken + 1] = { label = T.current:gsub("%.lua$", ""), why = err }
    elseif #cases == before and #skips == skipped then
        broken[#broken + 1] = { label = T.current:gsub("%.lua$", ""), why = "declares no test" }
    end
end

for _, c in ipairs(cases) do
    local label = c.file:gsub("%.lua$", "") .. ": " .. c.name
    if not filter or label:find(filter, 1, true) then
        running = { label = label }
        local ok, err = T.run_case(c.fn)
        if not ok then
            failed = failed + 1
            print("FAIL " .. label .. "\n  " .. tostring(err):gsub("\n", "\n  "))
        elseif not running.skipped then
            passed = passed + 1
            print("PASS " .. label)
        end
        running = nil
    end
end
-- Last, so the tail run-all.sh keeps shows them.
for _, b in ipairs(broken) do
    failed = failed + 1
    print("FAIL " .. b.label .. "\n  " .. tostring(b.why):gsub("\n", "\n  "))
end
for _, s in ipairs(skips) do print("SKIP " .. s.label .. ": " .. s.why) end
print(("%d passed, %d failed, %d skipped"):format(passed, failed, #skips))
os.exit(failed == 0 and 0 or 1)
