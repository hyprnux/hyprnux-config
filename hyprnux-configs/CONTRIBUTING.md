# Contributing to hyprnux-configs

The folder holds the files of three packages, each with its own PKGBUILD and version: `hyprnux-hyprland`
(everything below but the two next items, built by the recipe of that name),
`hyprnux-hyprland-settings` (the Settings utility, `settings-provider/`, and the Settings pages,
`settings.d/`, built by the recipe of that name: glibc and gcc-libs only, no hook, no
unit; Settings and `hyprnux-hyprland` depend on it) and `hyprnux-configs` (the fish and foot setup,
in `airootfs/`, built by this folder's). The shell's package installs the appearance defaults.

Hyprnux's base Hyprland config (Lua, Hyprland 0.56, Lua 5.5), installed by `hyprnux-hyprland` to
`/usr/share/hyprnux/hyprland/` and loaded with one line:
`require("/usr/share/hyprnux/hyprland/hyprland")`. The Hyprland behaviours it relies on are cited
in the code and the tests as F1–F16.
Before changing the loader, the load order, rules or binds, run the tests in `tests/`, which hold
those facts.

## Layout

| Path | What |
|---|---|
| `hyprland/hyprland.lua` | the entry: the phase table, which IS the load order (defaults → `hyprland.d` drop-ins → `/etc` drop-ins → Settings files → policies → `~/.config/hypr/custom.lua`). `hyprnux/desktop.lua` and `glass.lua` are not in it yet: the shell still loads them itself and hands desktop.lua to `lib/consumers`' desktop consumer. `defaults/session.lua` already reads desktop.lua's `cursor` (see Session) |
| `hyprland/lib/` | `core` (loader, error report, `data()`, `report_text()`), `env`, `apps` (`state_text()`: one `role<TAB>command<TAB>source` line per role, what Settings reads), `binds`, `rules`, `consumers` (Settings' data files → `hl.*`), `input` (the input.lua consumer plus the live and rescan functions), `pointing` (device classification from /proc, /sys and udev), `gestures` (touchpad gestures: gestures.lua or the defaults, `hyprnux.gestures.apply()`, see Gestures), `validate` (the checks and problem helpers `input` and `gestures` share), `custom` (what custom.lua sets, read from its text: `input` and `gestures` leave it those settings) |
| `hyprland/defaults/` | Hyprnux's defaults, one `hl.config` domain per file; `prefs.lua` (app candidates) → `apps.lua`; `rules/` (classes, policies, one-offs, layers); `binds/` (`catalog.lua`, the catalog's families, and the Lua-only binds of `zoom`/`snap`/`hidden`/`submaps`/`lid`: `snap` is `SUPER + ALT + arrows`, a window to a zone, geometry in `lib/zones.lua`, tested by `test_zones`/`test_snap`; the Hyprland-object readers it shares with the preview are `lib/monitor_area.lua`, and the function that places a window in a zone (a move, a resize and a move, because an exact resize of a floating window keeps its centre and rounds the box edges away from zero; the layout event; the memory of the geometry before the first snap) is `lib/snap_window.lua`, which the drag's release uses too; `snap_preview.lua` (while a floating window is dragged, the `hyprsnapedge` plugin (a project of its own) names the zone under the pointer, this turns the name into zones.lua's rectangle, read from the monitor at that event, and hands it to the plugin for the shell to draw; on the plugin's `hyprsnapedge.drop` (one loop turn after the drag ended, `none` places nothing) the same module places the floating window in that rectangle on the event's monitor, with plain dispatches; connected in `hyprnux.after_load`, only when `hl.plugin.hyprsnapedge` is there; tested by `test_snap_preview`, which also keeps the zone names equal to the plugin's `src/zone_band.hpp`; the drop-in that loads the plugin is the recipe's, `32-hyprsnapedge.lua`, like hyprglass's); with the lid closed the panel follows the other screens; `hidden.lua` is `SUPER + SHIFT + H`, the rescue that moves every window of the shell's reserved special workspace to the focused screen's active workspace, pure Lua so it works with the shell dead, its name from `lib/consumers` `HIDDEN_WORKSPACE`; `SUPER + H` is kept for voice dictation and never bound; the rescue's layout conflict with the shell's `SUPER + SHIFT + code:61` in two Lithuanian variants is listed in `tests/unit/layout_exceptions.lua`). `binds/tour.lua` runs in the policies phase, after every layer's binds but custom.lua's: the `hyprnux-tour` submap, entered only by the shell, mirrors the user's effective combos for the taught actions (`binds.combos`/`binds.mirror`, recorded from the main submap): KEPT with their own action (focus, window drag, the power menu as the panic key), REPLACED by a `quickshell:tour*` global so no real window or desktop is touched (the launcher on the tap and on `SUPER + Space`, close/float/pin/maximize/fullscreen the window, the clipboard history, go to/send to workspaces 1-2), plus the tap's non-consuming cancel keys (`binds.mirror_non_consuming`, `quickshell:tourLauncherInterrupt`); keeps every `locked` bind (lid, volume, brightness, media, sleep) and the shell's lock shortcut as they are, Escape always leaves it as two plain dispatcher binds, in order: a non-consuming `global(quickshell:tourExit)` (`tourExitNotify`), then `submap("reset")` (`tourExit`), never one Lua function doing both (Hyprland re-runs a function bind that dispatched a global when the key is released, which would leave the tour twice), and while it is active the 4-finger horizontal swipe sends the shell a global instead of changing workspace (it borrows those fingers from `hyprnux.gestures`, see Gestures). Known limits (tour.lua's header): raw `hl.bind`/`hl.unbind` shortcuts (Settings' added lines, custom.lua) are not seen by the recorder; a reload during the tour borrows the swipe again at load (the shell resets the submap at its start); a 4-finger gesture a package or custom.lua added is not borrowed (see Gestures for what that costs) |
| `hyprland/defaults/binds/catalog.lua` | GENERATED from `shortcuts.d/hyprnux-configs.json` by `tools/gen-catalog.lua` — edit the JSON |
| `hyprland/scripts/brightness.sh` | the brightness keys: brightnessctl on the backlight under a built-in panel's connector (eDP/LVDS/DSI), not the first one listed |
| `hyprland/lib/desk_announce.lua`, `hyprland/defaults/announce.lua` | the custom events the shell's wallpaper parallax reads: the axis of the desks and the active window's column (see Events for the shell) |
| `hyprland/lib/modes.lua`, `hyprland/defaults/rules/modes.lua` | the desktop modes (see Window modes): `modes.lua` validates `hyprnux/window-modes.lua`, reads the theme level under it (`M.settings`), makes the layout options and rules, conforms windows; `rules/modes.lua` runs it first of the default rules |
| `settings-provider/src/window_modes.rs`, `settings-provider/packaging/window-modes-provider`, `settings.d/hyprnux-configs/desktop/window-modes.json` | the Window modes page: its external provider (format `hyprnux-window-modes`, command `window-modes-provider`), the sh wrapper whose sha256 the page holds, the page; the `window-modes reload` command (same file) run by `systemd/hyprnux-window-modes.{path,service}` after each save, and the four commands of the theme level (`theme-set`, `effective`, `person-clear`, `person-restore`) |
| `hyprland/types/hyprnux.meta.lua`, `hyprland/.luarc.json` | LuaLS stub of the `hyprnux` API |
| `systemd/` | systemd user units → `/usr/lib/systemd/user/`: `hyprnux-session.target` and what it starts (see Session) |
| `libalpm/` | the reload guard (see Reload guard): `hooks/*.hook` → `/usr/share/libalpm/hooks/`, their script `hyprnux-hyprland-reload-guard` → `/usr/lib/hyprnux/` |
| `shortcuts.d/hyprnux-configs.json` | the binds catalog (what Settings › Shortcuts reads) → `/usr/share/hyprnux/shortcuts.d/` |
| `settings.d/hyprnux-configs/locales/` | the catalog's labels (`configs.shortcuts.<id>`), one file per language → `/usr/share/hyprnux/settings.d/hyprnux-configs/locales/` |
| `tests/` | see Tests |

## Hard rules

1. **The user's config is read-only.** The tests and the checks you run on your own machine never write
   under `~/.config`, never run `hyprctl reload/keyword/dispatch/eval/notify`, and never start, stop or
   signal Hyprland, the shell or a service. Read-only `hyprctl` queries are fine.
2. **`Hyprland --verify-config` only on fixture homes under the scratch dir.** Never copy
   `~/.config/hypr` anywhere that is kept: it can hold secrets (`custom/variables.lua`). Committed
   fixtures and goldens are synthetic; anything computed from a real config stays in scratch.
3. **Every shipped `.lua` starts with `global <const> *`.** The only globals are `hl` (read),
   `hyprnux` (declared by the entry) and `hyprnux_keybinds` (Settings' probe).
4. **Only `require`, never `dofile`.** No subprocess, `hl.timer` or `sleep` at load; loading
   writes no file.
5. **Never keep a bind handle** (`lib.binds.bind` returns nothing): using one after an unbind
   crashes Hyprland. Never bind `hl.clear_crashed_lockscreen`.
6. **One owner per option key** among `defaults/`; the desktop sync's three font keys are never
   set by the base. `decoration.rounding` is different: its own base default lives in
   `defaults/decoration.lua`, and the desktop sync's `hyprnux/desktop.lua` overrides it from
   layer 4 (the same layer-override model as `display.lua` over `defaults/monitors.lua`), not a
   second owner. The `springPop` curve works the same way: `defaults/animations.lua` defines it at
   the "subtle" level and desktop.lua's `motion.bounce` (none, subtle or strong: the shell's Bounce
   setting) redefines it from `lib/consumers` BOUNCE; likewise `animations.enabled`, which
   desktop.lua's `motion.reduce = true` (Reduce motion) turns off. Every Hyprnux rule is named `hyprnux:…`.
7. **Descriptions are identifiers** ("Category: label", categories in `lib/binds.lua`): Settings
   and the cheatsheet match binds by them, so renaming one is a migration. The goldens freeze them.
8. **No references to the config this package replaced** (its name or its paths), no ticket ids,
   short file headers (what the file is, what overrides it). The reason for a choice goes in a comment next to it.
9. **Data files (`hyprnux/settings.lua`, `colors.lua`, `desktop.lua`, `locale.lua`, `special-workspaces.lua`, `input.lua`, `gestures.lua`, `window-modes.lua`, and the theme level `$XDG_STATE_HOME/hyprnux/theme/window-modes.lua`, read through `api.state_data`) are literals only.** They
   load with an empty environment, which bounds what they can reach, not how long they run
   (Hyprland removes `debug.sethook`): a writer that lets a value end a string literal could
   emit a loop and spend the whole config watchdog. Their writers emit only escaped literals.
   `settings.lua`'s `apps` commands and `special-workspaces.lua`'s `launch` run through `sh -c`, and
   only the user writes them (Settings, or their own file), so they cross no privilege boundary.
   `launch` is an argv the consumer quotes word by word (`sh_quote`), or a list of up to 8 argvs (the
   first runs from the workspace rule, the others through `hyprctl dispatch`); a class in `always` is
   literal, escaped for RE2 by the consumer (`re2_literal`): writers never quote or escape. Its
   rules are cases in `docs/special-workspaces-vectors.json` (file → the problems reported), which
   the unit tests, Settings' writer and the Settings utility's copy of it
   (settings-provider/src/special_workspaces/) all read: a rule changes there first. What only the
   writers do is in `docs/special-workspaces-launch-vectors.json`, how the shell reads the store in
   `docs/special-workspaces-json-vectors.json`, both replayed by Settings and the utility.
   `settings.lua`'s `workspace_pins` has the same in `docs/settings-vectors.json`, replayed by
   the utility's pin checks (settings-provider/src/workspaces/rules.rs), and its roles' commands in
   `docs/app-command-vectors.json`, replayed by the utility's writer and Settings' page rule; a pin is a workspace rule the
   user's own `custom.lua` overrides, since it runs later. `input.lua`'s cases are in
   `docs/input-vectors.json`, `gestures.lua`'s in `docs/gesture-vectors.json`, both read by the unit tests and replayed by
   the Settings utility's tests (settings-provider/src/pointing/tests.rs, src/gestures/vectors.rs) and by Settings' own
   (src/hyprland_input/curve_tests.rs, gesture_vectors.rs), so a change to their cases or the formula runs `cargo test` in
   settings-provider and in the `hyprnux-settings` package too. A gesture's `command` runs through `sh -c` (`hl.dsp.exec_cmd`) exactly as written: data, never code,
   and only the user writes it. These files are edited by hand: no generator, the JSON is the source. A change that lets anything else fill
   them (IPC, D-Bus, downloaded content, a file in /etc, a `.desktop` file owned by neither root
   nor the user) needs a security review before it is merged. `hyprnux.input.live()` and `rescan()`
   take values over `hyprctl repl`, an IPC path: a change that lets anything other than the Settings
   utility's formatter (settings-provider/src/pointing/lua.rs) fill them needs a security review before it is merged.
10. **Binds keep the text they are written with** (`hl.unbind` matches that text, modifier order
    included): keep a default's combo text as it is, or every `hl.unbind` written against it misses.
11. **A key that is not a letter binds by key code** (`code:NN`, xkb keycode). Hyprland matches a
    named key against what it types without Shift in the first layout of `input:kb_layout`, so in
    AZERTY `SUPER + 1` or `SUPER + slash` never fire. Digits and punctuation of the main block are
    codes 10–21, 34, 35, 47–49, 51, 59–61 and 94 (the same set as `CODES` in `tools/gen-keymaps.py`
    and `LAYOUT_DEPENDENT_CODES` in `src/lib.rs` of the `hyprnux-keylabels` package, which Settings and the
    shell display them with); letters and named keys (Return, F1, arrows, XF86…) keep their names. A test fails on any default, the shell's drop-in included, whose key is not a
    letter, a `code:NN` or a named key outside the main block, or whose code types a letter bound with
    the same modifiers in a layout of `tests/unit/keymaps.lua` (every layout and variant of
    xkeyboard-config; regenerate it with `python3 tools/gen-keymaps.py` after an xkeyboard-config
    update). The conflicts the defaults accept are listed, line for line and with their reason, in
    `tests/unit/layout_exceptions.lua`: a new one fails until it is fixed or listed there, and a line
    that matches no conflict fails too.

## Window modes

The desktop is Tiled (today's layout), Scrolling (Hyprland's native `general:layout = "scrolling"`) or
Floating (window rules: Hyprland has no floating layout), in general and per workspace (a workspace
not listed follows the general choice). The data file is `~/.config/hypr/hyprnux/window-modes.lua`,
written by the Window modes page's provider (`settings-provider/src/window_modes.rs`, the rules of the
file are in its header and in `lib/modes.lua`'s `parse`, which the Rust test pins to the same limits):
`mode`, `scrolling_peek` (0 to 120 px, see the peek below), `workspaces` (id 1 to 99 as text → mode),
`floating_apps` (window classes that always float).
Without the file nothing changes: no rule, no event, the plain focus binds, goldens as before.

A theme level sits one level under that file for two of its keys, `mode` and `scrolling_peek`:
`$XDG_STATE_HOME/hyprnux/theme/window-modes.lua` (`~/.local/state/...` when the variable is unset or
empty), a marker line then `return { mode = "scrolling", scrolling_peek = 32 }`, each key optional, written
by `window-modes theme-set` for the active desktop theme. Per key the order is the user's file, then the theme level,
then the base's own value (`"tiling"`, `M.PEEK_DEFAULT`); a key the user's file carries masks the theme
even with a bad value. `modes.settings(api)` is the one function every reader asks (the instance, the
`vertical` axis, the copy of the general mode). A bad theme value is one report under the theme file's
short name and the key is ignored; a key this base does not know is only counted in the step's detail;
a file that is not a table or does not load gives nothing and one problem. `workspaces` and `floating_apps`
stay the user's file's alone. A user's file that does not load counts as no file there (the theme level
applies in full, the error is reported). With no user's file the theme level acts only when it makes the
general mode something else than tiling: one that says what the base says registers no handler and makes
no rule (its peek counts on a scrolling workspace only). `window-modes effective` reports the value, its
origin and each level; `person-clear` and `person-restore` take the user's two keys out and put them back
(only the ones still missing). None of the three fails on what a level holds: the utility reads both
levels field by field with the scanner of the pointing code (`return`, one table, nothing else; a key of the
user's file counts as `parse` normalizes it, a fraction or a sign included, and still masks the theme; a key
whose value it cannot read, a call or a name, is there too and `effective` says `unread`; a text that is
not that counts as no file; a theme key that is unknown is ignored whatever its value, and one written
twice is the last one; only a file Settings wrote (its first line) that the strict reader reads whole is
ever rewritten, a hand-written one is not, and `person-clear` says `kept` for it;
`docs/settings-utility.md` has the rest); the
copy of the general mode (`reload`, `sync-store`) follows the mode in force, so a theme level that
scrolls or floats is enough to act. The path unit watches both files.

- Rules: `defaults/rules/modes.lua` runs first of the default rules, so a class policy (file dialogs),
  the `tiled` class and the user's rules beat a mode (rules apply in order, last wins). Names
  `hyprnux:mode:floating`, `hyprnux:mode:ws:<n>`, `hyprnux:mode:app:<n>`.
- Per-workspace Scrolling is a native `workspace_rule { layout = "scrolling" }`.
- The plain arrows (`focusLeft`...) snap the focused window on a Floating workspace (the handler of
  SUPER + ALT + arrows, `lib/modes.lua` `focus_action`) and focus as before elsewhere: the mode that
  counts is the focused window's workspace at the press. The bind is a function only while some
  workspace floats or scrolls.
- Scrolling defaults (niri-like; the layout messages come from a summary of Hyprland 0.57.2's
  `ScrollingAlgorithm.cpp`, proved by the shell's bench scenarios `snap/layout-messages` and `desks`, not before):
  `apply_config` sets `scrolling:column_width = 0.5` and `explicit_column_widths = "0.333, 0.5, 0.667, 1.0"`
  while some workspace scrolls. On a scrolling workspace (the mode of the focused window's workspace at the
  press; elsewhere each bind is what the catalog says) SUPER + arrows send `focus l|r|u|d`
  (`SCROLLING_FOCUS`), SUPER + wheel sends `focus l` (down) or `focus r` (up) instead of changing workspace
  (`SCROLLING_KEYS`; CTRL + SUPER + wheel and SUPER + PAGE keys change workspace on every desktop), SUPER + R
  (`windowColumnWidth`, no effect elsewhere) `colresize +conf`, SUPER + ALT + minus/equal `colresize -0.1/+0.1`
  (dwindle: `splitratio`), SUPER + SHIFT + left/right `swapcol l|r` (`window.move` elsewhere; up and down never
  change). The mode is the focused window's workspace at the press, else the active workspace
  (`modes.active_mode`: an empty scrolling desk keeps its keys).
  AXIS OF THE DESKS (`modes.vertical(api)`, a static function so `defaults/gestures.lua`, which runs before the
  instance exists, can ask it): vertical when the general mode is Scrolling OR the setting "desks vertical" is on
  (`desks_vertical = true` in `~/.config/hypr/hyprnux/settings.lua`: only the boolean `true` counts, no report
  for another value; `modes.desks_setting` is the setting alone), else horizontal. It needs no window-modes file.
  ONE rule for the animation, the CTRL + SUPER arrows and the default gestures (see "Gestures"), on EVERY desk: the
  axis is global and never follows a desk's own mode. On a vertical axis (desks go vertical like niri) CTRL + SUPER +
  up/down change workspace by one (`r-1`/`r+1`) and CTRL + SUPER + left/right focus the window on that side: the
  column (`focus l|r`, a layout message) on a desk that scrolls, the plain focus dispatcher (`VERTICAL_KEYS`) on a desk
  that does not, whether the general mode is Scrolling or not (a desk the per-desk mode takes out of Scrolling
  included). On a horizontal axis these four combos are the catalog's own everywhere (left/right the workspace,
  up/down the jump of 5), a desk set to Scrolling by "Par bureau" included. The general Scrolling mode with its
  scrolling desks therefore runs exactly what it ran before the axis existed. The other
  combos are not on the axis: SUPER + wheel moves the columns of a scrolling desk (`SCROLLING_KEYS`), CTRL + SUPER +
  wheel and the PAGE keys change workspace on every desk.
  On a vertical axis `apply_animation` (`apply_config`, also without a data file) writes the global `workspaces`
  animation again with style `slidevert` (`SCROLLING_ANIMATION`), after
  `defaults/animations.lua`, which publishes the leaf's other parameters as `hyprnux.animations.workspaces`;
  a horizontal axis keeps `slide`, so a single workspace set to Scrolling by "Par bureau" keeps the
  global animation too. Not a workspace rule: its `animation` field is read once, when the workspace is
  created (`CHLWorkspace::init`), so it cannot follow a mode change. The touchpad workspace swipe cannot follow the mode: `hl.gesture` takes a native action or a
  function that runs once on release, with no layout condition (stub `HL.GestureSpec`), so it stays global.
  The tables are `SCROLLING_ACTIONS` (by catalog action id) and `SCROLLING_KEYS` (by id, then combo identity:
  SUPER = 64, CTRL = 4); `lib/binds.lua` asks `modes.scroll_action` for each bind, so a user who remaps an
  action's keys in Settings keeps the behaviour (the SCROLLING_KEYS ones are by combo: another combo of the
  action keeps its workspace meaning).
