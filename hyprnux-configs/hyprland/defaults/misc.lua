global <const> *
-- Hyprnux default misc options: logo/splash, DPMS, focus and session-lock behavior, window
-- swallowing, plus Xwayland scaling. Settings and custom.lua override them.

hl.config({
    misc = {
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        vrr = 0,
        mouse_move_enables_dpms = true,
        key_press_enables_dpms = true,
        animate_manual_resizes = false,
        animate_mouse_windowdragging = false,
        enable_swallow = false,
        swallow_regex = "(foot|kitty|allacritty|Alacritty)",
        on_focus_under_fullscreen = 2,
        allow_session_lock_restore = true,
        session_lock_xray = true,
        initial_workspace_tracking = false,
        focus_on_activate = true,
    },

    xwayland = {
        force_zero_scaling = true,
    },
})
