global <const> *
-- custom.lua: what it sets, read from its text, never run, so that lib/input and lib/gestures
-- leave those settings to it. The scan finds every hl.config and hl.device call written as
-- `hl.config(...)`/`hl.config{...}` in ~/.config/hypr/custom.lua and in
-- the files it requires with a literal name under custom/ ("custom.x", "custom/x"), recursively, at
-- most 32 files of 256 KiB. It records the option paths of a literal table argument (nested tables
-- and ["a.b"] keys followed), and each hl.device's literal name with the fields it sets.
-- Limits, all on the safe side (it may see more than custom.lua sets, never less, for code written
-- as above): a call inside a condition, a loop or a function counts as made; an argument that is
-- not a table constructor, or a computed key, counts as everything below that point (an hl.device
-- whose name is not a plain string literal counts for every device). It does not see a call made
-- through an alias (`local c = hl.config`), from a file required by a computed name or from outside
-- custom/, or a table built elsewhere and passed by name at a deeper level than the call. A file
-- too large, or more files than the limit, count as setting everything.

local M = {}

local SCAN_BYTES, SCAN_FILES = 256 * 1024, 32
local OPEN_WORDS = { ["function"] = true, ["if"] = true, ["do"] = true, ["repeat"] = true }
local CLOSE_WORDS = { ["end"] = true, ["until"] = true }

