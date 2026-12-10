-- The contracts of lib/apps, lib/binds and lib/rules that defaults/*, the shell drop-in and
-- Settings' generated files build on.
return function(T)
    local C = T.CONFIG

    local function custom(src, opts)
        opts = opts or {}
        local files = opts.files or {}
        files[C .. "/custom.lua"] = src
        return T.sim({ files = files, env = opts.env })
    end

    -- The binds custom.lua made (the base's own defaults are bound too).
    local function mine(sim)
        local out = {}
        for _, b in ipairs(sim.binds()) do
            if b.owner == C .. "/custom.lua" then out[#out + 1] = b end
        end
        return out
    end

    T.test("apps: Settings choice when installed, else the first installed candidate, else a notice", function()
        local sim = custom([[
local apps = hyprnux.lib.apps
apps.register("terminal", { "missing-term", "foot", "kitty -1" })
apps.register("browser", { "nothing-here" })
apps.register("codeEditor", { { command = "kitty -1 nvim", requires = { "kitty", "nvim" } }, "LANG=C code --new" })
apps.register("fileManager", { "dolphin" })
hyprnux.lib.binds.bind("hyprnux-configs/terminal", "SUPER + Return", apps.command("terminal"), { description = "App: Terminal" })
hyprnux.lib.binds.bind("hyprnux-configs/browser", "SUPER + W", apps.command("browser"), { description = "App: Browser" })
local r = {}
for _, role in ipairs({ "terminal", "browser", "codeEditor", "fileManager" }) do
    local cmd, source = apps.resolve(role)
    r[#r + 1] = role .. "=" .. tostring(cmd) .. "/" .. source
end
hl.env("R", table.concat(r, ","))]], { files = {
            ["/usr/bin/foot"] = "", ["/usr/bin/kitty"] = "", ["/usr/bin/code"] = "", ["/usr/bin/nautilus"] = "",
            [C .. "/hyprnux/settings.lua"] = 'return { apps = { terminal = "kitty -1", fileManager = "nautilus", browser = "gone" } }',
        } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.getenv("R"), "terminal=kitty -1/settings,browser=nil/none,codeEditor=LANG=C code --new/default,"
            .. "fileManager=nautilus/settings")
        T.eq(mine(sim)[1].dispatcher, "exec_cmd{kitty -1}")
        T.eq(mine(sim)[2].dispatcher, "function")
        sim.press("SUPER + W")
        T.eq(sim.notifications()[1].text, "No browser installed. Choose one in Settings › Applications › Default apps.")
        T.has(sim.G.hyprnux.report_text(), "browser=- (none) [Settings choice 'gone' is not installed]")
    end)

    T.test("binds: description required, combos bound as written, conflicts and failures kept", function()
        local sim = custom([[
local b = hyprnux.lib.binds
local before = b.count()
b.bind("pkg/close", "shift + super + Q", hl.dsp.window.close(), { description = "Window: Close" })
b.bind("pkg/other", "SUPER + SHIFT + q", hl.dsp.window.kill(), { description = "Window: Kill" })
b.bind("pkg/nodesc", "SUPER + A", hl.dsp.window.close(), {})
b.bind("pkg/badcat", "SUPER + B", hl.dsp.window.close(), { description = "Windows: Close" })
b.bind("pkg/flag", "SUPER + C", hl.dsp.window.close(), { description = "Window: Close", mouse = true })
b.bind("pkg/hl", "SUPER + Enter", hl.dsp.window.close(), { description = "Window: Close" })
b.bind("pkg/vol", "XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl"), { description = "Media: Volume up", locked = true, repeating = true })
b.submap("vm", function()
    b.bind("pkg/vm", "SUPER + SHIFT + Q", hl.dsp.submap("reset"), { description = "Utilities: Leave", submap_universal = true })
end)
hl.env("N", tostring(b.count() - before))]])
        T.ok(sim.load())
        T.eq(sim.getenv("N"), "4")
        local binds = mine(sim)
        T.eq({ binds[1].key, binds[1].description }, { "shift + super + Q", "Window: Close" }, "hl.unbind matches this text")
        T.eq({ binds[4].submap, binds[4].flags.submap_universal }, { "vm", true })
        T.eq(binds[3].flags.locked and binds[3].flags.repeating, true)
        local b = sim.G.hyprnux.lib.binds
        T.eq(b.conflicts(), { "SUPER + SHIFT + q: pkg/close and pkg/other",
            "XF86AudioRaiseVolume: hyprnux-configs/volumeUp and pkg/vol" }, "also against the base's own binds")
        local failures = b.failures()
        T.eq(#failures, 4)
        T.has(failures, "SUPER + A (pkg/nodesc): description must be 'Category: label'")
        T.has(failures, "SUPER + B (pkg/badcat): description must be")
        T.has(failures, "SUPER + C (pkg/flag): unknown option 'mouse'")
        T.has(failures, "SUPER + Enter (pkg/hl): rejected by Hyprland")
        T.has(sim.errors(), 'require("hyprnux: binds"): SUPER + A (pkg/nodesc)')
        T.has(sim.errors(), 'hl.bind: Unknown keysym: "Enter", did you mean "Return"?')
        T.hasnt(sim.errors(), 'require("hyprnux: binds"): SUPER + Enter', "Hyprland already listed it")
        T.eq(b.normalize("ctrl+alt+super+shift+x"), "SUPER + CTRL + ALT + SHIFT + x")
        T.eq(select(2, b.normalize("SUPER + Q")), select(2, b.normalize("super + q")))
    end)

    T.test("binds: catalog() with overrides, flags and the three action kinds", function()
        local sim = custom([[
hyprnux.lib.apps.register("terminal", { "foot" })
local skipped = hyprnux.lib.binds.catalog({ source = "demo", actions = {
    { id = "close", description = "Window: Close", dispatch = { fn = "window.close" }, defaults = { "SUPER + Q" } },
    { id = "float", description = "Window: Float", dispatch = { fn = "window.float", args = { action = "toggle" } }, defaults = { "SUPER + V" } },
    { id = "off", description = "Window: Pin", dispatch = { fn = "window.pin" }, defaults = { "SUPER + P" } },
    { id = "vol", description = "Media: Volume up", dispatch = { fn = "exec_cmd", args = "wpctl" }, flags = { "locked", "repeating" }, defaults = { "XF86AudioRaiseVolume" } },
    { id = "term", description = "App: Terminal", app = "terminal", defaults = { "SUPER + Return", "SUPER + T" } },
    { id = "lock", description = "Shell: Lock", global = "quickshell:lock", defaults = { "SUPER + L" } },
    { id = "tap", kind = "modifierTap", global = "quickshell:x", defaults = { "SUPER + Super_L" } },
    { id = "typo", description = "Window: Typo", dispatch = { fn = "window.nope" }, defaults = { "SUPER + Y" } },
    { id = "picker", dispatch = { fn = "window.center" } },
} }, { demo = { float = { "SUPER + ALT + Space" }, off = false }, other = { close = false } })
hl.env("SKIPPED", skipped[1].id)]], { files = { ["/usr/bin/foot"] = "" } })
        T.ok(sim.load())
        local got = {}
        for _, b in ipairs(mine(sim)) do got[#got + 1] = b.key .. " -> " .. b.dispatcher end
        T.eq(got, { "SUPER + Q -> window.close{}", 'SUPER + ALT + Space -> window.float{{action="toggle"}}',
            "XF86AudioRaiseVolume -> exec_cmd{wpctl}", "SUPER + Return -> exec_cmd{foot}", "SUPER + T -> exec_cmd{foot}",
            "SUPER + L -> global{quickshell:lock}" })
        T.eq(mine(sim)[3].flags.locked and mine(sim)[3].flags.repeating, true)
        T.eq(sim.getenv("SKIPPED"), "tap")
        T.has(sim.G.hyprnux.lib.binds.failures(), "SUPER + Y (demo/typo): unknown dispatcher window.nope")
    end)

    T.test("rules: names, tags, member rules filled by a later policy, disable by name", function()
        -- lib/rules alone: the base's own classes and one-offs would otherwise be in names() too.
        local sim = T.synthetic('{ { "defaults", pkg = "m" } }', { ["m.lua"] = [[
local r = hyprnux.lib.rules
r.classify("dialog", { { title = "^(Open File)(.*)$" }, { title = "^(Save As)(.*)$" } })
r.classify("dialog", { { class = "^(xdg-desktop-portal-gtk)$" } })
r.named({ name = "hyprnux:zotero", match = { class = "^(Zotero)$" }, float = true })
r.layer({ name = "hyprnux:layer:selection", match = { namespace = "selection" }, no_anim = true })
r.named({ match = { class = "x" }, float = true })
r.policies({ dialog = { float = true, center = true, no_blur = true } })
r.policies({ { class = "pip", pin = true, match = { float = true } } })
r.classify("pip", { { title = "^(PiP)$" } })
r.disable("hyprnux:layer:selection")
r.disable("hyprnux:unknown")
hl.env("NAMES", table.concat(r.names(), " "))]] })
        T.ok(sim.load())
        T.eq(sim.getenv("NAMES"), "hyprnux:class:dialog:1 hyprnux:class:dialog:2 hyprnux:class:dialog:3 "
            .. "hyprnux:class:pip:1 hyprnux:layer:selection hyprnux:policy:dialog hyprnux:policy:pip hyprnux:zotero")
        local fx = sim.map_window({ title = "Save As - doc", class = "app" })
        T.eq(fx.tags, { "hyprnux-dialog" })
        T.eq(fx.static, { float = true, center = true })
        T.eq(fx.dynamic, { no_blur = true })
        T.eq(sim.rule("window", "hyprnux:policy:pip:1").match, { title = "^(PiP)$", float = true })
        T.eq(sim.rule("window", "hyprnux:policy:pip:1").effects, { pin = true })
        T.eq(sim.map_layer("selection"), {})
        T.eq(#sim.errors(), 2)
        T.has(sim.errors(), "window rule without a 'package:id' name: nil")
        T.has(sim.errors(), "no rule named 'hyprnux:unknown' to turn off")
    end)
end
