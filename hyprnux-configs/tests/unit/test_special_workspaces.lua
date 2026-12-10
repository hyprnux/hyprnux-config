-- lib/consumers.lua's special_workspaces: Settings' hyprnux/special-workspaces.lua checked field by
-- field, its commands quoted for `sh -c`, its classes escaped for RE2, the animation sides as
-- Hyprland draws them; then the data file end to end on the base.
return function(T)
    local C = T.CONFIG
    local FILE = C .. "/hyprnux/special-workspaces.lua"

    -- consumers.lua with a recording hl and api: workspace rules, animations, events, the commands
    -- it runs, named rules, the catalog it binds. hl.get_monitors gives `rec.monitors` (change it,
    -- then call the recorded event handlers). `missing` and the vectors' `hyprnux-vector-missing` are
    -- not on PATH.
    local function consumers()
        local rec = { workspace = {}, animations = {}, named = {}, catalogs = {}, events = {}, monitors = {}, execs = {} }
        local env = setmetatable({ hl = {
            workspace_rule = function(t) rec.workspace[#rec.workspace + 1] = t end,
            animation = function(t) rec.animations[#rec.animations + 1] = t end,
            get_monitors = function() return rec.monitors end,
            on = function(event, cb) rec.events[#rec.events + 1] = { event, cb } end,
            exec_cmd = function(cmd, rules)
                T.eq(rules, nil, "the rules ride in the command")
                rec.execs[#rec.execs + 1] = cmd
            end,
        } }, { __index = _G })
        local m = assert(loadfile(T.base .. "/lib/consumers.lua", "t", env))()
        local overrides = { ["hyprnux-special-workspaces"] = { term = { "SUPER + code:49" } } }
        local api = {
            lib = {
                rules = { named = function(spec) rec.named[#rec.named + 1] = spec end },
                binds = { catalog = function(cat, o) rec.catalogs[#rec.catalogs + 1] = { cat, o } end },
                apps = { on_path = function(prog) return prog ~= "missing" and prog ~= "hyprnux-vector-missing" end },
            },
            data = function(p) return p == "hyprnux/shortcut-overrides" and overrides or nil end,
        }
        return function(d) return m.special_workspaces(d, api) end, rec, m
    end
    -- What the recorded workspace.created handlers run when Hyprland creates `ws` (nil: nothing). The
    -- workspace reads as Hyprland's object does at that event: special, empty, `ws` its address and
    -- its name; `fields` changes any of that.
    local function launched(rec, ws, fields)
        local before = #rec.execs
        for _, e in ipairs(rec.events) do
            if e[1] == "workspace.created" then
                local w = { addressable_name = ws, name = ws, special = true, is_empty = true }
                for k, v in pairs(fields or {}) do w[k] = v end
                e[2](w)
            end
        end
        T.ok(#rec.execs <= before + 1, "one command at most for one workspace")
        return rec.execs[before + 1]
    end
    local function one(w, extra)
        local d = { version = 1, workspaces = { w } }
        for k, v in pairs(extra or {}) do d[k] = v end
        return d
    end

    -- docs/special-workspaces-vectors.json: the format's rules as cases, shared with Settings' writer.
    T.test("special workspaces: every case of the shared vectors gives exactly its problems", function()
        local doc = T.hyprsim.from_json(T.read(T.pkg .. "/docs/special-workspaces-vectors.json"))
        T.ok(#doc.vectors >= 60, "the vectors are there")
        local accepted, names = 0, {}
        for _, v in ipairs(doc.vectors) do
            T.ok(not names[v.name], "vector names are unique: " .. v.name)
            names[v.name] = true
            local consume = consumers()
            T.eq(consume(v.file), v.problems, v.name)
            if #v.problems == 0 then accepted = accepted + 1 end
        end
        T.ok(accepted > 0 and accepted < #doc.vectors, "both accepted and refused cases")
    end)

    -- eDP-1 at scale 1.6: 2400 x 1500 logical.
    local EDP = { name = "eDP-1", width = 3840, height = 2400, scale = 1.6, transform = 0 }

    T.test("special workspaces: margins in % of each output, its app, an always-there class and its opacity", function()
        local consume, rec = consumers()
        rec.monitors = { EDP }
        T.eq(consume(one({ name = "term", label = "Terminal", layout = "margins",
            margins = { top = 0.5, right = 0.5, bottom = 33.5, left = 0.5 }, opacity = 90,
            launch = { "foot" }, always = { "com.slack.Slack" } })), {})
        local gaps = { top = 8, right = 12, bottom = 503, left = 12 }   -- 7.5, 12, 502.5, 12 rounded
        T.eq(rec.workspace, {
            { workspace = "s[true]n[e:special:term]m[eDP-1]", gaps_out = gaps, float_gaps = gaps },
        })
        T.eq(launched(rec, "special:term"), "[workspace special:term silent] 'foot'")
        T.eq(rec.named, {
            { name = "hyprnux:sw:term:opacity", match = { workspace = "special:term" }, opacity = "0.9" },
            { name = "hyprnux:sw:term:always:1", match = { class = "com\\.slack\\.Slack" }, workspace = "special:term silent" },
        }, "no geometry: the margins frame every window that lands there")
        local events = {}
        for i, e in ipairs(rec.events) do events[i] = e[1] end
        T.eq(events, { "monitor.layout_changed", "monitor.added", "workspace.created" })
        T.eq(rec.catalogs, { { { source = "hyprnux-special-workspaces", actions = { { id = "term",
            description = "Workspace: Show or hide Terminal", dispatch = { fn = "workspace.toggle_special", args = "term" },
            defaults = {} } } }, { ["hyprnux-special-workspaces"] = { term = { "SUPER + code:49" } } } } },
            "no default combo: the keys come from shortcut-overrides only")
        T.eq(rec.animations, {}, "no animation key: the base's own stays")
    end)

    T.test("special workspaces: each word of the app is quoted, and its ] or ; never closes the rules", function()
        local consume, rec = consumers()
        local argv = { "foot", "-e", "sh", "-c", "echo ']' ; [workspace 1] it's $HOME `id`" }
        T.eq(consume(one({ name = "x", layout = "full", launch = argv })), {})
        local s = launched(rec, "special:x")
        T.eq(s, [[[workspace special:x silent] 'foot' '-e' 'sh' '-c' 'echo '\'']'\'' ; [workspace 1] it'\''s $HOME `id`']])
        -- Hyprland's executor reads the rules up to the first ] (Executor.cpp, find_first_of): ours.
        T.eq(s:sub(1, s:find("]", 1, true)), "[workspace special:x silent]")
        -- What sh receives after the rules gives back the argv, word for word.
        local words, rest = {}, s:sub(s:find("]", 1, true) + 2)
        for quoted in (rest .. " "):gmatch("('.-') ") do words[#words + 1] = quoted end
        T.eq(#words >= 4, true)
        local m = select(3, consumers())
        local requoted = {}
        for i, w in ipairs(argv) do requoted[i] = m.sh_quote(w) end
        T.eq(rest, table.concat(requoted, " "))
    end)

    T.test("special workspaces: several commands, the first from the rule and the others through hyprctl dispatch", function()
        local consume, rec = consumers()
        T.eq(consume(one({ name = "x", layout = "full", launch = { { "foot" }, { "kitty", "-e", "htop" } } })), {})
        T.eq(launched(rec, "special:x"),
            [[[workspace special:x silent] 'foot' & hyprctl dispatch 'hl.dsp.exec_cmd("[workspace special:x silent] '\''kitty'\'' '\''-e'\'' '\''htop'\''")']])
        consume, rec = consumers()
        T.eq(consume(one({ name = "x", layout = "full", launch = { { "foot" }, { "kitty" }, { "zen", "a b" } } })), {})
        T.eq(launched(rec, "special:x"),
            [[[workspace special:x silent] 'foot' & hyprctl dispatch 'hl.dsp.exec_cmd("[workspace special:x silent] '\''kitty'\''")' ; ]]
            .. [[hyprctl dispatch 'hl.dsp.exec_cmd("[workspace special:x silent] '\''zen'\'' '\''a b'\''")']])
        -- A list holding one command is the one-command launch, byte for byte.
        local c1, r1 = consumers()
        local c2, r2 = consumers()
        T.eq(c1(one({ name = "x", layout = "full", launch = { "foot", "-e", "it's" } })), {})
        T.eq(c2(one({ name = "x", layout = "full", launch = { { "foot", "-e", "it's" } } })), {})
        T.eq(launched(r1, "special:x"), [[[workspace special:x silent] 'foot' '-e' 'it'\''s']])
        T.eq(launched(r2, "special:x"), launched(r1, "special:x"))
        -- Any bad command: every one reported, nothing launched.
        local c3, r3 = consumers()
        T.eq(#c3(one({ name = "x", layout = "full", launch = { { "foot" }, { "kitty", 3 }, { "missing" } } })), 2)
        T.eq({ r3.workspace, r3.events }, { {}, {} })
        local c4, r4 = consumers()
        T.eq(c4(one({ name = "x", layout = "full", launch = { { "foot" }, { "foot" }, { "foot" }, { "foot" }, { "foot" },
            { "foot" }, { "foot" }, { "foot" }, { "foot" } } })), { "workspaces.x.launch: at most 8 commands" })
        T.eq({ r4.workspace, r4.events }, { {}, {} })
    end)

    -- The produced command, run for real through `sh -c` with shell functions in place of the programs
    -- and of hyprctl (no Hyprland). Each program prints its words, hyprctl its Lua expression; each
    -- expression, loaded with a fake hl, must give back exactly the rule and that command's quoted words.
    T.test("special workspaces: sh gives every command its exact words, each hyprctl argument is the Lua expression for it", function()
        local traps = { "it's", 'say "hi"', "a]b", "x;y", "$HOME", "`id`", "back\\slash", "two  spaces", "a & b", "$(id)", "100%", "[workspace 1]" }
        local function command(prog, ...)
            local t = { prog, ... }
            for _, w in ipairs(traps) do t[#t + 1] = w end
            return t
        end
        local cmds = { command("p1", "-a"), command("p2"), command("p3", "--") }
        local consume, rec, m = consumers()
        T.eq(consume(one({ name = "x", layout = "full", launch = cmds })), {})
        local prefix = "[workspace special:x silent] "
        local on_empty = launched(rec, "special:x")
        T.eq(on_empty:sub(1, #prefix), prefix)
        local function words(cmd, from)
            local t = {}
            for i = from, #cmd do t[#t + 1] = "<" .. cmd[i] .. ">" end
            return table.concat(t)
        end
        local function sh(script)
            local pipe = assert(io.popen("sh -c " .. m.sh_quote(script) .. " 2>&1; wait"))
            local out = pipe:read("a")
            pipe:close()
            return out
        end
        -- Only p1 runs here (the others go through hyprctl, which prints instead of spawning). p1 runs in
        -- the background, so it prints its line in one write.
        local out = sh("p1() { printf 'P1:%s\\n' \"$(printf '<%s>' \"$@\")\"; }\n" ..
            "hyprctl() { [ \"$1\" = dispatch ] && [ $# = 2 ] || { echo BADARGS; return 1; }; printf 'H:%s\\n' \"$2\"; }\n" ..
            on_empty:sub(#prefix + 1))
        T.ok(not out:find("BADARGS", 1, true), "hyprctl got dispatch and one argument: " .. out)
        local ran = {}
        for line in out:gmatch("[^\n]+") do
            local tag, rest = line:match("^(%w+):(.*)$")
            if tag == "P1" then
                ran[#ran + 1] = "p1"
                T.eq(rest, words(cmds[1], 2), "the first program got its exact words")
            elseif tag == "H" then
                local expr = assert(load("return " .. rest, "=x", "t", { hl = { dsp = { exec_cmd = function(s) return s end } } }))
                local got = expr()
                for k = 2, 3 do
                    local q = {}
                    for j, w in ipairs(cmds[k]) do q[j] = m.sh_quote(w) end
                    if got == prefix .. table.concat(q, " ") then ran[#ran + 1] = "h" .. k end
                end
            else
                T.ok(false, "unexpected output: " .. line)
            end
        end
        table.sort(ran)
        T.eq(ran, { "h2", "h3", "p1" }, "the first program ran, and one dispatch for each other command, each exact")
        -- What the dispatched command then runs through sh (Hyprland's own `sh -c`): the exact words.
        for k = 2, 3 do
            local q = {}
            for j, w in ipairs(cmds[k]) do q[j] = m.sh_quote(w) end
            T.eq(sh(cmds[k][1] .. "() { printf '<%s>' \"$@\"; }\n" .. table.concat(q, " ")), words(cmds[k], 2), "command " .. k)
        end
    end)

    -- Hyprland 0.57.1 warns on every load for a workspace rule's on_created_empty (deprecated): the
    -- launches run from workspace.created, sent once the workspace holds what it was created for.
    T.test("special workspaces: one workspace.created handler starts a workspace's apps only when it is created empty", function()
        local consume, rec = consumers()
        T.eq(consume({ version = 1, workspaces = { { name = "a", launch = { "foot" } }, { name = "b", launch = { "kitty" } },
            { name = "c" } } }), {})
        T.eq(rec.workspace, {}, "no on_created_empty rule")
        local events = {}
        for i, e in ipairs(rec.events) do events[i] = e[1] end
        T.eq(events, { "workspace.created" }, "one handler for every workspace")
        T.eq(launched(rec, "special:a"), "[workspace special:a silent] 'foot'")
        T.eq(launched(rec, "special:b"), "[workspace special:b silent] 'kitty'")
        T.eq(launched(rec, "special:b", { name = "Notes" }), "[workspace special:b silent] 'kitty'", "by its address, not its shown name")
        T.eq(launched(rec, "special:c"), nil, "no launch: nothing")
        T.eq(launched(rec, "special:zz"), nil, "another workspace: nothing")
        T.eq(launched(rec, "special:a", { is_empty = false }), nil, "created by moving or opening a window there: nothing")
        T.eq(launched(rec, "special:a", { special = false }), nil, "not a special workspace: nothing")
        consume, rec = consumers()
        T.eq(consume(one({ name = "a", layout = "full" })), {})
        T.eq(rec.events, {}, "no launch anywhere: no handler")
    end)

    T.test("special workspaces: a class is matched literally (RE2 escape, no anchors)", function()
        local m = select(3, consumers())
        T.eq(m.re2_literal("com.slack.Slack"), "com\\.slack\\.Slack")
        T.eq(m.re2_literal("a+b(c)[d]{e}|f^g$h?i*j\\k"), "a\\+b\\(c\\)\\[d\\]\\{e\\}\\|f\\^g\\$h\\?i\\*j\\\\k")
        T.eq(m.re2_literal("Zen Browser"), "Zen\\ Browser")
        T.eq(m.re2_literal("org_kde-app"), "org_kde\\-app")
        T.eq(m.re2_literal("éditeur"), "éditeur", "UTF-8 letters stay as they are")
    end)

    T.test("special workspaces: margins follow each output's logical size, again when outputs change", function()
        local m = select(3, consumers())
        local M = { top = 10, right = 25, bottom = 50, left = 0 }
        T.eq(m.margins_px(M, { width = 1920, height = 1080, scale = 1 }), { top = 108, right = 480, bottom = 540, left = 0 })
        T.eq(m.margins_px(M, { width = 1920, height = 1080, scale = 1.5 }), { top = 72, right = 320, bottom = 360, left = 0 })
        T.eq(m.margins_px(M, { width = 1920, height = 1080, scale = 1, transform = 1 }), { top = 192, right = 270, bottom = 960, left = 0 },
            "turned a quarter: width and height swap")
        T.eq(m.margins_px(M, { width = 1920, height = 1080, transform = 2 }), { top = 108, right = 480, bottom = 540, left = 0 })

        local consume, rec = consumers()
        rec.monitors = { { name = "DP-2", width = 1920, height = 1080, scale = 1, transform = 0 },
            { name = "a]b", width = 1920, height = 1080, scale = 1, transform = 0 }, { name = "HDMI A", width = 800, height = 600, scale = 1, transform = 0 } }
        T.eq(consume(one({ name = "p", layout = "margins", margins = M })), {})
        T.eq(rec.workspace, { { workspace = "s[true]n[e:special:p]m[DP-2]", gaps_out = { top = 108, right = 480, bottom = 540, left = 0 },
            float_gaps = { top = 108, right = 480, bottom = 540, left = 0 } } }, "an output name that cannot sit in m[...] is left out")
        -- A new output, then a mode change: each handler sets the rule of every output again.
        rec.monitors[#rec.monitors + 1] = { name = "eDP-1", width = 3840, height = 2400, scale = 1.6, transform = 0 }
        rec.events[2][2]()
        T.eq(#rec.workspace, 3)
        T.eq(rec.workspace[3].workspace, "s[true]n[e:special:p]m[eDP-1]")
        rec.monitors[1].scale = 2
        rec.events[1][2]()
        T.eq(rec.workspace[4], { workspace = "s[true]n[e:special:p]m[DP-2]", gaps_out = { top = 54, right = 240, bottom = 270, left = 0 },
            float_gaps = { top = 54, right = 240, bottom = 270, left = 0 } })

        consume, rec = consumers()
        T.eq(consume(one({ name = "f", layout = "full", launch = { "foot" }, always = { "kitty" } })), {})
        T.eq(rec.workspace, {}, "full: tiled, no geometry")
        T.eq(launched(rec, "special:f"), "[workspace special:f silent] 'foot'")
        T.eq(rec.named, { { name = "hyprnux:sw:f:always:1", match = { class = "kitty" }, workspace = "special:f silent" } })
    end)

    -- The shell hides windows in special:hyprnux-hidden; a scratchpad of that name would show them all at once.
    T.test("special workspaces: the name the shell hides windows in is refused", function()
        local consume, rec = consumers()
        T.eq(consume(one({ name = "hyprnux-hidden", layout = "full", launch = { "foot" } })),
            { "workspaces[1]: name \"hyprnux-hidden\" is kept for hidden windows" })
        T.eq({ #rec.catalogs, #rec.workspace, #rec.named, #rec.events }, { 0, 0, 0, 0 }, "nothing of it is set up")
        T.eq(consumers()(one({ name = "hyprnux-hidden2", layout = "full" })), {}, "only that exact name")
        T.eq(consumers()(one({ name = "hyprnux", layout = "full" })), {}, "a prefix of it is fine")
        local one_ok, ok_rec = consumers()
        T.eq(one_ok({ version = 1, workspaces = { { name = "hyprnux-hidden", layout = "full" }, { name = "term", layout = "full" } } }),
            { "workspaces[1]: name \"hyprnux-hidden\" is kept for hidden windows" }, "the other workspaces still load")
        T.eq(#ok_rec.catalogs[1][1].actions, 1, "term alone is bound")
    end)

    T.test("special workspaces: every bad field is reported; a bad name skips its workspace", function()
        local consume, rec = consumers()
        T.eq(consume({ version = 2, workspaces = { { name = "a", layout = "full" } } }), { "version: expected 1" })
        T.eq(#rec.catalogs, 0)
        for _, bad in ipairs({ "Term", "special", "", "1a", "a b", "a;b", "a]", "a:b", ("a"):rep(25), 7 }) do
            consume, rec = consumers()
            local problems = consume(one({ name = bad, layout = "full", launch = { "foot" } }))
            T.has(problems, "workspaces[1]: name must be", tostring(bad))
            T.eq({ #rec.catalogs, #rec.workspace, #rec.named, #rec.events }, { 0, 0, 0, 0 }, tostring(bad))
        end
        consume, rec = consumers()
        T.eq(consume({ version = 1, workspaces = { { name = "a", layout = "full" }, { name = "a", layout = "full" } } }),
            { "workspaces[2]: name 'a' twice" })
        T.eq(#rec.catalogs[1][1].actions, 1)

        consume, rec = consumers()
        T.eq(consume(one({ name = "a", label = ("x"):rep(41), layout = "full" })),
            { "workspaces.a.label: expected 1 to 40 printable characters" })
        T.eq(rec.catalogs[1][1].actions[1].description, "Workspace: Show or hide a", "a bad label falls back on the name")
        T.has(consumers()(one({ name = "a", label = "a\nb", layout = "full" })), "workspaces.a.label")
        T.eq(consumers()(one({ name = "a", label = ("é"):rep(40), layout = "full" })), {}, "40 characters, not bytes")

        T.eq(consumers()(one({ name = "a", layout = "side" })), { "workspaces.a.layout: expected full or margins" })
        T.eq(consumers()(one({ name = "a" })), {}, "no layout: full")
        T.eq(consumers()(one({ name = "a", layout = "full", margins = { top = 1, right = 1, bottom = 1, left = 1 } })),
            { "workspaces.a.margins: only with layout margins; ignored" })
        for _, bad in ipairs({
            { nil, "workspaces.a.margins: expected { top, right, bottom, left }" },
            { "10", "workspaces.a.margins: expected { top, right, bottom, left }" },
            { { top = 1, right = 1, bottom = 1 }, "workspaces.a.margins: left: expected 0 to 90, in steps of 0.5" },
            { { top = -1, right = 1, bottom = 1, left = 1 }, "workspaces.a.margins: top: expected 0 to 90, in steps of 0.5" },
            { { top = 90.5, right = 1, bottom = 0, left = 1 }, "workspaces.a.margins: top: expected 0 to 90, in steps of 0.5" },
            { { top = 1, right = 0.3, bottom = 1, left = 1 }, "workspaces.a.margins: right: expected 0 to 90, in steps of 0.5" },
            { { top = 1, right = "1", bottom = 1, left = 1 }, "workspaces.a.margins: right: expected 0 to 90, in steps of 0.5" },
            { { top = 45, right = 0, bottom = 45.5, left = 0 }, "workspaces.a.margins: at most 90 % on each axis" },
            { { top = 0, right = 60, bottom = 0, left = 30.5 }, "workspaces.a.margins: at most 90 % on each axis" },
            { { top = 0, right = 0, bottom = 0, left = 0, middle = 1 }, "workspaces.a.margins: unknown key 'middle'" },
        }) do
            consume, rec = consumers()
            rec.monitors = { EDP }
            T.eq(consume(one({ name = "a", layout = "margins", margins = bad[1] })), { bad[2] })
            T.eq(rec.workspace, {}, "no rule from bad margins")
        end
        T.eq(consumers()(one({ name = "a", layout = "margins", margins = { top = 45, right = 0, bottom = 45, left = 90 } })), {}, "90 on each axis")
        for _, o in ipairs({ 29, 101, "90", 90.5 }) do
            T.eq(consumers()(one({ name = "a", layout = "full", opacity = o })), { "workspaces.a.opacity: expected 30 to 100" })
        end
        consume, rec = consumers()
        T.eq(consume(one({ name = "a", layout = "full", opacity = 100 })), {})
        T.eq(rec.named, {}, "opacity 100: no rule")

        for _, l in ipairs({ {}, "foot", { "foot", 3 }, { "foot", "a\nb" }, { "foot\0" } }) do
            consume, rec = consumers()
            T.eq(consume(one({ name = "a", layout = "full", launch = l })),
                { "workspaces.a.launch: expected a list of words, without control characters" })
            T.eq({ rec.workspace, rec.events }, { {}, {} })
        end
        T.eq(consumers()(one({ name = "a", layout = "full", launch = { "" } })), { "workspaces.a.launch: the program (first word) must be one word" })
        T.eq(consumers()(one({ name = "a", layout = "full", launch = { "my app" } })), { "workspaces.a.launch: the program (first word) must be one word" })
        T.eq(consumers()(one({ name = "a", layout = "full", launch = { "missing" } })), { "workspaces.a.launch: missing is not installed" })

        consume, rec = consumers()
        T.eq(consume(one({ name = "a", layout = "full", always = { "", ".*", "a\tb", 3, "ok" } })), {
            "workspaces.a.always[1]: expected a window class (not empty, not .*)",
            "workspaces.a.always[2]: expected a window class (not empty, not .*)",
            "workspaces.a.always[3]: expected a window class (not empty, not .*)",
            "workspaces.a.always[4]: expected a window class (not empty, not .*)" })
        T.eq(rec.named, { { name = "hyprnux:sw:a:always:5", match = { class = "ok" }, workspace = "special:a silent" } })
        T.eq(consumers()(one({ name = "a", layout = "full", always = "kitty" })), { "workspaces.a.always: expected a list of window classes" })

        T.eq(consumers()({ version = 1, extra = true }), { "unknown key 'extra' ignored" })
        T.eq(consumers()(one({ name = "a", layout = "full", icon = "x" })), { "workspaces.a: unknown key 'icon' ignored" })
        T.eq(consumers()({ version = 1, workspaces = "a" }), { "workspaces: expected a list" })
        T.eq(consumers()({ version = 1, workspaces = { "a" } }), { "workspaces[1]: expected a table" })
        T.eq(consumers()({ version = 1, animation = "up" }), { "animation: expected bottom, top, left, right or fade" })

        local many = {}
        for i = 1, 98 do many[i] = { name = "w" .. i, layout = "full" } end
        consume, rec = consumers()
        T.eq(consume({ version = 1, workspaces = many }), { "workspaces[98]: more than 97 special workspaces" })
        T.eq(#rec.catalogs[1][1].actions, 97)
    end)

    -- Hyprland's offset rule for a special workspace (WorkspaceAnimationController::startAnimation):
    -- In starts at `from` and Out ends at `to`, as a screen side ("bottom" = below the screen).
    -- setSpecialWorkspace starts In with left = true and Out with left = false; a style's side
    -- overrides left (top/left: false, bottom/right: true) and the direction (top/bottom: vertical).
    local function hyprland_sides(inn, out)
        local function side(style, IN, left)
            local vert = style:find("^slidevert") ~= nil
            local arg = style:match("^%S+%s+(%S+)")
            if arg == "top" then left, vert = false, true
            elseif arg == "bottom" then left, vert = true, true
            elseif arg == "left" then left, vert = false, false
            elseif arg == "right" then left, vert = true, false end
            if style == "fade" then return "none" end
            -- In: starts at +size when left; Out: ends at -size when left (y grows downwards).
            local sign = IN and (left and 1 or -1) or (left and -1 or 1)
            if vert then return sign > 0 and "bottom" or "top" end
            return sign > 0 and "right" or "left"
        end
        return side(inn, true, true), side(out, false, false)
    end

    T.test("special workspaces: each animation side comes from that side of the screen and goes back to it", function()
        local _, _, m = consumers()
        for side, styles in pairs(m.SPECIAL_ANIMATIONS) do
            local from, to = hyprland_sides(styles.inn, styles.out)
            if side == "fade" then T.eq({ from, to }, { "none", "none" })
            else T.eq({ from, to }, { side, side }, side) end
        end
        T.eq(m.SPECIAL_ANIMATIONS.bottom, { inn = "slidevert", out = "slidevert" }, "today's animation, unchanged")
        local consume, rec = consumers()
        T.eq(consume({ version = 1, animation = "top" }), {})
        T.eq({ rec.animations[1].leaf, rec.animations[1].style, rec.animations[1].spring },
            { "specialWorkspaceIn", "slidevert top", "springMove" })
        T.eq({ rec.animations[2].leaf, rec.animations[2].style, rec.animations[2].bezier },
            { "specialWorkspaceOut", "slidevert bottom", "emphasizedAccel" })
    end)

    -- The base with a special-workspaces.lua: what it binds, rules and animates.
    local DATA = [[
-- ~/.config/hypr/hyprnux/special-workspaces.lua — generated by Hyprnux Settings. Do not edit this file.
return {
    version = 1,
    animation = "top",
    workspaces = {
        { name = "term", label = "Terminal", layout = "margins", margins = { top = 0, right = 5, bottom = 50, left = 5 },
          opacity = 90, launch = { "foot" }, always = { "com.slack.Slack" } },
        { name = "notes", layout = "full" },
    },
}]]
    local function sim(files)
        local all = { [FILE] = DATA, ["/usr/bin/foot"] = "" }
        for k, v in pairs(files or {}) do all[k] = v end
        local s = T.sim({ files = all, outputs = { { name = "eDP-1", width = 3840, height = 2400, scale = 1.6, transform = 0 } } })
        T.ok(s.load())
        return s
    end
    local function last_style(s, leaf)
        local style
        for _, c in ipairs(s.calls()) do
            if c.fn == "animation" and c.args[1].leaf == leaf then style = c.args[1].style end
        end
        return style
    end

    T.test("special workspaces: the base applies the file, and binds a toggle only where Settings put a key", function()
        local s = sim()
        T.eq(s.errors(), {})
        T.eq(T.step(s, "hyprnux/special-workspaces.lua").status, "ok")
        local by_ws = {}
        for _, r in ipairs(s.workspace_rules()) do by_ws[r.spec.workspace] = r.spec end
        T.eq(by_ws["special:term"], nil, "no on_created_empty rule")
        local function launches()
            local t = {}
            for _, e in ipairs(s.execs()) do
                if e.when == "event:workspace.created" then t[#t + 1] = e.cmd end
            end
            return t
        end
        s.emit("workspace.created", T.hyprsim.handle("workspace",
            { name = "special:term", addressable_name = "special:term", special = true, is_empty = true }))
        T.eq(launches(), { "[workspace special:term silent] 'foot'" })
        s.emit("workspace.created", T.hyprsim.handle("workspace",
            { name = "special:notes", addressable_name = "special:notes", special = true, is_empty = true }))
        T.eq(#launches(), 1, "notes launches nothing")
        T.eq(by_ws["s[true]n[e:special:term]m[eDP-1]"].gaps_out, { top = 0, right = 120, bottom = 750, left = 120 })
        T.ok(s.rule("window", "hyprnux:sw:term:always:1"))
        T.ok(s.rule("window", "hyprnux:sw:term:opacity"))
        T.eq({ last_style(s, "specialWorkspaceIn"), last_style(s, "specialWorkspaceOut") }, { "slidevert top", "slidevert bottom" })
        for _, b in ipairs(s.binds()) do
            T.ok(b.description ~= "Workspace: Show or hide Terminal" and b.description ~= "Workspace: Show or hide notes",
                "no default combo: " .. b.combo)
        end

        s = sim({ [C .. "/hyprnux/shortcut-overrides.lua"] =
            'return { ["hyprnux-special-workspaces"] = { term = { "SUPER + code:49" }, notes = { "SUPER + SHIFT + N" } } }' })
        T.eq(s.errors(), {})
        T.eq(s.press("SUPER + code:49"), { "workspace.toggle_special{term}" })
        local notes
        for _, b in ipairs(s.binds()) do if b.description == "Workspace: Show or hide notes" then notes = b end end
        T.ok(notes, "the label falls back on the name")
    end)

    T.test("special workspaces: no file leaves today's animation, a bad one is reported and the rest loads", function()
        local s = T.sim()
        T.ok(s.load())
        T.eq(T.step(s, "hyprnux/special-workspaces.lua").status, "absent")
        T.eq({ last_style(s, "specialWorkspaceIn"), last_style(s, "specialWorkspaceOut") }, { "slidevert", "slidevert" })
        s = sim({ [FILE] = 'return { version = 1, workspaces = { { name = "Bad", layout = "full" } } }' })
        T.eq(T.step(s, "hyprnux/special-workspaces.lua").status, "warn")
        T.has(s.errors(), "name must be")
        s = sim({ [FILE] = 'os.execute("true") return { version = 1 }' })
        T.eq(T.step(s, "hyprnux/special-workspaces.lua").status, "failed", "data only: no globals, no os")
    end)

    -- skel/hypr/hyprnux/: what /etc/skel gives a new account (Settings' own output for skel/hyprnux/,
    -- checked byte for byte by Settings' tests). The Terminal drops from the top on SUPER + the key
    -- left of 1, starts foot when opened empty, and takes no key a default holds, in any layout.
    T.test("special workspaces: a new account's Terminal drops from the top on SUPER + code:49", function()
        local s = T.sim({ files = {
            [FILE] = T.read(T.pkg .. "/skel/hypr/hyprnux/special-workspaces.lua"),
            [C .. "/hyprnux/shortcut-overrides.lua"] = T.read(T.pkg .. "/skel/hypr/hyprnux/shortcut-overrides.lua"),
            [C .. "/custom.lua"] = T.read(T.pkg .. "/skel/hypr/custom.lua"),
            ["/usr/bin/foot"] = "",
        }, outputs = { { name = "eDP-1", width = 3840, height = 2400, scale = 1.6, transform = 0 } } })
        T.ok(s.load())
        T.eq(s.errors(), {})
        T.eq(T.step(s, "hyprnux/special-workspaces.lua").status, "ok")
        T.eq(s.press("SUPER + code:49"), { "workspace.toggle_special{terminal}" })
        local n = 0
        for _, b in ipairs(s.binds()) do
            if b.combo == "SUPER + code:49" then
                n = n + 1
                T.eq(b.description, "Workspace: Show or hide Terminal")
            end
        end
        T.eq(n, 1, "one bind on SUPER + code:49")
        T.eq(T.unaccepted_layout_conflicts(s.binds()), {})
        T.eq({ last_style(s, "specialWorkspaceIn"), last_style(s, "specialWorkspaceOut") }, { "slidevert top", "slidevert bottom" })
        local by_ws = {}
        for _, r in ipairs(s.workspace_rules()) do by_ws[r.spec.workspace] = r.spec end
        T.eq(by_ws["s[true]n[e:special:terminal]m[eDP-1]"].gaps_out, { top = 8, right = 12, bottom = 750, left = 12 })
        s.emit("workspace.created", T.hyprsim.handle("workspace",
            { name = "special:terminal", addressable_name = "special:terminal", special = true, is_empty = true }))
        local launched = {}
        for _, e in ipairs(s.execs()) do
            if e.when == "event:workspace.created" then launched[#launched + 1] = e.cmd end
        end
        T.eq(launched, { "[workspace special:terminal silent] 'foot'" })
    end)
end
