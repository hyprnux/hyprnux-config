-- lib/apps and defaults/{prefs,apps}.lua: each app role resolved once per load from PATH
-- (Settings' choice first), with no subprocess.
return function(T)
    local C = T.CONFIG

    -- A synthetic base whose module registers `candidates` and records the resolution.
    local function resolve(candidates, opts)
        opts = opts or {}
        local src = { "global <const> *", "local apps = hyprnux.lib.apps", "local out = {}" }
        for role, list in pairs(candidates) do
            src[#src + 1] = ("apps.register(%q, %s)"):format(role, T.hyprsim.serialize(list))
        end
        src[#src + 1] = [[
for _, role in ipairs(apps.ROLES) do
    local cmd, source = apps.resolve(role)
    out[#out + 1] = role .. "=" .. tostring(cmd) .. "/" .. source
end
hl.env("R", table.concat(out, ","))]]
        local files = opts.files or {}
        if opts.settings then files[C .. "/hyprnux/settings.lua"] = opts.settings end
        local sim = T.synthetic('{ { "t", pkg = "m" } }', { ["m.lua"] = table.concat(src, "\n") },
            { files = files, env = { PATH = opts.path or "/opt/a:/opt/b" }, dirs = opts.dirs })
        T.ok(sim.load())
        local r = {}
        for part in sim.getenv("R"):gmatch("[^,]+") do
            local role, v = part:match("^(%w+)=(.*)$")
            r[role] = v
        end
        return r, sim
    end

    T.test("resolve: the first candidate on PATH, in candidate order, whatever the PATH order", function()
        local r = resolve({ terminal = { "missing", "kitty -1", "foot" }, browser = { "firefox" } },
            { files = { ["/opt/a/foot"] = "", ["/opt/b/kitty"] = "", ["/usr/bin/firefox"] = "" } })
        T.eq(r.terminal, "kitty -1/default")
        T.eq(r.browser, "nil/none", "only PATH dirs count")
        T.eq(r.fileManager, "nil/none", "an unregistered role")
    end)

    T.test("resolve: VAR=value prefixes, absolute paths, requires, and directories named like a program", function()
        local r = resolve({
            terminal = { "LANG=C TERM=x kitty -1" },
            browser = { "/opt/apps/zen --profile x" },
            codeEditor = { { command = "kitty -1 nvim", requires = { "kitty", "nvim" } },
                { command = "kitty -1 micro", requires = { "kitty", "micro" } } },
            fileManager = { "yazi", "dolphin" },
        }, { files = { ["/opt/a/kitty"] = "", ["/opt/apps/zen"] = "", ["/opt/b/micro"] = "", ["/opt/b/dolphin"] = "" },
             dirs = { "/opt/a/yazi" } })
        T.eq(r.terminal, "LANG=C TERM=x kitty -1/default")
        T.eq(r.browser, "/opt/apps/zen --profile x/default")
        T.eq(r.codeEditor, "kitty -1 micro/default", "nvim is missing, so the next candidate")
        T.eq(r.fileManager, "dolphin/default", "a directory on PATH is not a program")
    end)

    T.test("resolve: the Settings choice wins when installed, else the defaults (noted)", function()
        local r, sim = resolve({ terminal = { "foot" }, browser = { "firefox" } }, {
            files = { ["/opt/a/foot"] = "", ["/opt/a/firefox"] = "", ["/opt/b/alacritty"] = "" },
            settings = 'return { apps = { terminal = "alacritty -e fish", browser = "chromium" } }' })
        T.eq(r.terminal, "alacritty -e fish/settings")
        T.eq(r.browser, "firefox/default")
        T.has(sim.G.hyprnux.report_text(), "terminal=alacritty -e fish (settings)")
        T.has(sim.G.hyprnux.report_text(), "browser=firefox (default) [Settings choice 'chromium' is not installed]")
    end)

    T.test("resolve: a Settings choice that is blank or not one printable line is ignored (noted)", function()
        for _, bad in ipairs({ "", "   ", "foot\nrm -rf ~", "foot\0", "foot\t-e x" }) do
            local r, sim = resolve({ terminal = { "kitty" } }, { files = { ["/opt/a/foot"] = "", ["/opt/a/kitty"] = "" },
                settings = ("return { apps = { terminal = %q } }"):format(bad) })
            T.eq(r.terminal, "kitty/default", bad)
            T.has(sim.G.hyprnux.report_text(), "terminal=kitty (default) [Settings choice ignored: ")
        end
    end)

    T.test("state_text: one role<TAB>command<TAB>source line per role, in M.ROLES order", function()
        local sim = T.sim({ files = { ["/usr/bin/foot"] = "", ["/usr/bin/firefox"] = "", ["/usr/bin/alacritty"] = "",
            [C .. "/hyprnux/settings.lua"] = 'return { apps = { terminal = "alacritty -e fish" } }' } })
        T.ok(sim.load())
        local apps = sim.G.hyprnux.lib.apps
        local lines = {}
        for line in (apps.state_text() .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
        T.eq(#lines, #apps.ROLES)
        T.eq(lines[1], "terminal\talacritty -e fish\tsettings")
        T.eq(lines[2], "fileManager\t\tnone")
        T.eq(lines[3], "browser\tfirefox\tdefault")
        for i, role in ipairs(apps.ROLES) do T.eq(lines[i]:match("^[^\t]*"), role) end
    end)

    T.test("resolve: a malformed Settings apps value is ignored", function()
        for _, bad in ipairs({ "return { apps = 7 }", 'return { apps = "foot" }', "return { apps = { terminal = 3 } }" }) do
            local r = resolve({ terminal = { "foot" } }, { files = { ["/opt/a/foot"] = "" }, settings = bad })
            T.eq(r.terminal, "foot/default", bad)
        end
    end)

    T.test("resolve: once per load; a later PATH change or install does not move it", function()
        local sim = T.synthetic('{ { "t", pkg = "m" } }', { ["m.lua"] = [[
global <const> *
local apps = hyprnux.lib.apps
apps.register("terminal", { "foot", "kitty" })
local first = apps.resolve("terminal")
hl.env("PATH", "/opt/b")
hl.env("R", tostring(first) .. "," .. tostring(apps.resolve("terminal")))]] },
            { files = { ["/opt/a/foot"] = "", ["/opt/b/kitty"] = "" }, env = { PATH = "/opt/a" } })
        T.ok(sim.load())
        T.eq(sim.getenv("R"), "foot,foot")
        T.ok(sim.reload())
        T.eq(sim.getenv("R"), "kitty,kitty", "the next load sees the new PATH")
    end)

    T.test("command: exec_cmd of the resolved app, or a notice that none is installed", function()
        local sim = T.sim({ files = { ["/usr/bin/foot"] = "" } })
        T.ok(sim.load())
        local function bind(combo)
            for _, b in ipairs(sim.binds()) do if b.combo == combo then return b end end
        end
        T.eq(bind("SUPER + Return").dispatcher, "exec_cmd{foot}")
        T.eq(bind("SUPER + T").dispatcher, "exec_cmd{foot}")
        T.eq(bind("SUPER + E").dispatcher, "function")
        sim.press("SUPER + E")
        sim.press("CTRL + SHIFT + Escape")
        T.eq({ sim.notifications()[1].text, sim.notifications()[2].text },
            { "No file manager installed. Choose one in Settings › Applications › Default apps.", "No task manager installed. Choose one in Settings › Applications › Default apps." })
        T.eq(sim.notifications()[1].opts.timeout, 5000)
        T.has(sim.G.hyprnux.report_text(), "apps: terminal=foot (default), fileManager=- (none)")
    end)

    T.test("command: a role with none installed at load looks again when pressed", function()
        local sim = T.sim()
        T.ok(sim.load())
        sim.press("SUPER + W")
        T.eq(sim.notifications()[1].text, "No browser installed. Choose one in Settings › Applications › Default apps.")
        sim.write_file("/usr/bin/firefox", "")   -- installed while Hyprland runs, no reload
        local before = #sim.execs()
        sim.press("SUPER + W")
        T.eq(#sim.notifications(), 1, "no second notice")
        T.eq(sim.execs()[before + 1].cmd, "firefox")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("defaults: every role registered with its candidate list, in order of preference", function()
        local prefs = assert(loadfile(T.base .. "/defaults/prefs.lua"))()
        -- A { command, requires } candidate compares by its command.
        local CANDIDATES = {
            terminal = { "foot", "kitty -1", "alacritty", "wezterm", "konsole", "kgx", "uxterm", "xterm" },
            fileManager = { "nemo", "nautilus", "dolphin", "thunar", "xdg-terminal-exec yazi" },
            browser = { "zen-browser", "firefox", "chromium", "librewolf", "brave", "google-chrome-stable",
                "microsoft-edge-stable", "opera" },
            codeEditor = { "code", "codium", "zed", "zedit", "zeditor", "kate", "gnome-text-editor", "emacs",
                "xdg-terminal-exec nvim", "xdg-terminal-exec micro", "windsurf", "antigravity", "cursor" },
            officeSoftware = { "libreoffice", "onlyoffice-desktopeditors", "wps" },
            textEditor = { "gnome-text-editor", "kate", "emacs" },
            volumeMixer = { "pavucontrol-qt", "pavucontrol" },
            taskManager = { "gnome-system-monitor", "plasma-systemmonitor --page-name Processes", "xdg-terminal-exec btop" },
            imageViewer = { "loupe", "eog", "gthumb", "swayimg", "imv" },
            mediaPlayer = { "showtime", "celluloid", "mpv", "vlc", "haruna" },
            audioPlayer = { "amberol", "rhythmbox", "lollypop", "elisa", "strawberry", "audacious", "vlc" },
            documentViewer = { "xreader", "papers", "evince", "okular", "zathura" },
            archiveManager = { "file-roller", "engrampa", "xarchiver", "ark" },
        }
        local apps = assert(loadfile(T.base .. "/lib/apps.lua"))()
        local roles = {}
        for role in pairs(prefs.apps) do roles[#roles + 1] = role end
        table.sort(roles)
        local want = {}
        for _, role in ipairs(apps.ROLES) do want[#want + 1] = role end
        table.sort(want)
        T.eq(roles, want)
        for role, list in pairs(CANDIDATES) do
            local got = {}
            for i, c in ipairs(prefs.apps[role]) do got[i] = type(c) == "table" and c.command or c end
            T.eq(got, list, role)
        end
        T.eq(prefs.workspace_group_size, 10)
        local sim = T.sim()
        T.ok(sim.load())
        local registered = {}
        for _, s in ipairs(sim.G.hyprnux.lib.apps.sources()) do registered[#registered + 1] = s.role end
        T.eq(registered, apps.ROLES)
    end)

    T.test("lib/apps: every role has a label, and every label a role", function()
        local apps = assert(loadfile(T.base .. "/lib/apps.lua"))()
        local labelled = {}
        for role in pairs(apps.LABELS) do labelled[#labelled + 1] = role end
        table.sort(labelled)
        local roles = table.move(apps.ROLES, 1, #apps.ROLES, 1, {})
        table.sort(roles)
        T.eq(labelled, roles)
        T.eq(apps.problem("shell", "x"), "unknown app role")
    end)
    local WAIT = "gdbus wait --session --timeout 10 org.hyprnux.Shell.Ready >/dev/null 2>&1; exec "
    T.test("autostart: the shell's name waited for, 10 s at most, then the app whatever the wait gives, word by word", function()
        local apps = assert(loadfile(T.base .. "/lib/apps.lua"))()
        T.eq(apps.SHELL_READY, "org.hyprnux.Shell.Ready")
        T.eq(apps.autostart_command({ "easyeffects", "--hide-window" }), WAIT .. "'easyeffects' '--hide-window'")
        T.eq(apps.autostart_command({ "/opt/my app/run", "it's", "$HOME", "a;b" }),
            WAIT .. [['/opt/my app/run' 'it'\''s' '$HOME' 'a;b']], "nothing is special to sh inside a word")
        T.hasnt(apps.autostart_command({ "x" }), "&&", "the app starts after a time out or an error too")
        T.eq(apps.argv_problem({ "x", "-y" }), nil)
        local bad = { {}, "x", { "x", 1 }, { "x", "a\nb" }, { "" }, { "my app" }, { "x\t" }, { "-c", "x" }, { "-" } }
        for i, argv in ipairs(bad) do T.ok(apps.argv_problem(argv), "bad argv " .. i) end
        T.eq(apps.argv_problem({ "-c", "/usr/bin/env" }), "the program (first word) must not start with -",
            "exec would take it as an option: -c starts the rest with an empty environment")
        T.eq(apps.argv_problem({ "./-x" }), nil, "a path to a program named -x stays possible")
    end)

    T.test("autostart: called at load, it runs once on hyprland.start, never at load or on a reload", function()
        local sim = T.sim({ files = { [C .. "/custom.lua"] = 'hyprnux.autostart({ "my-app", "--minimized" })' } })
        T.ok(sim.load())
        T.eq(sim.errors(), {})
        T.eq(sim.execs(), {}, "nothing at load")
        sim.emit("hyprland.start")
        local mine = {}
        for _, x in ipairs(sim.execs()) do if x.cmd:find("my-app", 1, true) then mine[#mine + 1] = x.cmd end end
        T.eq(mine, { WAIT .. "'my-app' '--minimized'" })
        T.ok(sim.reload())
        T.eq(sim.execs(), {}, "a reload starts nothing again")
    end)

    T.test("autostart: a bad argv is reported, the rest of custom.lua still loads, and nothing starts", function()
        local sim = T.sim({ files = { [C .. "/custom.lua"] = 'hyprnux.autostart("my-app --minimized")\nhyprnux.autostart({ "my app" })\nhl.env("AFTER", "yes")' } })
        T.ok(sim.load())
        T.has(sim.errors(), "hyprnux.autostart\"): expected a list of words, without control characters; nothing started")
        T.has(sim.errors(), "hyprnux.autostart\"): the program (first word) must be one word; nothing started")
        T.eq(sim.getenv("AFTER"), "yes")
        sim.emit("hyprland.start")
        for _, x in ipairs(sim.execs()) do T.hasnt(x.cmd, "my", "nothing of the bad calls runs") end
    end)
end
