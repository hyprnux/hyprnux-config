global <const> *
-- Hyprnux default input options: keyboard, touchpad, cursor and the binds domain (scroll delay,
-- special-workspace visibility), and hyprnux.input. Settings and custom.lua override them.

-- The keyboard chosen at installation, as the login screen reads it: systemd-localed's X11 file
-- (`localectl set-x11-keymap` writes it; the first-boot wizard calls it). Read only, at load. A
-- missing file, or one with any malformed value, leaves "us". The fields are separate options: a
-- later layer that sets kb_layout sets kb_variant, kb_model and kb_options too, or keeps these.
local X11_KEYBOARD = "/etc/X11/xorg.conf.d/00-keyboard.conf"
local NAME = "^[A-Za-z0-9_][A-Za-z0-9_/%-]*$"     -- a layout, variant or model (nec_vndr/jp, alt-intl)
local OPTION = "^[A-Za-z0-9_]+:[A-Za-z0-9_+%-]+$"  -- an option (grp:alt_shift_toggle, lv3:ralt_switch)

-- The items of a comma list, or nil when one is malformed, there are more than `max`, or one is
-- empty where `empty` does not allow it (a variant list keeps a place per layout: ",intl").
local function items(value, pattern, max, empty)
    local out = {}
    for item in (value .. ","):gmatch("([^,]*),") do
        if #out == max or #item > 64 or (item == "" and not empty) or (item ~= "" and not item:match(pattern)) then
            return nil
        end
        out[#out + 1] = item
    end
    return out
end

local function installed_keyboard()
    local f = io.open(X11_KEYBOARD, "r")
    if not f then return nil end
    local text = f:read(65536) or ""
    f:close()
    local xkb = {}
    for line in text:gmatch("[^\n]+") do
        local key, value = line:match('^%s*Option%s+"Xkb(%a+)"%s+"([^"]*)"%s*$')
        if key and xkb[key] == nil then xkb[key] = value end
    end
    local layouts = xkb.Layout and items(xkb.Layout, NAME, 4, false)
    if not layouts then return nil end
    local kb = { kb_layout = xkb.Layout }
    if (xkb.Variant or "") ~= "" then
        local variants = items(xkb.Variant, NAME, #layouts, true)
        if not variants then return nil end
        kb.kb_variant = xkb.Variant
    end
    if (xkb.Model or "") ~= "" then
        if #xkb.Model > 64 or not xkb.Model:match(NAME) then return nil end
        kb.kb_model = xkb.Model
    end
    if (xkb.Options or "") ~= "" then
        if not items(xkb.Options, OPTION, 16, false) then return nil end
        kb.kb_options = xkb.Options
    end
    return kb
end

local keyboard = installed_keyboard() or { kb_layout = "us" }

-- live() and rescan() for Settings and the input watch service, there with or without
-- hyprnux/input.lua (lib/input; the file itself is applied in the settings layer).
hyprnux.input = require(hyprnux.base .. "/lib/input").exports(hyprnux)

hl.config({
    input = {
        kb_layout = keyboard.kb_layout,
        kb_variant = keyboard.kb_variant,
        kb_model = keyboard.kb_model,
        kb_options = keyboard.kb_options,
        numlock_by_default = true,
        repeat_delay = 250,
        repeat_rate = 35,

        follow_mouse = 1,
        off_window_axis_events = 2,

        touchpad = {
            natural_scroll = true,
            disable_while_typing = true,
            clickfinger_behavior = true,
            scroll_factor = 0.7,
        },
    },

    binds = {
        scroll_event_delay = 0,
        hide_special_on_workspace_change = true,
    },

    cursor = {
        zoom_factor = 1,
        zoom_rigid = false,
        zoom_disable_aa = true,
        hotspot_padding = 1,
    },
})
