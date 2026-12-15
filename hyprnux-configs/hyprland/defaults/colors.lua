global <const> *
-- Hyprnux default border and background colors: the layer 1 defaults of general.col.* and
-- misc.background_color. An accent-derived fallback, from hyprnux-ui's shipped default accent
-- token (appearance.accentColor = #4D8FEB). The accent comes through hyprnux/desktop.lua: the
-- desktop sync writes the border colors there (the active one derived from the accent) and it
-- overrides these. hyprnux/colors.lua is an optional layer 4 override nobody writes by default,
-- and custom.lua can override all of it.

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