- The peek: `scrolling_peek` (whole number of px, 0 to 120, default 44 when absent; out of range is
  bounded and reported, a value that is no number gives 44, never an error) shows the edge of the neighboring
  windows on each side of a scrolling workspace. The layout lays columns outside its work area (the neighbour
  peeks into the bar and the gaps_out margin, no Hyprland option sets it), so the lever is the margin:
  `modes.apply_struts` puts `hl.workspace_rule({ workspace = "<id>", gaps_out = { top, right, bottom, left } })` on
  each scrolling workspace id (1 to 99: every one but those set to another mode under a general Scrolling mode,
  only those set to Scrolling otherwise). `M.struts`: left and right = the peek + what a column keeps between its
  box and its window (`monitor_area.column_gaps`: `gaps_in` of the side + `border_size`, 5 at the defaults),
  top and bottom = the user's own `gaps_out`. They are read in an `after_load` function,
  so a gaps_out or gaps_in of `custom.lua` counts; the global `general:gaps_out` is never changed (the floating snap
  zones read it). A peek of 0 adds no rule (Hyprland's own layout, as before), a workspace of another mode never
  gets one. The Rust provider keeps the number (`M.PEEK_MAX` and `M.PEEK_DEFAULT` are pinned by its tests). The
  visible width is measured by the shell's bench scenario `snap/peek-struts`
  (left and right px for 0, 56 and 120, a tiled workspace unchanged). Only the default gaps (4 and 5) and border
  (1) are measured: the split of the 5 into `gaps_in` and `border_size` is the reading that matches the run, not a
  measure of other values.
  The peek shows only when the columns of the desk overflow its work area, because only then is a neighboring
  column out of the screen: the mapped, non floating windows (`hl.get_windows`, a window that is closing left out)
  are grouped by their x into columns (stacked windows count once), and the widths they ask, edges included, are
  compared with the work area (the monitor less its reserved area and the margins in force on that desk). The ratio
  does not depend on those margins, so it does not flap, and the desk overflows above `M.PEEK_OVERFLOW` (1.02). One
  window or none, two columns of half and three of a third fit: the margins are the plain ones. When the desk
  overflows, the peek is set per side (`M.side_struts`: the peek on the side that has it, the user's `gaps_out` on the
  other): on the left when a column starts before the left edge of the usable area of the screen (the monitor less
  its reserved area, which the margins do not move), on the right when one ends after its right edge, so that the edge
  of the strip has none. The columns are fractions of the work area, so they widen a little (the margin given back)
  when the view reaches an edge of the strip and narrow again on leaving it. A margin moves the windows and fires the
  events again: while the order of a desk (the active window, the columns by x, their fractions to a twentieth) is the
  same, its state is written twice at most. The decision is made again on `window.open`, `window.active`,
  `window.close`, `window.move_to_workspace` and right after every layout message the shortcuts send (`scroll_action`
  and `focus_action`: the focus of a column, `swapcol`, `colresize`), because the sides follow the scroll position; a
  box or a monitor that does not read changes nothing, and a resize by the mouse has no event of its own. A focus
  event (a click: `window.active`, `window.open`, and `window.update_rules`, which the rule of a prediction fires
  before the scroll) comes before Hyprland scrolls the strip, so it predicts instead of measuring (`forecast`): when
  `scrolling:focus_fit_method` is 1 and the active column is cut with less than `scrolling:follow_min_visible` of it in
  the work area, the sides are those the strip will have with that column against the edge it was cut at; an option
  that does not read has Hyprland's default (1 and 0.4: `M.FOCUS_FIT_DEFAULT`, `M.FOLLOW_MIN_VISIBLE_DEFAULT`). The touchpad
  scrolls the strip natively, with no event: only the next focus corrects that.
  The peek gives way to a window that fills its desk: while the ACTIVE window of a scrolling desk with a peek is
  maximized (`fullscreen` = 1) or in fake fullscreen (`fullscreen` = 0 and `fullscreen_client` = 2: the bind
  SUPER + ALT + F, `fullscreen_state` client 3, internal 0), the desk's margins are the plain ones (`M.plain_struts`:
  the user's `gaps_out`, a workspace rule again, written at runtime because a rule field cannot be unset), and the
  peek's come back when the window leaves the state, when another window of the desk becomes the active one
  (`window.active`) or when the active window closes. Real fullscreen (`fullscreen` = 2) covers the monitor
  anyway and does not count; a floating window changes nothing. The handlers (`sync_desk`, `sync_window`, `sync_all`,
  `window_closed`) exist only with a peek above 0 and only touch the desks that carry it. Hyprland has no event for
  the client's state alone: `window.update_rules` is the one that carries it, and it fires for every window at every
  refresh, so `sync_window` leaves at once unless the window is the desk's `last_window`, and a rule is written only
  when the state changes (a rule asks for a refresh, which fires the event again). In fake fullscreen the layout does
  not touch the column (`fullscreen_handler` ignores a client-only state): the window fills the work area only in a
  column of the full width. The bench scenario `snap/peek-fullscreen` measures the box of the window in both states
  against the box it has with a peek of 0.
- Live switch: Hyprland does not watch a data file (F4) and the provider only sees bytes before Settings
  writes them, so there is no Apply button: `systemd/hyprnux-window-modes.path` (inotify, no timer,
  linked in `hyprnux-session.target.wants/`) starts `hyprnux-window-modes.service`, which runs
  `hyprnux-hyprland-settings window-modes reload`: one `Compositor::reload`, the call every `sync`
  command makes (no second reload path; nothing outside a session or without the base). The same run first copies
  the general mode into the `hyprland` store as `windowModeGeneral` (`window_modes::copy_general_mode`: `update_file`,
  the other keys kept; only the utility can, the provider just transforms bytes): the Window modes page's « Desktop
  direction » choice follows it, and the gestures' default list follows the axis (`desktopsVertical` or `scrolling`). The reload recreates the Lua state, so the state lives on the windows as
  permanent tags: `hyprnux-wm-<mode>` (the mode last applied; none means tiling) and
  `hyprnux-wm-floated` (floating because of a mode). A window is conformed when its recorded mode
  differs from the wanted one (`window.open`, `window.move_to_workspace`, `config.reloaded`, and
  `window.active` as the way out if the new state misses the reload event). Leaving Floating tiles only
  the tagged windows. No timer.
- Not proved without a real Hyprland (listed in the header of `lib/modes.lua`): whether a workspace
  lays out again when its layout rule changes, the `workspace` match at map time, `config.reloaded`
  reaching the new state, permanent tags from `window.tag` surviving a reload, `center` on the rule.

## Gestures

`defaults/gestures.lua` (layer 1) sends the touchpad gestures of `~/.config/hypr/hyprnux/gestures.lua`, the file the
Gestures settings write, else Hyprnux's list, plus the swipe options. The list depends on the axis of the desks (see
"Window modes": a general Scrolling mode, or `desks_vertical = true` in `hyprnux/settings.lua`); a list the user saved
replaces it whole, and the axis is then never read:

