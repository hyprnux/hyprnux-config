-- The hidden-windows rescue: defaults/binds/hidden.lua. SUPER + SHIFT + H moves every window of the
-- special workspace the shell's dock hides windows in to the active workspace of the focused screen,
-- from Hyprland's own config alone (the base is loaded here without the shell). The windows and the
-- active workspace are plain fixtures of hyprsim (opts.windows, opts.active_workspace): a window's
-- workspace reaches the config as a workspace handle, as in Hyprland.
local KEY = "SUPER + SHIFT + H"
local HIDDEN = "special:hyprnux-hidden"

return function(T)
    local function outputs()
        return {
            { name = "eDP-1", description = "BOE 0x0BCA", physical_width = 300, physical_height = 190, dpms_status = true },
            { name = "DP-1", description = "Dell U2723QE", physical_width = 600, physical_height = 340, dpms_status = true },
        }
    end
    local function hidden(monitor) return { id = -98, name = HIDDEN, special = true, monitor = monitor } end
    local function ordinary(n, monitor) return { id = n, name = tostring(n), monitor = monitor } end
    local function window(address, workspace) return { address = address, mapped = true, class = "foot", workspace = workspace } end
    local function move(workspace, address)
        return ('window.move{{follow=false,window="address:%s",workspace=%s}}'):format(address, workspace)
    end

    local function new(windows, active)
        local sim = T.sim({ outputs = outputs(), windows = windows, active_workspace = active or ordinary(3, "DP-1") })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.runtime_errors(), {})
        return sim
    end
    -- What one press dispatched.
    local function press(sim)
        local n = #sim.dispatched()
        T.eq(sim.press(KEY), { "function" }, "one bind on the key")
        local out = {}
        for i = n + 1, #sim.dispatched() do out[#out + 1] = sim.dispatched()[i] end
        T.eq(sim.runtime_errors(), {})
        return out
    end

    T.test("hidden rescue: SUPER + SHIFT + H is a Window bind of the base, SUPER + H is never bound", function()
        local sim = new({})
        local found
        for _, b in ipairs(sim.binds()) do
            T.ok(b.key ~= "SUPER + H", "SUPER + H is kept for voice dictation")
            if b.key == KEY then found = b end
        end
        T.ok(found, KEY .. " is bound by the base alone")
        T.eq(found.description, "Window: Show every hidden window")
        T.eq(found.dispatcher, "function")
        T.eq(sim.G.hyprnux.lib.binds.conflicts(), {})
        T.eq(sim.G.hyprnux.lib.binds.combos("hyprnux-configs/showHiddenWindows"), { KEY })
    end)

    T.test("hidden rescue: windows hidden from two screens all come back to the focused screen's active workspace, in one pass", function()
        local sim = new({
            window("0xa1", hidden("eDP-1")),
            window("0xb2", hidden("DP-1")),
            window("0xc3", hidden("eDP-1")),
        }, ordinary(3, "DP-1"))
        T.eq(press(sim), { move(3, "0xa1"), move(3, "0xb2"), move(3, "0xc3") })
        T.eq(press(sim), { move(3, "0xa1"), move(3, "0xb2"), move(3, "0xc3") },
            "a second press asks again (Hyprland's list says where the windows are now)")
    end)

    T.test("hidden rescue: the target is the active workspace as it is now, a named one by its name; an address without 0x gets it", function()
        local named = new({ window("d4", hidden("eDP-1")) }, { id = -1337, name = "web", monitor = "eDP-1" })
        T.eq(press(named), { 'window.move{{follow=false,window="address:0xd4",workspace="name:web"}}' })
        local other = new({ window("0xe5", hidden("DP-1")) }, ordinary(12, "eDP-1"))
        T.eq(press(other), { move(12, "0xe5") })
    end)

    T.test("hidden rescue: windows of other workspaces, the ordinary scratchpad and look-alike names are left alone", function()
        local sim = new({
            window("0x01", ordinary(1, "eDP-1")),
            window("0x02", hidden("DP-1")),
            window("0x03", { id = -99, name = "special:special", special = true, monitor = "eDP-1" }),
            window("0x04", { id = -97, name = "special:term", special = true, monitor = "DP-1" }),
            window("0x05", { id = -96, name = HIDDEN .. "2", special = true, monitor = "DP-1" }),
            window("0x06", { id = -95, name = "hyprnux-hidden", monitor = "DP-1" }),
            window("0x07", ordinary(3, "DP-1")),
            { address = "0x08", mapped = true, class = "foot" },
        })
        T.eq(press(sim), { move(3, "0x02") }, "only the one in the reserved workspace")
    end)

    T.test("hidden rescue: no hidden window, no dispatch; no usable target, no dispatch", function()
        T.eq(press(new({})), {}, "no window at all")
        T.eq(press(new({ window("0x01", ordinary(1, "eDP-1")),
            window("0x03", { id = -99, name = "special:special", special = true }) })), {}, "no hidden window")
        local special = new({ window("0x02", hidden("DP-1")) }, { id = -98, name = HIDDEN, special = true, monitor = "DP-1" })
        T.eq(press(special), {}, "an active workspace that is special is no place to bring windows to")
    end)

    T.test("hidden rescue: the reserved workspace is never opened or focused, whatever it holds", function()
        local sim = new({ window("0xa1", hidden("eDP-1")), window("0xb2", hidden("DP-1")) })
        for _, d in ipairs(press(sim)) do
            T.ok(d:match("^window%.move{"), "only moves: " .. d)
            T.ok(d:find("follow=false", 1, true), "never followed: " .. d)
            T.ok(not d:find("special", 1, true), "no special workspace named: " .. d)
        end
    end)

    T.test("hidden rescue: the reserved name comes from the base's one constant, written nowhere else", function()
        local source = T.read(T.base .. "/defaults/binds/hidden.lua")
        T.ok(source:find("HIDDEN_WORKSPACE", 1, true), "reads the constant")
        T.eq(source:find("hyprnux-hidden", 1, true), nil, "never writes the name")
        T.ok(source:find("^global <const> %*"), "starts with global <const> *")
        T.eq(source:find("hyprnux-shell", 1, true), nil, "no reference to the shell")
        T.eq(source:find("quickshell", 1, true), nil, "no global shortcut of the shell")
    end)
end
