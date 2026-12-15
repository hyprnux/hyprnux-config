---
title: Settings utility internals
audience: contributor
---

# Settings utility internals

Internal notes for developers of `hyprnux-hyprland-settings` (also the name of the package that ships the utility and its pages), the utility Settings' Shortcuts, Mouse, Touchpad, Pointer and Gestures pages go through; not part of the manifest author documentation. The author-facing pages are "Keyboard shortcuts", "Mouse and touchpad" and "Gestures", in the documentation of Hyprnux Settings. The crate is `settings-provider/` in this folder; hyprnux-hyprland's PKGBUILD builds it, runs its tests in the release profile and installs it at `/usr/bin/hyprnux-hyprland-settings`, next to the Shortcuts page (`settings.d/hyprnux-configs/keyboard/shortcuts.json`) and the four pointing pages (`settings.d/hyprnux-configs/pointing/`).

## Who does what

The utility owns the shortcuts engine, which lived in Settings until then; nothing of Hyprland's binds stays in Settings. Its commands (`src/main.rs`):

- `state` prints the page's state as one JSON object (`src/state.rs`): `keybinds.json` as Settings edits it (`file`, the legacy migration done in memory) and as it is on disk (`disk`), the generation `keybinds.lua` gets from it, every catalog action, the rows (unmarked) and what Hyprland reports (`probe`). Read-only.
- `sync`, run after Settings saved `keybinds.json`, generates `keybinds.lua` and `shortcut-overrides.lua`, writes each one whose content changed, reloads Hyprland when one did (`src/sync.rs`), then prints the outcome with a fresh state.
- `provider` is protocol 1 of the settings standard for the format `hyprnux-keybinds`, the bytes of `keybinds.json`, on standard input and output (`src/provider.rs`): one key per entry, `bind.<id>`, `override.<source>/<id>` and `disabled.<modmask>:<key>`. A file of another `version`, or that is not JSON, is refused and never overwritten.
- `check-shortcuts [--pages DIR]… [DIR…]` is the catalogs' consistency report (`src/checker.rs`), exit 1 on an error. With no `DIR` it checks `catalog::tiered_paths()` (`/usr/share/hyprnux/shortcuts.d`, then the user's `shortcuts.d`); with `--pages`, it reads the declared categories in those page folders only (by default the installed pages and the user's). The repository's gates give it the source trees: `just settings-corpus-check` and `tests/run-all.sh` (tier 6).
- `dump` prints the rows, each exact clash marked, then the two Lua texts `sync` would write. Read-only.

Settings (`src/shortcuts/` in the hyprnux-settings package) shows the answer and edits the file. Reading is its built-in program action `state` (`wire.rs` parses the answer and refuses a `version` it doesn't read). A save sends the edits between `disk` and the page's copy (`model::edits`) to `provider`, under the file's lock, checks the round-trip laws, writes the bytes itself, then runs the action `sync`, or `state` outside a Hyprland session, where only the file is written. Settings marks the conflicts itself (`rows.rs`), including the ones only the session's keyboard layout shows, and keeps the special workspaces' hooks (`KeybindsState::reload_catalogs` asks the utility again when that catalog changed; `drop_overrides` drops a removed workspace's override, written like any edit).

Settings names the utility in its own code (`shortcuts::UTILITY`, the provider launch `Launch::Installed`, the actions `state` and `sync` of `src/shortcuts/actions.json`) only while the Shortcuts page is version 0. When the page moves to version 1 (after the signing chain), it declares its provider and its actions itself, and that hard-coded name goes away.

## The input and gestures commands

The utility also owns the pointing and gestures engines, which lived in Settings too. Settings saves the `hyprland` store, `$XDG_CONFIG_HOME/hyprnux/hyprland.json`, itself; the utility reads it from disk (`src/input_session.rs`: a missing file reads as `{}`), writes `hypr/hyprnux/input.lua` and `hypr/hyprnux/gestures.lua` under the config folder, and tells the running session. Each command prints one JSON line, `{"version": 1, …}`; a wrong command, an unknown setting or a pass other than 1 or 2 prints the usage and why on stderr and exits 2. Everything else answers, its problems inside the answer (exit 0, or 1 when standard output can't be written).

| Command | What it does (`src/pointing/command.rs`, `src/gestures/command.rs`) |
|---|---|
| `input state` | The session (`inSession`), `input.lua` and the values it holds, what the person's own config sets (`custom`), the devices plugged in (`devices.present`: `touchpad`, `clickpad`, `touchscreen`, `tablet`, `otherPointer`, then `button275` to `button279`, `horizontalWheel` and `extraButtons`, which are true while a plugged-in mouse with a bus declares that button or the wheel's sideways scroll, and `extraButtons` while it declares any of the six). Read-only. |
| `input sync [--whole] [--retry-reload] [--forced ID]…` | After a save: writes `input.lua` from the store's `input` object, hands the session what changed (`--whole`: nothing handed, a changed file reloaded instead; `--retry-reload`: the last reload failed; `--forced`: a setting handed over even unchanged), then a fresh state with its `outcome`. The same sync writes `hypr/hyprnux/mouse-buttons.lua` from the store's `input.mouse_buttons` object (`outcome.buttons`: `written`, `unchanged` or `noBase`; its problems are the outcome's `problem`) and reloads once when it changed, unless the apply of `input.lua` reloaded already. |
| `input preview KEY VALUE` | A number setting handed to the session at `VALUE`, nothing written (`handed`, or `skipped` with why). |
| `input measure start TOUCHPAD 1\|2`, `input measure stop TOUCHPAD` | A touchpad, by its Hyprland name, slowed to a flat factor for measuring (pass 2 five times slower), then given back the profile the base gives it. |
| `input take-back ID` | The one line of the person's config that sets `ID`, commented out after a dated copy, then a reload. |
| `gestures state` | The session, `gestures.lua`, and the files of the person's config or of a package that call `hl.gesture` or set one of its options. Not the page's rows: Settings builds those from the store. |
| `gestures sync [--retry-reload]` | After a save: writes `gestures.lua` from the store's `gestures` object and has the session take it, then a fresh state with its `outcome`. |

Only in a Hyprland session (`inSession`) are the person's files, `hypr/custom.lua` among them, read and the Lua files written; outside one, `file` is null. `custom.accelProfile` names each plugged touchpad whose acceleration the person's own `hl.device` sets, with that file; `input measure start` refuses such a touchpad (`customFile`).

The gestures' default list (the one the base sends while the person saved none, `docs/gesture-vectors.json` `defaults` and `defaults_vertical`) follows the axis of the desktops: vertical when the store's `desktopsVertical` is `true` or its `windowModeGeneral` (the copy of the general window mode, see « The window modes commands ») is `"scrolling"`, horizontal otherwise, a missing key counting as off (`input_session::vertical_axis_of`, `gesture_model::defaults(vertical)`). `gestures sync` reads the axis from the store on disk; the file it writes never holds the defaults (the base sends its own, by the same axis), so a change of axis rewrites nothing there, and the list the page shows follows it.

**Mouse buttons.** The Mouse page's seven rows each hold `normal` or a shortcut of the catalogs as `<source>/<id>` (the shape the gestures use), in the store under `input.mouse_buttons.<row>`. A button is kept by the code the Linux kernel gives it, which Hyprland binds as `mouse:<code>`: `button275` (`BTN_SIDE`, the "back" button of an ordinary mouse), `button276` (`BTN_EXTRA`, "forward"), then `button277`, `button278` and `button279`, whose kernel names mislead and which are named by number. A wheel that tilts sends no button but the horizontal scroll axis (`REL_HWHEEL`), which Hyprland binds as `mouse_left` and `mouse_right`: the rows `wheel_left` and `wheel_right`. The section shows while a plugged-in mouse declares one of them (`present.extraButtons`), and each row only for a button a mouse declares (`present.button275` to `present.button279`, `present.horizontalWheel`): the utility reads the mouse's `B: KEY=` and `B: REL=` masks in `/proc/bus/input/devices`, and counts only the nodes udev calls a mouse that sit on a bus (a virtual pointer has none, and may declare every button). Only buttons 4 to 8 (`button275` to `button279`, `BTN_SIDE` to `BTN_TASK`) and the two directions of the horizontal wheel have a row, by design: a button a mouse declares beyond them (the `BTN_0` to `BTN_9` of gaming mice, or the keys such a mouse sends through its keyboard interface) is not listed. The utility binds the chosen shortcut on the bare key of the button (`mouse:275` to `mouse:279`, `mouse_left`, `mouse_right`) with the catalog's own dispatcher, flags and description, as it does a shortcut added on the Shortcuts page, in `mouse-buttons.lua`, a code file that the base loads after `keybinds.lua`. A row set back to `normal` is the file written again without the line. A choice no loaded catalog has, or a modifier tap, is left out. Hyprland binds when it loads its configuration, which is why a change reloads. The generated lines:

```lua
bind("mouse:275", hl.dsp.window.close(), { description = "Window: Close" })
```

The description is the action's own, or `Mouse buttons: <source>/<id>` for an action that has none. An app action is wrapped in `if hyprnux then … end`, as on the Shortcuts page.

Settings' side is `src/hyprland_input/` in the hyprnux-settings package: the `pointing` and `gestures` sources keep the store and the pages' rows, and reach the utility through built-in program actions (`pointing_source/actions.json`, `gestures_source/actions.json`, exec `/usr/bin/hyprnux-hyprland-settings`). `wire.rs` parses the answers and refuses a `version` other than 1. Like the Shortcuts actions, these hard-coded actions stay until the pages declare their own.

## The workspaces commands

The utility also owns the special workspaces engine and the workspace pins' checks. Settings still saves the `special-workspaces` store, `$XDG_CONFIG_HOME/hyprnux/special-workspaces.json` (the shell's file), and keeps the page, the shortcut catalog of the workspaces and the overrides of a removed one. The utility reads the store from disk, writes `hypr/hyprnux/special-workspaces.lua` under the config folder and reloads Hyprland when that file changed; it never writes the catalog. Answers, usage errors and exit codes work as for the input commands.

| Command | What it does (`src/special_workspaces/command.rs`, `src/workspaces/command.rs`) |
|---|---|
| `special-workspaces state` | The session (`inSession`) and `special-workspaces.lua` (`file`). Read-only. |
| `special-workspaces sync [--retry-reload] [--apps JSON]` | After a save: writes `special-workspaces.lua` from the store, reloads Hyprland when it changed (or, with `--retry-reload`, when the last reload failed and it is unchanged), then a fresh state with its `outcome`: `error`, `lua` (`written`, `unchanged`, `noBase`), `problem` (`noBase`, `foreignFile`, `writeFailed`, `noHome`, `reloadFailed`) and `reload`. |
| `workspaces state [--count N]` | The stored pins Hyprland would refuse (`pins`, by workspace id, with why), the effective workspace rules (`rules`, from `hyprctl workspacerules -j`), those of them that name another screen than the stored pin (`elsewhere`), and the automatic spread of workspaces 1 to `N` over the connected screens (`spread`, from `hyprctl monitors all -j`; `N` is the bar's `workspaceCount`, 10 by default). Read-only. |

Without the Hyprnux base, the `sync` verbs of the input, gestures, special workspaces and default apps (`input sync`, `gestures sync`, `special-workspaces sync`, `apps sync`) neither write nor reload: nothing reads their files, so `lua` is `noBase` even for a file with the marker already there, which stays byte for byte as it is until a `sync` with the base loaded (Settings' start-up reconcile). The shortcuts `sync` and `input take-back` are the person's own actions and keep their writes. A file without the marker, which is not Hyprnux's, gets `noBase` too, not `foreignFile`: the page does not name a foreign file while the base is absent. For `input sync` this holds for `mouse-buttons.lua` too: it is neither written nor reloaded, and when a button has a shortcut chosen, the result has no `buttons` field and `problem` is `noBase` (when none is chosen, `buttons` is `noBase` and the file is left as it is). The base is asked with one read-only `hyprctl repl` statement, at most twice, and an answer that fails counts as absent: the file then stays as it is until Settings starts again.

`--apps` carries the words each app a workspace starts runs, as Settings resolved them from its app catalog: one JSON object, `{"<desktop-file id>": ["word", …]}`, where anything other than a list of strings marks an app that can't be started. The utility keeps only the words the base takes. Without `--apps`, a store whose workspaces list an app writes nothing (`error` is `appsUnknown`), just as Settings applies nothing while its app catalog hasn't loaded. A store of another `version` writes nothing either (`otherVersion`), and the file is left as it is.

## The default apps commands

The utility also writes `hypr/hyprnux/settings.lua`, the file the base reads for the app each role's shortcut runs and the screen each pinned workspace opens on (`src/apps/`). Settings keeps the Default apps page, the `hyprland` store, the app catalog, the command it builds from each chosen app's `Exec=`, and the XDG defaults (`mimeapps.list`, `xdg-terminals.list`). Answers, usage errors and exit codes work as for the input commands.

| Command | What it does (`src/apps/command.rs`) |
|---|---|
| `apps state` | The session (`inSession`), `settings.lua` (`file`) and what the base resolved for each role (`base`: `loaded`, and `roles`, each with its `command` and `source`, `settings`, `default` or `none`). Read-only. |
| `apps sync [--retry-reload] [--command ROLE COMMAND]…` | After a save: writes `settings.lua` from the commands given and the store's `workspacePins` and `desktopsVertical`, reloads Hyprland when it changed (or, with `--retry-reload`, when the last reload failed and it is unchanged), then a fresh state with its `outcome`: `error`, `lua` (`written`, `unchanged`, `noBase`, `noSession`), `problem` (`foreignFile`, `writeFailed`, `noHome`, `reloadFailed`), `problems`, `commands` (each role's command as the file holds it) and `reload`. |

Each `--command` names one chosen role and its command, one argument each, so nothing is quoted. Every call names every chosen role: a role left out is on « Automatic » and is not written. Settings names all thirteen roles in each call, `""` for a role without a command, which is left out the same way (its `unsupportedCommand` answer is read only for a role Settings gave a command). The utility checks each command again, whatever the caller says of it: a role outside the base's `M.ROLES`, a blank command or one holding a control character is left out of the file and answered in `problems` as `{"<role>": "unsupportedCommand"}`. The pins are read from the store on disk, as stored, and only those the base accepts are written (`workspaces/rules.rs`'s `pins_of`). A store that can't be read writes nothing (`error`: `refused`, `unreadable` or `invalidJson`). Outside a Hyprland session nothing is read, written or reloaded, and `lua` is `noSession`, with no problem.

The store's `desktopsVertical` (the Window modes page's « Desktop direction » choice, « Vertical » being the boolean `true`) is written as `desks_vertical = true`, and only when it is the boolean `true`: off, missing or any other value writes nothing, so the file's bytes are the ones it had before the key existed. The base reads it for the axis of the desktops (`lib/modes` `M.vertical`: this key or a general Scrolling window mode). It reaches the file the way `workspacePins` does, by `apps sync`, which Settings runs after the store changed.