- horizontal (`lib/gestures` DEFAULTS): 3 fingers horizontal switch workspace, 3 fingers vertical nothing, 4 fingers any
  way move the window, a 3-finger pinch toggles fullscreen.
- vertical (`DEFAULTS_VERTICAL`): 3 fingers vertical switch workspace, 3 fingers horizontal `scroll_move` (the native
  column scroll, no effect outside a scrolling workspace), 4 fingers any way move the window, 3-finger pinch fullscreen.
- The axis is read once per load through `api.data` (`lib/modes` `M.vertical`), so a `repl` apply() answers as the load
  did; the setting reloads Hyprland. `docs/gesture-vectors.json` writes both: `defaults` is the horizontal list (with the
  options), `defaults_vertical` the vertical one, and `vectors_vertical` the file cases played on vertical desks; the
  Settings utility's copy of the model (`settings-provider/src/gesture_model.rs`, `defaults(vertical)`) and Settings' own
  replay them, the axis being the `hyprland` store's `desktopsVertical` or `windowModeGeneral` (`input_session::vertical_axis_of`).

- The rules (version, entries, bounds, translation to Hyprland's directions, the sort, duplicates, thresholds, problem
  texts and order) are the cases of `docs/gesture-vectors.json`: a rule changes there first, and the unit tests replay it.
  Its top-level `defaults` is Hyprnux's setup without a file (the gestures in sending order, the options sent at load),
  for readers outside this package: they read it, never the text of `defaults/gestures.lua` or `lib/gestures.lua`. The
  unit tests check it against `lib/gestures` DEFAULTS and a real load.
