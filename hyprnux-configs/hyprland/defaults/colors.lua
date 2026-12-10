global <const> *
-- Hyprnux default border and background colors: the only file that sets general.col.* and
-- misc.background_color. An accent-derived fallback, from hyprnux-ui's shipped default accent
-- token (appearance.accentColor = #4D8FEB). hyprnux/colors.lua (written by the shell's appearance
-- sync, layer 4) overrides it, and custom.lua can override that.

hl.config({
    general = {
        col = {
            active_border   = "rgba(4D8FEBAA)", -- Hyprnux accent (#4D8FEB) @ ~67% alpha
            inactive_border = "rgba(1a1b2033)",
        },
    },
    misc = {
        -- The boot splash's color (#080A1E), as the login screen's: the session starts on the
        -- same ground. Not accent-tied.
        background_color = "rgba(080A1EFF)",
    },
})
