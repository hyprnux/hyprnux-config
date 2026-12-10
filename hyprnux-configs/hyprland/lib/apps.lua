global <const> *
-- Default apps: the command each app role runs, resolved once per load (a role with none installed
-- looks again when its bind is pressed). The choice Settings saves (hyprnux/settings.lua `apps`)
-- wins when it is valid and installed; otherwise the first installed candidate is used.
-- Nothing runs a subprocess: a program is "installed" when a file of that name is on PATH.
-- `hyprctl repl 'return hyprnux.lib.apps.state_text()'` prints one `role<TAB>command<TAB>source`
-- line per role of M.ROLES, in that order: command is empty when none is installed, source is
-- "settings", "default" or "none".

local M = {}

-- The closed set of app roles, in order (Settings' tests read this line as it is written), and the
-- words the missing-app notice names each one with; a test keeps the two on the same roles.
M.ROLES = { "terminal", "fileManager", "browser", "codeEditor", "officeSoftware", "textEditor", "volumeMixer", "taskManager", "imageViewer", "mediaPlayer", "audioPlayer", "documentViewer", "archiveManager" }
M.LABELS = {
    terminal = "terminal", fileManager = "file manager", browser = "browser", codeEditor = "code editor",
    officeSoftware = "office suite", textEditor = "text editor", volumeMixer = "volume mixer", taskManager = "task manager",
    imageViewer = "image viewer", mediaPlayer = "video player", audioPlayer = "audio player",
    documentViewer = "document viewer", archiveManager = "archive manager",
}
local IS_ROLE = {}
for _, role in ipairs(M.ROLES) do IS_ROLE[role] = true end

-- Why a Settings choice for `role` is refused, or nil. The command goes through `sh -c`: one line,
-- printable, not blank.
function M.problem(role, cmd)
    if not IS_ROLE[role] then return "unknown app role" end
    if type(cmd) ~= "string" or cmd:match("^%s*$") then return "expected a command" end
    if cmd:find("%c") then return "a command is one line of printable characters" end
    return nil
end

-- Autostart (hyprnux.autostart): an app started with the session waits for the shell's name on
-- the session bus, which hyprnux-shell takes once it is up, at most AUTOSTART_WAIT seconds; an app
-- started before the shell misses its watchers (a Qt6 app's menu never reaches the bar). The app
-- starts whatever the wait gives: the name there, the time out, no session bus, no gdbus.
M.SHELL_READY = "org.hyprnux.Shell.Ready"
M.AUTOSTART_WAIT = 10

-- Why `argv` cannot be autostarted, or nil: a list of words without control characters, the
-- program (first word) one word that does not start with "-" (sh's exec would take it as an option:
-- exec -c runs the rest with an empty environment).
function M.argv_problem(argv)
    local ok = type(argv) == "table" and #argv > 0
    for _, word in ipairs(ok and argv or {}) do
        if type(word) ~= "string" or word:find("%c") then ok = false end
    end
    if not ok then return "expected a list of words, without control characters" end
    if argv[1] == "" or argv[1]:find("%s") then return "the program (first word) must be one word" end
    if argv[1]:sub(1, 1) == "-" then return "the program (first word) must not start with -" end
    return nil
end

-- The command Hyprland runs (through `sh -c`) for a checked argv: the wait, then `;` (never `&&`)
-- and the app, each word single-quoted, exec'd in the shell's place.
function M.autostart_command(argv)
    local words = {}
    for i, word in ipairs(argv) do words[i] = "'" .. word:gsub("'", "'\\''") .. "'" end
    return ("gdbus wait --session --timeout %d %s >/dev/null 2>&1; exec %s"):format(M.AUTOSTART_WAIT, M.SHELL_READY,
        table.concat(words, " "))
end

-- A file (not a directory) at `path`.
local function is_file(path)
    local f = io.open(path, "r")
    if not f then return false end
    local _, _, code = f:read(0)
    f:close()
    return code ~= 21   -- EISDIR
end

-- The program a command line runs: its first word, after any leading VAR=value assignments.
local function program(cmd)
    for word in cmd:gmatch("%S+") do
        if not word:match("^[%a_][%w_]*=") then return word end
    end
end

function M.new(api)
    local self = { ROLES = M.ROLES, problem = M.problem }
    local candidates, resolved, order = {}, {}, {}
    local path

    -- `cmd` is a command line, or a candidate { command = "...", requires = { "prog", ... } }.
    function self.on_path(cmd)
        if type(cmd) == "table" then
            for _, prog in ipairs(cmd.requires or { program(cmd.command or "") }) do
                if not self.on_path(prog) then return false end
            end
            return cmd.command ~= nil
        end
        local prog = type(cmd) == "string" and program(cmd)
        if not prog then return false end
        if prog:find("/", 1, true) then return is_file(prog) end
        path = path or os.getenv("PATH") or ""
        for dir in path:gmatch("[^:]+") do
            if is_file(dir .. "/" .. prog) then return true end
        end
        return false
    end

    -- Starts `argv` once when Hyprland starts (hyprland.start: never on a reload), after the wait of
    -- M.autostart_command. Call it while the config loads (session.lua, custom.lua): a call made
    -- later waits for a start that has passed. A bad argv is reported and starts nothing; whether
    -- the program is installed is the shell's business, as with hl.exec_cmd.
    function self.autostart(argv)
        local problem = M.argv_problem(argv)
        if problem then
            api.report("hyprnux.autostart", problem .. "; nothing started")
            return false
        end
        local cmd = M.autostart_command(argv)
        hl.on("hyprland.start", function() hl.exec_cmd(cmd) end)
        return true
    end

    -- Candidates for `role`, in order of preference: command lines or candidate tables.
    function self.register(role, list)
        if not candidates[role] then order[#order + 1] = role end
        candidates[role], resolved[role] = list, nil
    end

    -- Returns the command for `role` and where it came from: "settings", "default" or "none".
    function self.resolve(role)
        local r = resolved[role]
        if not r then
            r = { source = "none" }
            local chosen = (api.data("hyprnux/settings") or {}).apps
            chosen = type(chosen) == "table" and chosen[role] or nil
            if type(chosen) == "string" then
                local problem = M.problem(role, chosen)
                if problem then r.note = "Settings choice ignored: " .. problem
                elseif self.on_path(chosen) then r = { command = chosen, source = "settings" }
                else r.note = "Settings choice '" .. chosen .. "' is not installed" end
            end
            if not r.command then
                for _, c in ipairs(candidates[role] or {}) do
                    if self.on_path(c) then
                        r.command, r.source = type(c) == "table" and c.command or c, "default"
                        break
                    end
                end
            end
            resolved[role] = r
        end
        return r.command, r.source
    end

    -- What a bind runs for `role`: the resolved command; with none installed, a function that looks
    -- again when pressed (an app installed since the load runs) and otherwise says none is installed.
    function self.command(role)
        local cmd = self.resolve(role)
        if cmd then return hl.dsp.exec_cmd(cmd) end
        local text = ("No %s installed. Choose one in Settings › Applications › Default apps."):format(M.LABELS[role] or role)
        return function()
            resolved[role] = nil
            local now = self.resolve(role)
            if now then
                hl.exec_cmd(now)
            else
                hl.notification.create({ text = text, timeout = 5000 })
            end
        end
    end

    function self.sources()
        local out = {}
        for _, role in ipairs(order) do
            local cmd, source = self.resolve(role)
            out[#out + 1] = { role = role, command = cmd, source = source, note = resolved[role].note }
        end
        return out
    end

    -- Every role of M.ROLES, registered or not: the probe Settings reads (see the file header).
    function self.state_text()
        local lines = {}
        for _, role in ipairs(M.ROLES) do
            local cmd, source = self.resolve(role)
            lines[#lines + 1] = ("%s\t%s\t%s"):format(role, (cmd or ""):gsub("%c", " "), source)
        end
        return table.concat(lines, "\n")
    end

    function self.report_lines()
        local parts = {}
        for _, s in ipairs(self.sources()) do
            parts[#parts + 1] = ("%s=%s (%s)%s"):format(s.role, s.command or "-", s.source, s.note and (" [" .. s.note .. "]") or "")
        end
        return { "apps: " .. (#parts > 0 and table.concat(parts, ", ") or "none registered") }
    end

    return self
end

return M
