global <const> *
-- Hyprnux shell: its keybinds, the layer rules of its panels, and the glass and desktop files it
-- generates. Hyprland's Lua config only; hyprnux-shell.conf is the hyprlang equivalent.
--
-- The package installs it twice:
--   /usr/share/hyprnux/hyprland.d/50-hyprnux-shell.lua   the Hyprnux base loads it by itself
--   /usr/share/hyprnux/shell/hyprland/hyprnux-shell.lua  without the base, add this line to
--                                                          ~/.config/hypr/hyprland.lua:
--     require("/usr/share/hyprnux/shell/hyprland/hyprnux-shell")
-- It runs once per config load, whichever copy comes first, so a machine that has both binds
-- nothing twice. Every Hyprland reload is a fresh Lua state, so it runs again then.

local LOADED = "hyprnux-shell:hyprland"
if package.loaded[LOADED] then return end
package.loaded[LOADED] = true

local SOURCE = "hyprnux-shell"

-- ~/.config/hypr, the same directory the base reads its files from.
local CONFIG = hyprnux and hyprnux.config or (function()
    local xdg = os.getenv("XDG_CONFIG_HOME")
    if not xdg or xdg:sub(1, 1) ~= "/" then xdg = (os.getenv("HOME") or "") .. "/.config" end
    return xdg .. "/hypr"
end)()

