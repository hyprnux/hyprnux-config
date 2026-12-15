---
title: Hyprland configuration files
description: Every file the Hyprnux Hyprland configuration installs, the files it gives a new account, and where each layer of the configuration lives.
audience: user
---

# Hyprland configuration files

Where the configuration lives. Edit only your own files: the others belong to a package or to Settings.

## What the package installs

| Path | What |
|---|---|
| `/usr/share/hyprnux/hyprland/` | The configuration itself: its entry file `hyprland.lua`, the defaults, and the scripts it calls |
| `/etc/xdg/hypr/hyprland.lua` | The entry Hyprland reads for an account with no `~/.config/hypr/hyprland.lua`: the one `require` line |
| `/usr/share/hyprnux/shortcuts.d/hyprnux-configs.json` | The list of shortcuts that Settings, Shortcuts reads, with their names |
| `/usr/share/hyprnux/settings.d/hyprnux-configs/` | The Settings pages of this configuration: Shortcuts, Mouse, Touchpad, Pointer, Gestures and Workspace screens, with their translations |
| `/usr/lib/systemd/user/hyprnux-session.target` | The session Hyprland starts, and the services it brings up |
| `/usr/share/libalpm/hooks/` | A pacman guard that holds Hyprland's automatic reload while an update replaces these files |

## What a new account gets

These files are copied once, when an account is created. An account created before keeps what it has.

| Path | What |
|---|---|
| `~/.config/hypr/custom.lua` | Your own file, full of commented examples |
| `~/.config/hypr/hyprnux/special-workspaces.lua`, `shortcut-overrides.lua` | The Terminal workspace and its shortcut, as Settings writes them |
| `~/.config/hyprnux/special-workspaces.json`, `keybinds.json`, `shortcuts.d/` | What Settings keeps for those two pages |

## The five layers

The configuration loads its files in five layers, and a later layer beats an earlier one: Hyprnux's defaults, other packages (`/usr/share/hyprnux/hyprland.d/`), this computer (`/etc/hyprnux/hyprland.d/`), the files Hyprnux apps write (`~/.config/hypr/hyprnux/`), and you (`~/.config/hypr/custom.lua`). [How the layers combine](../customize-hyprland.md#how-the-layers-combine) gives each one's role.