The base's answer comes from one read-only `hyprctl repl` statement, `return hyprnux and hyprnux.lib.apps.state_text() or ""` (`src/apps/probe.rs`), asked through `Compositor::apps_state`, so behind the same rule as every other call; a legacy `.conf` session, a refusal, a failure or a reply that doesn't fit the contract give `base: null`, an empty reply `loaded: false`. A fixture answers it from the reply whose needle is `state_text`.

## The window modes commands

`window-modes-provider` is protocol 1 of the settings standard for the Window modes page's data file, `hypr/hyprnux/window-modes.lua` (`src/window_modes.rs`): bytes in, bytes out, and nothing else, so it can neither reload Hyprland nor write the store. Both are done after Settings saved the file, by `window-modes reload`, which the user unit `hyprnux-window-modes.service` runs when `hyprnux-window-modes.path` sees the file change (inotify, no timer). One run does two things, in this order, neither stopping the other, and prints one JSON line:

```json
{"version": 1, "inSession": true, "reload": "done", "error": null, "modeCopy": "written", "modeCopyError": null}
```

- The copy of the general mode: the `mode` in force as the base reads it, the person's file first and the theme level under it (`tiling`, `scrolling` or `floating`; none, or one that is not a mode, reads `tiling`, `lib/modes.lua`) goes into the `hyprland` store as `windowModeGeneral`, through `update_file` (flock, atomic rename), the store's other keys untouched and the text written as Settings writes it. The Appearance page's « Vertical desktops » switch is greyed while it is `scrolling` (the desktops are vertical then anyway), and the gestures' default list follows it (`gesture_model::defaults`); a page reads a store, never `window-modes.lua`. `modeCopy` is `written`, `unchanged` (the store already said it: no write), `noSession` (outside a Hyprland session: nothing is copied), `invalidStore` (`hyprland.json` is not a JSON object: left alone) or `failed` (`modeCopyError` says why). A file the module cannot read removes the key, so the page's switch stays active. The path unit watches changes, not the start of a session, so `window-modes sync-store` (below) makes the same copy once per session.
- The reload: one `Compositor::reload`, `reload` being `done`, `failed` (`error` says why), `noSession` or `noBase`.

