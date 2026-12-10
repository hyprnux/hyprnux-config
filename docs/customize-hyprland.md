---
title: Customize the Hyprland configuration
description: Add your own shortcuts and window rules to the Hyprland setup Hyprnux ships, in one file that loads last and that an update never rewrites.
audience: user
---

# Customize the Hyprland configuration

Hyprnux ships a complete Hyprland setup. Your own changes go in one file, `~/.config/hypr/custom.lua`. It loads last, so it always wins, and an update never rewrites it.

The setup is written in Lua, for Hyprland 0.56 or later. The file takes any call that Hyprland's own Lua configuration accepts.

## Look in Settings first

Settings has a page for each of these, and writes its own files: displays, shortcuts, default apps, colors, language and special workspaces. [What each Settings page changes](https://docs.hyprnux.org/settings-app/settings-pages/) lists every page. Use `custom.lua` for the rest.

## Turn it on

An account with no `~/.config/hypr/hyprland.lua` uses the Hyprnux setup with nothing to do. If you have a `hyprland.lua` of your own, add this line to it once:

```lua
require("/usr/share/hyprnux/hyprland/hyprland")
```

Put the line where you want the Hyprnux setup to load: it loads everything, `custom.lua` included, at that line. For an option, a line after it wins over what it loaded, and a line before it loses.

A new account gets a starter `~/.config/hypr/custom.lua`, full of commented examples. On an older account, create the file yourself.

## How the layers combine

The setup loads in five layers. A later layer beats an earlier one: for an option, the last value set wins. Shortcuts and window rules add up.

| Layer | Where | What it holds |
|-------|-------|---------------|
| 1. Defaults | `/usr/share/hyprnux/hyprland/` | Hyprnux's own choices: input, animations, window rules and shortcuts |
| 2. Packages | `/usr/share/hyprnux/hyprland.d/*.lua` | Files from other packages: the shell (the bar and the launcher), the hyprglass plugin, third parties |
| 3. This computer | `/etc/hyprnux/hyprland.d/*.lua` | The policy an administrator sets for the computer |
| 4. Hyprnux apps | `~/.config/hypr/hyprnux/` | The files that Settings writes, and the shell for the look of the desktop |
| 5. You | `~/.config/hypr/custom.lua` | Yours, loaded last |

Because `custom.lua` loads after the files Settings writes, it wins over them too.

Put your changes in layer 5. The Hyprnux apps rewrite the files of layer 4: do not edit them.

## Add a shortcut

```lua
hl.bind("SUPER + Y", hl.dsp.exec_cmd("my-command"), { description = "Utilities: My thing" })
```

The description puts the shortcut in a group, in Settings, Shortcuts and in the list of shortcuts that [Using the desktop](https://docs.hyprnux.org/guides/user-guide/) shows how to open. Start it with one of `Window`, `Workspace`, `Group`, `Monitor`, `Screen`, `Capture`, `Session`, `App`, `Media`, `Utilities` or `Shell`, then a colon and a label.

A shortcut on keys a default already uses adds to it instead of replacing it. Free the old one first, as [Replace a Hyprnux shortcut](#replace-a-hyprnux-shortcut) shows.

Bind the digits and the punctuation by key code. `SUPER + code:10` is the `1` key. A named key such as `SUPER + 1` never fires on a layout where that key needs `Shift`, like AZERTY. Letters and named keys such as `Return` or `F1` keep their names. To find a key's code, run `xkbcli interactive-wayland` and press it.

## Replace a Hyprnux shortcut

To change or clear a shortcut without a file, use **Shortcuts** in Settings (see [Change keyboard shortcuts](https://docs.hyprnux.org/settings-app/shortcuts/)). In `custom.lua`, free the combination first, with the exact text it was bound with, modifiers included. Then bind your own:

```lua
hl.unbind("SUPER + X")
hl.bind("SUPER + X", hl.dsp.exec_cmd("my-command"), { description = "Utilities: My thing" })
```

`Super` + `X` opens the text editor by default.

## Switch off a window rule

Every Hyprnux window rule has a name that starts with `hyprnux:`. A later layer switches one off by its name, without copying it:

```lua
hyprnux.lib.rules.disable("hyprnux:policy:pip")
```

`hyprnux:policy:pip` is what picture-in-picture windows get. To list every name:

```bash
hyprctl repl 'return table.concat(hyprnux.lib.rules.names(), "\n")'
```

## Split the file

As the file grows, split it. `require("custom.foo")` loads `~/.config/hypr/custom/foo.lua` exactly like `custom.lua`.

## When a file has an error

A file with an error is reported, and the other files still load. If the error happens while the file runs, what came before it still applies and the rest of the file is skipped. A syntax error skips the whole file. The error shows in Hyprland's own error banner and in `hyprctl configerrors`. To see every file of the setup and whether it loaded:

```bash
hyprctl repl 'return hyprnux.report_text()'
```

If no shortcut could be made at all, Hyprland's own emergency shortcuts take over.

## Turn off a session service

Hyprland starts the Hyprnux session, and the session starts five services: the idle service, the clipboard history, a second watcher for copied images, the location agent and a watcher that gives a mouse or touchpad plugged in later its settings at once. To turn one off, mask it:

```bash
systemctl --user mask cliphist.service
```

The units are `hypridle.service`, `cliphist.service`, `hyprnux-cliphist-image.service`, `hyprnux-geoclue-agent.service` and `hyprnux-input-watch.service`. `systemctl --user unmask` turns one back on. Masking `hyprnux-input-watch.service` leaves a device plugged in later with Hyprland's defaults until the next reload. Masking `hypridle.service` also turns off the automatic lock and the screen turning off when idle.

## Hyprland permissions

Hyprnux never turns on `ecosystem:enforce_permissions`. If you turn it on, the `cursorpos` rule applies to `/usr/bin/hyprnux-pet`, the program that reads the pointer for the desktop pet.

## Going further

- [Using Settings](https://docs.hyprnux.org/settings-app/using-settings/): search, Advanced settings and the password prompt.
- [What each Settings page changes](https://docs.hyprnux.org/settings-app/settings-pages/): every page, by category.
- [Using the desktop](https://docs.hyprnux.org/guides/user-guide/): the bar, the launcher and the shortcuts.
- [Install on an existing Arch Linux](https://docs.hyprnux.org/guides/install/): installing the Hyprland configuration by hand.