- The list goes out sorted, one direction before an axis before any direction (one pinch direction before both), so
  Hyprland refuses only an exact duplicate, which is removed first. Being in layer 1, it wins over a later layer's
  `hl.gesture` on the same fingers, direction and modifiers: Hyprland refuses that one and shows it in its banner.
- A shortcut, a page or a command runs once, when the fingers lift, if the gesture went far enough (120 swipe units,
  or |ln(scale)| 0.2 for a pinch, divided by its `scale`) and was not cancelled; volume and brightness take a step every
  60 units. A shortcut is looked up when it first runs (`binds.action`): the shell binds its own in layer 2. Once every
  layer has loaded (`api.after_load`), a shortcut no layer bound is taken back off, reported for the file (a default one
  silently: the shell is not installed). An action of a package that binds outside `binds.catalog` with every key turned
  off counts as missing.
- `hyprctl repl 'return hyprnux.gestures.apply()'` takes this base's gestures off (last sent first, `unset` with the
  fields Hyprland compares), reads the file again and sends its list and changed options (never one custom.lua sets).
  It answers exactly "ok", or the problems one per line. Gestures re-sent this way come after those of the packages and
  custom.lua; when one of those adds gestures, the file's writer must reload Hyprland instead. custom.lua's options are
  read from its text (`lib/custom`, with `lib/pointing`'s reader); without `lib/pointing` a changed option is not sent
  and that is a problem.
- The welcome tour borrows the 4-finger horizontal swipe (`take_over`/`give_back`): every gesture of the list on 4 fingers
  to the left, the right, left or right, or any way comes off (the default 4-finger move included), with any modifiers, and comes back when it ends. An
  `apply()` during the tour answers at once; its list goes out when the tour ends. The tour's swipe counts with
  `hyprnux.gestures.on_release`, the callbacks of an on-release gesture.
- Limits of the borrow (tour.lua's header, pinned by test_tour's "limit" cases): Hyprland tells Lua nothing when it
  refuses a gesture, and a 4-finger gesture without modifiers that a package or custom.lua added is not borrowed. Until
  the next reload: an any-direction (`swipe`) one makes Hyprland refuse the tour's swipe, then, when the tour ends, the
  unset of the tour's swipe fails and the list's 4-finger left, right and horizontal gestures are refused back (the
  workspace swipe is lost; 3 error banners with Hyprnux's own list); a horizontal one (possible only when the list has
  no 4-finger horizontal or any-direction gesture) makes Hyprland refuse the tour's swipe, and the unset at the end
  takes that gesture off instead; a left or right one keeps that direction during the tour.

## Events for the shell (the wallpaper parallax)

Hyprland 0.57 has no query for the axis of the desks, no scroll event and no read-back of an animation, so
`defaults/announce.lua` (last of the defaults; the pure part is `lib/desk_announce.lua`, tested by
`test_desk_announce`) publishes custom events (`hl.dispatch(hl.dsp.event(text))`), which the shell reads on the
event socket as `custom>>text`:

- `hyprnux-desks,<axis>`: `vertical` or `horizontal`, what `modes.vertical(api)` says (see Window modes).
- `hyprnux-scroll,<desk>,<index>,<count>`: `<desk>` the id of the active workspace, `<index>` the column of the
  active window from 0, `<count>` the columns of that desk. A desk whose `tiled_layout` is not `scrolling`, or an
  active window that is not in a column of that desk (floating, none, the focus still on another desk): `0,0` for
  index and count. The API has no column counter: `count` is the highest `layout.column.index` among the desk's
  windows (`hl.get_workspace_windows`) plus one, at least `index + 1`.
- `hyprnux-motion,<leaf>,<on>,<speed>,<type>,<params>`: how a Hyprland animation moves, so the wallpaper slides WITH
  the windows. `<leaf>` is `workspaces` (a change of desk) or `windowsMove` (a change of column); `<on>` is `1`, or
  `0` when the leaf or Hyprland's `animations:enabled` is off; `<speed>` is the leaf's `speed` (a bezier lasts
  100 ms x speed, a spring ignores it: Hyprland's physics decide). Then either `spring,<mass>,<stiffness>,<damping>`
  (the shell replays Hyprland's spring, `hyprutils` `CSpring`) or `bezier,<x1>,<y1>,<x2>,<y2>` (the curve's two
  control points). Numbers are plain decimals (`%.9g`, no exponent, nan or inf); a leaf whose numbers or curve are
  not understood publishes no line (or `hyprnux-motion,<leaf>,0` when it is off), and the shell keeps its own
  motion. The values come from ONE table, `hyprnux.animations` (`defaults/animations.lua`: `curves`, `workspaces`,
  `windowsMove`), which also feeds `hl.curve` and `hl.animation`, since the Lua API cannot read an animation back:
  change a curve or a leaf there, not by a second `hl.animation` call, or the shell is told the old one.
- `hyprnux.announce()` publishes the axis, the scroll line and the two motion lines (in that order) with the state
  of the moment, always. It runs once at every load (after every phase, `hyprnux.after_load`, so after Reduce
  motion has set `animations:enabled`); the shell also calls it at its start, `hyprctl eval` with `if hyprnux and
  hyprnux.announce then hyprnux.announce() end`, since it may have missed the events. The motion lines go out only
  there, never with the focus changes.
- The scroll line is published again on `window.active` and `workspace.active`, only when its values differ from
  the last one this load published (the memory is local to the load: a reload starts it over), and always WITH the
  axis line, published just before it, with the axis of that moment (same form of line, so the shell's reading is
  unchanged): a shell that was not listening at the load or whose own ask failed has the axis at the first change
  of desk or window, not only from an announcement it may have missed. An unreadable state publishes neither line.
  The desk can change before the focus follows it, so an empty desk or a moment of `<desk>,0,0` may precede the
  real line.
- Every Hyprland read and the publication are protected: a value that is not understood publishes nothing, never an
  error. A column moved by a layout message (`swapcol`) fires neither event, the next focus change publishes it.

## Session

`defaults/session.lua` sets the cursor first: `XCURSOR_THEME`/`XCURSOR_SIZE` from the desktop sync's
`hyprnux/desktop.lua` `cursor` block (checked by `lib/consumers.desktop_cursor`; Hyprnux 24 when absent
or invalid), and at start `hyprctl setcursor` with whatever the last layer left in the environment,
so custom.lua still wins. The desktop consumer only checks that block: the cursor has one owner.
Then it exports the session environment (an explicit list, `lib/env`), then
`systemctl --user restart hyprnux-session.target`; `hyprland.shutdown` stops the target. The target
binds `graphical-session.target` and propagates stops and restarts to it, so every unit `PartOf=` either
target stops at logout and restarts, with the new environment, when Hyprland starts after a crash.
Before that restart, a `systemctl --user reset-failed` clears only this target's own units (itself,
`'hyprnux-*.service'`, `hypridle.service`, `cliphist.service`): a Hyprland crash slow enough to come
back can otherwise leave hypridle start-limit-hit, which would make the restart unable to bring it
back. It never gates the restart on its own exit code (`;`, not `&&`): its literal unit names error
when that unit was never loaded (e.g. the first login). A vendor unit linked into the target must be
named there too (a unit test checks it).

- It starts `hypridle.service`, `cliphist.service`, `hyprnux-cliphist-image.service` and
  `hyprnux-geoclue-agent.service` (plus the shell's unit, below). The secret store needs nothing:
  gnome-keyring's install enables its socket for every user, and D-Bus activates it on demand.
- A background service is a systemd user unit joined to the target by a vendor link in
  `systemd/hyprnux-session.target.wants/` (`../<unit>`), never an `hl.exec_cmd`: it then never starts
  under another desktop, and `systemctl --user mask` turns it off. One exception: easyeffects,
  an optional app (not in `depends`), starts with `hyprnux.autostart`.
- `hyprnux.autostart(argv)` (`lib/apps`, for session.lua and custom.lua) starts an app once at
  `hyprland.start`, through `sh -c`: `gdbus wait --session --timeout 10 org.hyprnux.Shell.Ready`,
  then `;` and the app exec'd, so it starts whatever the wait gives (the name there, 10 s passed, no
  session bus, no gdbus). The shell takes that name once it is up: an app started before it misses
  its watchers (a Qt6 app's menu never reaches the bar). A bad argv is reported and starts nothing,
  a first word starting with `-` too (exec would take it as an option: `-c` empties the environment).
  `tests/test-autostart.sh` runs the real command on a private bus in a container.
- `hyprnux.load_plugin({ path, name })` (`lib/core`, which calls `lib/plugins`) is how a package's
  drop-in loads a Hyprland plugin (hyprglass, hyprnux-appmenu). The package installs a stack file
  next to the plugin (`<plugin dir>/stack`, `key=value` lines written by its `package()`: `format=1`,
  `hyprland=`, `hyprland-commit=`, `hyprland-tag=`, one `soname=` per Hyprland library). The running
  commit is the head of `HYPRLAND_INSTANCE_SIGNATURE`. The same commit loads. Another commit loads
  too when the stack file's tag is an exact release (`vX.Y.Z`) and `hl.version()` gives the same X.Y
  line: the plugin's own guard (`hyprnux-appmenu`'s `hyprland_identity.hpp`, hyprglass's `LoadGuard`)
  decides then, and an `ok` step says `delegated`. A running line `hl.version()` does not give loads
  it too (an `ok` step, `unchecked line`), and so does a stack file with no tag line or an empty one
  (`unchecked tag`): the check is never stricter than the plugin's guard. Another line, a tag that is
  read and is not a release (the guard then compares two read commits and pauses the plugin) or a
  library that is gone is not loaded: a notification and a `paused` step in the report say why.
  Whatever else cannot be read (no stack file, no running commit, an error in the check, a base
  without the function) loads the plugin as `hl.plugin.load` does: the drop-in is `if hyprnux and
  hyprnux.load_plugin then ... else hl.plugin.load(...) end`. `tests/unit/test_plugin_load.lua` holds
  each branch (it pins `hl.version()` with a drop-in).
- `hyprland.shutdown` fires only when Hyprland exits through `hl.dsp.exit` (the exit dispatcher). A
  compositor ended by a signal (`pkill Hyprland`, a logout menu that kills it) stops nothing: the
  target and its units stay up until the next Hyprland start restarts them.
- The shell is not this package's: `hyprnux-shell.service` starts with the target only once the
  shell's package links it into `hyprnux-session.target.wants/` (`WantedBy=`/`PartOf=hyprnux-session.target`).
- Needs systemd >= 254: before it, restarting a target that both binds and propagates stops to a unit
  fails with a job conflict.
- A unit that must never stop silently (hypridle: the idle lock) gets a drop-in with `RestartSec=`, a
  start limit, `RestartMode=direct` and `OnFailure=hyprnux-service-failed@%n.service` (a critical
  notification once it gives up; its words in `hyprnux-service-failed@<unit>.service.d/`).
- Clipboard history is two watchers: `cliphist.service` (cliphist's own) and
  `hyprnux-cliphist-image.service`. `wl-paste --watch` stores one type per copy, text first, so a copy
  offering text and an image would lose its image with the first alone.
- The shell's IdleManager restarts hypridle with `systemctl --user restart hypridle.service`, never
  `killall`/`setsid` (that change is the shell's): a process started outside the unit escapes it.
- hypridle exits at once without a `hypridle.conf`, and only the shell's IdleManager writes one, so
  hypridle's drop-in skips the unit (`ConditionPathExists=`) until one exists; on a fresh account,
  IdleManager's restart after writing it is what starts it.
- systemd never restarts hyprsunset (`hyprsunset.service.d/`): its own unit restarted it 100 ms after
  Hyprland went away, before the next Hyprland exported its environment, so it kept the gone
  instance's `HYPRLAND_INSTANCE_SIGNATURE` and hyprctl never reached it. The shell's Night Light
  starts it when hyprctl gets no answer.

## Reload guard

Hyprland reloads as soon as a file its config required, or a glob directory, changes, so pacman
replacing the base would reload a live session on half-written files. Two pacman hooks bracket
every transaction that touches `usr/share/hyprnux/hyprland/`, `usr/share/hyprnux/hyprland.d/`,
`etc/hyprnux/hyprland.d/` or `etc/xdg/hypr/`:

- `pause` (PreTransaction): in every running session, `hyprctl eval` sets `misc.disable_autoreload`
  and runs the prop refresh at once, which drops the watches before eval answers. A Lua config has
  no `hyprctl keyword` (it answers "Use eval.").
- `resume` (PostTransaction): autoreload back on, then one `hyprctl reload` per session. The reload
  replaces the runtime value with the config's; setting it first covers a reload stopped by a syntax
  error, which keeps every runtime value.
- hyprctl runs as the owner of each `/run/user/<uid>` (`setpriv`), one session at a time, best
  effort; the script always exits 0. A new directory the base loads from needs a `Target` in both hooks.
- Everything in a runtime directory is its user's to make, so root never opens it itself and every
  step is bounded: the lock is read as its owner (64 bytes, 2 s), a session counts only when it
  names a live process of that user whose comm is `Hyprland`, each hyprctl call gets 10 s (hyprctl's
  own 5 s limit is per read), all of one user's sessions share 30 s, and a reply is logged as
  printable ASCII only. It does nothing in a chroot (pacstrap and arch-chroot bind the host's `/run`).
- Not covered: a failed transaction (PostTransaction hooks do not run: sessions stay paused until
  their next reload), removing this package (its resume hook leaves with it), and a reload started
  by anything else during the transaction (it resets the pause).

## Tests

```bash
cd <this folder>
tests/run-all.sh                  # everything below, one PASS/FAIL/SKIP line each
lua tests/unit/run.lua [filter]   # tier 1, Lua 5.5
lua tests/golden.lua [--update]   # tier 2: hyprsim snapshots of tests/fixtures/ vs tests/golden/
lua tools/gen-catalog.lua         # regenerate catalog.lua after editing the JSON (--check to compare)
python3 tools/gen-keymaps.py      # regenerate tests/unit/keymaps.lua after an xkeyboard-config update
```

- `tests/hyprsim.lua` emulates Hyprland's Lua runtime (safe require, globs, reloads, rules, binds, gestures);
  unit tests and goldens run on it. Update a golden only after reviewing its diff.
- `tests/verify-config.sh` (tier 3) and `tests/hyprland-api/` (tier 4, run on every Hyprland
  bump) use the real Hyprland; they SKIP without it.
- The `systemd` check runs `systemd-analyze --user verify` offline on `systemd/` against the vendor
  units only: every unit, every drop-in through the unit it changes, every `.wants` link.
- `tests/test-systemd-units.sh` asks `systemd-analyze --user verify` about the transaction of
  `hyprnux-session.target` (a copy of `systemd/` plus the vendor units, nothing of the user's) and fails on
  an `ordering cycle`: a path, socket or timer unit must not say `After=graphical-session.target`
  (a witness copy with that line restored must show the cycle, or the test fails as blind). The unit tests
  check the same rule on every such unit.
- `tests/test-reload-guard.sh` runs the guard against fake `hyprctl`/`setpriv`/`stat`/`systemd-detect-virt`
  on a fake `/run/user` (`HYPRNUX_RUN_DIR`, and `HYPRNUX_GUARD_LIMITS` for short limits: tests only),
  its root cases in a user namespace, hostile locks and sockets included; it also checks the hooks'
  fields. It never reaches a real session. What the `hyprnux-hyprland` recipe installs (the hooks at 0644, the
  guard and the scripts at 0755, the systemd units and drop-ins) and the two grep gates on that recipe are
  held by the repository that assembles this component with the recipes, not by these tests.
- `tests/test-brightness.sh` runs `scripts/brightness.sh` on fake `/sys` trees (`HYPRNUX_SYSFS`: tests
  only) with a fake `brightnessctl` that only logs: no real backlight is read or written.
- `tests/unit/test_shell_dropin.lua` loads the shell's drop-in (`hyprland/hyprnux-shell.lua` of the shell package,
  installed as `hyprland.d/50-hyprnux-shell.lua`) on this base: no error, described and conflict-free
  binds, named layer rules, nothing bound twice with a second copy.
- The tests that read another package's file read this package's copy of it, below `tools/data/foreign/<package>/`
  at the same relative path as in that package, never the other package (`T.foreign` in `tests/unit/run.lua`;
  `tests/run-all.sh` and `tests/verify-config.sh` read the same folder). A copy that is missing fails the test; it
  is never skipped. Each copy is equal, byte for byte, to its original, which a check run where the repositories are
  gathered verifies; when an original changes, copy it here again. The copies are not installed. They are:
  the shell's `hyprland/hyprnux-shell.lua`, `config/browsers.json`, `services/brightness/BacklightPick.js`,
  `shortcuts.d/hyprnux-shell.json`, `assets/icons/phosphor.json` and
  `tests/container-bench/scenarios/snap/layout-messages/scenario.json`; the drop-ins
  `hyprnux-appmenu/hyprland/hyprnux-appmenu.lua`, `hyprnux-gtk-appmenu/hyprland/hyprnux-gtk-appmenu.lua`,
  and `hyprnux-gtk-theme/hyprland/hyprnux-gtk-theme.lua`;
  `hyprnux-keylabels/src/lib.rs`, `hyprnux-desktop-sync/docs/desktop-sync-vectors.json`,
  `hyprsnapedge/src/zone_band.hpp` and the standard's `standard/examples/provider-protocol/conformance.json`.
  The test of the desktop pet's drop-in (`tests/unit/test_pets_dropin.lua`) reads a stand-in written for it,
  `tests/unit/data/pets-dropin-standin.lua`, because that package is not copied here.
  The two combo checks of `tests/unit/test_binds.lua` read every `tools/data/foreign/*/shortcuts.d/*.json`, so a
  catalog that a package adds needs its copy there (today only the shell's).
- `tests/layout.sh` only finds the checkout around this folder, when there is one, so that `tests/run-all.sh`
  can look there for the Settings binaries and pages; no test of this package reads a recipe.
- The `check()` of the `hyprnux-hyprland` recipe runs the unit tests, the goldens and the catalog check;
  that of the `hyprnux-hyprland-settings` recipe runs the utility's tests.
