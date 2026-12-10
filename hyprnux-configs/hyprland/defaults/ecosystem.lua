global <const> *
-- Hyprnux default ecosystem options: Hyprland's own donation prompt and update news stay off,
-- Hyprnux is the product people see. Settings and custom.lua override them.

hl.config({
    ecosystem = {
        no_donation_nag = true,
        no_update_news = true,
    },
})
