global <const> *
-- Named window and layer rules. A tag class groups windows; a policy says what the class gets.
-- Every rule has a name, so a later layer can switch it off:
-- hyprnux.lib.rules.disable("hyprnux:policy:pip"), or Settings › Window rules (rules_off).
--   taggers   hyprnux:class:<class>:<n>      add the class tag to member n
--   members   hyprnux:policy:<class>:<n>     what the policy gives member n, on its own match
--   policies  hyprnux:policy:<class>         the name of all its member rules
--   one-offs  <package>:<id>                 layers    <package>:layer:<namespace>
-- A member rule is registered where the member joins the class and filled in when the policy is
-- declared (a named rule keeps its place), so every layer's rules beat the ones before it.
-- Windows join a class through classify() or Settings; a tag added by hand only tags.

local M = {}

local function copy(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

-- The names this file generates (see the header), built and matched in one place. Each pattern
-- captures the class, and n for the numbered forms.
local function policy_name(class) return "hyprnux:policy:" .. class end
local function member_name(class, n) return ("hyprnux:policy:%s:%d"):format(class, n) end
local function tagger_name(class, n) return ("hyprnux:class:%s:%d"):format(class, n) end
local POLICY = "^hyprnux:policy:([%w_%-]+)$"
local MEMBER = "^hyprnux:policy:([%w_%-]+):(%d+)$"
local TAGGER = "^hyprnux:class:([%w_%-]+):(%d+)$"

-- Names that may be switched off before the layer that creates them has loaded.
local function deferrable(name)
    return name:match(POLICY) or name:match(MEMBER) or name:match(TAGGER)
end

function M.new(api)
    local self = {}
    local sorted_keys = require(api.base .. "/lib/validate").sorted_keys
    -- member_rules: the names of member rules (they go with their policy or tagger).
    local kinds, off, member_rules, classes, pending = {}, {}, {}, {}, {}

    local function report(msg) api.report("rules", msg) end

    local function register(kind, spec)
        local name = type(spec) == "table" and spec.name
        if type(name) ~= "string" or not name:match("^[%w_%-]+:.") then
            report(("%s rule without a 'package:id' name: %s"):format(kind, tostring(name)))
            return false
        end
        if off[name] then spec = copy(spec); spec.enabled = false end
        if kind == "layer" then hl.layer_rule(spec) else hl.window_rule(spec) end
        kinds[name], pending[name] = kinds[name] or kind, nil
        return true
    end

    local function class_of(class)
        if type(class) ~= "string" or not class:match("^%w[%w_%-]*$") then
            report("bad class name: " .. tostring(class))
            return nil
        end
        local c = classes[class]
        if not c then
            c = { members = {}, count = 0, effects = {}, narrow = {} }
            classes[class] = c
            kinds[policy_name(class)], pending[policy_name(class)] = "policy", nil
        end
        return c
    end

    -- Adds `effects` (and the policy's narrowing match) to member rule `m`.
    local function fill(class, c, m, effects)
        if m.skipped or off[policy_name(class)] or off[m.name] then return end
        local match = {}
        for k, v in pairs(c.narrow) do
            if m.match[k] ~= nil and m.match[k] ~= v then
                report(("policy '%s': member %d already matches on '%s'; its placement is skipped"):format(class, m.n, k))
                m.skipped = true
                hl.window_rule({ name = m.name, enabled = false })
                return
            end
            if m.match[k] == nil then match[k], m.match[k] = v, v end
        end
        if next(effects) == nil and next(match) == nil then return end
        local spec = copy(effects)
        spec.name = m.name
        if next(match) ~= nil then spec.match = match end
        hl.window_rule(spec)
    end

    function self.tag(class) return "hyprnux-" .. class end

    -- A one-off window rule: a full hl.window_rule spec with a name.
    function self.named(spec) return register("window", spec) end

    -- A layer rule: a full hl.layer_rule spec with a name.
    function self.layer(spec) return register("layer", spec) end

    -- Adds the windows matching one of `matches` (a list of hl.window_rule match tables) to
    -- `class`: each gets a tagger and a member rule, filled with the class's policy.
    function self.classify(class, matches)
        local c = class_of(class)
        if not c then return end
        if type(matches) ~= "table" or (matches[1] == nil and next(matches) ~= nil) then
            report(("class '%s': expected a list of match tables"):format(class))
            return
        end
        for i, match in ipairs(matches) do
            if type(match) ~= "table" or next(match) == nil then
                report(("class '%s': match %d is not a non-empty table"):format(class, i))
            else
                c.count = c.count + 1
                local m = { n = c.count, name = member_name(class, c.count), match = copy(match) }
                c.members[#c.members + 1] = m
                local tagger = tagger_name(class, m.n)
                if off[tagger] then off[m.name] = true end
                register("window", { name = tagger, match = copy(match), tag = "+" .. self.tag(class) })
                register("window", { name = m.name, match = copy(match) })
                member_rules[m.name] = true
                fill(class, c, m, c.effects)
            end
        end
    end

    -- What each class gets: { [class] = effects } (sorted by class), or a list of
    -- { class = ..., <effects> } in that order. `match` in effects narrows the class. When two
    -- classes give one window the same effect, the member rule registered later wins.
    function self.policies(tbl)
        if type(tbl) ~= "table" then return report("policies: expected a table") end
        local list = {}
        if tbl[1] ~= nil then
            for _, item in ipairs(tbl) do
                if type(item) == "table" then list[#list + 1] = { class = item.class, effects = item }
                else report("policies: expected { class = ..., <effects> } entries") end
            end
        else
            for _, class in ipairs(sorted_keys(tbl)) do list[#list + 1] = { class = class, effects = tbl[class] } end
        end
        for _, p in ipairs(list) do
            local c = class_of(p.class)
            if c and type(p.effects) ~= "table" then
                report(("policy '%s': expected a table of effects"):format(tostring(p.class)))
            elseif c then
                local effects = {}
                for k, v in pairs(p.effects) do
                    if k == "match" then
                        if type(v) == "table" then
                            for mk, mv in pairs(v) do c.narrow[mk] = mv end
                        else
                            report(("policy '%s': match must be a table"):format(p.class))
                        end
                    elseif k ~= "class" then
                        effects[k], c.effects[k] = v, v
                    end
                end
                for _, m in ipairs(c.members) do fill(p.class, c, m, effects) end
            end
        end
    end

    -- Switches a named rule off (window or layer). A tagger takes its member rule with it; a
    -- policy, all its member rules, also those of members added later. A class or policy name
    -- whose layer hasn't loaded yet is switched off when it comes; settle() reports the rest.
    function self.disable(name)
        if type(name) ~= "string" then
            report("no rule named '" .. tostring(name) .. "' to turn off")
            return false
        end
        local kind = kinds[name]
        if not kind then
            if not deferrable(name) then
                report("no rule named '" .. name .. "' to turn off")
                return false
            end
            off[name], pending[name] = true, true
            return true
        end
        local function switch_off(n)
            if kinds[n] == "layer" then hl.layer_rule({ name = n, enabled = false })
            elseif kinds[n] == "window" then hl.window_rule({ name = n, enabled = false }) end
            off[n] = true
        end
        switch_off(name)
        local class, n = name:match(TAGGER)
        if class then switch_off(member_name(class, tonumber(n))) end
        class = name:match(POLICY)
        for _, m in ipairs(class and classes[class] and classes[class].members or {}) do switch_off(m.name) end
        return true
    end

    -- Reports the names disable() was given that no layer has created (typos, removed rules).
    function self.settle()
        for _, name in ipairs(sorted_keys(pending)) do report("no rule named '" .. name .. "' to turn off") end
        pending = {}
    end

    -- The names disable() takes (member rules go with their policy or tagger).
    function self.names()
        local out = {}
        for _, name in ipairs(sorted_keys(kinds)) do
            if not member_rules[name] then out[#out + 1] = name end
        end
        return out
    end

    function self.report_lines()
        local turned = {}
        for _, name in ipairs(sorted_keys(off)) do
            if not member_rules[name] and kinds[name] then turned[#turned + 1] = name end
        end
        return { ("rules: %d named, %d turned off%s"):format(#self.names(), #turned,
            #turned > 0 and (": " .. table.concat(turned, ", ")) or "") }
    end

    return self
end

return M
