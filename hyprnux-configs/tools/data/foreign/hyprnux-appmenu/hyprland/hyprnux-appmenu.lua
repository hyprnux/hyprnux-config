global <const> *
-- hyprnux-appmenu's drop-in, installed as /usr/share/hyprnux/hyprland.d/30-hyprnux-appmenu.lua.
-- Alone in its file: an error earlier in a file would unload the plugin with it. The Hyprnux base
-- loads the plugin after a check of the stack it was built with (hyprnux.load_plugin): one built
-- for another Hyprland line stays out and says so. A base without the check loads it directly.
if hyprnux and hyprnux.load_plugin then
    hyprnux.load_plugin({ name = "hyprnux-appmenu", path = "/usr/lib/hyprnux-appmenu/hyprnux-appmenu.so" })
else
    hl.plugin.load("/usr/lib/hyprnux-appmenu/hyprnux-appmenu.so")
end
