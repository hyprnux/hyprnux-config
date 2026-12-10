-- hyprnux.load_plugin (lib/core, lib/plugins): a plugin built for another Hyprland line, or with
-- libraries that are gone, is left out and says so; another commit of the same release line loads
-- (the plugin's own guard decides, and the step says it); whatever the check cannot tell, or breaks
-- on, loads the plugin as before. The drop-in of hyprnux-appmenu is the real one (skipped when that
-- package is not next to this one), hyprglass's is the shape its recipe writes.
return function(T)
    local DIR = "/usr/share/hyprnux/hyprland.d"
    local RUNNING = "11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947"
    local OTHER = ("2"):rep(40)
    local GLASS_SO = "/usr/lib/hyprglass/hyprglass.so"
    local APP_SO = "/usr/lib/hyprnux-appmenu/hyprnux-appmenu.so"

    -- The drop-in hyprglass's recipe writes (a test of the recipes holds the recipe to this text).
    local GLASS = table.concat({
        "if hyprnux and hyprnux.load_plugin then",
        "    hyprnux.load_plugin({ name = 'hyprglass', path = '/usr/lib/hyprglass/hyprglass.so' })",
        "else",
        "    hl.plugin.load('/usr/lib/hyprglass/hyprglass.so')",
        "end",
    }, "\n") .. "\n"

    -- The witness a package writes, one key=value per line. `tag` is the Hyprland tag it was built for
    -- (v0.57.2 by default; false writes no tag line).
    local function witness(commit, sonames, format, tag)
        local lines = { "format=" .. (format or "1"), "hyprland=0.57.2-1", "hyprland-commit=" .. commit }
        if tag ~= false then lines[#lines + 1] = "hyprland-tag=" .. (tag or "v0.57.2") end
        for _, so in ipairs(sonames or {}) do lines[#lines + 1] = "soname=" .. so end
        return table.concat(lines, "\n") .. "\n"
    end

    -- hl.version() is pinned by a drop-in ahead of the others (the double answers with the Hyprland
    -- it follows otherwise). A string is the answer, false takes the function away and
    -- { lua = "<expression>" } answers that expression. The default is 0.58.0, the line after the one
    -- the witnesses are built for: a Hyprland updated, and the plugin not rebuilt yet.
    local function version_dropin(version)
        if version == false then return "global <const> *\nhl.version = nil\n" end
        if type(version) == "table" then
            return ("global <const> *\nhl.version = function() return %s end\n"):format(version.lua)
        end
        return ("global <const> *\nhl.version = function() return %q end\n"):format(version)
    end

    local function load(files, opts)
        opts = opts or {}
        local env = opts.env or { HYPRLAND_INSTANCE_SIGNATURE = RUNNING .. "_1764590000_123456" }
        local all = {}
        for path, text in pairs(files) do all[path] = text end
        local version = opts.version
        if version == nil then version = "0.58.0" end
        all[DIR .. "/10-running-version.lua"] = version_dropin(version)
        local sim = T.sim({ files = all, env = env, plugins = opts.plugins, dirs = { DIR }, real = opts.real })
        T.ok(sim.load())
        T.eq(sim.errors(), opts.errors or {})
        T.eq(sim.runtime_errors(), {})
        T.eq(sim.violations(), {}, "no global, dofile, timer or subprocess at load")
        return sim
    end

    local function loads(sim)
        local out = {}
        for _, c in ipairs(sim.calls()) do
            if c.fn == "plugin.load" then out[#out + 1] = c.args[1] end
        end
        return out
    end

    -- hyprglass's drop-in, its witness and the libraries it links, as a package installs them.
    local function glass(commit, present, extra, tag)
        local files = {
            [DIR .. "/20-hyprglass.lua"] = GLASS,
            ["/usr/lib/hyprglass/stack"] = witness(commit, { "libhyprgraphics.so.6", "libaquamarine.so.8" }, nil, tag),
        }
        for _, so in ipairs(present or { "libhyprgraphics.so.6", "libaquamarine.so.8" }) do files["/usr/lib/" .. so] = "" end
        for p, c in pairs(extra or {}) do files[p] = c end
        return files
    end

    T.test("plugin load: the same Hyprland and every library there loads the plugin, with no notice", function()
        local sim = load(glass(RUNNING))
        T.eq(loads(sim), { GLASS_SO })
        T.eq(sim.notifications(), {})
        for _, step in ipairs(sim.G.hyprnux.steps) do T.ok(step.kind ~= "plugin", "a plugin that loads has no step of its own") end
    end)

    T.test("plugin load: another commit keeps the plugin out, says so, and the rest of the config loads", function()
        local sim = load(glass(OTHER, nil, { [T.CONFIG .. "/custom.lua"] = 'hl.env("CUSTOM_RAN", "1")\n' }))
        T.eq(loads(sim), {})
        T.eq(#sim.notifications(), 1)
        local text = sim.notifications()[1].text
        T.has(text, "hyprglass")
        T.has(text, "not loaded")
        T.has(text, "0.57.2-1")
        T.has(text, OTHER:sub(1, 12), "the commit it was built for")
        T.has(text, RUNNING:sub(1, 12), "the running commit")
        T.eq(T.step(sim, GLASS_SO).status, "paused")
        T.has(sim.G.hyprnux.report_text(), "paused")
        T.eq(sim.getenv("CUSTOM_RAN"), "1", "custom.lua still ran")
    end)

    T.test("plugin load: a library that is gone keeps the plugin out and names it", function()
        local sim = load(glass(RUNNING, { "libaquamarine.so.8" }))
        T.eq(loads(sim), {})
        T.eq(#sim.notifications(), 1)
        T.has(sim.notifications()[1].text, "libhyprgraphics.so.6")
        T.hasnt(sim.notifications()[1].text, "libaquamarine.so.8")
        T.eq(T.step(sim, GLASS_SO).status, "paused")
    end)

    T.test("plugin load: the commit is checked first, the libraries after", function()
        local sim = load(glass(OTHER, {}))
        T.eq(#sim.notifications(), 1)
        T.has(sim.notifications()[1].text, "commit")
    end)

    T.test("plugin load: a notification that refuses its icon still says it, without one", function()
        -- A drop-in ahead of hyprglass's makes the notification call refuse an icon, as Hyprland does for a name it does not know.
        local files = glass(OTHER, nil, { [DIR .. "/10-refuse-icon.lua"] = table.concat({
            "global <const> *",
            "local create = hl.notification.create",
            "hl.notification.create = function(n)",
            "    if type(n) == 'table' and n.icon ~= nil then error(\"create: invalid 'icon'\") end",
            "    return create(n)",
            "end",
        }, "\n") .. "\n" })
        local sim = load(files)
        T.eq(loads(sim), {})
        T.eq(#sim.notifications(), 1)
        T.has(sim.notifications()[1].text, "not loaded")
        T.eq(sim.notifications()[1].opts.icon, nil, "made without the icon")
    end)

    T.test("plugin load: a notification that cannot be made leaves the plugin out and the config whole", function()
        local files = glass(OTHER, nil, {
            [DIR .. "/10-no-notification.lua"] = "global <const> *\nhl.notification.create = function() error('no notifications here') end\n",
            [T.CONFIG .. "/custom.lua"] = 'hl.env("CUSTOM_RAN", "1")\n',
        })
        local sim = load(files)
        T.eq(loads(sim), {})
        T.eq(T.step(sim, GLASS_SO).status, "paused")
        T.eq(sim.getenv("CUSTOM_RAN"), "1")
    end)

    T.test("plugin load: no witness loads the plugin as before", function()
        local files = glass(OTHER)
        files["/usr/lib/hyprglass/stack"] = nil
        local sim = load(files)
        T.eq(loads(sim), { GLASS_SO })
        T.eq(sim.notifications(), {})
    end)

    T.test("plugin load: a witness that cannot be read loads the plugin as before", function()
        for name, text in pairs({
            ["an empty file"] = "",
            ["text that is no witness"] = "this is not a witness\n",
            ["a format it does not know"] = witness(OTHER, { "libgone.so.1" }, "2"),
            ["no commit"] = "format=1\nhyprland=0.57.2-1\nsoname=libgone.so.1\n",
            ["a commit that is not a hash"] = witness("unknown", { "libgone.so.1" }),
        }) do
            local files = glass(RUNNING)
            files["/usr/lib/hyprglass/stack"] = text
            local sim = load(files)
            T.eq(loads(sim), { GLASS_SO }, name)
            T.eq(sim.notifications(), {}, name)
        end
    end)

    T.test("plugin load: a Hyprland whose commit cannot be read loads the plugin as before", function()
        for name, env in pairs({
            ["no signature"] = { HOME = T.HOME },
            ["an empty signature"] = { HYPRLAND_INSTANCE_SIGNATURE = "" },
            ["a signature that is no commit"] = { HYPRLAND_INSTANCE_SIGNATURE = "unknown_1764590000_1" },
            ["a short commit"] = { HYPRLAND_INSTANCE_SIGNATURE = "abc123_1764590000_1" },
        }) do
            local sim = load(glass(OTHER), { env = env })
            T.eq(loads(sim), { GLASS_SO }, name)
            T.eq(sim.notifications(), {}, name)
        end
    end)

    T.test("plugin load: with no running commit a library that is gone still keeps the plugin out", function()
        local sim = load(glass(RUNNING, {}), { env = { HOME = T.HOME } })
        T.eq(loads(sim), {})
        T.eq(#sim.notifications(), 1)
    end)

    local function plugin_steps(sim)
        local out = {}
        for _, step in ipairs(sim.G.hyprnux.steps) do
            if step.kind == "plugin" then out[#out + 1] = step end
        end
        return out
    end

    T.test("plugin load: another commit of the same release line loads the plugin, with no notice, and the step says it is delegated", function()
        for _, running in ipairs({ "0.57.2", "0.57.3", "0.57.10" }) do
            local sim = load(glass(OTHER), { version = running })
            T.eq(loads(sim), { GLASS_SO }, running)
            T.eq(sim.notifications(), {}, running)
            T.eq(#plugin_steps(sim), 1, running)
            local step = T.step(sim, GLASS_SO)
            T.eq(step.status, "ok", running)
            T.has(step.detail, "delegated", running)
            T.has(sim.G.hyprnux.report_text(), "delegated", running)
        end
    end)

    T.test("plugin load: another release line keeps the plugin out, whatever the patch release", function()
        for _, running in ipairs({ "0.56.2", "0.58.0", "1.57.2", "0.570.2", "0.5.7" }) do
            local sim = load(glass(OTHER), { version = running })
            T.eq(loads(sim), {}, running)
            T.eq(#sim.notifications(), 1, running)
            T.has(sim.notifications()[1].text, "not loaded", running)
            T.has(sim.notifications()[1].text, running .. ", commit", "the running version, as the notice names it")
            T.eq(T.step(sim, GLASS_SO).status, "paused", running)
        end
    end)

    T.test("plugin load: the same release line with a library that is gone keeps the plugin out", function()
        local sim = load(glass(OTHER, { "libaquamarine.so.8" }), { version = "0.57.3" })
        T.eq(loads(sim), {})
        T.eq(#sim.notifications(), 1)
        T.has(sim.notifications()[1].text, "libhyprgraphics.so.6")
        T.eq(T.step(sim, GLASS_SO).status, "paused")
        T.eq(#plugin_steps(sim), 1, "one step: the plugin is paused, not delegated")
    end)

    T.test("plugin load: a witness tag that is read and is not a release keeps another commit out, on the same line too", function()
        for name, tag in pairs({
            ["a commit after a release"] = "v0.57.2-4-g2222222",
            ["a tag with no v"] = "0.57.2",
            ["a tag with two numbers"] = "v0.57",
            ["a tag with four numbers"] = "v0.57.2.1",
            ["a release candidate"] = "v0.57.2-rc1",
        }) do
            for _, running in ipairs({ "0.57.2", false }) do
                local sim = load(glass(OTHER, nil, nil, tag), { version = running })
                local label = name .. ", running " .. tostring(running)
                T.eq(loads(sim), {}, label)
                T.eq(#sim.notifications(), 1, label)
                T.eq(T.step(sim, GLASS_SO).status, "paused", label)
            end
        end
    end)

    T.test("plugin load: a witness with no tag, or an empty one, loads another commit, unchecked, with no notice", function()
        for name, tag in pairs({ ["no tag line"] = false, ["an empty tag"] = "", ["a tag of spaces"] = "   " }) do
            for _, running in ipairs({ "0.57.3", "0.58.0", false }) do
                local label = name .. ", running " .. tostring(running)
                local sim = load(glass(OTHER, nil, nil, tag), { version = running })
                T.eq(loads(sim), { GLASS_SO }, label)
                T.eq(sim.notifications(), {}, label)
                T.eq(#plugin_steps(sim), 1, label)
                local step = T.step(sim, GLASS_SO)
                T.eq(step.status, "ok", label)
                T.has(step.detail, "unchecked tag", label)
            end
            local same = load(glass(RUNNING, nil, nil, tag))
            T.eq(loads(same), { GLASS_SO }, name)
            T.eq(#plugin_steps(same), 0, name .. ", the same commit: no step")
        end
    end)

    T.test("plugin load: a witness with no tag still keeps the plugin out for a library that is gone", function()
        for name, tag in pairs({ ["no tag line"] = false, ["an empty tag"] = "" }) do
            local sim = load(glass(OTHER, { "libaquamarine.so.8" }, nil, tag), { version = "0.57.3" })
            T.eq(loads(sim), {}, name)
            T.eq(#sim.notifications(), 1, name)
            T.has(sim.notifications()[1].text, "libhyprgraphics.so.6", name)
            T.eq(T.step(sim, GLASS_SO).status, "paused", name)
            T.eq(#plugin_steps(sim), 1, name)
        end
    end)

    T.test("plugin load: a witness tag that is not a release loads the plugin on the same commit", function()
        local sim = load(glass(RUNNING, nil, nil, "v0.57.2-4-g2222222"))
        T.eq(loads(sim), { GLASS_SO })
        T.eq(sim.notifications(), {})
        T.eq(#plugin_steps(sim), 0)
    end)

    T.test("plugin load: a running line that cannot be read loads another commit, once, unchecked, with no notice", function()
        for name, version in pairs({
            ["no hl.version"] = false,
            ["a hl.version that raises"] = { lua = "error('no version here')" },
            ["a version that is no text"] = { lua = "57" },
            ["an empty version"] = "",
            ["two numbers"] = "0.57",
            ["a v in front"] = "v0.57.2",
            ["a suffix"] = "0.57.2-git",
            ["text"] = "unknown",
        }) do
            local sim = load(glass(OTHER), { version = version })
            T.eq(loads(sim), { GLASS_SO }, name)
            T.eq(sim.notifications(), {}, name)
            T.eq(#plugin_steps(sim), 1, name)
            local step = T.step(sim, GLASS_SO)
            T.eq(step.status, "ok", name)
            T.has(step.detail, "unchecked line", name)
        end
    end)

    T.test("plugin load: a running line that cannot be read still keeps the plugin out for a library that is gone", function()
        local sim = load(glass(OTHER, { "libaquamarine.so.8" }), { version = false })
        T.eq(loads(sim), {})
        T.eq(#sim.notifications(), 1)
        T.has(sim.notifications()[1].text, "libhyprgraphics.so.6")
        T.eq(T.step(sim, GLASS_SO).status, "paused")
    end)

    T.test("plugin load: the same commit loads the plugin with no step, whatever hl.version() says", function()
        for _, version in ipairs({ "0.58.0", "0.57.2", "unknown" }) do
            local sim = load(glass(RUNNING), { version = version })
            T.eq(loads(sim), { GLASS_SO }, version)
            T.eq(sim.notifications(), {}, version)
            T.eq(#plugin_steps(sim), 0, version)
        end
        local sim = load(glass(RUNNING), { version = false })
        T.eq(loads(sim), { GLASS_SO })
        T.eq(#plugin_steps(sim), 0)
    end)

    T.test("plugin load: a copy that is already loaded and fits another commit of its line is registered once", function()
        local sim = load(glass(OTHER), { plugins = { "hyprglass" }, version = "0.57.3" })
        T.eq(loads(sim), { GLASS_SO })
        T.eq(sim.notifications(), {})
        T.eq(T.step(sim, GLASS_SO).status, "ok")
    end)

    T.test("plugin load: a drop-in on a base without the function loads the plugin directly", function()
        local sim = T.sim({ files = {
            [T.CONFIG .. "/hyprland.lua"] = 'require("' .. DIR .. '/20-hyprglass.lua")\n',
            [DIR .. "/20-hyprglass.lua"] = GLASS,
            ["/usr/lib/hyprglass/stack"] = witness(OTHER, { "libgone.so.1" }),
        }, env = { HYPRLAND_INSTANCE_SIGNATURE = RUNNING .. "_1_1" }, dirs = { DIR } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(loads(sim), { GLASS_SO })
    end)

    -- A synthetic base: the real core, and whatever lib/plugins.lua the case gives (or none).
    local function synthetic(plugins_source, files)
        local modules = {}
        if plugins_source then modules["lib/plugins.lua"] = plugins_source end
        local f = files or {}
        f[DIR .. "/20-hyprglass.lua"] = GLASS
        f["/usr/lib/hyprglass/stack"] = witness(OTHER, { "libgone.so.1" })
        local sim = T.synthetic('{ { "packages", dir = "' .. DIR .. '" } }', modules,
            { files = f, env = { HYPRLAND_INSTANCE_SIGNATURE = RUNNING .. "_1_1" }, dirs = { DIR } })
        T.ok(sim.load())
        return sim
    end

    T.test("plugin load: a base that lacks lib/plugins loads the plugin directly", function()
        local sim = synthetic(nil)
        T.eq(sim.errors(), {})
        T.eq(loads(sim), { GLASS_SO })
    end)

    T.test("plugin load: a lib/plugins that raises loads the plugin once, directly, and reports it", function()
        local sim = synthetic('global <const> *\nreturn { load = function() error("boom") end }\n')
        T.eq(loads(sim), { GLASS_SO })
        T.eq(#sim.errors(), 1)
        T.has(sim.errors()[1], "boom")
    end)

    T.test("plugin load: a lib/plugins that cannot be compiled loads the plugin directly", function()
        local sim = synthetic("this is not lua (\n")
        T.eq(loads(sim), { GLASS_SO })
    end)

    T.test("plugin load: a check that breaks inside loads the plugin as before", function()
        -- A readable witness of the running Hyprland, and a list of library folders that is no list:
        -- the real check raises while it looks for the library, and the plugin loads.
        local sim = T.sim({ files = {
            [T.CONFIG .. "/custom.lua"] = 'hyprnux.load_plugin({ name = "x", path = "/usr/lib/x/x.so", lib_dirs = 5 })\n',
            ["/usr/lib/x/stack"] = witness(RUNNING, { "libz.so.1" }),
        }, env = { HYPRLAND_INSTANCE_SIGNATURE = RUNNING .. "_1_1" }, dirs = { DIR } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(loads(sim), { "/usr/lib/x/x.so" })
        T.eq(sim.notifications(), {})
    end)

    T.test("plugin load: a copy that is already loaded stays registered, so a reload does not unload it", function()
        local sim = load(glass(OTHER), { plugins = { "hyprglass" } })
        T.eq(loads(sim), { GLASS_SO })
        T.eq(sim.notifications(), {})
        local step = T.step(sim, GLASS_SO)
        T.eq(step.status, "kept")
        T.has(step.detail, "loaded copy stays")
    end)

    T.test("plugin load: another plugin of another name is no reason to keep one that does not fit", function()
        local sim = load(glass(OTHER), { plugins = { "something-else" } })
        T.eq(loads(sim), {})
        T.eq(#sim.notifications(), 1)
    end)

    T.test("plugin load: a reload checks again, and says it again", function()
        local sim = load(glass(OTHER))
        T.eq(#sim.notifications(), 1)
        sim.reload()   -- the double clears what the first load recorded
        T.eq(loads(sim), {})
        T.eq(#sim.notifications(), 1)
        T.eq(T.step(sim, GLASS_SO).status, "paused")
    end)

    T.test("plugin load: a call with no path is refused", function()
        local sim = T.sim({ files = { [T.CONFIG .. "/custom.lua"] = 'hyprnux.load_plugin({ name = "x" })\n' }, dirs = { DIR } })
        T.ok(sim.load())
        T.eq(loads(sim), {})
        T.eq(#sim.errors(), 1)
        T.has(sim.errors()[1], "load_plugin")
    end)

    T.test("plugin load: hyprnux-appmenu's own drop-in, on the same Hyprland and on another", function()
        local source = T.sibling("hyprnux-appmenu", "hyprland/hyprnux-appmenu.lua")
        if not source then return end
        T.has(source, 'name = "hyprnux-appmenu"')
        T.has(source, 'hl.plugin.load("' .. APP_SO .. '")', "the fallback")
        local files = { [DIR .. "/30-hyprnux-appmenu.lua"] = source, ["/usr/lib/hyprnux-appmenu/stack"] = witness(RUNNING) }
        local sim = load(files)
        T.eq(loads(sim), { APP_SO })
        T.eq(sim.notifications(), {})

        files["/usr/lib/hyprnux-appmenu/stack"] = witness(OTHER)
        sim = load(files)
        T.eq(loads(sim), {})
        T.eq(#sim.notifications(), 1)
        T.has(sim.notifications()[1].text, "hyprnux-appmenu")
        T.eq(T.step(sim, APP_SO).status, "paused")
    end)

    T.test("plugin load: hyprnux-appmenu's own drop-in loads another commit of the same release line", function()
        local source = T.sibling("hyprnux-appmenu", "hyprland/hyprnux-appmenu.lua")
        if not source then return end
        local sim = load({ [DIR .. "/30-hyprnux-appmenu.lua"] = source, ["/usr/lib/hyprnux-appmenu/stack"] = witness(OTHER) },
            { version = "0.57.3" })
        T.eq(loads(sim), { APP_SO })
        T.eq(sim.notifications(), {})
        T.has(T.step(sim, APP_SO).detail, "delegated")
    end)
end
