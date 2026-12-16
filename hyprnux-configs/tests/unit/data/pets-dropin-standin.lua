-- A stand-in written for this package's tests, not a copy of anything. It has the shape of the
-- drop-in that a desktop pet package installs: one named layer rule, with no animation.
hl.layer_rule({
    name = "hyprnux-pets:layer:pet",
    match = { namespace = "hyprnux-pets:pet" },
    no_anim = true,
})
