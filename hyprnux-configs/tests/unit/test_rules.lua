-- lib/rules.lua, defaults/rules/*, and hyprsim's rule applicator (the Hyprland behaviour the rule
-- design relies on).
return function(T)
    local H = T.hyprsim
    local C = T.CONFIG

    -- lib/rules.lua alone, on a synthetic base: `src` runs as the one package module.
    local function lib(src, opts)
        opts = opts or {}
        local sim = T.synthetic('{ { "defaults", pkg = "m" } }', { ["m.lua"] = "global <const> *\n" .. src }, opts)
        T.ok(sim.load())
        return sim
    end
    -- The real base, with `custom` as ~/.config/hypr/custom.lua and `files` added.
    local function base(custom, files)
        files = files or {}
        if custom then files[C .. "/custom.lua"] = custom end
        local sim = T.sim({ files = files })
        T.ok(sim.load())
        return sim
    end
    -- The errors about rules (the full base's other domains have their own tests).
    local function rule_errors(sim)
        local out = {}
        for _, e in ipairs(sim.errors()) do
            if e:find("rule", 1, true) then out[#out + 1] = e end
        end
        return out
    end
    -- A bare config: `src` is the main file (Hyprland's own behaviour, no Hyprnux).
    local function bare(src)
        local sim = H.new({ env = { HOME = T.HOME }, files = { [C .. "/hyprland.lua"] = src } })
        T.ok(sim.load())
        return sim
    end

    ------------------------------------------------------------------ hyprsim's applicator

    T.test("applicator: registration order, last match wins; move and center reset each other", function()
        local sim = bare([[
hl.window_rule({ match = { class = "a" }, size = { 1, 1 }, center = true })
hl.window_rule({ match = { class = "a" }, move = { 5, 5 } })
hl.window_rule({ match = { class = "a" }, size = { 2, 2 } })
hl.window_rule({ match = { class = "b" }, move = { 5, 5 } })
hl.window_rule({ match = { class = "b" }, center = false })]])
        T.eq(sim.apply_window({ class = "a" }).static, { size = { 2, 2 }, position = { 5, 5 } })
        T.eq(sim.apply_window({ class = "b" }).static, { center = false })
    end)

    T.test("applicator: a rule without a match, or disabled, never matches; an upsert appends effects", function()
        local sim = bare([[
hl.window_rule({ name = "loose", float = true })
hl.window_rule({ name = "t", match = { class = "a" }, tag = "+one" })
hl.window_rule({ name = "t", tag = "+two" })
hl.window_rule({ name = "off", match = { class = "a" }, pin = true, float = true })
hl.window_rule({ name = "off", enabled = false })]])
        local r = sim.apply_window({ class = "a" })
        T.eq(r.static, {})
        T.eq(r.tags, { "one", "two" })
    end)

    T.test("applicator: dynamic effects are evaluated after placement (float = false sees the final state)", function()
        local sim = bare([[
hl.window_rule({ match = { title = "dialog" }, float = true })
hl.window_rule({ match = { float = false }, no_shadow = true })]])
        T.eq(sim.apply_window({ title = "dialog" }).dynamic, {})
        T.eq(sim.apply_window({ title = "other" }).dynamic, { no_shadow = true })
        local r = sim.apply_window({ title = "pinned", pin = true })
        T.eq(r.pinned, false, "a tiled window is unpinned")
    end)

    T.test("applicator: a tag rule's static effects are applied again after every other rule", function()
        -- Hyprland's recheckStaticRules: this is why a policy's placement sits on per-member rules.
        local sim = bare([[
hl.window_rule({ match = { class = "a" }, tag = "+t" })
hl.window_rule({ match = { tag = "t" }, size = { 1, 1 } })
hl.window_rule({ match = { class = "a" }, size = { 2, 2 } })]])
        T.eq(sim.apply_window({ class = "a" }).static.size, { 1, 1 })
    end)

    T.test("applicator: a tag rule before its tagger still gets its dynamic effects ('+' tags stay)", function()
        local sim = bare([[
hl.window_rule({ match = { tag = "t" }, no_blur = true, float = true })
hl.window_rule({ match = { class = "a" }, tag = "+t" })
hl.window_rule({ match = { tag = "u" }, no_dim = true })
hl.window_rule({ match = { class = "a" }, tag = "u" })]])
        local r = sim.apply_window({ class = "a" })
        T.eq(r.static, { floating = true }, "static effects come from the tag re-check")
        T.eq(r.dynamic, { no_blur = true }, "'+t' survives the re-evaluation, the toggle 'u' does not")
        T.eq(r.tags, { "t", "u" })
    end)

    T.test("applicator: a title change re-evaluates the rules on the title, not the ones on a tag", function()
        local sim = bare([[
hl.window_rule({ match = { title = "pip" }, tag = "+pip" })
hl.window_rule({ match = { title = "pip" }, no_dim = true })
hl.window_rule({ match = { tag = "pip" }, keep_aspect_ratio = true })]])
        local _, w = sim.apply_window({ title = "" })
        local r = sim.update_window(w, { title = "pip" })
        T.eq(r.dynamic, { no_dim = true })
        T.eq(r.tags, { "pip" })
        local _, w2 = sim.apply_window({ title = "pip" })
        T.eq(sim.update_window(w2, { title = "other" }).dynamic, { keep_aspect_ratio = true })
    end)

    T.test("applicator: workspace selectors; the window moves to a rule's workspace before dynamic rules", function()
        local sim = bare([[
hl.window_rule({ match = { workspace = "special:right" }, float = true })
hl.window_rule({ match = { workspace = "name:special:todo" }, pin = true, float = true })
hl.window_rule({ match = { class = "notes" }, workspace = "special:notes silent" })
hl.window_rule({ match = { workspace = "special:notes" }, opacity = "0.9" })]])
        T.eq(sim.apply_window({ workspace = "special:right" }).static, { floating = true })
        T.eq(sim.apply_window({ workspace = "special:todo" }).pinned, true)
        local r = sim.apply_window({ class = "notes" })
        T.eq({ r.workspace, r.dynamic.opacity }, { "special:notes", "0.9" })
    end)

    T.test("applicator: layers match on the namespace only, last rule wins per effect", function()
        local sim = bare([[
hl.layer_rule({ match = { namespace = ".*" }, xray = true, ignore_alpha = 0.1 })
hl.layer_rule({ match = { namespace = "bar" }, ignore_alpha = 0.5 })
hl.layer_rule({ name = "empty", blur = true })]])
        T.eq(sim.apply_layer("bar"), { xray = true, ignore_alpha = 0.5 })
        T.eq(sim.apply_layer("other"), { xray = true, ignore_alpha = 0.1 })
    end)

    ------------------------------------------------------------------ lib/rules

    T.test("lib: classify tags; each member's rule, placed where it joined, gets the whole policy", function()
        local sim = lib([[
local r = hyprnux.lib.rules
r.classify("dlg", { { title = "^(Open)(.*)$" }, { class = "^(portal)$" } })
r.policies({ { class = "dlg", float = true, center = true, no_blur = true } })
r.classify("dlg", { { title = "^(Save)(.*)$" } })]])
        T.eq(sim.rule("window", "hyprnux:class:dlg:3").match, { title = "^(Save)(.*)$" })
        T.eq(sim.rule("window", "hyprnux:policy:dlg"), nil, "a policy is the name of its member rules")
        T.eq(sim.rule("window", "hyprnux:policy:dlg:2").match, { class = "^(portal)$" })
        T.eq(sim.rule("window", "hyprnux:policy:dlg:2").effects, { float = true, center = true, no_blur = true })
        local order = {}
        for _, r in ipairs(sim.window_rules()) do order[#order + 1] = r.name end
        T.eq(order, { "hyprnux:class:dlg:1", "hyprnux:policy:dlg:1", "hyprnux:class:dlg:2", "hyprnux:policy:dlg:2",
            "hyprnux:class:dlg:3", "hyprnux:policy:dlg:3" }, "a member rule stays where its member joined")
        local r = sim.apply_window({ title = "Save As" })
        T.eq({ r.static, r.dynamic, r.tags }, { { floating = true, center = true }, { no_blur = true }, { "hyprnux-dlg" } },
            "a member classified after the policy gets it too")
        T.eq(sim.G.hyprnux.lib.rules.names(), { "hyprnux:class:dlg:1", "hyprnux:class:dlg:2", "hyprnux:class:dlg:3",
            "hyprnux:policy:dlg" })
        T.eq(sim.errors(), {})
    end)

    T.test("lib: policies in list order; a map is sorted by class; match narrows the class", function()
        local sim = lib([[
local r = hyprnux.lib.rules
r.classify("b", { { class = "x" } })
r.classify("a", { { class = "x" } })
r.policies({ { class = "b", size = { 2, 2 } }, { class = "a", size = { 1, 1 } } })
r.classify("c", { { class = "y" } })
r.classify("d", { { class = "y" } })
r.policies({ d = { size = { 4, 4 } }, c = { size = { 3, 3 }, match = { float = true } } })]])
        T.eq(sim.apply_window({ class = "x" }).static.size, { 1, 1 })
        T.eq(sim.apply_window({ class = "y" }).static.size, { 4, 4 })
        T.eq(sim.apply_window({ class = "y", float = true }).static.size, { 4, 4 }, "d is registered after c")
        T.eq(sim.rule("window", "hyprnux:policy:c:1").match, { class = "y", float = true })
    end)

    T.test("lib: disable a tagger, a policy, a one-off or a layer; unknown names are reported", function()
        local sim = lib([[
local r = hyprnux.lib.rules
r.classify("k", { { class = "one" }, { class = "two" } })
r.classify("p", { { class = "three" } })
r.policies({ k = { float = true, no_blur = true }, p = { pin = true, float = true, opacity = "0.5" } })
r.named({ name = "hyprnux:x", match = { class = "one" }, no_dim = true })
r.layer({ name = "hyprnux:layer:bar", match = { namespace = "bar" }, blur = true })
r.disable("hyprnux:class:k:1")
r.disable("hyprnux:policy:p")
r.disable("hyprnux:x")
r.disable("hyprnux:layer:bar")
r.disable("hyprnux:nope")
r.classify("p", { { class = "four" } })]])
        T.eq(sim.apply_window({ class = "one" }).static, {}, "a tagger takes its member's placement with it")
        T.eq(sim.apply_window({ class = "one" }).dynamic, {})
        T.eq(sim.apply_window({ class = "two" }).static, { floating = true })
        T.eq(sim.apply_window({ class = "three" }).static, {}, "a policy takes all its members' placement")
        T.eq(sim.apply_window({ class = "three" }).dynamic, {})
        T.eq(sim.apply_window({ class = "four" }).static, {}, "and the members added later")
        T.eq(sim.apply_layer("bar"), {})
        T.eq(sim.errors(), { 'require("hyprnux: rules"): no rule named \'hyprnux:nope\' to turn off' })
        T.has(sim.G.hyprnux.report_text(), "rules: 8 named, 4 turned off: hyprnux:class:k:1, hyprnux:layer:bar, hyprnux:policy:p, hyprnux:x")
    end)

    T.test("lib: bad input is reported and skipped, never raised", function()
        local sim = lib([[
local r = hyprnux.lib.rules
r.classify("bad name", { { class = "a" } })
r.classify("k", { class = "a" })
r.classify("k", { {}, { class = "b" } })
r.policies({ { class = "k", match = { class = "c" }, float = true } })
r.policies({ k = 5 })
r.policies("x")
r.named({ match = { class = "a" }, float = true })
r.layer({ name = "nameless" })
hl.env("DONE", "1")]])
        T.eq(sim.getenv("DONE"), "1")
        T.eq(sim.errors(), {
            'require("hyprnux: rules"): bad class name: bad name',
            'require("hyprnux: rules"): class \'k\': expected a list of match tables',
            'require("hyprnux: rules"): class \'k\': match 1 is not a non-empty table',
            'require("hyprnux: rules"): policy \'k\': member 1 already matches on \'class\'; its placement is skipped',
            'require("hyprnux: rules"): policy \'k\': expected a table of effects',
            'require("hyprnux: rules"): policies: expected a table',
            'require("hyprnux: rules"): window rule without a \'package:id\' name: nil',
            'require("hyprnux: rules"): layer rule without a \'package:id\' name: nameless',
        })
    end)

    ------------------------------------------------------------------ defaults/rules

    T.test("defaults: every rule is named hyprnux:..., one layer rule per namespace, workspace rule kept", function()
        local sim = base()
        local seen = {}
        for _, kind in ipairs({ "window_rules", "layer_rules" }) do
            for _, r in ipairs(sim[kind]()) do
                T.ok(type(r.name) == "string" and r.name:match("^hyprnux:"), "unnamed rule " .. H.serialize(r.match))
                if kind == "layer_rules" then
                    T.ok(not seen[r.match.namespace], "two layer rules for " .. tostring(r.match.namespace))
                    seen[r.match.namespace] = true
                end
            end
        end
        T.eq(#sim.layer_rules(), 10)
        T.eq(#sim.workspace_rules(), 1)
        T.eq(sim.workspace_rules()[1].spec, { workspace = "special:special", gaps_out = 30 })
        T.eq(rule_errors(sim), {})
    end)

    T.test("defaults: what the classes get", function()
        local sim = base()
        local function map(w) local r = sim.apply_window(w); return { r.static, r.dynamic, r.tags } end
        T.eq(map({ title = "Save As — report.odt", class = "xdg-desktop-portal-gtk" }),
            { { floating = true, center = true }, { no_blur = true }, { "hyprnux-file-dialog" } })
        T.eq(map({ class = "org.pulseaudio.pavucontrol", title = "Volume Control" })[1],
            { floating = true, center = true, size = { "(monitor_w*0.45)", "(monitor_h*0.45)" } })
        T.eq(map({ class = "firefox", title = "Picture-in-Picture" }),
            { { floating = true, pin = true, size = { "(monitor_w*0.25)", "(monitor_h*0.25)" },
                position = { "(monitor_w*0.73)", "(monitor_h*0.72)" } }, { no_blur = true, keep_aspect_ratio = true }, { "hyprnux-pip" } })
        T.eq(map({ class = "steam_app_570", title = "Dota 2" })[2], { no_blur = true, no_shadow = true, immediate = true })
        T.eq(map({ class = "foot", title = "~" }), { {}, { no_blur = true, no_shadow = true }, {} })
        T.eq(map({ class = "java", title = "Minecraft 1.21.1" })[2], { no_blur = true, no_shadow = true, immediate = true })
        T.eq(map({ class = "pavucontrol-qt", title = "Volume Control" })[1].size, { "(monitor_w*0.45)", "(monitor_h*0.45)" })
        for _, w in ipairs({ { class = "zen", title = "Zen — Sharing Indicator" }, { class = "firefox", title = "Firefox - Indicateur de partage" },
            { class = "chromium", title = "meet.example.org is sharing your screen." } }) do
            T.eq(map(w)[3], { "hyprnux-sharing-indicator" }, w.title)
        end
        T.eq(map({ class = "foot", title = "vim — Sharing Indicator" })[3], {}, "another app's title is not the indicator")
    end)

    T.test("defaults: your later rules beat a class's placement, as plain rules did", function()
        local sim = base([[
hl.window_rule({ match = { float = 0, workspace = "special:right" }, float = true })
hl.window_rule({ match = { float = 0, workspace = "special:right" }, size = { "19%", "90%" } })
hl.window_rule({ match = { float = 0, workspace = "special:right" }, move = { "80%", "5%" } })
hl.window_rule({ match = { class = "^(UnrealEditor)$" }, center = false })]])
        T.eq(sim.apply_window({ class = "pavucontrol", workspace = "special:right" }).static,
            { floating = true, size = { "19%", "90%" }, position = { "80%", "5%" } })
        T.eq(sim.apply_window({ class = "UnrealEditor", title = "Open File" }).static, { floating = true, center = false })
    end)

    T.test("defaults: a package or machine drop-in rule beats a class's placement (each layer beats the ones before)", function()
        local rule = 'hl.window_rule({ name = "%s:pavu", match = { class = "^(pavucontrol)$" }, float = false, size = { 800, 600 }, keep_aspect_ratio = false })\n'
        for dir, who in pairs({ ["/usr/share/hyprnux/hyprland.d"] = "pkg", ["/etc/hyprnux/hyprland.d"] = "admin" }) do
            local sim = T.sim({ files = { [dir .. "/50-x.lua"] = rule:format(who) }, dirs = { "/usr/share/hyprnux/hyprland.d", "/etc/hyprnux/hyprland.d" } })
            T.ok(sim.load())
            local r = sim.apply_window({ class = "pavucontrol", title = "Volume Control" })
            T.eq({ r.floating, r.static.size, r.dynamic.keep_aspect_ratio }, { false, { 800, 600 }, false }, dir)
            T.eq(rule_errors(sim), {})
        end
    end)

    T.test("defaults: a drop-in switches a policy or a member off before the policies are declared", function()
        local src = 'hyprnux.lib.rules.disable("hyprnux:policy:pip")\nhyprnux.lib.rules.disable("hyprnux:policy:utility-md:1")\n'
            .. 'hyprnux.lib.rules.disable("hyprnux:policy:nothing")\n'
        local sim = T.sim({ files = { ["/etc/hyprnux/hyprland.d/80-admin.lua"] = src }, dirs = { "/usr/share/hyprnux/hyprland.d", "/etc/hyprnux/hyprland.d" } })
        T.ok(sim.load())
        local pip = sim.apply_window({ class = "firefox", title = "Picture-in-Picture" })
        T.eq({ pip.floating, pip.pinned, pip.dynamic.keep_aspect_ratio }, { false, false, nil })
        T.eq(sim.apply_window({ class = "pavucontrol" }).static, {})
        T.eq(sim.apply_window({ class = "nm-connection-editor" }).floating, true, "the other members keep theirs")
        T.eq(sim.apply_window({ class = "pavucontrol-qt" }).floating, true)
        T.eq(rule_errors(sim), { 'require("hyprnux: rules"): no rule named \'hyprnux:policy:nothing\' to turn off' },
            "a name no layer creates is reported once the policies are in")
    end)

    T.test("lib: a class or policy name switched off before it exists stays off when it comes", function()
        local sim = lib([[
local r = hyprnux.lib.rules
r.disable("hyprnux:class:late:2")
r.disable("hyprnux:policy:later")
r.classify("late", { { class = "a" }, { class = "b" } })
r.classify("later", { { class = "c" } })
r.policies({ late = { float = true }, later = { pin = true, float = true } })
r.named({ name = "hyprnux:once", match = { class = "a" }, no_dim = true })
r.disable("hyprnux:once")
r.named({ name = "hyprnux:once", match = { class = "a" }, no_dim = true })
r.settle()]])
        T.eq(sim.apply_window({ class = "a" }).static, { floating = true })
        T.eq(sim.apply_window({ class = "a" }).dynamic, {}, "a rule switched off stays off when registered again")
        T.eq(sim.apply_window({ class = "b" }).static, {})
        T.eq(sim.apply_window({ class = "b" }).tags, {}, "its tagger is off too")
        T.eq(sim.apply_window({ class = "c" }).static, {})
        T.eq(sim.errors(), {})
    end)

    T.test("settings.lua: rules_off switches rules off by name, window_classes join a class", function()
        local sim = base(nil, { [C .. "/hyprnux/settings.lua"] = [[return {
    rules_off = { "hyprnux:policy:pip", "hyprnux:tearing-minecraft", "hyprnux:layer:all", "hyprnux:typo" },
    window_classes = { ["utility-md"] = { { class = "^(org\\.gnome\\.Calculator)$" } }, float = { { class = "^(kcalc)$" } },
        tiled = { { class = "^dev\\.warp\\.Warp$" } } },
}]] })
        T.eq(sim.apply_window({ class = "firefox", title = "Picture-in-Picture" }).static, {})
        T.eq(sim.apply_window({ class = "firefox", title = "Picture-in-Picture" }).dynamic, { no_blur = true, no_shadow = true })
        T.eq(sim.apply_window({ class = "java", title = "minecraft 1.21" }).dynamic, { no_blur = true, no_shadow = true })
        T.eq(sim.apply_window({ class = "dev.warp.Warp", title = "Warp", float = true }).static, { floating = false },
            "the tiled class has no member by default, and one added from Settings tiles")
        T.eq(sim.apply_layer("anything"), {})
        local calc = sim.apply_window({ class = "org.gnome.Calculator" })
        T.eq(calc.static, { floating = true, center = true, size = { "(monitor_w*0.45)", "(monitor_h*0.45)" } })
        T.eq(calc.tags, { "hyprnux-utility-md" })
        T.eq(sim.apply_window({ class = "kcalc" }).tags, { "hyprnux-float" }, "a class without a policy only tags")
        T.eq(rule_errors(sim), { 'require("hyprnux: rules"): no rule named \'hyprnux:typo\' to turn off' })
        T.has(sim.G.hyprnux.lib.rules.names(), "hyprnux:class:utility-md:5")
    end)
end
