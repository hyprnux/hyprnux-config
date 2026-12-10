-- The desktop pet's drop-in (hyprnux-pets installs hyprnux-pet's dist/hyprnux-pets.lua as
-- /usr/share/hyprnux/hyprland.d/60-hyprnux-pets.lua) loaded on top of this base, from the same
-- checkout: one named layer rule for the pet's namespace, no animation, nothing else. Skipped when
-- the pet is not next to it.
return function(T)
    local DROPIN = "/usr/share/hyprnux/hyprland.d/60-hyprnux-pets.lua"
    local source = T.sibling("hyprnux-pet", "dist/hyprnux-pets.lua")
    if not source then return end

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