local function exists(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end

-- A table a Hyprnux app generates under ~/.config/hypr (text only, run with an empty
-- environment): the base's reader when the base is loaded, the same rules without it.
local function data(name)
    if hyprnux then return (hyprnux.data(name)) end
    local chunk = loadfile(CONFIG .. "/" .. name .. ".lua", "t", {})
    if not chunk then return nil end
    local ok, value = pcall(chunk)
    if ok and type(value) == "table" then return value end
    return nil
end

-- Binds through the base when it is loaded (it checks the combo and the description and
-- reports conflicts), else straight to Hyprland. Bind handles are never kept.
local function bind(id, combo, action, opts)
    if hyprnux then return hyprnux.lib.binds.bind(SOURCE .. "/" .. id, combo, action, opts) end
    hl.bind(combo, action, opts)
end

-- A named layer rule, so a later layer can switch it off (hyprnux.lib.rules.disable).
local function layer(spec)
    if hyprnux then return hyprnux.lib.rules.layer(spec) end
    hl.layer_rule(spec)
end

-- ── Layer rules ──────────────────────────────────────────────────────────────
-- One rule per namespace, named hyprnux-shell:layer:<module> for quickshell:<module>.
-- blur: the panels are glass. ignore_alpha = 0: no blur behind their fully transparent parts.
-- no_anim: surfaces that draw their own entry and exit in QML (a slide, a card growing out of
-- the bar), which Reduce motion turns into an instant swap; Hyprland's animation would play on
-- top of it, Reduce motion or not. The capture overlay shows a frozen screenshot: no blur.
-- no_screen_share: a surface no screen capture may show (it is drawn as a black rectangle):
-- the screen-share picker's card, which lists the titles of the user's windows.
local LAYERS = {
    { "bar", blur = true, ignore_alpha = 0 },
    { "edge-handle", blur = true, ignore_alpha = 0 },
    { "launcher", blur = true, ignore_alpha = 0, no_anim = true },
    { "notification-center", blur = true, ignore_alpha = 0, no_anim = true },
    { "notification-popups", blur = true, ignore_alpha = 0, no_anim = true },
    { "osd", blur = true, ignore_alpha = 0, no_anim = true },
    { "popout", no_anim = true },
    { "polkit", no_anim = true },
    { "bluetooth-pair", no_anim = true },
    { "share-picker", no_anim = true, no_screen_share = true },
    { "power-menu", no_anim = true },
    { "power-menu-dim", no_anim = true },
    { "shortcuts", blur = true, ignore_alpha = 0, no_anim = true },
    { "onboarding", blur = true, ignore_alpha = 0, no_anim = true },
    { "onboarding-dim", no_anim = true },
    { "onboarding-halo", no_anim = true },
    { "capture", no_anim = true },
    { "snap-preview", no_anim = true },
}

for _, l in ipairs(LAYERS) do
    local spec = { name = SOURCE .. ":layer:" .. l[1], match = { namespace = "quickshell:" .. l[1] } }
    for k, v in pairs(l) do
        if k ~= 1 then spec[k] = v end
    end
    layer(spec)
end

-- Blur parameters are the base's (defaults/decoration.lua): Hyprland's own blur is on only
-- when hyprglass is not loaded, and setting them here would turn it back on under hyprglass.

-- ── Keybindings ──────────────────────────────────────────────────────────────
-- hl.dsp.global(name) triggers a GlobalShortcut of shell.qml. ACTIONS mirrors
-- shortcuts.d/hyprnux-shell.json, the catalog Settings › Shortcuts offers
-- (tests/tst_shortcuts_catalog.qml keeps the two in sync). The description is how Settings
-- recognises a bind: under a Lua config `hyprctl binds -j` shows no dispatcher.
--
-- Settings writes its changes to ~/.config/hypr/hyprnux/shortcut-overrides.lua, returning
--   { ["hyprnux-shell"] = { controlCenterToggle = { "SUPER + ALT + C" }, lock = false } }
-- and each action binds its override (a list replaces the defaults, false turns the action
-- off) instead of its defaults. They are never replayed with hl.unbind, which drops every bind
-- on a combo, the user's own included.

local overrides = data("hyprnux/shortcut-overrides")
overrides = type(overrides) == "table" and type(overrides[SOURCE]) == "table" and overrides[SOURCE] or {}

--- The key combos an action binds: its override, else its defaults.
local function keysFor(id, defaults)
    local o = overrides[id]
    if o == false then return {} end
    if type(o) == "table" then return o end
    return defaults
end

-- Launcher: a SUPER tap opens it, cancelled if another key is pressed first. Bound first.
-- Settings only turns it on or off. ignore_mods: SUPER itself isn't down yet when Super_L is
-- pressed, so without it Hyprland only sends the release and the tap never reaches the shell
-- (which arms on press and opens on release).
local tapKeys = keysFor("launcherTap", { "SUPER + Super_L", "SUPER + Super_R" })
for _, keys in ipairs(tapKeys) do
    bind("launcherTap", keys, hl.dsp.global("quickshell:launcherToggleRelease"),
        { description = "App: Toggle launcher", ignore_mods = true })
end

-- Any other key pressed while Super is held cancels the tap. The .conf's catch-all interrupt
-- has no safe Lua bind: hl.bind allows "catchall" only inside a submap, and it only fires for a
-- key no bind took, so a bound chord (SUPER + Q) would never reach it. Hyprland 0.56 dropped the
-- tap's release by itself once a chord had run (the tap bind was shadowed); 0.57 delivers it
-- always, so the cancel is sent here, from the key event, which sees every key and no bind
-- shadows. Keycodes are xkb's: Super_L 133, Super_R 134.
if #tapKeys > 0 then
    local supers, cancelled = 0, false
    hl.on("input.keyboard.key", function(code, _, state)
        if state ~= 0 and state ~= 1 then return end
        local pressed = state == 1
        if code == 133 or code == 134 then
            supers = pressed and supers + 1 or math.max(supers - 1, 0)
            cancelled = false
        elseif pressed and supers > 0 and not cancelled then
            cancelled = true
            hl.dispatch(hl.dsp.global("quickshell:launcherToggleInterrupt"))
        end
    end)

    for _, keys in ipairs({
        "CTRL + Super_L", "CTRL + Super_R",
        "SUPER + mouse:272", "SUPER + mouse:273", "SUPER + mouse:274",
        "SUPER + mouse:275", "SUPER + mouse:276", "SUPER + mouse:277",
        "SUPER + mouse_up", "SUPER + mouse_down",
    }) do
        -- Non-consuming: they only tell the shell the tap was cancelled, and leave the click to
        -- SUPER+drag and the rest, which share these combos (the base counts no conflict).
        bind("launcherTap", keys, hl.dsp.global("quickshell:launcherToggleInterrupt"),
            { description = "App: Cancel the launcher tap", non_consuming = true })
    end
end

local ACTIONS = {
    { id = "launcherToggle", global = "quickshell:launcherToggle", description = "App: Toggle launcher (chord)", defaults = { "SUPER + Space" } },
    { id = "clipboardToggle", global = "quickshell:clipboardToggle", description = "Utilities: Toggle clipboard history", defaults = { "SUPER + V" } },
    { id = "emojiToggle", global = "quickshell:emojiToggle", description = "App: Pick an emoji", defaults = { "SUPER + CTRL + Space" } },
    { id = "notificationCenterToggle", global = "quickshell:notificationCenterToggle", description = "Shell: Toggle notification center", defaults = { "SUPER + N" } },
    { id = "controlCenterToggle", global = "quickshell:controlCenterToggle", description = "Shell: Toggle control center", defaults = { "SUPER + C" } },
    { id = "dashboardToggle", global = "quickshell:dashboardToggle", description = "Shell: Toggle dashboard", defaults = { "SUPER + A" } },
    { id = "shortcutsToggle", global = "quickshell:shortcutsToggle", description = "Shell: Show keyboard shortcuts", defaults = { "SUPER + SHIFT + code:61", "SUPER + code:61" } },
    { id = "lock", global = "quickshell:lock", description = "Session: Lock", defaults = { "SUPER + L" } },
    { id = "regionScreenshot", global = "quickshell:regionScreenshot", description = "Capture: Select a region to capture", defaults = { "SUPER + SHIFT + S" } },
    { id = "regionOcr", global = "quickshell:regionOcr", description = "Capture: Copy text from a region", defaults = { "SUPER + SHIFT + X" } },
    { id = "screenScreenshot", global = "quickshell:screenScreenshot", description = "Capture: Capture the focused monitor", defaults = { "Print" } },
    { id = "desktopScreenshot", global = "quickshell:desktopScreenshot", description = "Capture: Capture every monitor", defaults = { "CTRL + Print" } },
}

for _, a in ipairs(ACTIONS) do
    for _, keys in ipairs(keysFor(a.id, a.defaults)) do
        bind(a.id, keys, hl.dsp.global(a.global), { description = a.description })
    end
end

-- The power menu (Ctrl+Alt+Delete) and the lid lock are the base's binds. lockFocus
-- (re-focus the lock screen after a wake) is the `lock focus` IPC the generated hypridle.conf
-- calls (services/idle/HypridleConf.js).

-- ── Files the shell generates ────────────────────────────────────────────────
-- glass.lua: services/GlassSync.qml writes hyprglass preset, config and layer calls for the
-- glass categories turned on, and reloads Hyprland. desktop.lua: services/DesktopSync.qml
-- writes the desktop fonts and window rounding. No file, nothing to do. Neither is required:
-- Hyprland would then watch it and reload on every write, on top of the one reload the shell
-- runs itself. A glass.lua that fails is skipped: the desktop still works, only without the
-- glass rules. The base reports it (its report and Hyprland's error banner); without the base
-- it is printed on Hyprland's output.
do
    local glass = CONFIG .. "/hyprnux/glass.lua"
    if exists(glass) then
        local chunk, err = loadfile(glass, "t")
        local ok = chunk ~= nil
        if chunk then ok, err = pcall(chunk) end
        if not ok and hyprnux then
            hyprnux.report("hyprnux/glass.lua", tostring(err))
        elseif not ok then
            print("[hyprnux-shell] glass.lua failed and was skipped: " .. tostring(err))
        end
    end
end

do
    local desktop = data("hyprnux/desktop")
    if desktop and hyprnux then
        -- The base's desktop consumer checks the four keys it owns and applies them; the cursor
        -- block is defaults/session.lua's.
        for _, problem in ipairs(require(hyprnux.base .. "/lib/consumers").desktop(desktop)) do
            hyprnux.report("hyprnux/desktop.lua", problem)
        end
    elseif desktop then
        local cfg = {}
        for k, v in pairs(desktop) do
            -- `motion` is the base's to read (its springPop), not a Hyprland section.
            if k ~= "cursor" and k ~= "motion" then cfg[k] = v end
        end
        if next(cfg) then hl.config(cfg) end
    end
end
