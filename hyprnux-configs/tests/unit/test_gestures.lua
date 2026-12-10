-- lib/gestures.lua (defaults/gestures.lua, hyprnux.gestures): the shared cases of
-- docs/gesture-vectors.json replayed through the real module, apply() and its answer, the order
-- gestures come off in, the welcome tour borrowing the 4-finger swipe, and the whole base in hyprsim.
return function(T)
    local C = T.CONFIG
    local FILE = C .. "/hyprnux/gestures.lua"
    local WHERE = "~/.config/hypr/hyprnux/gestures.lua"
    local VECTORS = T.hyprsim.from_json(T.read(T.pkg .. "/docs/gesture-vectors.json"))

    -- lib/gestures with a recording hl and a fake api. o.file is the data file's table (changeable
    -- through the returned state), o.catalog the shortcuts the session has. custom.lua's guard is
    -- o.guard, none by default; with o.guard = false, the real one: lib/custom over o.read (lib/pointing's
    -- reader; o.missing = { ["lib/pointing"] = true } takes that module away). Returns h = { inst, G,
    -- calls ({ "gesture"|"config", t } in order), dispatched, reports ({ where, msg }), state, api }.
    -- o.vertical: whether the desks are vertical (the default list); h.vertical_reads counts the questions.
    local function harness(o)
        o = o or {}
        local h = { calls = {}, dispatched = {}, reports = {}, state = { file = o.file, err = o.err }, log = {} }
        local hl = {
            gesture = function(spec) h.calls[#h.calls + 1] = { "gesture", spec } end,
            config = function(t) h.calls[#h.calls + 1] = { "config", t } end,
            dispatch = function(d) h.dispatched[#h.dispatched + 1] = d end,
            dsp = { send_shortcut = function(t) return "send_shortcut " .. t.mods .. " " .. t.key end,
                exec_cmd = function(cmd) return "exec_cmd " .. cmd end },
        }
        local function require(name)   -- the base's modules by absolute path, as Hyprland's require
            T.eq(name:sub(1, #T.base + 1), T.base .. "/", "lib/gestures requires only base modules")
            local rel = name:sub(#T.base + 2)
            if o.missing and o.missing[rel] then error(("module '%s' not found"):format(name), 0) end
            if rel == "lib/pointing" then return { read_file = o.read or function() return nil end } end
            return dofile(name .. ".lua")
        end
        h.G = assert(loadfile(T.base .. "/lib/gestures.lua", "t", setmetatable({ hl = hl, require = require }, { __index = _G })))()
        local known = {}
        for _, owner in ipairs(o.catalog or VECTORS.catalog) do known[owner] = true end
        local seen = {}
        h.api = { base = T.base, config = C, relisted = 0,
            short = function(p) return "~" .. p:sub(#T.HOME + 1) end,
            data = function(_, fresh)
                h.log[#h.log + 1] = fresh and "fresh" or "cached"
                return h.state.file, h.state.err
            end,
            lib = { binds = { action = function(owner)
                h.log[#h.log + 1] = "lookup " .. owner
                return known[owner] and ("dispatch " .. owner) or nil
            end } },
            report = function(where, msg) h.reports[#h.reports + 1] = { where, msg } end,
            relist_errors = function()
                h.api.relisted = h.api.relisted + 1
                h.log[#h.log + 1] = "relist"
            end,
            once = function(id) if seen[id] then return false end; seen[id] = true; return true end,
            after_load = function(fn) h.settle = fn end }
        local guard = o.guard
        if guard == nil then guard = function() return false end end
        -- The axis of the desks, for the defaults only: h.state.vertical (o.vertical), changeable like the file.
        -- o.vertical_reads counts how often the defaults asked.
        h.state.vertical, h.vertical_reads = o.vertical, 0
        h.inst = h.G.new(h.api, { guard = guard or nil, vertical = function()
            h.vertical_reads = h.vertical_reads + 1
            return h.state.vertical == true
        end })
        return h
    end
    local function gesture_calls(h, from)
        local out = {}
        for i = (from or 0) + 1, #h.calls do
            if h.calls[i][1] == "gesture" then out[#out + 1] = h.calls[i][2] end
        end
        return out
    end
    -- A spec as text, a callback table as "<callbacks>".
    local function text(spec)
        local copy = {}
        for k, v in pairs(spec) do copy[k] = v end
        if type(copy.action) == "table" then copy.action = "<callbacks>" end
        return T.hyprsim.serialize(copy)
    end
    local function texts(specs)
        local out = {}
        for i, s in ipairs(specs) do out[i] = text(s) end
        return out
    end
    local function lines(answer)
        local out = {}
        if answer ~= "ok" then for l in answer:gmatch("[^\n]+") do out[#out + 1] = l end end
        return out
    end
    -- hl.config calls as sorted [key, value] pairs ("gestures.x" or "gestures.scrolling.x").
    local function options_of(calls, from)
        local out = {}
        local function walk(prefix, t)
            for k, v in pairs(t) do
                if type(v) == "table" then walk(prefix .. k .. ".", v) else out[#out + 1] = { prefix .. k, v } end
            end
        end
        for i = (from or 0) + 1, #calls do
            if calls[i][1] == "config" then walk("", calls[i][2]) end
        end
        table.sort(out, function(a, b) return a[1] < b[1] end)
        return out
    end

    -- The spec hl.gesture got matches the vector's description of it.
    local function check_specs(specs, described, label)
        T.eq(#specs, #described, label .. ": as many hl.gesture calls as gestures")
        for i, d in ipairs(described) do
            local s = specs[i]
            for _, k in ipairs({ "fingers", "direction", "mods", "scale", "disable_inhibit", "mode", "zoom_level", "workspace_name" }) do
                T.eq(s[k], d[k], ("%s: gesture %d %s"):format(label, i, k))
            end
            if d.callbacks then
                T.ok(type(s.action) == "table" and type(s.action.start) == "function" and type(s.action.update) == "function"
                    and type(s.action.finish) == "function", label .. ": a { start, update, finish } table")
            else
                T.eq(s.action, d.action, label .. ": the native action")
            end
        end
    end

    ---------------------------------------------------------------------------------------------
    -- docs/gesture-vectors.json
    ---------------------------------------------------------------------------------------------
    -- The cases are played with the desks side by side (`vectors`) and one above the other (`vectors_vertical`, the
    -- same kind of cases: only the default list differs, `defaults_vertical`).
    local function play(v, vertical, label)
        T.test(label .. v.name, function()
            local h = harness({ file = v.file, catalog = v.catalog, vertical = vertical })
            local answer = h.inst.apply()
            T.eq(lines(answer), v.problems, "apply()'s problems")
            T.eq(answer == "ok", #v.problems == 0, "exactly ok without a problem")
            T.eq(h.inst.emitted(), v.gestures, "the gestures, in order")
            T.eq(options_of(h.calls), v.options, "the options")
            check_specs(gesture_calls(h), v.gestures, "apply")

            -- The load: the same gestures and problems once settle() has checked the shortcuts.
            local l = harness({ file = v.file, catalog = v.catalog, vertical = vertical })
            l.inst.load()
            T.ok(l.settle, "load registers its check for after the load")
            l.settle()
            T.eq(l.inst.emitted(), v.gestures, "the load's gestures")
            local msgs, want, missing = {}, {}, {}
            for _, r in ipairs(l.reports) do
                T.eq(r[1], WHERE, "reported for the file")
                msgs[#msgs + 1] = r[2]
            end
            -- The same problems, a shortcut the session lacks last (settle runs after every layer).
            for _, p in ipairs(v.problems) do
                if p:find(" in this session; skipped$") then missing[#missing + 1] = p else want[#want + 1] = p end
            end
            table.move(missing, 1, #missing, #want + 1, want)
            T.eq(msgs, want, "the load's problems, in order")
            T.eq(options_of(l.calls), v.options, "the load's options")
            -- What goes back off at settle is exactly what was sent and is no longer there.
            local net, specs = {}, {}
            for _, s in ipairs(gesture_calls(l)) do
                if s.action == "unset" then
                    local found
                    for i, n in ipairs(net) do
                        if n.fingers == s.fingers and n.direction == s.direction and n.mods == s.mods and n.scale == s.scale
                            and n.disable_inhibit == s.disable_inhibit then found = i end
                    end
                    T.ok(found, "an unset matches a gesture sent before")
                    table.remove(net, found)
                else
                    net[#net + 1] = s
                end
            end
            for i, s in ipairs(net) do specs[i] = s end
            check_specs(specs, v.gestures, "load")
        end)
    end
    for _, v in ipairs(VECTORS.vectors) do play(v, false, "vectors: ") end
    for _, v in ipairs(VECTORS.vectors_vertical or {}) do play(v, true, "vectors_vertical: ") end
    T.test("vectors_vertical: the file has the cases for the desks one above the other", function()
        T.ok(type(VECTORS.vectors_vertical) == "table" and #VECTORS.vectors_vertical > 0, "a non-empty vectors_vertical")
        local names = {}
        for _, v in ipairs(VECTORS.vectors_vertical) do names[#names + 1] = v.name end
        local no_file
        for _, v in ipairs(VECTORS.vectors_vertical) do if v.file == nil and v.problems and #v.problems == 0 then no_file = v end end
        T.ok(no_file, "a case with no file: " .. table.concat(names, " | "))
    end)

    -- docs/gesture-vectors.json `defaults`, the entry readers outside this package use: in the
    -- file's terms (back into DEFAULTS' entries) and in Hyprland's (what a real load sends).
    -- `defaults_vertical` is the same for the list the desks one above the other get (its gestures; the options are
    -- `defaults.options` on either axis).
    local DEFAULTS_ENTRY = VECTORS.defaults
    local VERTICAL_ENTRY = VECTORS.defaults_vertical
    local function defaults_as_sent(entry)
        local out = {}
        for i, g in ipairs((entry or DEFAULTS_ENTRY).gestures) do
            local d = { fingers = g.fingers, direction = g.hyprland_direction }
            if g.mods ~= "" then d.mods = g.mods end
            if g.scale ~= 1 then d.scale = g.scale end
            if g.kind == "native" then d.action = g.hyprland_action
            else d.callbacks, d.threshold, d.runs = g.kind, g.threshold, { shortcut = g.shortcut } end
            out[i] = d
        end
        return out
    end

    T.test("defaults: every field of each gesture is there, for its kind", function()
        T.ok(type(DEFAULTS_ENTRY) == "table" and type(DEFAULTS_ENTRY.gestures) == "table" and type(DEFAULTS_ENTRY.options) == "table",
            "a top-level defaults { gestures, options }")
        for i, g in ipairs(DEFAULTS_ENTRY.gestures) do
            local fields = { "action", "direction", "fingers", "hyprland_direction", "kind", "mods", "scale" }
            if g.kind == "native" then fields[#fields + 1] = "hyprland_action"
            else
                T.eq(g.kind, "on_release", ("gesture %d: native or on_release"):format(i))
                fields[#fields + 1] = "shortcut"
                fields[#fields + 1] = "threshold"
            end
            table.sort(fields)
            T.eq(T.hyprsim.sorted_keys(g), fields, ("gesture %d: its fields"):format(i))
        end
    end)

    T.test("defaults: lib/gestures' DEFAULTS, each once, in the order they go out", function()
        local G = harness({}).G
        local back = {}
        for i, g in ipairs(DEFAULTS_ENTRY.gestures) do
            local t = { fingers = g.fingers, direction = g.direction, action = g.action, shortcut = g.shortcut }
            if g.mods ~= "" then t.mods = g.mods end
            if g.scale ~= 1 then t.scale = g.scale end
            back[i] = T.hyprsim.serialize(t)
        end
        local want = {}
        for i, t in ipairs(G.DEFAULTS) do want[i] = T.hyprsim.serialize(t) end
        local a, b = table.move(back, 1, #back, 1, {}), table.move(want, 1, #want, 1, {})
        table.sort(a)
        table.sort(b)
        T.eq(a, b, "the same entries as DEFAULTS")
        local case
        for _, v in ipairs(VECTORS.vectors) do if v.name == "no file: Hyprnux's defaults" then case = v end end
        T.ok(case, "the no-file case")
        T.eq(defaults_as_sent(), case.gestures, "the no-file case's gestures, in order")
        local pairs_ = {}
        for _, kv in ipairs(case.options) do pairs_[kv[1]] = kv[2] end
        T.eq(pairs_, DEFAULTS_ENTRY.options, "the no-file case's options")
    end)

    T.test("defaults: what the load sends without a file", function()
        local h = harness({})
        h.inst.load()
        h.settle()
        T.eq(h.reports, {})
        T.eq(h.inst.emitted(), defaults_as_sent(), "the gestures, in sending order")
        check_specs(gesture_calls(h), defaults_as_sent(), "load")
        local sent = {}
        for _, kv in ipairs(options_of(h.calls)) do sent[kv[1]] = kv[2] end
        T.eq(sent, DEFAULTS_ENTRY.options, "the options, in one hl.config at load")
        T.eq(#options_of(h.calls), #T.hyprsim.sorted_keys(DEFAULTS_ENTRY.options))
    end)

    T.test("defaults_vertical: every field of each gesture is there, for its kind", function()
        T.ok(type(VERTICAL_ENTRY) == "table" and type(VERTICAL_ENTRY.gestures) == "table", "a top-level defaults_vertical { gestures }")
        for i, g in ipairs(VERTICAL_ENTRY.gestures) do
            T.eq(g.kind, "native", ("gesture %d: native"):format(i))
            local fields = { "action", "direction", "fingers", "hyprland_action", "hyprland_direction", "kind", "mods", "scale" }
            T.eq(T.hyprsim.sorted_keys(g), fields, ("gesture %d: its fields"):format(i))
        end
    end)

    T.test("defaults_vertical: lib/gestures' DEFAULTS_VERTICAL, each once, in the order they go out", function()
        local G = harness({}).G
        local back = {}
        for i, g in ipairs(VERTICAL_ENTRY.gestures) do
            local t = { fingers = g.fingers, direction = g.direction, action = g.action }
            if g.mods ~= "" then t.mods = g.mods end
            if g.scale ~= 1 then t.scale = g.scale end
            back[i] = T.hyprsim.serialize(t)
        end
        local want = {}
        for i, t in ipairs(G.DEFAULTS_VERTICAL) do want[i] = T.hyprsim.serialize(t) end
        local a, b = table.move(back, 1, #back, 1, {}), table.move(want, 1, #want, 1, {})
        table.sort(a)
        table.sort(b)
        T.eq(a, b, "the same entries as DEFAULTS_VERTICAL")
        local case
        for _, v in ipairs(VECTORS.vectors_vertical) do if v.file == nil and #v.problems == 0 then case = v end end
        T.ok(case, "the no-file case of the vertical desks")
        T.eq(defaults_as_sent(VERTICAL_ENTRY), case.gestures, "the no-file case's gestures, in order")
        local pairs_ = {}
        for _, kv in ipairs(case.options) do pairs_[kv[1]] = kv[2] end
        T.eq(pairs_, DEFAULTS_ENTRY.options, "the options are the horizontal defaults' on either axis")
        -- the specification: 3 fingers vertical = workspace, 3 horizontal = scroll_move, 3 pinch = fullscreen, 4 any = move
        T.eq(defaults_as_sent(VERTICAL_ENTRY), {
            { action = "workspace", direction = "vertical", fingers = 3 },
            { action = "scroll_move", direction = "horizontal", fingers = 3 },
            { action = "fullscreen", direction = "pinch", fingers = 3 },
            { action = "move", direction = "swipe", fingers = 4 },
        }, "the file's vertical list is the specified one")
    end)

    T.test("defaults_vertical: what the load sends without a file when the desks are vertical", function()
        local h = harness({ vertical = true })
        h.inst.load()
        h.settle()
        T.eq(h.reports, {})
        T.eq(h.inst.emitted(), defaults_as_sent(VERTICAL_ENTRY), "the gestures, in sending order")
        check_specs(gesture_calls(h), defaults_as_sent(VERTICAL_ENTRY), "load")
        local sent = {}
        for _, kv in ipairs(options_of(h.calls)) do sent[kv[1]] = kv[2] end
        T.eq(sent, DEFAULTS_ENTRY.options, "the options, in one hl.config at load")
    end)

    -- The two default lists, written here on their own (docs/gesture-vectors.json `defaults` is checked against
    -- DEFAULTS above): the horizontal one is DEFAULTS, the vertical one DEFAULTS_VERTICAL.
    local HORIZONTAL = {
        { action = "workspace", direction = "horizontal", fingers = 3 },
        { action = "fullscreen", direction = "pinch", fingers = 3 },
        { action = "move", direction = "swipe", fingers = 4 },
    }
    local VERTICAL = {
        { action = "workspace", direction = "vertical", fingers = 3 },
        { action = "scroll_move", direction = "horizontal", fingers = 3 },
        { action = "fullscreen", direction = "pinch", fingers = 3 },
        { action = "move", direction = "swipe", fingers = 4 },
    }

    T.test("defaults: the horizontal list and the vertical list, as sent, by the axis of the desks", function()
        local G = harness({}).G
        T.eq(G.DEFAULTS, { { fingers = 3, direction = "horizontal", action = "workspace" },
            { fingers = 4, direction = "any", action = "move" }, { fingers = 3, direction = "pinch", action = "fullscreen" } })
        T.eq(G.DEFAULTS_VERTICAL, { { fingers = 3, direction = "vertical", action = "workspace" },
            { fingers = 3, direction = "horizontal", action = "scroll_move" }, { fingers = 4, direction = "any", action = "move" },
            { fingers = 3, direction = "pinch", action = "fullscreen" } })
        local h = harness({})
        h.inst.load()
        h.settle()
        T.eq(h.reports, {})
        T.eq(h.inst.emitted(), HORIZONTAL, "horizontal axis: the 3-finger vertical swipe has no gesture, the 4-finger one moves the window")
        h = harness({ vertical = true })
        h.inst.load()
        h.settle()
        T.eq(h.reports, {})
        T.eq(h.inst.emitted(), VERTICAL, "vertical axis: 3 fingers vertical the desk, 3 fingers horizontal the columns")
        T.eq(texts(gesture_calls(h)), { '{action="workspace",direction="vertical",fingers=3}',
            '{action="scroll_move",direction="horizontal",fingers=3}', '{action="fullscreen",direction="pinch",fingers=3}',
            '{action="move",direction="swipe",fingers=4}' }, "what Hyprland gets: the natives follow the fingers")
        -- none of the old defaults survives, on either axis
        for _, list in ipairs({ HORIZONTAL, VERTICAL }) do
            for _, g in ipairs(list) do
                T.ok(not (g.fingers == 4 and g.direction == "horizontal"), "no 4-finger workspace swipe")
                T.ok(not (g.fingers == 4 and g.direction == "up"), "no 4-finger launcher swipe")
                T.ok(not (g.fingers == 3 and g.direction == "swipe"), "no 3-finger move")
            end
        end
    end)

    T.test("defaults: the axis is asked only when the defaults are needed; apply() follows it, a saved list ignores it", function()
        -- a saved list, even an empty one: never asked
        for _, file in ipairs({ { version = 1, gestures = {} }, { version = 1, gestures = { { fingers = 3, direction = "up", action = "close" } } } }) do
            local h = harness({ file = file, vertical = true })
            h.inst.load()
            T.eq(h.vertical_reads, 0)
            T.eq(h.inst.apply(), "ok")
            T.eq(h.vertical_reads, 0)
        end
        -- no file, no `gestures`, a wrong version: the defaults, asked
        for _, file in ipairs({ false, { version = 1 }, { version = 2 }, { version = 1, gestures = "move" } }) do
            local h = harness({ file = file or nil, vertical = true })
            h.inst.load()
            T.ok(h.vertical_reads >= 1, "asked")
            T.eq(#h.inst.emitted(), 4, "the vertical list")
        end
        -- apply() builds the defaults again for the axis it is given
        local h = harness({})
        h.inst.load()
        T.eq(h.inst.emitted(), HORIZONTAL)
        h.state.vertical = true
        T.eq(h.inst.apply(), "ok")
        T.eq(h.inst.emitted(), VERTICAL, "off and on: the vertical list")
        h.state.vertical = false
        T.eq(h.inst.apply(), "ok")
        T.eq(h.inst.emitted(), HORIZONTAL)
        -- only a boolean true counts
        for _, v in ipairs({ "true", 1, {} }) do
            local g = harness({ vertical = v })
            g.inst.load()
            T.eq(g.inst.emitted(), HORIZONTAL, "vertical = " .. (type(v) == "table" and "a table" or tostring(v)))
        end
    end)

    T.test("vectors: the file covers every refusal and every action", function()
        local seen = {}
        for _, v in ipairs(VECTORS.vectors) do
            for _, p in ipairs(v.problems) do seen[p:gsub("^gestures%[%d+%]", "gestures[i]")] = true end
            for _, g in ipairs(v.gestures) do seen["action " .. (g.action or (g.runs.shortcut and "shortcut") or
                (g.runs.send_shortcut and "page") or (g.runs.exec_cmd and "command") or "adjust")] = true end
        end
        for _, want in ipairs({ "gestures[i].fingers: missing; skipped", "gestures[i].direction: missing; skipped",
            "gestures[i].action: missing; skipped", "gestures[i].fingers: 2 fingers only with a pinch direction; skipped",
            "gestures[i].level: missing; skipped", "gestures[i].workspace: missing; skipped", "gestures[i].shortcut: missing; skipped",
            "gestures[i].target: missing; skipped", "gestures[i].command: missing; skipped",
            "gestures[i].direction: zoom live needs a pinch direction; skipped",
            "gestures[i].direction: workspace needs horizontal or vertical; skipped",
            "gestures[i].direction: adjust needs horizontal or vertical; skipped",
            "gestures[i].shortcut: no shortcut 'hyprnux-shell/nothing' in this session; skipped",
            "gestures: expected a list; the default gestures apply", "version: expected 1; the default gestures apply",
            "action move", "action resize", "action fullscreen", "action float", "action close", "action workspace",
            "action special", "action scroll_move", "action cursor_zoom", "action shortcut", "action page", "action adjust",
            "action command" }) do
            T.ok(seen[want], "no case for: " .. want)
        end
    end)

    -- Each threshold case: the entry sent alone, its callbacks called the way Hyprland calls them.
    for _, c in ipairs(VECTORS.thresholds) do
        T.test("thresholds: " .. c.name, function()
            local h = harness({ file = { version = 1, gestures = { c.gesture } }, catalog = { c.gesture.shortcut or "x/y",
                "hyprnux-configs/volumeUp", "hyprnux-configs/volumeDown", "hyprnux-configs/brightnessUp", "hyprnux-configs/brightnessDown" } })
            T.eq(h.inst.apply(), "ok")
            local a = gesture_calls(h)[1].action
            local events = {}
            for _, u in ipairs(c.swipe or {}) do events[#events + 1] = { phase = "update", type = "swipe", delta = { x = u[1], y = u[2] } } end
            for _, s in ipairs(c.pinch or {}) do events[#events + 1] = { phase = "update", type = "pinch", scale = s, delta = { x = 0, y = 0 } } end
            local first = {}
            for k, x in pairs(events[1]) do first[k] = x end
            first.phase = "start"
            a.start(first)
            for _, e in ipairs(events) do a.update(e) end
            a.finish({ phase = "end", cancelled = c.cancelled == true })
            local runs = {}
            for i, d in ipairs(h.dispatched) do runs[i] = (tostring(d):gsub("^dispatch ", "")) end
            T.eq(runs, c.runs)
        end)
    end

    ---------------------------------------------------------------------------------------------
    -- The callbacks
    ---------------------------------------------------------------------------------------------
    T.test("callbacks: a shortcut is looked up when it first runs, once, and nothing runs for one the session lacks", function()
        local h = harness({ file = { version = 1, gestures = {
            { fingers = 4, direction = "up", action = "shortcut", shortcut = "hyprnux-shell/launcherToggle" } } } })
        T.eq(h.inst.apply(), "ok")
        local a = gesture_calls(h)[1].action
        local before = #h.log
        local function swipe(dy, cancelled)
            a.start({ delta = { x = 0, y = dy } })
            a.update({ delta = { x = 0, y = dy } })
            a.finish({ cancelled = cancelled })
        end
        swipe(-10)
        T.eq(#h.log, before, "no lookup before it runs")
        swipe(-200)
        swipe(-200)
        T.eq(h.dispatched, { "dispatch hyprnux-shell/launcherToggle", "dispatch hyprnux-shell/launcherToggle" })
        T.eq(table.move(h.log, before + 1, #h.log, 1, {}), { "lookup hyprnux-shell/launcherToggle" }, "one lookup")
        swipe(-200, true)
        T.eq(#h.dispatched, 2, "cancelled")
        swipe(-200, nil)
        T.eq(#h.dispatched, 3, "a finish event without cancelled runs it")

        -- A function bind's own function runs as it is.
        local g = harness({ file = { version = 1, gestures = { { fingers = 3, direction = "down", action = "shortcut", shortcut = "a/b" } } },
            catalog = { "a/b" } })
        local ran = 0
        g.api.lib.binds.action = function() return function() ran = ran + 1 end end
        T.eq(g.inst.apply(), "ok")
        local b = gesture_calls(g)[1].action
        b.start({ delta = { x = 0, y = 200 } })
        b.update({ delta = { x = 0, y = 200 } })
        b.finish({ cancelled = false })
        T.eq(ran, 1)
        T.eq(g.dispatched, {})
    end)

    T.test("callbacks: hyprnux.gestures.on_release is an on-release gesture's callbacks; fire gets the sums", function()
        local h = harness({})
        local cb = h.G.exports(h.api).on_release("horizontal", function(...) h.fired = table.pack(...) end)
        cb.start({ delta = { x = -50, y = 0 } })
        cb.update({ delta = { x = -50, y = 3 } })
        cb.update({ delta = { x = -80, y = 2 } })
        cb.finish({ cancelled = false })
        T.eq(h.fired, { n = 3, -130, 5, 1 }, "dx, dy and the scale")
        h.fired = nil
        cb.start({ delta = { x = 119, y = 0 } })
        cb.update({ delta = { x = 119, y = 0 } })
        cb.finish({})
        T.eq(h.fired, nil, "119 units is too short")
        cb.update({ delta = { x = 200, y = 0 } })
        cb.finish({ cancelled = true })
        T.eq(h.fired, nil, "cancelled")
    end)

    T.test("callbacks: an event without a delta or a scale counts as nothing", function()
        local h = harness({ file = { version = 1, gestures = {
            { fingers = 4, direction = "up", action = "shortcut", shortcut = "hyprnux-shell/launcherToggle" },
            { fingers = 3, direction = "pinch", action = "shortcut", shortcut = "hyprnux-shell/launcherToggle" },
            { fingers = 3, direction = "vertical", action = "adjust", target = "volume" } } } })
        T.eq(h.inst.apply(), "ok")
        for _, s in ipairs(gesture_calls(h)) do
            s.action.start(nil)
            s.action.update(nil)
            s.action.update({ delta = { x = 0 / 0, y = math.huge } })
            s.action.update({ delta = "x", scale = "big" })
            s.action.finish(nil)
        end
        T.eq(h.dispatched, {})
    end)

    T.test("callbacks: a command is passed to exec_cmd as written, never loaded as code", function()
        local cmd = [[notify-send "$(id)" ']] .. "]] .. os.exit() .. [[" .. [[']]
        local h = harness({ file = { version = 1, gestures = { { fingers = 3, direction = "up", action = "command", command = cmd } } } })
        T.eq(h.inst.apply(), "ok")
        local a = gesture_calls(h)[1].action
        a.start({ delta = { x = 0, y = -200 } })
        a.update({ delta = { x = 0, y = -200 } })
        a.finish({ cancelled = false })
        T.eq(h.dispatched, { "exec_cmd " .. cmd })
        -- No Lua's load, loadstring or loadfile in the module: no text of the file ever runs as code.
        local source = T.read(T.base .. "/lib/gestures.lua")
        local code = source:gsub("%-%-[^\n]*", "")
        T.ok(not code:find("[^%w_.:]load%s*%("), "Lua's load")
        T.ok(not source:find("loadstring", 1, true) and not source:find("loadfile", 1, true), "loadstring or loadfile")
    end)

    ---------------------------------------------------------------------------------------------
    -- apply()
    ---------------------------------------------------------------------------------------------
    local LIST = { version = 1, gestures = {
        { fingers = 3, direction = "any", action = "move" },
        { fingers = 4, direction = "horizontal", action = "workspace", mods = "SUPER", scale = 1.5 },
        { fingers = 3, direction = "up", action = "close", any_app = true },
    } }

    T.test("apply: takes its own gestures off, last sent first, with the fields Hyprland compares, then sends the file's", function()
        local h = harness({ file = LIST })
        h.inst.load()
        h.settle()
        T.eq(texts(gesture_calls(h)), {
            '{action="close",direction="up",disable_inhibit=true,fingers=3}',
            '{action="workspace",direction="horizontal",fingers=4,mods="SUPER",scale=1.5}',
            '{action="move",direction="swipe",fingers=3}' })
        local n = #h.calls
        h.state.file = { version = 1, gestures = { { fingers = 3, direction = "down", action = "resize" } } }
        T.eq(h.inst.apply(), "ok")
        T.eq(texts(gesture_calls(h, n)), {
            '{action="unset",direction="swipe",fingers=3}',
            '{action="unset",direction="horizontal",fingers=4,mods="SUPER",scale=1.5}',
            '{action="unset",direction="up",disable_inhibit=true,fingers=3}',
            '{action="resize",direction="down",fingers=3}' })
        T.eq(h.inst.emitted(), { { action = "resize", direction = "down", fingers = 3 } })
        n = #h.calls
        T.eq(h.inst.apply(), "ok")
        T.eq(texts(gesture_calls(h, n)), { '{action="unset",direction="down",fingers=3}', '{action="resize",direction="down",fingers=3}' },
            "the same file again: off and on, nothing more")
    end)

    T.test("apply: reads the file again, lists the base's problems first, and answers ok", function()
        local h = harness({ file = LIST })
        h.inst.load()
        T.eq(h.log, { "cached" }, "the load reads through the per-load cache")
        h.log = {}
        T.eq(h.inst.apply(), "ok")
        T.eq(h.log[1], "relist", "repl emptied Hyprland's error list: listed again first")
        T.eq(h.log[2], "fresh", "read again, not from the load's cache")
        T.eq(h.api.relisted, 1)
        T.eq(h.reports, {})
    end)

    T.test("apply: the problems, one per line, reported once each under hyprnux.gestures.apply", function()
        local h = harness({ file = { version = 1, extra = 1, gestures = { { fingers = 7, direction = "up", action = "close" },
            { fingers = 3, direction = "up", action = "close" } } } })
        local answer = h.inst.apply()
        T.eq(answer, "unknown key 'extra' ignored\ngestures[1].fingers: expected 3, 4 or 5 (2 with a pinch); skipped")
        T.eq(h.reports, { { "hyprnux.gestures.apply", "unknown key 'extra' ignored" },
            { "hyprnux.gestures.apply", "gestures[1].fingers: expected 3, 4 or 5 (2 with a pinch); skipped" } })
        T.eq(h.inst.apply(), answer, "the same answer again")
        T.eq(#h.reports, 2, "reported once")
        T.eq(h.inst.emitted(), { { action = "close", direction = "up", fingers = 3 } }, "the good entry applies")
    end)

    T.test("apply: no file is Hyprnux's defaults without a problem; a broken file is the defaults and its error", function()
        local h = harness({ file = { version = 1, gestures = {} } })
        T.eq(h.inst.apply(), "ok")
        T.eq(h.inst.emitted(), {})
        h.state.file = nil
        T.eq(h.inst.apply(), "ok")
        T.eq(#h.inst.emitted(), 3, "the default list")
        h.state.file, h.state.err = nil, "gestures.lua:3: unexpected symbol near '}'"
        T.eq(h.inst.apply(), "gestures.lua:3: unexpected symbol near '}'")
        T.eq(#h.inst.emitted(), 3)
    end)

    T.test("apply: options are sent when they change; one the file drops goes back to Hyprnux's or Hyprland's value", function()
        local h = harness({ file = { version = 1, gestures = {}, swipe = { distance = 400, forever = true } } })
        h.inst.load()
        T.eq(options_of(h.calls), { { "gestures.workspace_swipe_cancel_ratio", 0.2 }, { "gestures.workspace_swipe_create_new", true },
            { "gestures.workspace_swipe_direction_lock", true }, { "gestures.workspace_swipe_direction_lock_threshold", 10 },
            { "gestures.workspace_swipe_distance", 400 }, { "gestures.workspace_swipe_forever", true },
            { "gestures.workspace_swipe_min_speed_to_force", 5 } })
        local n = #h.calls
        T.eq(h.inst.apply(), "ok")
        T.eq(options_of(h.calls, n), {}, "nothing changed: no hl.config")
        n = #h.calls
        h.state.file = { version = 1, gestures = {}, close_max_timeout = 500, scrolling = { snap_cursor = false } }
        T.eq(h.inst.apply(), "ok")
        T.eq(options_of(h.calls, n), { { "gestures.close_max_timeout", 500 }, { "gestures.scrolling.move_snap_cursor", false },
            { "gestures.workspace_swipe_distance", 700 }, { "gestures.workspace_swipe_forever", false } })
        n = #h.calls
        h.state.file = { version = 2 }
        T.eq(h.inst.apply(), "version: expected 1; the default gestures apply")
        T.eq(options_of(h.calls, n), { { "gestures.close_max_timeout", 1000 }, { "gestures.scrolling.move_snap_cursor", true } })
    end)

    T.test("apply: never an option custom.lua sets", function()
        local h = harness({ file = { version = 1, gestures = {} },
            guard = function(option) return option == "gestures.workspace_swipe_distance" end })
        h.inst.load()
        local n = #h.calls
        h.state.file = { version = 1, gestures = {}, swipe = { distance = 900, cancel_ratio = 0.3 } }
        T.eq(h.inst.apply(), "ok")
        T.eq(options_of(h.calls, n), { { "gestures.workspace_swipe_cancel_ratio", 0.3 } })
    end)

    T.test("apply: custom.lua's options, read from its text by lib/custom with lib/pointing's reader, are never sent", function()
        local files = { [C .. "/custom.lua"] = 'hl.config({ gestures = { workspace_swipe_distance = 300 } })\nrequire("custom.more")\n',
            [C .. "/custom/more.lua"] = 'hl.config({ ["gestures.scrolling"] = { move_snap_cursor = false } })\n' }
        local reads = 0
        local h = harness({ file = { version = 1, gestures = {} }, guard = false, read = function(p, max)
            reads = reads + 1
            return files[p] and files[p]:sub(1, max)
        end })
        h.inst.load()
        T.eq(reads, 0, "the load sends every option: custom.lua runs later and wins")
        local n = #h.calls
        h.state.file = { version = 1, gestures = {}, swipe = { distance = 900, forever = true }, close_max_timeout = 500,
            scrolling = { snap_cursor = false, snap_to_grid = false } }
        T.eq(h.inst.apply(), "ok")
        T.eq(options_of(h.calls, n), { { "gestures.close_max_timeout", 500 }, { "gestures.scrolling.move_snap_to_grid", false },
            { "gestures.workspace_swipe_forever", true } })
        local scanned = reads
        h.inst.apply()
        T.eq(reads, scanned, "custom.lua is scanned once per load")
    end)

    T.test("apply: without lib/pointing custom.lua is not read: a changed option is held back and that is a problem", function()
        local h = harness({ file = { version = 1, gestures = {} }, guard = false, missing = { ["lib/pointing"] = true } })
        h.inst.load()
        T.eq(h.reports, {}, "the load sends its options without reading custom.lua")
        local n = #h.calls
        h.state.file = { version = 1, gestures = { { fingers = 9 } }, swipe = { distance = 400 } }
        local why = "lib/pointing is missing: custom.lua is not read; the options are not sent"
        T.eq(h.inst.apply(), "gestures[1].fingers: expected 3, 4 or 5 (2 with a pinch); skipped\n"
            .. "gestures[1].direction: missing; skipped\ngestures[1].action: missing; skipped\n" .. why, "after the file's problems")
        T.eq(options_of(h.calls, n), {}, "no option sent")
        T.eq(h.reports[#h.reports], { "hyprnux.gestures.apply", why })
        h.state.file = { version = 1, gestures = {} }
        T.eq(h.inst.apply(), "ok", "no option to change: nothing held back")
    end)

    ---------------------------------------------------------------------------------------------
    -- The welcome tour borrows the 4-finger swipe (take_over / give_back)
    ---------------------------------------------------------------------------------------------
    local TOUR = { fingers = 4, direction = "horizontal", action = { finish = function() end } }
    local TOUR_TEXT = '{action="<callbacks>",direction="horizontal",fingers=4}'
    local TOUR_UNSET = '{action="unset",direction="horizontal",fingers=4}'

    T.test("tour: with the default list, the 4-finger move comes off and comes back", function()
        local h = harness({})
        h.inst.load()
        h.settle()
        local n = #h.calls
        h.inst.take_over(TOUR)
        T.eq(texts(gesture_calls(h, n)), { '{action="unset",direction="swipe",fingers=4}', TOUR_TEXT })
        h.inst.take_over(TOUR)
        T.eq(#gesture_calls(h, n), 2, "once")
        T.eq(#h.inst.emitted(), 2, "the 3-finger workspace swipe and the pinch stay")
        n = #h.calls
        h.inst.give_back()
        T.eq(texts(gesture_calls(h, n)), { TOUR_UNSET, '{action="move",direction="swipe",fingers=4}' })
        h.inst.give_back()
        T.eq(#gesture_calls(h, n), 2, "once")
        T.eq(h.inst.emitted()[3], { action = "move", direction = "swipe", fingers = 4 }, "sent last now")
    end)

    T.test("tour: with the vertical default list, the 4-finger move comes off and comes back, the 3-finger ones stay", function()
        local h = harness({ vertical = true })
        h.inst.load()
        h.settle()
        local n = #h.calls
        h.inst.take_over(TOUR)
        T.eq(texts(gesture_calls(h, n)), { '{action="unset",direction="swipe",fingers=4}', TOUR_TEXT })
        T.eq(#h.inst.emitted(), 3, "vertical and horizontal 3-finger swipes and the pinch stay")
        n = #h.calls
        h.inst.give_back()
        T.eq(texts(gesture_calls(h, n)), { TOUR_UNSET, '{action="move",direction="swipe",fingers=4}' })
        T.eq(#h.inst.emitted(), 4)
    end)

    T.test("tour: a list without a 4-finger swipe on that axis loses nothing", function()
        local h = harness({ file = { version = 1, gestures = { { fingers = 4, direction = "up", action = "close" },
            { fingers = 3, direction = "horizontal", action = "workspace" }, { fingers = 4, direction = "pinch", action = "fullscreen" } } } })
        h.inst.load()
        local n = #h.calls
        h.inst.take_over(TOUR)
        T.eq(texts(gesture_calls(h, n)), { TOUR_TEXT })
        n = #h.calls
        h.inst.give_back()
        T.eq(texts(gesture_calls(h, n)), { TOUR_UNSET })
        T.eq(#h.inst.emitted(), 3)
    end)

    T.test("tour: every 4-finger gesture to the left, the right, on that axis or any way comes off, with its modifiers and scale", function()
        local h = harness({ file = { version = 1, gestures = {
            { fingers = 4, direction = "any", action = "move", any_app = true },
            { fingers = 4, direction = "horizontal", action = "workspace", mods = "SUPER", scale = 1.5 },
            { fingers = 4, direction = "left", action = "page", target = "back", mods = "ALT" },
            { fingers = 4, direction = "right", action = "close" },
            { fingers = 4, direction = "up", action = "shortcut", shortcut = "hyprnux-shell/launcherToggle" },
            { fingers = 3, direction = "left", action = "resize" },
            { fingers = 4, direction = "vertical", action = "adjust", target = "volume" } } } })
        h.inst.load()
        h.settle()
        local n = #h.calls
        h.inst.take_over(TOUR)
        T.eq(texts(gesture_calls(h, n)), {
            '{action="unset",direction="swipe",disable_inhibit=true,fingers=4}',
            '{action="unset",direction="horizontal",fingers=4,mods="SUPER",scale=1.5}',
            '{action="unset",direction="right",fingers=4}',
            '{action="unset",direction="left",fingers=4,mods="ALT"}',
            TOUR_TEXT }, "taken off last sent first, then the tour's")
        T.eq(#h.inst.emitted(), 3, "up, the 3-finger left and vertical stay")
        n = #h.calls
        h.inst.give_back()
        T.eq(texts(gesture_calls(h, n)), { TOUR_UNSET,
            '{action="<callbacks>",direction="left",fingers=4,mods="ALT"}',
            '{action="close",direction="right",fingers=4}',
            '{action="workspace",direction="horizontal",fingers=4,mods="SUPER",scale=1.5}',
            '{action="move",direction="swipe",disable_inhibit=true,fingers=4}' }, "back in their sorted order")
    end)

    T.test("tour: apply() during the tour answers now, sends the options now, and the list when the tour gives the fingers back", function()
        local h = harness({})
        h.inst.load()
        h.settle()
        h.inst.take_over(TOUR)
        local n = #h.calls
        h.state.file = { version = 1, gestures = { { fingers = 4, direction = "left", action = "close" },
            { fingers = 3, direction = "up", action = "resize" }, { fingers = 9, direction = "up", action = "close" } },
            swipe = { distance = 500 } }
        T.eq(h.inst.apply(), "gestures[3].fingers: expected 3, 4 or 5 (2 with a pinch); skipped", "the same answer as outside")
        T.eq(gesture_calls(h, n), {}, "no gesture sent or taken off during the tour")
        T.eq(options_of(h.calls, n), { { "gestures.workspace_swipe_distance", 500 } })
        -- A later file change without a new apply() is not read: the list validated at the call goes out.
        h.state.file = { version = 1, gestures = {} }
        n = #h.calls
        h.inst.give_back()
        T.eq(texts(gesture_calls(h, n)), { TOUR_UNSET,
            '{action="unset",direction="pinch",fingers=3}',
            '{action="unset",direction="horizontal",fingers=3}',
            '{action="close",direction="left",fingers=4}',
            '{action="resize",direction="up",fingers=3}' })
        T.eq(h.inst.emitted(), { { action = "close", direction = "left", fingers = 4 }, { action = "resize", direction = "up", fingers = 3 } })
        -- Outside the tour again, apply() sends at once.
        h.state.file = nil
        n = #h.calls
        T.eq(h.inst.apply(), "ok")
        T.eq(#gesture_calls(h, n), 2 + 3)
    end)

    T.test("tour: the last apply() during the tour wins", function()
        local h = harness({ file = { version = 1, gestures = {} } })
        h.inst.load()
        h.inst.take_over(TOUR)
        h.state.file = { version = 1, gestures = { { fingers = 3, direction = "up", action = "resize" } } }
        T.eq(h.inst.apply(), "ok")
        h.state.file = { version = 1, gestures = { { fingers = 3, direction = "down", action = "move" } } }
        T.eq(h.inst.apply(), "ok")
        local n = #h.calls
        h.inst.give_back()
        T.eq(texts(gesture_calls(h, n)), { TOUR_UNSET, '{action="move",direction="down",fingers=3}' })
    end)

    ---------------------------------------------------------------------------------------------
    -- The whole base in hyprsim
    ---------------------------------------------------------------------------------------------
    local DROPIN = "/usr/share/hyprnux/hyprland.d/50-hyprnux-shell.lua"
    local shell_source, shell_path = T.sibling("hyprnux-shell", "hyprland/hyprnux-shell.lua")
    local function sim_with(files, shell)
        local all, real = {}, {}
        if shell and shell_source then
            all[DROPIN] = shell_source
            real[1] = shell_path:match("^(.*)/[^/]*$")
        end
        for p, c in pairs(files or {}) do all[p] = c end
        local sim = T.sim({ files = all, real = real, dirs = { "/usr/share/hyprnux/hyprland.d", "/etc/hyprnux/hyprland.d" } })
        T.ok(sim.load())
        return sim
    end
    local function list(sim)
        local out = {}
        for _, g in ipairs(sim.gestures()) do out[#out + 1] = T.hyprsim.gesture_text(g.spec) end
        return out
    end

    T.test("base: without the shell, the default list is sent once, nothing taken back and nothing said", function()
        local sim = sim_with({})
        T.eq(sim.errors(), {})
        T.eq(sim.G.hyprnux.errors, {})
        T.eq(list(sim), { '{action="workspace",direction="horizontal",fingers=3}', '{action="fullscreen",direction="pinch",fingers=3}',
            '{action="move",direction="swipe",fingers=4}' })
        T.eq(#sim.gesture_calls(), 3, "no default shortcut gesture: nothing sent, nothing unset")
    end)

    -- The desks' axis picks the default list (no saved list): hyprnux/settings.lua's desks_vertical = true, or a
    -- general Scrolling mode (hyprnux/window-modes.lua), read through the real lib/modes on the real api.
    local SETTINGS = C .. "/hyprnux/settings.lua"
    local MODES = C .. "/hyprnux/window-modes.lua"
    local HORIZONTAL_LIST = { '{action="workspace",direction="horizontal",fingers=3}', '{action="fullscreen",direction="pinch",fingers=3}',
        '{action="move",direction="swipe",fingers=4}' }
    local VERTICAL_LIST = { '{action="workspace",direction="vertical",fingers=3}', '{action="scroll_move",direction="horizontal",fingers=3}',
        '{action="fullscreen",direction="pinch",fingers=3}', '{action="move",direction="swipe",fingers=4}' }

    T.test("base: the default gestures follow the axis of the desks: the four combinations of the general mode and the setting", function()
        for _, c in ipairs({
            { "tiling, setting off", { [MODES] = 'return { mode = "tiling" }', [SETTINGS] = "return { desks_vertical = false }" }, HORIZONTAL_LIST },
            { "tiling, setting on", { [MODES] = 'return { mode = "tiling" }', [SETTINGS] = "return { desks_vertical = true }" }, VERTICAL_LIST },
            { "scrolling, setting off", { [MODES] = 'return { mode = "scrolling" }', [SETTINGS] = "return { desks_vertical = false }" }, VERTICAL_LIST },
            { "scrolling, setting on", { [MODES] = 'return { mode = "scrolling" }', [SETTINGS] = "return { desks_vertical = true }" }, VERTICAL_LIST },
            { "no file at all", {}, HORIZONTAL_LIST },
            { "the setting alone", { [SETTINGS] = "return { desks_vertical = true }" }, VERTICAL_LIST },
            { "the setting absent", { [SETTINGS] = "return {}" }, HORIZONTAL_LIST },
            { "a value that is not true", { [SETTINGS] = 'return { desks_vertical = "true" }' }, HORIZONTAL_LIST },
            { "floating, setting off", { [MODES] = 'return { mode = "floating" }' }, HORIZONTAL_LIST },
            { "one workspace scrolling by itself", { [MODES] = 'return { workspaces = { ["3"] = "scrolling" } }' }, HORIZONTAL_LIST },
        }) do
            local sim = sim_with(c[2])
            T.eq(sim.errors(), {}, c[1])
            T.eq(list(sim), c[3], c[1])
        end
    end)

    T.test("base: a saved list replaces the defaults whatever the axis, and apply() answers as the load did", function()
        local own = 'return { version = 1, gestures = { { fingers = 3, direction = "up", action = "close" } } }'
        local sim = sim_with({ [FILE] = own, [SETTINGS] = "return { desks_vertical = true }" })
        T.eq(list(sim), { '{action="close",direction="up",fingers=3}' }, "the user's list alone, vertical axis")
        -- a file without `gestures` (only options) is still the defaults of the axis
        sim = sim_with({ [FILE] = "return { version = 1, swipe = { distance = 400 } }", [SETTINGS] = "return { desks_vertical = true }" })
        T.eq(list(sim), VERTICAL_LIST)
        T.eq(sim.option("gestures.workspace_swipe_distance"), 400)
        -- repl apply(): the axis is the one of the load (the setting reloads Hyprland), the file is read again
        sim = sim_with({ [SETTINGS] = "return { desks_vertical = true }" })
        T.eq(sim.G.hyprnux.gestures.apply(), "ok")
        T.eq(list(sim), VERTICAL_LIST, "no file: the vertical defaults again")
        sim.write_file(FILE, own)
        T.eq(sim.G.hyprnux.gestures.apply(), "ok")
        T.eq(list(sim), { '{action="close",direction="up",fingers=3}' })
        T.eq(sim.errors(), {}, "every unset found its gesture, nothing refused")
    end)

    T.test("base: the vertical default 3-finger gestures: vertical switches desk, horizontal scrolls the columns", function()
        local sim = sim_with({ [SETTINGS] = "return { desks_vertical = true }" })
        T.eq(sim.errors(), {})
        T.eq(sim.swipe({ fingers = 3, updates = { { 0, -6 }, { 0, -60 } } }).action, "workspace", "up or down: the native workspace gesture")
        T.eq(sim.swipe({ fingers = 3, updates = { { -6, 0 }, { -60, 0 } } }).action, "scroll_move", "left or right: the native column scroll")
        T.eq(sim.swipe({ fingers = 4, updates = { { -6, 0 }, { -60, 0 } } }).action, "move", "4 fingers, any way: the window")
        T.eq(sim.swipe({ fingers = 4, updates = { { 0, -6 }, { 0, -60 } } }).action, "move")
        local horizontal = sim_with({})
        T.eq(horizontal.swipe({ fingers = 3, updates = { { -6, 0 }, { -60, 0 } } }).action, "workspace", "horizontal axis: left or right switches desk")
        T.eq(horizontal.swipe({ fingers = 3, updates = { { 0, -6 }, { 0, -60 } } }), nil, "3 fingers vertical: nothing")
        T.eq(horizontal.swipe({ fingers = 4, updates = { { 0, 6 }, { 0, 60 } } }).action, "move", "4 fingers, any way: the window")
        T.eq(horizontal.swipe({ fingers = 4, updates = { { -6, 0 }, { -60, 0 } } }).action, "move")
    end)

    T.test("base: with the shell and no file, Hyprland's list and options are the vectors' defaults", function()
        if not shell_source then return end
        local sim = sim_with({}, true)
        T.eq(sim.errors(), {})
        local want = {}
        for i, g in ipairs(VECTORS.defaults.gestures) do
            local spec = { fingers = g.fingers, direction = g.hyprland_direction, mods = g.mods ~= "" and g.mods or nil,
                scale = g.scale ~= 1 and g.scale or nil, action = g.kind == "native" and g.hyprland_action or "{finish,start,update}" }
            want[i] = T.hyprsim.gesture_text(spec)
        end
        T.eq(list(sim), want)
        for key, v in pairs(VECTORS.defaults.options) do T.eq(sim.option(key), v, key) end
    end)

    -- No default gesture runs the launcher any more: a person's own entry does, through the shell's shortcut.
    T.test("base: with the shell, a saved 4-finger swipe up toggles the launcher when the fingers lift", function()
        if not shell_source then return end
        local sim = sim_with({ [FILE] = 'return { version = 1, gestures = {\n'
            .. '  { fingers = 4, direction = "up", action = "shortcut", shortcut = "hyprnux-shell/launcherToggle" },\n'
            .. '  { fingers = 4, direction = "horizontal", action = "workspace" } } }' }, true)
        T.eq(sim.errors(), {})
        T.eq(list(sim)[1], '{action="{finish,start,update}",direction="up",fingers=4}')
        local before = #sim.dispatched()
        T.ok(sim.swipe({ fingers = 4, updates = { { 0, -6 }, { 0, -60 }, { 0, -60 } } }))
        T.eq(table.move(sim.dispatched(), before + 1, #sim.dispatched(), 1, {}), { "global{quickshell:launcherToggle}" })
        before = #sim.dispatched()
        sim.swipe({ fingers = 4, updates = { { 0, -6 }, { 0, -60 }, { 0, -53 } } })
        sim.swipe({ fingers = 4, updates = { { 0, -6 }, { 0, -200 } }, cancelled = true })
        T.eq(#sim.dispatched(), before, "too short, or cancelled")
        T.eq(sim.swipe({ fingers = 4, updates = { { -10, 0 } } }).action, "workspace", "left or right still changes workspace")
        T.eq(sim.runtime_errors(), {})
    end)

    -- The code that drops a default shortcut gesture no layer bound (a package not installed) outlives the default list
    -- that used it: proved here with a default list of its own.
    T.test("defaults: a default shortcut no layer bound is taken back off without a word", function()
        local h = harness({})
        h.G.DEFAULTS = { { fingers = 4, direction = "up", action = "shortcut", shortcut = "hyprnux-shell/launcherToggle" },
            { fingers = 3, direction = "pinch", action = "fullscreen" } }
        h.api.lib.binds.action = function() return nil end
        h.inst.load()
        h.settle()
        T.eq(h.reports, {}, "a default one: its package is not installed, nothing said")
        T.eq(texts(gesture_calls(h)), { '{action="<callbacks>",direction="up",fingers=4}', '{action="fullscreen",direction="pinch",fingers=3}',
            '{action="unset",direction="up",fingers=4}' })
        T.eq(#h.inst.emitted(), 1)
    end)

    -- Passes with a shell that still binds overviewToggle and with one that no longer does: the alias is read
    -- from the file, never from the session.
    T.test("base: a file entry naming the removed overviewToggle runs launcherToggle, without a word", function()
        if not shell_source then return end
        local sim = sim_with({ [FILE] = 'return { version = 1, gestures = { { fingers = 3, direction = "up", action = "shortcut", shortcut = "hyprnux-shell/overviewToggle" } } }' }, true)
        T.eq(sim.errors(), {})
        T.eq(sim.G.hyprnux.errors, {})
        local before = #sim.dispatched()
        T.ok(sim.swipe({ fingers = 3, updates = { { 0, -6 }, { 0, -130 } } }))
        T.eq(table.move(sim.dispatched(), before + 1, #sim.dispatched(), 1, {}), { "global{quickshell:launcherToggle}" })
    end)

    T.test("base: a shortcut gesture runs the catalog's action, even with every key of it turned off", function()
        local sim = sim_with({ [C .. "/hyprnux/shortcut-overrides.lua"] =
            'return { ["hyprnux-configs"] = { windowClose = false } }',
            [FILE] = 'return { version = 1, gestures = { { fingers = 3, direction = "up", action = "shortcut", shortcut = "hyprnux-configs/windowClose" } } }' })
        T.eq(sim.errors(), {})
        T.eq(sim.G.hyprnux.errors, {})
        T.eq(sim.G.hyprnux.lib.binds.combos("hyprnux-configs/windowClose"), {}, "no key")
        local before = #sim.dispatched()
        sim.swipe({ fingers = 3, updates = { { 0, -6 }, { 0, -130 } } })
        T.eq(table.move(sim.dispatched(), before + 1, #sim.dispatched(), 1, {}), { "window.close{}" })
    end)

    T.test("base: a file shortcut no layer bound is reported after the load and taken back off", function()
        local sim = sim_with({ [FILE] = 'return { version = 1, gestures = {\n'
            .. '  { fingers = 4, direction = "up", action = "shortcut", shortcut = "hyprnux-shell/launcherToggle" },\n'
            .. '  { fingers = 3, direction = "pinch", action = "fullscreen" } } }' })
        T.eq(sim.G.hyprnux.errors, { WHERE .. ": gestures[1].shortcut: no shortcut 'hyprnux-shell/launcherToggle' in this session; skipped" })
        T.eq(list(sim), { '{action="fullscreen",direction="pinch",fingers=3}' })
        T.eq(sim.errors(), { 'require("hyprnux: ' .. WHERE .. '"): gestures[1].shortcut: no shortcut \'hyprnux-shell/launcherToggle\' in this session; skipped' },
            "in Hyprland's error list; the unset found its gesture")
    end)

    T.test("base: a file's problems are reported for the file at load; the good entries apply", function()
        local sim = sim_with({ [FILE] = 'return { version = 1, gestures = { { fingers = 3, direction = "sideways", action = "move" },'
            .. ' { fingers = 3, direction = "up", action = "close", colour = "red" } }, swipe = { distance = 9000 } }' })
        T.eq(sim.G.hyprnux.errors, {
            WHERE .. ": gestures[1].direction: expected up, down, left, right, horizontal, vertical, any, pinch_close, pinch_open or pinch; skipped",
            WHERE .. ": unknown key 'gestures[2].colour' ignored",
            WHERE .. ": swipe.distance: expected a whole number from 0 to 2000" })
        T.eq(list(sim), { '{action="close",direction="up",fingers=3}' })
        T.eq(sim.option("gestures.workspace_swipe_distance"), 700)
    end)

    T.test("base: a broken file is reported once, by the loader, and Hyprnux's defaults apply", function()
        local sim = sim_with({ [FILE] = 'return { version = 1, gestures = { ' })
        T.eq(#sim.G.hyprnux.errors, 1)
        T.has(sim.G.hyprnux.errors[1], WHERE .. ": ")
        T.eq(#list(sim), 3)
    end)

    T.test("base: hyprnux.gestures.apply() over repl replaces Hyprland's list and answers ok", function()
        local sim = sim_with({}, true)
        T.eq(sim.G.hyprnux.gestures.apply(), "ok", "no file: the same defaults again")
        T.eq(sim.errors(), {})
        sim.write_file(FILE, 'return { version = 1, gestures = { { fingers = 3, direction = "left", action = "page", target = "back" },'
            .. ' { fingers = 3, direction = "any", action = "move" } }, swipe = { distance = 400 } }')
        T.eq(sim.G.hyprnux.gestures.apply(), "ok")
        T.eq(list(sim), { '{action="{finish,start,update}",direction="left",fingers=3}', '{action="move",direction="swipe",fingers=3}' })
        T.eq(sim.option("gestures.workspace_swipe_distance"), 400)
        T.eq(sim.errors(), {}, "every unset found its gesture, nothing refused")
        local before = #sim.dispatched()
        sim.swipe({ fingers = 3, updates = { { -6, 0 }, { -130, 0 } } })
        T.eq(table.move(sim.dispatched(), before + 1, #sim.dispatched(), 1, {}), { 'send_shortcut{{key="Left",mods="ALT"}}' })
        sim.write_file(FILE, 'return { version = 1, gestures = { { fingers = 6, direction = "left", action = "move" } } }')
        T.eq(sim.G.hyprnux.gestures.apply(), "gestures[1].fingers: expected 3, 4 or 5 (2 with a pinch); skipped")
        T.eq(list(sim), {})
    end)

    T.test("base: apply() during the welcome tour answers at once; the list goes out when the tour ends", function()
        if not shell_source then return end
        local sim = sim_with({}, true)
        sim.emit("keybinds.submap", "hyprnux-tour")
        local n = #sim.gesture_calls()
        sim.write_file(FILE, 'return { version = 1, gestures = { { fingers = 4, direction = "left", action = "close" },'
            .. ' { fingers = 4, direction = "bogus", action = "move" } } }')
        T.eq(sim.G.hyprnux.gestures.apply(),
            "gestures[2].direction: expected up, down, left, right, horizontal, vertical, any, pinch_close, pinch_open or pinch; skipped")
        T.eq(#sim.gesture_calls(), n, "nothing sent during the tour")
        T.eq(sim.swipe({ fingers = 4, updates = { { -10, 0 } } }).kind, "callbacks", "the tour's swipe is still there")
        sim.emit("keybinds.submap", "")
        T.eq(list(sim), { '{action="close",direction="left",fingers=4}' })
        T.eq(sim.errors(), { 'require("hyprnux: hyprnux.gestures.apply"): gestures[2].direction: expected up, down, left, right, '
            .. 'horizontal, vertical, any, pinch_close, pinch_open or pinch; skipped' }, "the problem only: Hyprland refused nothing")
        T.eq(sim.runtime_errors(), {})
    end)

    T.test("base: custom.lua's own gesture on fingers the list holds is refused by Hyprland, in its error list", function()
        local sim = sim_with({ [C .. "/custom.lua"] = 'hl.gesture({ fingers = 3, direction = "left", action = "close" })\n'
            .. 'hl.gesture({ fingers = 5, direction = "up", action = "close" })\n' })
        T.eq(#sim.errors(), 1)
        T.has(sim.errors()[1], "Previous HORIZONTAL shadows new LEFT")
        T.eq(list(sim)[#list(sim)], '{action="close",direction="up",fingers=5}', "a free one is added")
    end)

    T.test("base: binds.action finds a bound action, a catalog action with its keys off, and nothing else", function()
        local sim = sim_with({ [C .. "/hyprnux/shortcut-overrides.lua"] = 'return { ["hyprnux-configs"] = { terminal = false } }' }, true)
        local b = sim.G.hyprnux.lib.binds
        T.eq(b.action("hyprnux-configs/volumeUp").text, 'exec_cmd{wpctl set-volume @DEFAULT_AUDIO_SINK@ 2%+ -l 1.5}')
        T.ok(b.action("hyprnux-configs/terminal") ~= nil, "keys off, still in the catalog")
        T.eq(b.combos("hyprnux-configs/terminal"), {})
        if shell_source then T.eq(b.action("hyprnux-shell/launcherToggle").text, "global{quickshell:launcherToggle}") end
        T.eq(b.action("hyprnux-shell/nothing"), nil)
        T.eq(b.action("nobody/nothing"), nil)
    end)
end