The exit code is 1 when either failed.

The file holds four kinds of key: `mode`, `workspaces.<n>`, `floating_apps` and `scrolling_peek`, a whole number of pixels from 0 to 120 (the page's slider « Aperçu des fenêtres voisines » / « Neighboring windows preview », default 44, saved on release: one reload per save; shown only while the Layout list says Scrolling, a `condition` on `mode`: the schema has no « any », so a desk set to Scrolling under another general mode shows no slider, while the base still applies the saved value, or 44, to it). It is the first number the provider reads, so the reader takes plain digits only (no sign, no point, no leading zero, at most nine): a file with `56.5`, `-1` or `121` is refused like any other value the base would not read, never overwritten. A missing key is the base's 44, and the slider shows it without writing it. The base turns the number into margins on the scrolling workspaces (`hyprland/lib/modes.lua`, `apply_struts`); the provider only keeps the number.

`window-modes sync-store` is the copy alone, for the start of the session: without it a person who saved the modes before an update, or never, has no `windowModeGeneral` until their next save, and the Window modes page's « Desktop direction » choice and the gestures' defaults read the key. The user unit `hyprnux-window-modes-store.service` (`Type=oneshot`, `ExecStart=-/usr/bin/hyprnux-hyprland-settings window-modes sync-store`, `Environment=PATH=/usr/bin`, linked in `hyprnux-session.target.wants/` like the other units, no timer and no `sleep`) runs it once when `hyprnux-session.target` starts; the `-` is for a machine without the optional package. It differs from the copy of `reload` on purpose:

- It never reloads Hyprland, and asks it nothing (`reload_count` stays at 0 in the tests, the fixture's command log stays empty).
- Neither a `window-modes.lua` nor a theme level is nothing to do: `modeCopy` is `noFile`, no store is created, no key added, and a store already there is left byte for byte (a store without the key says the same as the base's default, `tiling`; `reload` still writes `tiling` after a save, which is how a deleted file is followed while the session runs).
- The store is rewritten only when its key changes (same `store_with_mode`, then `update_file`'s own comparison): a second run, or a store that already says it in another layout, keeps its bytes and its inode, so nothing watching the store (the shell does, by inotify) is woken for nothing.
- Its answer has no `reload` or `error`: `{"version": 1, "inSession": true, "modeCopy": "written", "modeCopyError": null}`, `modeCopy` being the same words as above plus `noFile`. The exit code is 1 when the copy failed; the unit's `-` records it in the journal without failing the session.

## The theme level of the window modes

An active desktop theme can set two keys of the file, `mode` and `scrolling_peek`, one level under the person's `window-modes.lua`: `$XDG_STATE_HOME/hyprnux/theme/window-modes.lua` (`~/.local/state/...` when the variable is unset or empty), a marker line then `return { mode = "scrolling", scrolling_peek = 32 }`, each key optional. Per key the order is the person's file, then the theme level, then the base's own value (`tiling`, 44 pixels); a key the person's file carries masks the theme even with a bad value. `workspaces` and `floating_apps` exist only in the person's file. Without a person's file the base acts on the theme level only if it makes the general mode something else than `tiling` (a peek counts on a scrolling workspace only, and only the general mode makes one then): a level that says what the base says registers no event handler and makes no rule. The copy of the general mode above follows the same order, and the path unit `hyprnux-window-modes.path` watches both files.

The program that applies a theme (`hyprnux-theme`) drives the level through four commands, none of which needs a Hyprland session. JSON goes in on standard input (at most 4096 bytes) and out on standard output; a failure is one line on standard error, `hyprnux-hyprland-settings: window-modes <command>: <reason>`, and a non-zero exit code:

- `window-modes theme-set`: input `{"mode": ..., "scrolling_peek": ...}`, each key optional, never `null`; the level is rewritten in a fixed layout, atomically, and `{}` removes it. A file of that name that does not start with the level's marker line is not ours and is never replaced nor removed. The answer is `{"changed": true|false}`; nothing is written when the content is the same.
- `window-modes effective`: input `{}`; for each key, `{"value", "origin", "person", "theme"}` where `origin` is `person`, `theme` or `default` and a level that carries nothing says `null`.
- `window-modes person-clear`: input `{}`; takes `mode` and `scrolling_peek` out of the person's file, keeping the rest, and answers the two values they had as the base reads them (`null` for a key that was not there). A file that is not there, or has neither key, is not written. The answer is the only copy of the removed values: the file is written before the command exits, so a caller that does not keep the answer cannot get them back.
- `window-modes person-restore`: input the object `person-clear` answered (`null` is accepted); puts back each key the person's file does not carry now, so a value set since wins. The answer is `{"restored": [...]}`.

What a level holds never makes `effective`, `person-clear` or `person-restore` fail: they read the two levels as the base does (`lib/modes.lua`), which never refuses a file and degrades instead. Only a bad input (`person-restore`), an unknown config folder and a write that fails are errors. Otherwise:

- A key of the person's file with a value the base does not take counts as the base takes it, and still masks the theme level: an unknown mode is `tiling`, a peek above 120 is 120, a value that is not a number is 44. That value is what `effective` reports as the person's, what `person-clear` answers, and what `person-restore` finds in place (so it puts nothing over it). A key written twice is the last one, as in a Lua table.
- A person's file the utility cannot read (not UTF-8 text, over 1 MiB, not a `return` of literals in the grammar the Window modes page writes, or not a file) counts as no file, as it does for the base when its loader refuses it: the theme level applies in full, `effective` reports nothing for the person, `person-clear` answers `null` for both keys, `person-restore` restores nothing, and the file is left as it is. So does a file whose two keys can be read but that cannot be written back whole (a field the utility does not know, a bad workspace or class) for `person-clear` and `person-restore`; `effective` still reports its two keys.
- In the theme level, a key the base does not know is ignored, a key written twice is the last one, a value the base does not take (a mode that is not one, a peek above 120) makes that key ignored, not bounded, and a level that is not a table of literals in that grammar carries nothing.

The base reads a file in full Lua and the utility in the grammar of the page's own layout (literals only, a plain whole number for the peek, no long comment): a file edited by hand with a fractional or negative peek, or a long comment, loads in the base and counts as no file here.

## Twins of Settings' code

Some code exists twice, in the utility and in Settings, because the pages draw what the engine writes (the acceleration graph, a gesture's words, the editor's free slots, the store's keys). These copies are TRANSITIONAL until Settings drops its copy. Each pair has an authority both copies follow:

| Settings (`src/hyprland_input/`) | Utility (`settings-provider/src/`) | Copy | Authority |
|---|---|---|---|
| `curve.rs` | `curve.rs` | whole | `docs/input-vectors.json` |
| `gesture_model.rs` | `gesture_model.rs` | whole | `docs/gesture-vectors.json` |
| `pointing_source/settings.rs` | `pointing/settings.rs` | reduced | `hyprland/defaults/input.lua` and `docs/input-vectors.json` |
| `gestures_source/options.rs` | `gestures/lua.rs` | reduced | `docs/gesture-vectors.json` |
| `pointing.rs` (`keys`) | `pointing/mod.rs` | reduced | Settings, which serves the pages' keys |
| `pointing_source.rs` (the key rule, the watched settings, `check_key`, the problems) | `pointing/mod.rs` | reduced | Settings, which serves the pages' keys |
| `gestures_source.rs` (the keys, the store prefix, the key rule, `check_key`, the problems, the callers) | `gestures/mod.rs` | reduced | Settings, which serves the pages' keys |
| `launch.rs` (`bench_folder`), `users/roots.rs` (`under_qa_dir`, `QA_DIR_MARKER`), from `src/` | `xdg.rs` | reduced | `docs/qa-vectors.json` |
| `home.rs` (`QA_FIXTURE_ENV_VARS`), `launch.rs` (`qa_environment`: the theme variables, `qa_app_id_from`), `system_bus.rs` (`redirected`), from `src/` | `xdg.rs` (`QA_FIXTURE_ENV_VARS`, `THEME_QA_ENV_VARS`, `qa_app_id`, `bus_redirected`) | reduced | Settings, whose QA rule the utility follows, and `docs/qa-vectors.json` |
| `special_workspaces/model.rs`, from `src/` | `special_workspaces/model.rs` | whole | `docs/special-workspaces-vectors.json`, `docs/special-workspaces-json-vectors.json` and `docs/special-workspaces-launch-vectors.json` |
| `workspaces_source/rules.rs` (`MAX_ID`, `workspace_id`, `stored_of`) | `workspaces/rules.rs` | reduced | the utility, which alone checks and writes the pins (`docs/settings-vectors.json`) |
| `hyprland_settings/mod.rs` (`APP_ROLES`, `command_accepted`), from `src/` | `apps/mod.rs` (`APP_ROLES`, `SettingsLua::set_app`'s rule) | reduced | the base's `M.ROLES` (`hyprland/lib/apps.lua`) and `docs/app-command-vectors.json` |

The utility's copies of the keys are not read yet: they are kept for the check. The twins contract, a check run where both packages are checked out, compares the whole copies below their headers and the reduced ones item by item, checks that each header names its twin, and counts the items it compares so that none is skipped. The QA rule's copies are checked the same way: the twins contract compares `bench_folder`, `under_qa_dir` and `QA_DIR_MARKER` item by item and checks that the utility's two lists of QA variable names are Settings' (the same names, in the same order); and both sides replay `docs/qa-vectors.json` (the utility's `compositor::tests::a_release_build_follows_the_shared_bench_vectors` and `xdg::tests::the_qa_conditions_follow_the_shared_vectors` replay the file, Hyprnux Settings' own tests a frozen copy of it). A change to one copy is made to the other in the same commit. The twins contract also compares the workspaces and default apps twins: the special workspaces' model whole, the three pin items item by item, `APP_ROLES` item by item, and the problem codes each `sync` answers; the shared vectors hold the rules, each side replaying the same cases (the utility's `special_workspaces::tests`, `workspaces::rules::tests` and `apps::tests`, and Hyprnux Settings' own tests on frozen copies). The utility's `apps::tests::the_roles_match_the_base_s_m_roles` also compares its roles' list with the base's `M.ROLES`.

## Where things live

- `src/model.rs` holds `keybinds.json`'s model (`binds[]`, `overrides[source][id]`, `disabled[]`). `src/generate.rs` renders the two Lua files from it plus the loaded `shortcuts.d` catalogs (`src/catalog.rs`). Each file is only rewritten when its content actually changed (`model::save`'s `ApplyOutcome`), and a reload follows when either of them did.
- `src/session.rs` is what one command works on: the compositor seam, where `keybinds.json` and the generated Lua live, and the `shortcuts.d` roots.
- Every row comes from `src/rows.rs::reconcile` (live binds, the model and the catalogs, pure). A foreign row's own prefix subtitle is dropped by `foreign_title_subtitle`.
- The skeleton's `shortcut-overrides.lua` is what the skeleton's `keybinds.json` generates, byte for byte: the test `the_skel_overrides_are_what_the_skel_keybinds_json_generates` checks it.

## Catalog parsing details

- Allowed `flags` are `catalog::ALLOWED_FLAGS`, cited to Hyprland's own source.
- `app` roles are bound by `generate.rs` as `if hyprnux then bind(<keys>, hyprnux.lib.apps.command(<role>), {…}) end`.
- A family gets one row of kind `rows::RowKind::Family`. The compact range display (first member's key … last) is Settings' `renderer::controls::list::live::ListView::read_only_keys`/`key_range`, a purely visual transform gated on the `kind: "family"` facet. `rows::mark_conflicts` treats every member combo as one of the row's own (`rows::row_combos`).
- Physical keys: `Compositor::binds` reads the plain `hyprctl binds` as well and joins on the bind's Lua `arg` (`live_binds::parse_text`/`enrich`, strict). `names::US_NAMES` backs the `layout-dependent-name` checker error. Keycaps, key search and the same-key-in-layout warning stay in Settings (`keyboard::labels`).
- A pre-bound package's module reads overrides from `shortcut-overrides.lua`; the reference implementation is `hyprland/hyprnux-shell.lua` in the hyprnux-shell package, with the shell's own `shortcuts.d/hyprnux-shell.json` as a live example. The Hyprnux base's catalog source is `shortcuts.d/hyprnux-configs.json` in this folder.
- The special workspaces catalog is written by Settings (`~/.config/hyprnux/shortcuts.d/hyprnux-special-workspaces.json`, source `hyprnux-special-workspaces`, with the special workspaces store); the utility reads it like any other user catalog.
- Legacy source: the old pick-only source `"hyprland"` no longer exists. On load, an override or a "yours" bind under `"hyprland"` moves to `"hyprnux-configs"` (in memory; the next save writes it) when the id exists in the new catalog; an id that doesn't stays as written, so its row shows "This action is no longer available" rather than disappearing (`KeybindsFile::migrate_legacy_sources`).

## Shared catalog cases

`docs/shortcuts-catalog-vectors.json` in this folder holds cases of one catalog action each, read by the utility's test and offered to `tools/gen-catalog.lua`'s check (not wired yet), so both can read a catalog the same way: `accepted`, or `refused` with the path, inside the action, of the first problem (`dispatch` for none or several of `global`/`dispatch`/`app`, `dispatch.fn`, `app`, `flags`, `kind`, `description`, or a missing or misshapen field), and `fields`, every field the case involves (the action's own, plus a missing one it is refused for), so a reader skips a case naming a field it doesn't know. `catalog.rs`'s `the_shared_catalog_vectors_hold` runs every case through `parse_catalog`. To add a case, append one line to `vectors` and run that test; a new kind of problem needs a case and a path in its `refused_field`. The file stays where it is: the test reads it by that path.

## Safety seams and tests

`src/compositor.rs`'s `Compositor` is the **only** seam the utility ever runs `hyprctl` through: `Real` (the live session), `Fixture` (debug and test builds only: a captured `hyprctl binds -j` file, whose "reload" is a synchronous in-memory simulation, `src/simulate.rs`, never a real process), or `Refuse` (every call fails, nothing spawned: the unconditional default in `cfg(test)`). A release build refuses outright when a fixture variable is set; a debug build refuses rather than falling back to `Real` whenever one is set but can't be honored (a relative path, say). A debug build also refuses the real reload when `HOME` isn't the passwd home or `XDG_CONFIG_HOME` is redirected away from the real `$HOME/.config`: on a bench the files it generates are not the ones Hyprland reads. A release build never compares the home with passwd, because passwd lists neither an sssd, LDAP or systemd-homed account and a custom `XDG_CONFIG_HOME` is a real desktop's choice. It applies Settings' own release rule instead (`compositor::decide` with `Build::Release`): it refuses when the environment would make Settings a QA instance (`xdg::qa_environment`), or when its config folder is a bench's (`xdg::bench_config`). Between two commands (`state`, `sync`, `state` again), a fixture keeps what it simulated in a session file next to the redirected `keybinds.json` (`Compositor::attach_session`).

In plain words, the release rule is: a release build of the utility works on the running Hyprland (it reloads the session and hands it settings) only when Settings, launched with the same environment, would be the person's own window. It refuses the real compositor when:

- one of Settings' QA or fixture variables is set (`xdg::QA_FIXTURE_ENV_VARS`, the same names as Settings' `home::QA_FIXTURE_ENV_VARS`), or one of its theme-forcing ones (`xdg::THEME_QA_ENV_VARS`: a frozen day/night instant, `HYPRNUX_DAYNIGHT_NOW`, or a palette read from a fixture, `HYPRNUX_PALETTE_FILE`; Settings counts the palette one only when it names another file than the real palette, the utility on any value);
- `WAYLAND_APP_ID` is set to anything but Settings' own id, `hyprnux-settings` (`xdg::qa_app_id`);
- `DBUS_SYSTEM_BUS_ADDRESS` names another bus than the system one (`xdg::bus_redirected`);
- its config folder is a bench's (`xdg::bench_config`): the folder `XDG_CONFIG_HOME` names when it is absolute, else `$HOME/.config`, followed by `/hyprnux`, is unknown, holds a `..`, or lies under a `hyprnux-qa/` folder, as written or once resolved. An empty or relative `XDG_CONFIG_HOME` is ignored, as everywhere. A `HOME` under `hyprnux-qa/` with an absolute `XDG_CONFIG_HOME` elsewhere is not a bench's folder, for Settings either: the rule looks at the config folder, not at the home. With `HOME` unset or relative, Settings takes the passwd home; the utility never does, and refuses.

Settings never reaches the utility from a QA instance, in a debug or a release build: its program seam refuses there (`hyprland_input::testing::qa::a_qa_instance_never_reaches_the_utility`), and it hands the utility only `HOME`, the XDG folders and the session's variables. The release rule is for a run by hand or by a bench. It is proven by tests of `compositor::decide` only: still never try a release binary of the utility by hand on a real session; use a debug build with a fixture, as below.

The input and gestures commands go through the same `Compositor`. Its fixture answers their `hyprctl` calls from `FixtureCommands`, kept in the same session file (`keybinds-fixture-session.json`, under `commands`), and never spawns a process:

- `log`: every `argv` asked, in order;
- `replies`: canned replies as `[needle, reply]` pairs; the first whose needle the joined `argv` holds answers, and none gives an empty reply;
- `fail`: a text that makes a matching call fail (logged, and counted when it is a reload);
- `noHyprland`: the session without Hyprland;
- `zoom`: the cursor's zoom the fake compositor holds; `getoption` reads it, a reload sets it back to 1, a `repl` that sets `zoom_factor` changes it.

Beside `commands`, the session file's `machine` (an absolute folder) is the fake computer: its `devices/` holds the input devices, and its `usr/share/hyprnux/hyprland.d` and `etc/hyprnux/hyprland.d` the packages' Hyprland files.

A `Fixture` compositor alone doesn't stop `keybinds.json` or the generated Lua from being read from, or written to, the real `$HOME/.config`. `src/roots.rs` closes that hole: whenever either `HYPRNUX_SETTINGS_KEYBINDS_FIXTURE` or `HYPRNUX_SETTINGS_SHORTCUTS_DIR` is set, a session requires a fixture, a `Compositor::Fixture`, and an `XDG_CONFIG_HOME` that's absolute, exists, and doesn't resolve (following symlinks, at any depth) into the real `$HOME/.config`. Failing any of that leaves the session refused: no read or write of `keybinds.json` or the Lua files happens, `state` reports the file as unreadable, and a line on stderr names the variable and the guard that failed. The decision itself (`roots::decide`) is pure and unit-tested directly; only `roots::roots_from_env` (debug, non-test builds) reads the real environment, including the real home directory from the passwd entry, never the `$HOME` variable.

`HYPRNUX_SETTINGS_SHORTCUTS_DIR=<absolute existing dir>` (debug only) replaces the discovered `shortcuts.d` roots with exactly `[<dir>]`, only once every guard above holds. `dump` is the one place it stays unguarded (`roots::shortcuts_roots`): it prints a report and writes nothing. `check-shortcuts` never reads it. `HYPRNUX_SETTINGS_KEYBINDS_LOADED=yes|no` (debug only, with the fixture) sets whether the fixture starts out reporting `hyprnux_keybinds` as loaded.

These variables reach the utility when it is run by hand or by a test. A Settings window gives a program action only the environment names the settings standard allows (`HOME`, the XDG folders, `HYPRLAND_INSTANCE_SIGNATURE`…), never a fixture variable.

```bash
# Debug-only, read-only dump: the rows, then the generated Lua. It never writes and never reloads.
QA=/path/to/a/scratch/dir
mkdir -p "$QA/xdg/hyprnux" "$QA/state"
XDG_CONFIG_HOME=$QA/xdg XDG_STATE_HOME=$QA/state \
HYPRNUX_SETTINGS_KEYBINDS_FIXTURE=/absolute/path/to/hyprctl-binds.json \
cargo run --manifest-path settings-provider/Cargo.toml -- dump
```

The utility's own tests drive the commands in a child process with an isolated home (`src/testing.rs`, `src/e2e_tests.rs`).
