-- Runs the Hyprnux base's own input consumer (hyprnux-configs' hyprland/lib/input.lua, as it is in
-- the checkout) over a fake machine, for Settings' tests (src/pointing/tests.rs): the chunks
-- Settings hands `hyprctl repl` and `hyprctl eval`, one after the other, as Hyprland would run them,
-- with what each gives Hyprland and what it answers. Nothing is written, nothing runs but Lua.
--   lua5.5 real-consumer.lua BASE FILES INPUT CHUNK...
-- BASE: the base's hyprland/ folder. FILES: a Lua data file returning { [path] = text }, the
-- machine's /proc/bus/input/devices, /sys/class/input/eventN/dev and /run/udev/data files, and the
-- person's config under /config/hypr (custom.lua...). INPUT: the input.lua the session loaded, or
-- "-" for none. Each CHUNK: a file holding one chunk. Prints `load: <problems, " | " apart>`, then
-- for each chunk the hl calls it made (`call: config <key>=<value> ...` sorted, `call: device
-- name=<name> <field>=<value> ...` sorted) and `reply: <its answer, newlines as \n>`.
-- The consumer belongs to hyprnux-configs; Settings' tests only run it.

local base, files_path, input_path = arg[1], arg[2], arg[3]
local files = assert(loadfile(files_path, "t", {}))()

local calls = {}
local function flat(prefix, t, out)
    for k, v in pairs(t) do
        if type(v) == "table" then flat(prefix .. k .. ".", v, out)
        else out[#out + 1] = prefix .. tostring(k) .. "=" .. (type(v) == "string" and ("%q"):format(v) or tostring(v)) end
    end
    return out
end
local hl = {
    config = function(t)
        local out = flat("", t, {})
        table.sort(out)
        calls[#calls + 1] = "config " .. table.concat(out, " ")
    end,
    device = function(t)
        local out = {}
        for k, v in pairs(t) do
            if k ~= "name" then out[#out + 1] = tostring(k) .. "=" .. (type(v) == "string" and ("%q"):format(v) or tostring(v)) end
        end
        table.sort(out)
        calls[#calls + 1] = "device name=" .. ("%q"):format(tostring(t.name)) .. " " .. table.concat(out, " ")
    end,
}
local env = setmetatable({ hl = hl, require = function(name) return dofile(name .. ".lua") end }, { __index = _G })
local I = assert(loadfile(base .. "/lib/input.lua", "t", env))()
local api = { base = base, config = "/config/hypr",
    report = function() end, relist_errors = function() end, once = function() return true end }
local inst = I.new(api, { read = function(path, max)
    local s = files[path]
    return s and max and s:sub(1, max) or s
end })

if input_path ~= "-" then
    local data = assert(loadfile(input_path, "t", {}))()
    print("load: " .. table.concat(inst.load(data), " | "))
    for _, c in ipairs(calls) do print("call: " .. c) end
    calls = {}
end

local hyprnux = { input = { live = function(t) return inst.live(t) end, rescan = function() return inst.rescan() end } }
for i = 4, #arg do
    local f = assert(io.open(arg[i], "r"))
    local text = f:read("a")
    f:close()
    local chunk, err = load(text, "chunk", "t", { hyprnux = hyprnux, hl = hl, tostring = tostring })
    local reply
    if not chunk then
        reply = "syntax: " .. tostring(err)
    else
        local ok, r = pcall(chunk)
        reply = ok and tostring(r) or ("error: " .. tostring(r))
    end
    for _, c in ipairs(calls) do print("call: " .. c) end
    calls = {}
    print("reply: " .. reply:gsub("\n", "\\n"))
end
