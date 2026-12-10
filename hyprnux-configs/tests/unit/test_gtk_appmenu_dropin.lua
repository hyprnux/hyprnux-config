-- hyprnux-gtk-appmenu's drop-in (installed as /usr/share/hyprnux/hyprland.d/30-hyprnux-gtk-appmenu.lua)
-- loaded on this base, from the same checkout: GTK_MODULES gets the module in front of the modules
-- the login already lists, the same on every reload, and the session start exports it. Skipped
-- when the package is not next to this one.
return function(T)
    local DROPIN = "/usr/share/hyprnux/hyprland.d/30-hyprnux-gtk-appmenu.lua"
    local source = T.sibling("hyprnux-gtk-appmenu", "hyprland/hyprnux-gtk-appmenu.lua")
    if not source then return end

    local function load(env)
        local sim = T.sim({ files = { [DROPIN] = source }, env = env, dirs = { "/usr/share/hyprnux/hyprland.d" } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.runtime_errors(), {})
        T.eq(sim.violations(), {}, "no global, dofile, timer or subprocess at load")
        return sim
    end

    T.test("gtk-appmenu drop-in: sets GTK_MODULES when the login has none", function()
        T.eq(load().getenv("GTK_MODULES"), "hyprnux-gtk-appmenu")
    end)

    T.test("gtk-appmenu drop-in: keeps the modules the login lists, after it, the same on every reload", function()
        local sim = load({ GTK_MODULES = "canberra-gtk-module:hyprnux-gtk-appmenu:xapp-gtk3-module" })
        local want = "hyprnux-gtk-appmenu:canberra-gtk-module:xapp-gtk3-module"
        T.eq(sim.getenv("GTK_MODULES"), want)
        for _ = 1, 3 do
            sim.reload()
            T.eq(sim.getenv("GTK_MODULES"), want)
        end
    end)

    T.test("gtk-appmenu drop-in: the session start exports GTK_MODULES", function()
        local sim = load()
        sim.emit("hyprland.start")
        local exported
        for _, x in ipairs(sim.execs()) do
            local names = x.cmd:match("^dbus%-update%-activation%-environment %-%-systemd (.-) &&")
            if names then exported = names end
        end
        T.ok(exported and (" " .. exported .. " "):find(" GTK_MODULES ", 1, true), tostring(exported))
    end)
end