local function tokens(src)
    local out, i, n = {}, 1, #src
    while i <= n do
        local c = src:sub(i, i)
        if c:find("^%s") then
            i = src:find("[^%s]", i) or n + 1
        elseif src:sub(i, i + 1) == "--" then
            local eq = src:match("^%[(=*)%[", i + 2)
            local e
            if eq then e = select(2, src:find("]" .. eq .. "]", i + 2, true)) else e = src:find("\n", i, true) end
            i = (e or n) + 1
        elseif c == "[" and src:find("^%[=*%[", i) then
            local eq = src:match("^%[(=*)%[", i)
            local s = i + #eq + 2
            local e1, e2 = src:find("]" .. eq .. "]", s, true)
            out[#out + 1] = { t = "str", v = src:sub(s, (e1 or n + 1) - 1) }
            i = (e2 or n) + 1
        elseif c == '"' or c == "'" then
            local j, esc = i + 1, false
            while true do
                j = src:find("[\\\n" .. c .. "]", j)
                if not j or src:sub(j, j) ~= "\\" then break end
                esc, j = true, j + 2
            end
            j = j or n + 1
            out[#out + 1] = { t = "str", v = src:sub(i + 1, j - 1), esc = esc }
            i = j + 1
        elseif c:find("^[%a_]") then
            local w = src:match("^[%w_]+", i)
            out[#out + 1] = { t = "id", v = w }
            i = i + #w
        elseif c:find("^%d") then
            i = i + #src:match("^[%w%.]+", i)
            out[#out + 1] = { t = "num" }
        else
            out[#out + 1] = { t = "p", v = c }
            i = i + 1
        end
    end
    return out
end

local function is_p(tk, v) return tk ~= nil and tk.t == "p" and tk.v == v end

-- The index of the token that ends the expression starting at i: a ',' or ';' or the closing
-- bracket of the enclosing level (not consumed).
local function skip_value(tk, i)
    local depth = 0
    while i <= #tk do
        local t = tk[i]
        if t.t == "p" then
            if t.v == "(" or t.v == "{" or t.v == "[" then depth = depth + 1
            elseif t.v == ")" or t.v == "}" or t.v == "]" then
                if depth == 0 then return i end
                depth = depth - 1
            elseif (t.v == "," or t.v == ";") and depth == 0 then return i end
        elseif t.t == "id" then
            if OPEN_WORDS[t.v] then depth = depth + 1 elseif CLOSE_WORDS[t.v] then depth = depth - 1 end
        end
        i = i + 1
    end
    return i
end

local parse_table
local function parse_value(tk, i)
    if is_p(tk[i], "{") then
        local node, j = parse_table(tk, i)
        return node, skip_value(tk, j)
    end
    local j = skip_value(tk, i)
    if j == i + 1 and tk[i].t == "str" and not tk[i].esc then return { kind = "str", v = tk[i].v }, j end
    return { kind = "expr" }, j
end

-- The table constructor at tk[i] ('{') as { kind = "table", entries = { { key, value } } }: key is
-- a string, nil (computed) or false (positional). Returns the index after its '}'.
function parse_table(tk, i)
    local node = { kind = "table", entries = {} }
    i = i + 1
    while i <= #tk and not is_p(tk[i], "}") do
        if is_p(tk[i], ",") or is_p(tk[i], ";") then
            i = i + 1
        else
            local t, key, vi = tk[i], false, i
            if t.t == "id" and is_p(tk[i + 1], "=") and not is_p(tk[i + 2], "=") then
                key, vi = t.v, i + 2
            elseif is_p(t, "[") and tk[i + 1] and tk[i + 1].t == "str" and not tk[i + 1].esc and is_p(tk[i + 2], "]")
                and is_p(tk[i + 3], "=") then
                key, vi = tk[i + 1].v, i + 4
            elseif is_p(t, "[") then
                local close = skip_value(tk, i + 1)
                if is_p(tk[close + 1], "=") then key, vi = nil, close + 2 end
            end
            local value
            value, i = parse_value(tk, vi)
            node.entries[#node.entries + 1] = { key = key, value = value }
            if i == vi then i = i + 1 end   -- a stray token: never loop on it
        end
    end
    return node, i + 1
end

-- The literal module names `src` requires.
local function requires(tk)
    local out = {}
    for i, t in ipairs(tk) do
        if t.t == "id" and t.v == "require" and not is_p(tk[i - 1], ".") then
            local s = tk[i + 1]
            if is_p(s, "(") and is_p(tk[i + 3], ")") then s = tk[i + 2] end
            if s and s.t == "str" and not s.esc then out[#out + 1] = s.v end
        end
    end
    return out
end

-- What custom.lua sets: { all, config = { path }, devices = { [name or "*"] = { all, fields } } }.
function M.scan(read, config_dir)
    local found = { config = {}, devices = {} }
    local function device(name)
        found.devices[name] = found.devices[name] or { fields = {} }
        return found.devices[name]
    end
    local function walk(node, prefix)
        for _, e in ipairs(node.entries) do
            if e.key == nil then
                found.config[#found.config + 1] = prefix
            elseif e.key ~= false then
                local path = prefix == "" and e.key or prefix .. "." .. e.key
                if e.value.kind == "table" then walk(e.value, path) else found.config[#found.config + 1] = path end
            end
        end
    end
    local function call(tk, i, fn)
        local arg = is_p(tk[i], "(") and i + 1 or i
        local node = is_p(tk[arg], "{") and parse_table(tk, arg) or nil
        if fn == "config" then
            if node then walk(node, "") else found.config[#found.config + 1] = "" end
            return
        end
        local name, fields, all = nil, {}, node == nil
        for _, e in ipairs(node and node.entries or {}) do
            if e.key == "name" then
                name = e.value.kind == "str" and e.value.v or nil
            elseif e.key == nil then
                all = true
            elseif e.key then
                fields[e.key] = true
            end
        end
        local d = device(name or "*")
        d.all = d.all or all
        for f in pairs(fields) do d.fields[f] = true end
    end

    local queue, seen, files = { config_dir .. "/custom.lua" }, {}, 0
    while #queue > 0 do
        local path = table.remove(queue, 1)
        if not seen[path] then
            seen[path] = true
            local src = read(path, SCAN_BYTES + 1)
            if src then
                files = files + 1
                if files > SCAN_FILES or #src > SCAN_BYTES then
                    found.all = true
                    return found
                end
                local tk = tokens(src)
                for i, t in ipairs(tk) do
                    if t.t == "id" and t.v == "hl" and is_p(tk[i + 1], ".") and tk[i + 2] and tk[i + 2].t == "id"
                        and (tk[i + 2].v == "config" or tk[i + 2].v == "device") then
                        if is_p(tk[i + 3], "(") or is_p(tk[i + 3], "{") then
                            call(tk, i + 3, tk[i + 2].v)
                        elseif tk[i + 2].v == "config" then
                            found.config[#found.config + 1] = ""   -- passed around: anything
                        else
                            device("*").all = true
                        end
                    end
                end
                for _, name in ipairs(requires(tk)) do
                    local rel = name:find("/", 1, true) and name or name:gsub("%.", "/")
                    if rel:find("^custom/[%w_%-/]+$") and not rel:find("//", 1, true) then
                        queue[#queue + 1] = config_dir .. "/" .. rel .. ".lua"
                        queue[#queue + 1] = config_dir .. "/" .. rel .. "/init.lua"
                    end
                end
            end
        end
    end
    return found
end

-- Guards over a scan: does custom.lua set option `key`, field `field` of device `name`, or name it at all.
function M.guard(found)
    local g = {}
    function g.option(key)
        if found.all then return true end
        for _, p in ipairs(found.config) do
            if p == "" or key == p or key:sub(1, #p + 1) == p .. "." then return true end
        end
        return false
    end
    function g.field(name, field)
        if found.all then return true end
        for _, d in ipairs({ found.devices[name], found.devices["*"] }) do
            if d and (d.all or d.fields[field]) then return true end
        end
        return false
    end
    function g.named(name) return found.all or found.devices[name] ~= nil or found.devices["*"] ~= nil end
    return g
end

-- The guards over one scan of custom.lua with `read(path, max)` (lib/pointing's file reader).
-- Without a reader custom.lua cannot be read and counts as setting everything; the second value
-- then says so, for the caller to report.
function M.read_guard(read, config_dir)
    if type(read) ~= "function" then
        return M.guard({ all = true, config = {}, devices = {} }), "lib/pointing is missing: custom.lua is not read"
    end
    return M.guard(M.scan(read, config_dir))
end

return M
