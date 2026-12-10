-- hyprnux-gtk-theme's drop-in (installed as /usr/share/hyprnux/hyprland.d/40-hyprnux-gtk-theme.lua)
-- loaded on this base, from the same checkout: GIMP3_SYSCONFDIR points GIMP at the package's
-- folder, the same on every reload, and the session start exports it. Skipped when the package
-- is not next to this one.
return function(T)
    local DROPIN = "/usr/share/hyprnux/hyprland.d/40-hyprnux-gtk-theme.lua"
    local source = T.sibling("hyprnux-gtk-theme", "hyprland/hyprnux-gtk-theme.lua")
    if not source then return end

    local function load()
        local sim = T.sim({ files = { [DROPIN] = source }, dirs = { "/usr/share/hyprnux/hyprland.d" } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.runtime_errors(), {})
        T.eq(sim.violations(), {}, "no global, dofile, timer or subprocess at load")
        return sim
    end

    T.test("gtk-theme drop-in: points GIMP3_SYSCONFDIR at the package's folder, on every reload", function()
        local sim = load()
        T.eq(sim.getenv("GIMP3_SYSCONFDIR"), "/usr/share/hyprnux/gimp/3.0")
        for _ = 1, 3 do
            sim.reload()
            T.eq(sim.getenv("GIMP3_SYSCONFDIR"), "/usr/share/hyprnux/gimp/3.0")
        end
    end)

    T.test("gtk-theme drop-in: the session start exports GIMP3_SYSCONFDIR", function()
        local sim = load()
        sim.emit("hyprland.start")
        local exported
        for _, x in ipairs(sim.execs()) do
            local names = x.cmd:match("^dbus%-update%-activation%-environment %-%-systemd (.-) &&")
            if names then exported = names end
        end
        T.ok(exported and (" " .. exported .. " "):find(" GIMP3_SYSCONFDIR ", 1, true), tostring(exported))
    end)
end
