global <const> *
global hyprnux
-- LuaLS definitions for the `hyprnux` global the Hyprnux base sets up (never loaded by Hyprland).
-- Hyprland's own `hl` API is described by /usr/share/hypr/stubs/hl.meta.lua.
---@meta

---@class Hyprnux.Step
---@field phase string          phase name from hyprland.lua ("defaults", "packages", ...)
---@field kind "pkg"|"dir"|"data"|"gen"|"cfg"|"plugin"|"state"
---@field id string             the module, directory or file (a plugin's path)
---@field status "ok"|"failed"|"absent"|"empty"|"warn"|"replaced"|"paused"|"kept"
---@field detail? string

---@class Hyprnux.Phase
---@field [1] string            phase name
---@field pkg? string|string[]  modules of this package, relative to hyprnux.base
---@field dir? string|string[]  directories: every *.lua in them, sorted
---@field data? string|string[] ~/.config/hypr/<p>.lua data files, applied by lib/consumers
---@field gen? string|string[]  ~/.config/hypr/<p>.lua generated code
---@field cfg? string|string[]  ~/.config/hypr/<p>.lua user code

---@class Hyprnux.API
---@field base string           the installed tree, e.g. /usr/share/hyprnux/hyprland
---@field config string         the user config dir, e.g. ~/.config/hypr
---@field steps Hyprnux.Step[]
---@field errors string[]       what the base reported, also in Hyprland's error list
---@field phases? Hyprnux.Phase[]
---@field lib Hyprnux.Lib
---@field input Hyprnux.Input  set by defaults/input.lua, with or without hyprnux/input.lua
---@field animations? { curves: table<string, table>, workspaces: table, windowsMove: table } set by defaults/animations.lua: every curve it defines (as hl.curve takes it) and the parameters of the workspaces and windowsMove leaves (as hl.animation takes them), the one table behind both Hyprland and the `hyprnux-motion` events (lib/modes writes the workspaces leaf again, vertical, under a general Scrolling mode)
---@field gestures Hyprnux.Gestures set by defaults/gestures.lua, with or without hyprnux/gestures.lua
local API = {}

--- Publishes the custom events `hyprnux-desks,<axis>` and `hyprnux-scroll,<desk>,<index>,<count>` with the state
--- of the moment, then `hyprnux-motion,<leaf>,<on>,<speed>,<spring|bezier>,<params>` for the `workspaces` and
--- `windowsMove` leaves (lib/desk_announce.lua): the shell asks for them once at its start. Never raises. Set by
--- defaults/announce.lua, which also calls it once every phase has loaded, and publishes the axis event again
--- with every change of the scroll one (the motion lines only on this call).
function API.announce() end

--- Adds `msg` to Hyprland's error list (banner, `hyprctl configerrors`) and keeps loading.
---@param where string
---@param msg any
function API.report(where, msg) end

--- Lists every problem of `errors` in Hyprland's error list again, once each: `hyprctl eval` and
--- `repl` empty that list. Code run by repl calls it first.
function API.relist_errors() end

--- Loads a Hyprland plugin (hl.plugin.load) after a check of the stack it was built with: the
--- `stack` file next to the plugin, written by its package, names the Hyprland commit and the
--- libraries. A plugin built for another Hyprland release line, or whose libraries are gone, is not
--- loaded: a notification says so, and a "paused" step shows in report_text. Another commit of the
--- same line loads (the plugin's own guard decides). Anything the check cannot read loads the plugin
--- as before. A plugin `name` that is already loaded stays loaded.
---@param spec { path: string, name?: string, witness?: string }
function API.load_plugin(spec) end

--- Reads ~/.config/hypr/<p>.lua as data (no environment, must return a table); cached per load.
--- Returns nil when the file is absent or broken (then the error is reported). With `fresh` (a call
--- while Hyprland runs) the file is read again, the cache replaced, and an error only returned.
---@param p string e.g. "hyprnux/settings"
---@param fresh? boolean
---@return table|nil value
---@return string|nil err
function API.data(p, fresh) end

--- Reads $XDG_STATE_HOME/<p>.lua (~/.local/state/<p>.lua) as data, the way `data` reads its own: the same
--- cache per load, the same meaning of `fresh`. What a Hyprnux program generates for the account and nobody edits.
---@param p string e.g. "hyprnux/theme/window-modes"
---@param fresh? boolean
---@return table|nil value
---@return string|nil err
function API.state_data(p, fresh) end

--- The path `state_data(p)` reads.
---@param p string
---@return string
function API.state_file(p) end

--- Records one step of report_text (what the loader does for each file of a phase).
---@param phase string
---@param kind string
---@param id string
---@param status string
---@param detail? string
function API.note(phase, kind, id, status, detail) end

--- A path as reports show it: relative to the base, or with ~ for the home directory.
---@param path string
---@return string
function API.short(path) end

--- Runs `fn` once every phase has loaded (functions in the order given); a failing one is reported.
---@param fn function
function API.after_load(fn) end

--- True the first time `id` is seen in this load, false afterwards.
---@param id string
---@return boolean
function API.once(id) end

---@param phases Hyprnux.Phase[]
function API.run(phases) end

--- The variables set with hl.env while run() loaded the phases, in first-set order.
---@return string[]
function API.env_names() end

--- The hl.monitor rules set while run() loaded the phases, in call order, as copies.
---@return table[]
function API.monitor_rules() end

--- Hyprland's matching of a rule's output: "desc:<prefix>" against the monitor's description,
--- anything else against its name. The monitor is Hyprland's own object (a userdata) or a table.
---@param selector string
---@param monitor HL.Monitor|{ name: string, description?: string }
---@return boolean
function API.monitor_matches(selector, monitor) end

--- One line per step, then the libs' own lines and the errors.
---@return string
function API.report_text() end

--- Settings' mouse and touchpad settings while Hyprland runs (lib/input). Both return their
--- problems as text, exactly "ok" when none (hyprctl repl turns an empty answer into "unknown
--- request"), and report them (report_text); neither spawns nor writes. A device udev has no data
--- for is only a note: its line is in the text they return, never in the reported errors.
---@class Hyprnux.Input
local Input = {}

--- Applies `t`, input.lua's shape with only the changed keys ({ version = 1, mouse = {...} }): sends
--- what differs from what the base already gave Hyprland, never a key custom.lua sets.
---@param t table
---@return string problems "ok" when there is no problem, else the problems, one per line
function Input.live(t) end

--- Classifies the pointing devices again: a full block for a device that never had one, else only
--- what changed (a touchpad's enabled, a curve following a new mouse's DPI). Sends nothing until
--- the session has input settings (input.lua with version 1, or a live() table with version 1).
--- Both functions list the base's problems again first (repl empties Hyprland's error list).
---@return string problems "ok" when there is no problem, else the problems, one per line
function Input.rescan() end

--- Touchpad gestures (lib/gestures): ~/.config/hypr/hyprnux/gestures.lua, else Hyprnux's defaults.
---@class Hyprnux.Gestures
---@field swipe_min number swipe units an on-release swipe travels at scale 1 (the tour's swipe too)
local Gestures = {}

--- Takes this base's gestures off (last sent first), reads gestures.lua again and sends its list and
--- changed options (never an option custom.lua sets). While the tour borrows the 4-finger swipe,
--- the options apply now and the list when it gives the fingers back. Lists the base's problems
--- again first (repl empties Hyprland's error list); spawns nothing, writes nothing.
---@return string problems "ok" when there is no problem, else the problems, one per line
function Gestures.apply() end

--- What this base sent and has not taken off, in sending order, as docs/gesture-vectors.json
--- writes a gesture.
---@return table[]
function Gestures.emitted() end

--- Takes off every gesture of the list on `spec`'s fingers whose direction it shares (any modifiers),
--- then sends `spec`. Once only until give_back().
---@param spec HL.GestureSpec|table a swipe without modifiers
function Gestures.take_over(spec) end

--- Takes the borrower's gesture off and sends back what take_over took, or the list an apply()
--- validated meanwhile.
function Gestures.give_back() end

--- The { start, update, finish } callbacks of an on-release gesture in `direction` (gestures.lua's
--- word, e.g. "horizontal") at scale 1: `fire(dx, dy, scale)` runs once, when the fingers lift, if
--- the gesture went swipe_min units (a pinch: |ln(scale)| 0.2) and was not cancelled; dx, dy are
--- the summed swipe deltas, scale the pinch's last one.
---@param direction string
---@param fire fun(dx: number, dy: number, scale: number)
---@return table callbacks
function Gestures.on_release(direction, fire) end

---@class Hyprnux.Lib
---@field env Hyprnux.Env
---@field apps Hyprnux.Apps
---@field rules Hyprnux.Rules
---@field binds Hyprnux.Binds
---@field modes? Hyprnux.Modes set by defaults/rules/modes.lua (lib/modes.lua)

---@class Hyprnux.Modes
---@field SCROLLING_FOCUS table<string, string> layout message of a focus move on a scrolling workspace, by direction l r u d
---@field SCROLLING_ACTIONS table<string, string> layout message that replaces a catalog action (by id) on a scrolling workspace
---@field SCROLLING_ONLY table<string, boolean> the actions of SCROLLING_ACTIONS with no effect elsewhere
---@field SCROLLING_KEYS table<string, table<string, string|table>> what a combo does on a scrolling workspace (action id, then combo identity): a layout message, or the focus dispatcher's arguments
---@field SCROLLING_ANIMATION string the workspace animation of a vertical axis ("slidevert")
---@field VERTICAL_KEYS table<string, table<string, table>> the CTRL + SUPER arrows, which follow the axis on every desk (action id, then combo identity): the focus dispatcher's arguments a vertical axis runs on a desk that does not scroll; a horizontal axis leaves them to the catalog
---@field vertical fun(): boolean whether the desks are vertical: a general Scrolling mode, or `desks_vertical = true` in hyprnux/settings.lua
---@field apply_animation fun() writes the global workspaces animation again, slidevert on a vertical axis
---@field active_mode fun(): string|nil the mode of the focused window's workspace, else of the active workspace
---@field SCROLLING_OPTIONS table<string, any> the scrolling:* options set while some workspace scrolls
---@field scrolls_somewhere fun(): boolean whether some workspace scrolls
---@field scroll_action fun(id: string, key: string, plain: any, event: any): function|nil the bind function of an action with a scrolling meaning
---@field apply_struts fun() the margins that show the neighbouring windows of a scrolling workspace (a workspace rule gaps_out on each of them, once every layer has loaded)
---@field sync_desk fun(ws: table, active?: table|false) lifts the margins of a scrolling desk while its active window is maximized or in fake fullscreen, and puts the peek back otherwise
---@field sync_window fun(win: table) sync_desk for a window whose state changed, when it is the active window of its desk
---@field sync_all fun() sync_desk for every desk with a peek (the reload, a window that moved desk)
---@field window_closed fun(win: table) the peek comes back on a desk whose active window closed
---@field scrolling_ids fun(): integer[] the ids (1 to 99) of the workspaces that lay out as scrolling
---@field config fun(): table, boolean the settings in force ({ mode, workspaces, apps, peek }: the validated hyprnux/window-modes.lua, with the theme level under it for `mode` and `peek`) and whether anything acts on them (that file is there, or the theme level makes the general mode something else than tiling)
---@field mode_for fun(id: integer): string "tiling", "scrolling" or "floating" for a workspace id
---@field mode_of_window fun(win: table): string|nil
---@field conform fun(win: table, opened?: boolean) brings a window to the mode of its workspace
---@field sweep fun() conforms every window (the live switch)
---@field focus_action fun(args: table, plain: any): function the plain arrow bind: snaps on a floating workspace, a layout message on a scrolling one

---@class Hyprnux.Env
local Env = {}
--- Sets `name` to `entries` followed by the entries it already has, each once (reload-safe).
---@param name string
---@param entries string[]
---@param sep? string default ":"
---@return string|nil value
function Env.prepend_path(name, entries, sep) end
--- Exports a variable this config does not set itself (one inherited from the login) to
--- systemd and D-Bus at session start; the ones set with hl.env are exported already.
---@param name string
function Env.export(name) end
--- The value `name` had when Hyprland started (the login's), whatever hl.env set since.
---@param name string
---@return string|nil
function Env.login(name) end
--- What the session start exports: the session variables, the ones set with hl.env during the
--- load, then the exported ones; each once, valid names only, only variables that are set.
---@return string[]
function Env.exported_names() end

---@alias Hyprnux.AppCandidate string|{command: string, requires?: string[]}

---@class Hyprnux.AppSource
---@field role string
---@field command? string
---@field source "settings"|"default"|"none"
---@field note? string

---@class Hyprnux.Apps
---@field ROLES string[]
local Apps = {}
--- True when the program(s) the command needs are on PATH (no subprocess).
---@param cmd Hyprnux.AppCandidate
---@return boolean
function Apps.on_path(cmd) end
---@param role string
---@param candidates Hyprnux.AppCandidate[]
function Apps.register(role, candidates) end
---@param role string
---@return string|nil command
---@return "settings"|"default"|"none" source
function Apps.resolve(role) end
--- What a bind runs for `role`: hl.dsp.exec_cmd(command), or a function showing a notice.
---@param role string
---@return HL.Dispatcher|function
function Apps.command(role) end
---@return Hyprnux.AppSource[]
function Apps.sources() end

---@class Hyprnux.Rules
local Rules = {}
---@param class string
---@return string tag
function Rules.tag(class) end
--- A named one-off window rule (a full hl.window_rule spec).
---@param spec HL.WindowRuleSpec|table
---@return boolean
function Rules.named(spec) end
--- A named layer rule (a full hl.layer_rule spec).
---@param spec HL.LayerRuleSpec|table
---@return boolean
function Rules.layer(spec) end
--- Adds the windows matching any of `matches` to `class`: a tagger and a member rule each,
--- filled with the class's policy (now, or when it is declared).
---@param class string
---@param matches table[]
function Rules.classify(class, matches) end
--- { [class] = effects } or { { class = ..., <effects> }, ... }.
---@param tbl table
function Rules.policies(tbl) end
--- Switches a named rule off; a class or policy name not created yet is switched off when it is.
---@param name string
---@return boolean
function Rules.disable(name) end
--- Reports the names disable() got that no layer created.
function Rules.settle() end
---@return string[]
function Rules.names() end

---@class Hyprnux.CatalogAction
---@field id string
---@field label? string
---@field description? string   "Category: label"
---@field defaults? string[]
---@field flags? string[]
---@field kind? string          e.g. "modifierTap": not bound by catalog()
---@field global? string
---@field dispatch? {fn: string, args?: any}
---@field app? string

---@class Hyprnux.CatalogFamilyMember
---@field n integer
---@field combo string

--- Binds that differ only by their key (workspace digits). Not bound by catalog(): its owner
--- binds each member with the description, `{n}` replaced by the member's n.
---@class Hyprnux.CatalogFamily
---@field id string
---@field label string
---@field description string    "Category: label" with one {n}
---@field editable boolean
---@field members Hyprnux.CatalogFamilyMember[]

---@class Hyprnux.Catalog
---@field source string
---@field actions Hyprnux.CatalogAction[]
---@field families? Hyprnux.CatalogFamily[]

---@class Hyprnux.BindOptions: HL.BindOptions
---@field description string

---@class Hyprnux.Binds
---@field CATEGORIES string[]
---@field FLAGS string[]
---@field LAYOUT_EVENT string the custom event a keyboard action that moves or sizes a window sends
local Binds = {}
---@param combo string
---@return string|nil text canonical combo, e.g. "SUPER + SHIFT + q"
---@return string id modifier bits and key, for comparing combos (or the error)
function Binds.normalize(combo) end
---@param d any
---@return boolean
function Binds.valid_description(d) end
--- Binds `combo` for `owner` ("source/id"), with hl.bind getting `combo` exactly as written
--- (hl.unbind matches that text). Reports and skips a bad bind; returns nothing.
---@param owner string
---@param combo string
---@param action HL.Dispatcher|function
---@param opts Hyprnux.BindOptions
function Binds.bind(owner, combo, action, opts) end
---@param name string
---@param reset_or_fn string|function
---@param fn? function
function Binds.submap(name, reset_or_fn, fn) end
---@param action Hyprnux.CatalogAction
---@return HL.Dispatcher|function|nil
---@return string|nil err
function Binds.dispatcher(action) end
---@param cat Hyprnux.Catalog
---@param overrides? table<string, table<string, string[]|false>>
---@return Hyprnux.CatalogAction[] skipped
function Binds.catalog(cat, overrides) end
--- The combos `owner` bound in the main submap, as written; empty when none.
---@param owner string
---@return string[]
function Binds.combos(owner) end
--- The owners that bound something in the main submap, in order; with `flag`, only those whose
--- own binds carry it (e.g. "locked").
---@param flag? string
---@return string[]
function Binds.owners(flag) end
--- Inside Binds.submap: binds `owner`'s main-submap combos again, same options plus `extra`,
--- running `action` (nil: the original action). An owner with no combo binds nothing.
---@param owner string
---@param action? HL.Dispatcher|function
---@param extra? Hyprnux.BindOptions
function Binds.mirror(owner, action, extra) end
--- Inside Binds.submap: like mirror, but only `owner`'s non-consuming binds (the launcher tap's
--- cancel keys), with their options, so the key still reaches the next bind.
---@param owner string
---@param action? HL.Dispatcher|function
---@param extra? Hyprnux.BindOptions
function Binds.mirror_non_consuming(owner, action, extra) end
--- What `owner`'s shortcut runs (for a gesture): its first own bind's action in the main submap,
--- else, for an action of a catalog given to catalog() with every key turned off, its dispatcher;
--- nil when the session has no such shortcut.
---@param owner string
---@return HL.Dispatcher|function|nil
function Binds.action(owner) end
---@return string[]
function Binds.conflicts() end
---@return string[]
function Binds.failures() end
---@return integer
function Binds.count() end

---@type Hyprnux.API
hyprnux = API
