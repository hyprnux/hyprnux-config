---
title: Hyprland configuration overview
description: What the Hyprnux Hyprland configuration is, how to install it on Arch Linux, and what it leaves to you and to your own file.
audience: user
---

# Hyprland configuration overview

Hyprland is the window manager of the Hyprnux desktop. The Hyprnux configuration gives it everything a desktop needs, so a new account works at its first login with nothing to set up: shortcuts, window rules, animations, touchpad gestures, screens and the services of the session.

The configuration is the package `hyprnux-hyprland`. It is written in Lua and needs Hyprland 0.56 or later and systemd 254 or later.

## Install it

The complete Hyprnux install includes it. On its own:

```bash
sudo pacman -S hyprnux-hyprland
```

An account with no `~/.config/hypr/hyprland.lua` of its own uses the configuration at once. If you already have that file, add this line to it once:

```lua
require("/usr/share/hyprnux/hyprland/hyprland")
```

Then log out, choose the Hyprland session on your login screen and sign in.

## What it leaves to you

- **Settings first.** Screens, shortcuts, default apps, gestures, language and special workspaces each have a page in Settings, which writes its own files. [What each Settings page changes](https://docs.hyprnux.org/settings-app/settings-pages/) lists them.
- **Your own file for the rest.** `~/.config/hypr/custom.lua` loads last, so it always wins, and an update never rewrites it. [Customize the Hyprland configuration](../customize-hyprland.md) shows how to add a shortcut, replace one or switch a rule off.
- **The terminal.** The terminal, the fish shell and the prompt come with the companion package `hyprnux-configs`: see [The terminal and fish](https://docs.hyprnux.org/guides/terminal-and-fish/).

## What it does not do

- It does not replace your own `hyprland.lua`: you choose where its line goes.
- It does not draw the bar, the launcher or the panels. Those are the Hyprnux shell, which adds its own file to the configuration.
- It does not blur. The glass effects come from the Hyprglass plugin: see [Glass effects](https://docs.hyprnux.org/settings-app/glass-effects/).

## Remove it

```bash
sudo pacman -R hyprnux-hyprland
```

Remove the `require` line from your own `hyprland.lua` first, if you added it.
