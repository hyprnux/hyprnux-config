global <const> *
-- Generates hyprland/defaults/binds/catalog.lua from shortcuts.d/hyprnux-configs.json, the source
-- of truth for the Hyprnux binds (Settings › Shortcuts reads the JSON, the base binds the Lua).
--   lua tools/gen-catalog.lua            check the JSON, write catalog.lua
--   lua tools/gen-catalog.lua --check    exit 1 when catalog.lua is not what the JSON gives
--   lua tools/gen-catalog.lua --stdout   print it
-- loadfile("tools/gen-catalog.lua")("--module") returns { decode, check, render, generate, has_icons } for tests.

local mode = ...
local HERE = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or "."
local PKG = HERE:match("^(.*)/[^/]*$") or (HERE == "." and "..") or "."
local JSON = PKG .. "/shortcuts.d/hyprnux-configs.json"
local OUT = PKG .. "/hyprland/defaults/binds/catalog.lua"
-- Commands of this package are written with their installed path in the JSON (what Settings
-- runs); the generated catalog runs them from wherever the base is loaded (a dev checkout too).
local INSTALLED = "/usr/share/hyprnux/hyprland"
-- The icon names a catalog may give (`icon`): the shell's Phosphor map, the names it draws. The shell is next to this
-- package (a build tree, a checkout that holds both in packages/), or in the packages folder of the checkout around it, three folders up
-- (this package is one folder deeper in the hyprnux-config component); a copy of this package alone has none.
-- Lua comments with `--`, which the package tooling does not read as a declaration: the next line sits in a block.
--[[
# hyprnux-inputs: packages/hyprnux-shell/assets/icons/phosphor.json -- the shell's Phosphor icon map, the names a catalog may give
]]
local ICON_FILES = {
    PKG .. "/../hyprnux-shell/assets/icons/phosphor.json",
    PKG .. "/../../../packages/hyprnux-shell/assets/icons/phosphor.json",
}
-- The catalog's translations: a `shortLabel` key must resolve in each of them.
local LOCALES = { en = PKG .. "/settings.d/hyprnux-configs/locales/en.json", fr = PKG .. "/settings.d/hyprnux-configs/locales/fr.json" }

local binds = assert(loadfile(PKG .. "/hyprland/lib/binds.lua"))()
local IS_FLAG = {}
for _, f in ipairs(binds.FLAGS) do IS_FLAG[f] = true end
local IS_ROLE = {}
for _, r in ipairs(assert(loadfile(PKG .. "/hyprland/lib/apps.lua"))().ROLES) do IS_ROLE[r] = true end

local M = {}

------------------------------------------------------------------ JSON
local ARRAYS = setmetatable({}, { __mode = "k" })   -- tables decoded from a JSON array
local LITERALS = { { "true", true }, { "false", false }, { "null", nil } }

