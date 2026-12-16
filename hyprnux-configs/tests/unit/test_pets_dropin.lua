-- A drop-in of the shape the desktop pet package installs (as
-- /usr/share/hyprnux/hyprland.d/60-hyprnux-pets.lua) loaded on top of this base: one named layer
-- rule for the pet's namespace, no animation, nothing else. The file is tests/unit/data/pets-dropin-standin.lua,
-- a stand-in written for these tests: the real drop-in is held by the repository of its package, not copied here.
-- A missing stand-in fails the test.
return function(T)
    local DROPIN = "/usr/share/hyprnux/hyprland.d/60-hyprnux-pets.lua"
    local source = T.read(T.pkg .. "/tests/unit/data/pets-dropin-standin.lua")

    T.test("pets drop-in: loads with no error and gives the pet's layer no animation", function()
        local sim = T.sim({ files = { [DROPIN] = source }, dirs = { "/usr/share/hyprnux/hyprland.d" } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.runtime_errors(), {})
        T.eq(sim.violations(), {}, "no global, dofile, timer or subprocess at load")
        local rule = sim.rule("layer", "hyprnux-pets:layer:pet")
        T.ok(rule, "hyprnux-pets:layer:pet")
        T.eq(rule.match, { namespace = "hyprnux-pets:pet" })
        T.eq(rule.effects.no_anim, true)
    end)

    T.test("pets drop-in: adds that one layer rule to the base's, no bind", function()
        local without = T.sim({ dirs = { "/usr/share/hyprnux/hyprland.d" } })
        T.ok(without.load())
        local sim = T.sim({ files = { [DROPIN] = source }, dirs = { "/usr/share/hyprnux/hyprland.d" } })
        T.ok(sim.load())
        T.eq(#sim.layer_rules(), #without.layer_rules() + 1)
        T.eq(#sim.binds(), #without.binds())
    end)
end