Settings and the shell rewrite the files of `~/.config/hypr/hyprnux/`: do not edit them. Your changes go in `custom.lua`, or in `~/.config/hypr/custom/` when you [split it](../customize-hyprland.md#split-the-file).

## Files Hyprnux apps write

Each file of `~/.config/hypr/hyprnux/` is generated from one source, and the source is what you change. Most of the files say in their first lines which Settings page changes them.

| File | Written by | Source of truth | How Hyprland takes it |
|---|---|---|---|
| `settings.lua` | Settings, Default apps and Workspace screens | `~/.config/hyprnux/hyprland.json`: `apps.<role>` (a desktop id, or `"auto"`) and `workspacePins` | Read as data; Settings runs one reload after a change |
| `input.lua` | Settings, Mouse, Touchpad and Pointer pages | `~/.config/hyprnux/hyprland.json`: the `input.<setting>` keys | Read as data; a change reaches the session at once, and a few need a reload that Settings runs |
| `gestures.lua` | Settings, Gestures | `~/.config/hyprnux/hyprland.json`: the `gestures.*` keys (the list of gestures and their options) | Read as data; Settings has the running session take it again after a change |
| `window-modes.lua` | Settings, Window modes | Itself: the page edits this file | Read as data; Settings runs one reload after a change |
| `special-workspaces.lua` | Settings, Special workspaces | `~/.config/hyprnux/special-workspaces.json` | Read as data; Settings runs one reload after a change |
| `locale.lua` | Settings, Language & Region | The `i18n.accountLanguage` and `i18n.region` keys of `~/.config/hyprnux-shell/config.json`; the file is removed when the account follows the computer | Read as data; Settings reloads Hyprland after writing it |
| `keybinds.lua` | Settings, Shortcuts | `~/.config/hyprnux/keybinds.json`, with the shortcut lists of `shortcuts.d/` | Loaded as code; Hyprland watches it and reloads |
| `shortcut-overrides.lua` | Settings, Shortcuts | `~/.config/hyprnux/keybinds.json` | Read as data when the shortcuts of the defaults are made |
| `display.lua` | Settings, Displays | Itself: the page edits this file | Loaded as code; Hyprland watches it and reloads |
| `desktop.lua` | The shell, through its desktop sync | The appearance settings for the desktop fonts, window rounding, the window frame (border size and colors with the active border derived from the accent, gaps, shadow and blur), cursor, Bounce level, Reduce motion and GTK3 title bars | Read as data by the shell's Hyprland file (`50-hyprnux-shell.lua`, layer 2) |
| `glass.lua` | The shell | The `glass` keys of `appearance.json` | Loaded by the shell's Hyprland file (`50-hyprnux-shell.lua`, layer 2) |

The border colors come from `desktop.lua` (`general.col.active_border`, derived from the accent, and `inactive_border`, each exactly `rgba(RRGGBBAA)`). `colors.lua`, with the keys `active_border`, `inactive_border` and `background`, is an optional override that nothing writes by default: it is read as data when it is there and wins over `desktop.lua`, and your `custom.lua` wins over both. The `decoration.blur` keys of `desktop.lua` only tune the blur of the shell's layers, and only without hyprglass (the defaults turn the blur off once the plugin is loaded, and the `hyprnux:no-blur` rule turns it off for windows); the `decoration.shadow` keys only touch floating windows (the `hyprnux:no-shadow-tiled` rule); `general.snap.window_gap` and `monitor_gap` keep their defaults and do not follow `gaps_in` and `gaps_out`.

An active desktop theme can set the general mode and the scrolling peek of the window modes in a lower level, `~/.local/state/hyprnux/theme/window-modes.lua`. Your own choice wins: a key you set in `window-modes.lua` is the one in force, and a key you did not set follows the theme, and if your own file cannot be loaded the error is reported and the theme applies in full. Hyprnux writes that file from the theme, so do not edit it.

A file read as data is a table of plain values: it cannot call Hyprland. A file whose first line is not the mark of the app that writes it is never replaced: Settings reports `settings.lua`, `input.lua`, `gestures.lua` and `special-workspaces.lua` as edited by hand and waits for you to delete them, and the shell leaves a foreign `glass.lua` alone. Delete such a file and its app writes it again from its source.

What you edit by hand is the source, through Settings, or `custom.lua`, which loads after every one of these files: an option you set there wins over them. You never edit a generated file.

### Files for GTK and Qt apps

Desktop sync generates two more files. They are not Hyprland files: Hyprland never reads them, GTK and Qt apps do. The shell runs the `hyprnux-desktop-sync` generator and writes what it returns.

| File | Written by | Source of truth | Read by |
|---|---|---|---|
| `~/.config/gtk-3.0/hyprnux.css`, `~/.config/gtk-4.0/hyprnux.css` | The shell, through its desktop sync | The effective `appearance.json`, the dark or light mode and the wallpaper palette (`~/.local/state/hyprnux/palette.json`) | GTK apps, through the Hyprnux GTK theme: the sync adds an `@import` line to the `gtk.css` of the same folder |
| `~/.local/state/hyprnux/qt-style.json` | The shell, through its desktop sync | The same, plus the resolved mode as `systemMode` | Qt apps, through the Hyprnux Qt style, which watches the file and applies a change at once |

A change to the appearance, to the dark or light mode or to the wallpaper palette makes the shell write them again, and the first line of each `hyprnux.css` says that local edits are overwritten. What you edit by hand is the source: the appearance in Settings, which writes `~/.config/hyprnux/appearance.json`. The `colors` switch turns both files off: `{"desktopSync": {"targets": {"colors": false}}}` in `~/.config/hyprnux/desktop-sync.json`. A key written in that file wins over the same key set in Settings. Without the `hyprnux-gtk-theme` package the shell writes neither file, and without a Hyprnux Qt style it leaves `qt-style.json` alone. The [hyprnux-desktop-sync](https://github.com/hyprnux/hyprnux-toolkit/blob/main/hyprnux-desktop-sync/README.md) page gives the whole contract.

## See what loaded

```bash
hyprctl repl 'return hyprnux.report_text()'
```

The command lists every file of the configuration and whether it loaded.