function M.decode(s)
    local pos = 1
    local function fail(msg) error(("JSON: %s at byte %d"):format(msg, pos), 0) end
    local function ws() pos = s:find("[^ \t\r\n]", pos) or #s + 1 end
    local ESC = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
    local function str()
        local out = {}
        pos = pos + 1
        while true do
            local c = s:sub(pos, pos)
            if c == "" then fail("unterminated string") end
            if c == '"' then pos = pos + 1; return table.concat(out) end
            if c == "\\" then
                local e = s:sub(pos + 1, pos + 1)
                if ESC[e] then
                    out[#out + 1], pos = ESC[e], pos + 2
                elseif e == "u" then
                    local cp = tonumber(s:sub(pos + 2, pos + 5), 16) or fail("bad \\u escape")
                    pos = pos + 6
                    if cp >= 0xD800 and cp <= 0xDBFF and s:sub(pos, pos + 1) == "\\u" then
                        local lo = tonumber(s:sub(pos + 2, pos + 5), 16) or fail("bad \\u escape")
                        cp, pos = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00), pos + 6
                    end
                    out[#out + 1] = utf8.char(cp)
                else
                    fail("bad escape")
                end
            elseif c:byte() < 0x20 then
                fail("control character in string")
            else
                -- c is none of '"', '\\', 0x00-0x1F, so the first stop is past pos: pos always advances.
                -- (Not %c: it also matches 0x7F, which JSON allows raw, and the scan would never move.)
                local stop = s:find('["\\\0-\31]', pos + 1) or #s + 1
                out[#out + 1], pos = s:sub(pos, stop - 1), stop
            end
        end
    end
    local value
    local function list(open, close, item)
        local t = {}
        pos = pos + 1
        ws()
        if s:sub(pos, pos) == close then pos = pos + 1; return t end
        while true do
            item(t)
            ws()
            local d = s:sub(pos, pos)
            pos = pos + 1
            if d == close then return t end
            if d ~= "," then fail("expected ',' or '" .. close .. "' after " .. open) end
        end
    end
    function value()
        ws()
        local c = s:sub(pos, pos)
        if c == "{" then
            return list("{", "}", function(t)
                ws()
                if s:sub(pos, pos) ~= '"' then fail("expected a key") end
                local k = str()
                ws()
                if s:sub(pos, pos) ~= ":" then fail("expected ':'") end
                pos = pos + 1
                t[k] = value()
            end)
        elseif c == "[" then
            local t = list("[", "]", function(t) t[#t + 1] = value() end)
            ARRAYS[t] = true
            return t
        elseif c == '"' then
            return str()
        end
        for _, lit in ipairs(LITERALS) do
            if s:sub(pos, pos + #lit[1] - 1) == lit[1] then
                pos = pos + #lit[1]
                return lit[2]
            end
        end
        local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
        if not num or num == "-" then fail("unexpected '" .. c .. "'") end
        pos = pos + #num
        return math.tointeger(tonumber(num)) or tonumber(num) or fail("bad number")
    end
    local v = value()
    ws()
    if pos <= #s then fail("trailing data") end
    return v
end

------------------------------------------------------------------ checks
local TOP = { source = true, actions = true, families = true }
-- `essential`: the shortcut memo shows it first; `icon`: the Phosphor icon its tile shows;
-- `shortLabel`: the one-line label, with its verb, of that tile. The shell reads them from the JSON;
-- catalog.lua keeps them so both stay the same data, and binding ignores them.
local ACTION_FIELDS = { id = true, label = true, description = true, dispatch = true, app = true, global = true,
    flags = true, defaults = true, kind = true, essential = true, icon = true, shortLabel = true }
local FAMILY_FIELDS = { id = true, label = true, description = true, editable = true, members = true, essential = true,
    icon = true, shortLabel = true }

-- The translation of `key` ("a.b.c") in each locale, nil where it is missing; read once.
local locales
local function translations(key)
    if not locales then
        locales = {}
        for lang, path in pairs(LOCALES) do
            local f = io.open(path, "rb")
            if not f then error("no locale file at " .. path, 0) end
            locales[lang] = M.decode(f:read("a"))
            f:close()
        end
    end
    local out = {}
    for lang, tree in pairs(locales) do
        local v = tree
        for part in key:gmatch("[^.]+") do v = type(v) == "table" and v[part] or nil end
        out[lang] = type(v) == "string" and v or nil
    end
    return out
end

-- The path of the shell's icon map, or nil when hyprnux-shell is in neither place. A shell folder that is there
-- without the map is an error: a rename must not turn the check green and empty.
local function find_icon_map()
    for _, path in ipairs(ICON_FILES) do
        local f = io.open(path, "rb")
        if f then
            f:close()
            return path
        end
    end
    for _, path in ipairs(ICON_FILES) do
        local shell = path:match("^(.*)/assets/icons/[^/]*$")
        local d = io.open(shell, "r")   -- opening a directory succeeds on Linux; reading it is what fails
        if d then
            d:close()
            error("no icon list at " .. path .. " (hyprnux-shell is there but has no such file)", 0)
        end
    end
    return nil
end

-- The names of the shell's icon map, read once, when a catalog first gives an icon; false when the shell is not there.
local icon_names, said_no_icons
local function load_icons()
    if icon_names == nil then
        local path = find_icon_map()
        if path then
            local f = assert(io.open(path, "rb"))
            local map = M.decode(f:read("a"))
            f:close()
            icon_names = type(map) == "table" and type(map.icons) == "table" and map.icons or {}
        else
            icon_names = false
        end
    end
    return icon_names
end

-- Whether the shell's icon map is there to check the names of the icons against; a test that expects a refusal of
-- an unknown name asks first.
function M.has_icons()
    return load_icons() ~= false
end

-- Without the map the check of the names is left out, said once on stderr, and an icon still has to be a string.
local function is_icon(name)
    local names = load_icons()
    if not names then
        if not said_no_icons then
            said_no_icons = true
            io.stderr:write("skipped: packages/hyprnux-shell/assets/icons/phosphor.json is not in this repository\n")
        end
        return type(name) == "string"
    end
    return type(name) == "string" and names[name] ~= nil
end

-- Every problem in `cat` (a decoded catalog), as "<id>: <what>" lines; empty when it is fine.
function M.check(cat)
    local problems = {}
    local function bad(id, msg) problems[#problems + 1] = ("%s: %s"):format(tostring(id), msg) end
    if cat.source ~= "hyprnux-configs" then bad("source", 'must be "hyprnux-configs"') end
    for k in pairs(cat) do
        if not TOP[k] then bad(k, "unknown top-level field") end
    end
    local ids, combos = {}, {}
    local function common(e, fields)
        if type(e.id) ~= "string" or not e.id:match("^%l[%w]*$") then bad(e.id, "id must be a camelCase word") end
        if ids[e.id] then bad(e.id, "duplicate id") end
        if e.id == "short" then bad(e.id, "id 'short' is taken by the short labels (configs.shortcuts.short)") end
        ids[e.id] = true
        for k in pairs(e) do
            if not fields[k] then bad(e.id, "unknown field '" .. tostring(k) .. "'") end
        end
        if e.label ~= "$configs.shortcuts." .. tostring(e.id) then bad(e.id, "label must be $configs.shortcuts." .. tostring(e.id)) end
        if e.essential ~= nil and e.essential ~= true then bad(e.id, "essential must be true or absent") end
        if e.essential == true and e.shortLabel == nil then bad(e.id, "an essential entry needs a shortLabel") end
        if e.shortLabel ~= nil then
            local want = "$configs.shortcuts.short." .. tostring(e.id)
            if e.shortLabel ~= want then
                bad(e.id, "shortLabel must be " .. want)
            else
                local t = translations(want:sub(2))
                for _, lang in ipairs({ "en", "fr" }) do
                    if not t[lang] then bad(e.id, "shortLabel: no " .. lang .. " translation for " .. want:sub(2)) end
                end
            end
        end
        if e.icon ~= nil and not is_icon(e.icon) then
            bad(e.id, "unknown icon '" .. tostring(e.icon) .. "' (hyprnux-shell assets/icons/phosphor.json)")
        end
        if not binds.valid_description(e.description) then
            bad(e.id, "description must be 'Category: label', Category one of " .. table.concat(binds.CATEGORIES, ", "))
        end
    end
    -- A combo is used once across every action default and family member of the catalog.
    local function claim(owner, combo)
        local text, key = binds.normalize(combo)
        if not text then bad(owner, key); return nil end
        if combos[key] then bad(owner, ("'%s' is already used by %s"):format(combo, combos[key])) end
        combos[key] = combos[key] or owner
        return key
    end
    for _, a in ipairs(type(cat.actions) == "table" and cat.actions or {}) do
        common(a, ACTION_FIELDS)
        local kinds = (a.dispatch ~= nil and 1 or 0) + (a.app ~= nil and 1 or 0) + (a.global ~= nil and 1 or 0)
        if kinds ~= 1 then bad(a.id, "needs exactly one of dispatch, app, global") end
        if a.dispatch ~= nil and (type(a.dispatch) ~= "table" or type(a.dispatch.fn) ~= "string") then
            bad(a.id, "dispatch must be { fn, args? }")
        end
        if a.app ~= nil and not IS_ROLE[a.app] then
            bad(a.id, "unknown app role '" .. tostring(a.app) .. "' (lib/apps.lua ROLES)")
        end
        -- The base binds this catalog itself, and binds no kind (lib/binds.lua skips those).
        if a.kind ~= nil then bad(a.id, "kind '" .. tostring(a.kind) .. "' would never be bound by the base") end
        local seen = {}
        for _, f in ipairs(type(a.flags) == "table" and a.flags or {}) do
            if not IS_FLAG[f] then bad(a.id, "unknown flag '" .. tostring(f) .. "'") end
            if seen[f] then bad(a.id, "flag '" .. tostring(f) .. "' twice") end
            seen[f] = true
        end
        if type(a.defaults) ~= "table" then bad(a.id, "defaults must be a list (may be empty)") end
        for _, combo in ipairs(type(a.defaults) == "table" and a.defaults or {}) do claim(a.id, combo) end
    end
    for _, fam in ipairs(type(cat.families) == "table" and cat.families or {}) do
        common(fam, FAMILY_FIELDS)
        local _, holes = tostring(fam.description):gsub("{n}", "")
        if holes ~= 1 then bad(fam.id, "description must contain {n} exactly once") end
        if fam.editable ~= nil and type(fam.editable) ~= "boolean" then bad(fam.id, "editable must be true or false") end
        if fam.editable == true then bad(fam.id, "editable families are not supported (Settings drops them)") end
        local members = type(fam.members) == "table" and fam.members or {}
        if #members < 2 then bad(fam.id, "members must list at least 2 (Settings drops a smaller family)") end
        local mods, ns = nil, {}
        for _, m in ipairs(members) do
            if math.type(m.n) ~= "integer" or m.n < 1 then bad(fam.id, "member n must be a positive integer") end
            if ns[m.n] then bad(fam.id, "member n = " .. tostring(m.n) .. " twice") end
            ns[m.n] = true
            local key = type(m.combo) == "string" and claim(fam.id, m.combo)
            local mask = key and key:match("^(%d+):")
            if mask then
                mods = mods or mask
                if mask ~= mods then bad(fam.id, "every member must use the same modifiers ('" .. m.combo .. "')") end
            elseif type(m.combo) ~= "string" then
                bad(fam.id, "member combo must be a string")
            end
        end
    end
    return problems
end

------------------------------------------------------------------ Lua output
local function scalar(v)
    if type(v) == "string" then return ("%q"):format(v) end
    if math.type(v) == "float" then
        local s = ("%.17g"):format(v)
        return s:find("[%.eEn]") and s or s .. ".0"
    end
    return tostring(v)
end

local function lua_value(v)
    if type(v) ~= "table" then return scalar(v) end
    local parts = {}
    if ARRAYS[v] then
        for _, x in ipairs(v) do parts[#parts + 1] = lua_value(x) end
    else
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        table.sort(keys)
        for _, k in ipairs(keys) do
            local key = k:match("^[%a_][%w_]*$") and k or ("[" .. scalar(k) .. "]")
            parts[#parts + 1] = key .. " = " .. lua_value(v[k])
        end
    end
    if #parts == 0 then return "{}" end
    return "{ " .. table.concat(parts, ", ") .. " }"
end

-- An exec_cmd naming one of this package's installed files runs it from hyprnux.base instead.
local function args_value(d)
    local args = d.args
    if d.fn == "exec_cmd" and type(args) == "string" and args:sub(1, #INSTALLED + 1) == INSTALLED .. "/" then
        return ("base(%q)"):format(args:sub(#INSTALLED + 1)), true
    end
    return lua_value(args), false
end

function M.render(cat)
    local body, uses_base = {}, false
    local function line(indent, s) body[#body + 1] = (" "):rep(indent) .. s end
    local function field(name, v) line(12, ("%s = %s,"):format(name, v)) end
    line(4, "actions = {")
    for _, a in ipairs(cat.actions) do
        line(8, "{")
        field("id", scalar(a.id))
        if a.label then field("label", scalar(a.label)) end
        if a.description then field("description", scalar(a.description)) end
        if a.essential then field("essential", "true") end
        if a.icon then field("icon", scalar(a.icon)) end
        if a.shortLabel then field("shortLabel", scalar(a.shortLabel)) end
        if a.kind then field("kind", scalar(a.kind)) end
        if a.global then field("global", scalar(a.global)) end
        if a.app then field("app", scalar(a.app)) end
        if a.dispatch then
            local d = "{ fn = " .. scalar(a.dispatch.fn)
            if a.dispatch.args ~= nil then
                local args, b = args_value(a.dispatch)
                uses_base = uses_base or b
                d = d .. ", args = " .. args
            end
            field("dispatch", d .. " }")
        end
        if a.flags and #a.flags > 0 then field("flags", lua_value(a.flags)) end
        field("defaults", lua_value(a.defaults or {}))
        line(8, "},")
    end
    line(4, "},")
    line(4, "families = {")
    for _, fam in ipairs(cat.families or {}) do
        line(8, "{")
        field("id", scalar(fam.id))
        field("label", scalar(fam.label))
        field("description", scalar(fam.description))
        if fam.essential then field("essential", "true") end
        if fam.icon then field("icon", scalar(fam.icon)) end
        if fam.shortLabel then field("shortLabel", scalar(fam.shortLabel)) end
        field("editable", tostring(fam.editable == true))
        line(12, "members = {")
        for _, m in ipairs(fam.members) do line(16, ("{ n = %d, combo = %s },"):format(m.n, scalar(m.combo))) end
        line(12, "},")
        line(8, "},")
    end
    line(4, "},")
    local head = {
        "global <const> *",
        "-- Generated by tools/gen-catalog.lua from shortcuts.d/hyprnux-configs.json. Do not edit:",
        "-- change the JSON, then run `lua tools/gen-catalog.lua`.",
    }
    if uses_base then
        head[#head + 1] = "-- Commands under " .. INSTALLED .. "/ run from the copy of the base being loaded."
        head[#head + 1] = "local function base(path)"
        head[#head + 1] = "    local dir = hyprnux.base"
        head[#head + 1] = [[    if dir:find("[^%w/%._%-]") then dir = "'" .. dir:gsub("'", "'\\''") .. "'" end]]
        head[#head + 1] = "    return dir .. path"
        head[#head + 1] = "end"
    end
    head[#head + 1] = ""
    head[#head + 1] = "return {"
    head[#head + 1] = "    source = " .. scalar(cat.source) .. ","
    return table.concat(head, "\n") .. "\n" .. table.concat(body, "\n") .. "\n}\n"
end

-- JSON text -> catalog.lua text, or nil and the problems.
function M.generate(text)
    local ok, cat = pcall(M.decode, text)
    if not ok then return nil, { cat } end
    if type(cat) ~= "table" or type(cat.actions) ~= "table" then return nil, { "expected { source, actions, families? }" } end
    local problems = M.check(cat)
    if #problems > 0 then return nil, problems end
    return M.render(cat)
end

if mode == "--module" then return M end

local function read(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("a")
    f:close()
    return s
end

local out, problems = M.generate(read(JSON))
if not out then
    io.stderr:write("gen-catalog: " .. JSON .. ":\n  " .. table.concat(problems, "\n  ") .. "\n")
    os.exit(1)
end
if mode == "--stdout" then
    io.write(out)
elseif mode == "--check" then
    local f = io.open(OUT, "rb")
    local current = f and f:read("a")
    if f then f:close() end
    if current ~= out then
        io.stderr:write("gen-catalog: " .. OUT .. " is out of date: run `lua tools/gen-catalog.lua`\n")
        os.exit(1)
    end
    print("gen-catalog: catalog.lua matches the JSON")
elseif mode == nil then
    local f = assert(io.open(OUT, "wb"))
    f:write(out)
    f:close()
    print("gen-catalog: wrote " .. OUT)
else
    io.stderr:write("usage: lua tools/gen-catalog.lua [--check | --stdout]\n")
    os.exit(2)
end
