global <const> *
-- The checks lib/input and lib/gestures run on Settings' data files, and the helpers their problem
-- texts and hl.config calls share. Pure functions: nothing here reads, writes or calls hl.

local M = {}

function M.finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
local finite = M.finite
function M.number(lo, hi) return function(v) return finite(v) and v >= lo and v <= hi end end
function M.integer(lo, hi) return function(v) return finite(v) and v == math.floor(v) and v >= lo and v <= hi end end
function M.boolean(v) return type(v) == "boolean" end
-- A string of 1 to `max` UTF-8 characters with no control byte (0x00-0x1F, 0x7F).
function M.text(max)
    return function(v)
        if type(v) ~= "string" or v:find("[\0-\31\127]") then return false end
        local n = utf8.len(v)
        return n ~= nil and n >= 1 and n <= max
    end
end
-- A closed list of words, matched exactly.
function M.enum(map) return function(v) return type(v) == "string" and map[v] ~= nil end end
-- A table whose keys are exactly 1..n.
function M.is_list(t)
    if type(t) ~= "table" then return false end
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n == #t
end

-- What a problem says a boolean key expects.
M.BOOL = "true or false"

-- The keys of `t` in a stable order, whatever their types.
function M.sorted_keys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

-- A key or name as problems show it: control bytes as '?', at most 60 bytes.
function M.show(v)
    v = tostring(v):gsub("[\0-\31\127]", "?")
    return #v > 60 and v:sub(1, 57) .. "..." or v
end

-- { input = { touchpad = { x = v } } } from flat "input.touchpad.x" keys, for hl.config.
function M.nest(flat)
    local out = {}
    for key, v in pairs(flat) do
        local at = out
        for part, dot in key:gmatch("([^.]+)(%.?)") do
            if dot == "." then
                at[part] = at[part] or {}
                at = at[part]
            else
                at[part] = v
            end
        end
    end
    return out
end

return M
