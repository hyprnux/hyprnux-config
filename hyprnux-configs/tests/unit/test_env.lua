-- lib/env.lua: prepend_path must give the same value on every reload (the process environment
-- survives reloads), and the names the session start exports.
return function(T)
    local C = T.CONFIG
    local FLATPAK = '{ "/home/u/.local/share/flatpak/exports/share", "/var/lib/flatpak/exports/share", "/usr/local/share", "/usr/share" }'

    -- lib/env alone: the base's own defaults/env.lua would otherwise set XDG_DATA_DIRS first.
    local function with_custom(src, env)
        return T.synthetic('{ { "you", cfg = "custom" } }', nil, { env = env, files = { [C .. "/custom.lua"] = src } })
    end

    T.test("prepend_path gives the same value across reloads", function()
        local sim = with_custom("hyprnux.lib.env.prepend_path(\"XDG_DATA_DIRS\", " .. FLATPAK .. ")",
            { XDG_DATA_DIRS = "/usr/local/share:/usr/share:/opt/extra/share" })
        local want = "/home/u/.local/share/flatpak/exports/share:/var/lib/flatpak/exports/share:/usr/local/share:/usr/share:/opt/extra/share"
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.getenv("XDG_DATA_DIRS"), want)
        for _ = 1, 3 do
            sim.reload()
            T.eq(sim.getenv("XDG_DATA_DIRS"), want)
        end
    end)

    T.test("prepend_path: unset variable, empty entries, no stray separator", function()
        local sim = with_custom('hyprnux.lib.env.prepend_path("XDG_DATA_DIRS", { "/a", "", "/b", "/a" })')
        sim.load()
        T.eq(sim.getenv("XDG_DATA_DIRS"), "/a:/b")
        sim = with_custom('hyprnux.lib.env.prepend_path("XDG_DATA_DIRS", { "/a" })', { XDG_DATA_DIRS = "::/b::/a:" })
        sim.load()
        T.eq(sim.getenv("XDG_DATA_DIRS"), "/a:/b")
    end)

    T.test("prepend_path: another separator", function()
        local sim = with_custom('hyprnux.lib.env.prepend_path("LIST", { "x", "y" }, ";")', { LIST = "y;z" })
        sim.load()
        sim.reload()
        T.eq(sim.getenv("LIST"), "x;y;z")
    end)

    T.test("prepend_path: a bad variable name is reported and nothing is set", function()
        local sim = with_custom('hyprnux.lib.env.prepend_path("BAD NAME", { "/a" })')
        sim.load()
        T.has(sim.errors(), 'require("hyprnux: env"): prepend_path: bad variable name BAD NAME')
        T.eq(sim.env_calls(), {})
    end)

    -- The session start's chained command, and the names it exports. The tail (reset-failed, then
    -- restart, of this target's own units only) is the literal text session.lua ships.
    local CHAIN = "^dbus%-update%-activation%-environment %-%-systemd (.-) && "
        .. "{ systemctl %-%-user reset%-failed hyprnux%-session%.target 'hyprnux%-%*%.service' hypridle%.service cliphist%.service; "
        .. "systemctl %-%-user restart hyprnux%-session%.target; }$"
    local function started(sim)
        sim.emit("hyprland.start")
        local found = {}
        for _, x in ipairs(sim.execs()) do
            local names = x.cmd:match(CHAIN)
            if names then found[#found + 1] = names end
        end
        T.eq(#found, 1, "one chained export + session target start")
        return found[1]
    end
    -- lib/env with the session file of the real base, so the chain is the one that ships (it sets
    -- XCURSOR_THEME and XCURSOR_SIZE itself, first).
    local function with_session(src, env, files)
        local modules = { ["defaults/session.lua"] = T.read(T.base .. "/defaults/session.lua") }
        local all = { [C .. "/custom.lua"] = src }
        for p, c in pairs(files or {}) do all[p] = c end
        return T.synthetic('{ { "defaults", pkg = "defaults/session" }, { "packages", dir = "/sbase/hyprland.d" }, { "you", cfg = "custom" } }',
            modules, { env = env, files = all })
    end

    T.test("exported names: session variables first, then hl.env names in first-set order, each once", function()
        local sim = with_session([[
hl.env("LIBVA_DRIVER_NAME", "iHD")
hl.env("PATH", "/opt/bin:/usr/bin")
hl.env("WLR_RENDERER", "vulkan")
hl.env("LIBVA_DRIVER_NAME", "radeonsi")
]], { DISPLAY = ":0", WAYLAND_DISPLAY = "wayland-1", XDG_DATA_DIRS = "/usr/share" },
            { ["/sbase/hyprland.d/10-drop.lua"] = 'hl.env("DROPIN_VAR", "1")' })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(started(sim), "DISPLAY WAYLAND_DISPLAY PATH XDG_DATA_DIRS XCURSOR_THEME XCURSOR_SIZE DROPIN_VAR LIBVA_DRIVER_NAME WLR_RENDERER")
    end)

    T.test("exported names: invalid names and unset variables are left out", function()
        local sim = with_session([[
hl.env("BAD-NAME", "x")
hl.env("1LEADING_DIGIT", "x")
hl.env("WITH SPACE", "x")
hl.env("GOOD_NAME", "x")
]], { XDG_SESSION_TYPE = "wayland" })
        T.ok(sim.load())
        T.eq(sim.getenv("BAD-NAME"), "x", "Hyprland still sets it")
        -- DISPLAY, WAYLAND_DISPLAY, HYPRLAND_INSTANCE_SIGNATURE, XDG_CURRENT_DESKTOP, XDG_SESSION_DESKTOP
        -- and XDG_DATA_DIRS are unset here.
        T.eq(started(sim), "XDG_SESSION_TYPE PATH XCURSOR_THEME XCURSOR_SIZE GOOD_NAME")
    end)

    T.test("exported names: secrets set outside hl.env never appear", function()
        local sim = with_session([[
apiSecret = "s3cr3t-global"
hl.env("SAFE", "1")
hl.on("hyprland.start", function() hl.env("LATE_TOKEN", "s3cr3t-late") end)
]], { GOOGLE_API_KEY = "s3cr3t-login", AWS_SECRET_ACCESS_KEY = "s3cr3t-login-2" })
        T.ok(sim.load())
        local line = started(sim)
        T.eq(line, "PATH XCURSOR_THEME XCURSOR_SIZE SAFE")
        for _, x in ipairs(sim.execs()) do T.hasnt(x.cmd, "s3cr3t") end
        -- The late hl.env ran (the callback is registered after the session one) but is not exported.
        T.eq(sim.getenv("LATE_TOKEN"), "s3cr3t-late")
        T.eq(sim.G.hyprnux.env_names(), { "XCURSOR_THEME", "XCURSOR_SIZE", "SAFE" })
    end)

    T.test("exported names: read at session start, so a later layer's hl.env is in them", function()
        local sim = with_session('hl.env("SET_BY_YOU", "1")')
        T.ok(sim.load())
        T.eq(sim.execs(), {}, "nothing runs at load")
        T.eq(started(sim), "PATH XCURSOR_THEME XCURSOR_SIZE SET_BY_YOU")
    end)

    T.test("exported names: hl.env is wrapped only during the load, and a reload records afresh", function()
        local sim = with_session('hl.env("FIRST", "1")')
        T.ok(sim.load())
        local original = sim.G.hl.env
        T.eq(sim.G.hyprnux.env_names(), { "XCURSOR_THEME", "XCURSOR_SIZE", "FIRST" })
        sim.G.hl.env("AFTER_LOAD", "1")
        T.eq(sim.G.hyprnux.env_names(), { "XCURSOR_THEME", "XCURSOR_SIZE", "FIRST" })
        T.ok(sim.G.hl.env == original, "hl.env restored")
        sim.reload()
        T.eq(sim.G.hyprnux.env_names(), { "XCURSOR_THEME", "XCURSOR_SIZE", "FIRST" })
    end)

    T.test("export(): an inherited variable is added after the hl.env names; bad names reported", function()
        local sim = with_session([[
local env = hyprnux.lib.env
env.export("INHERITED")
env.export("INHERITED")
env.export("NOT_SET")
env.export("PATH")
env.export("1BAD")
hl.env("MINE", "1")
local list = env.exported_names()
list[#list + 1] = "MUTATED"
]], { INHERITED = "yes" })
        T.ok(sim.load())
        T.eq(sim.errors(), { 'require("hyprnux: env"): export: bad variable name 1BAD' })
        T.eq(started(sim), "PATH XCURSOR_THEME XCURSOR_SIZE MINE INHERITED")
    end)
end
