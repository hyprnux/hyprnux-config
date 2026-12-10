---
title: Hyprland configuration defaults
description: The shortcuts, window rules, animations, gestures, screens, apps and session services the Hyprnux Hyprland configuration comes with.
audience: user
---

# Hyprland configuration defaults

What the configuration sets up for you. Settings changes most of it; [Customize the Hyprland configuration](../customize-hyprland.md) covers the rest.

## Shortcuts

More than sixty shortcuts, in groups: windows, workspaces, screens, captures, the session, apps, media and utilities. A few to start with:

| Keys | What it does |
|---|---|
| `Super` + `Return` | Open the terminal (also `Super` + `T` and `Ctrl` + `Alt` + `T`) |
| `Super` + `E` | Open the file manager |
| `Super` + `Q` | Close the window |
| `Super` + the key left of `1` | Drop the Terminal workspace down from the top |

`Super` is the key with the Windows logo (the Command key on a Mac keyboard). **Settings, System, Keyboard, Shortcuts** lists every one and changes it: see [Change keyboard shortcuts](https://docs.hyprnux.org/settings-app/shortcuts/). [Using the desktop](https://docs.hyprnux.org/guides/user-guide/) shows the shell's own shortcuts.

## Apps

Eight roles, each filled by the first app found on the computer: terminal, file manager, browser, code editor, office suite, text editor, volume mixer and task manager. The terminal is foot, then kitty, Alacritty and others; the file manager is Nemo, then Nautilus, Dolphin and others. **Settings, System, Default apps** changes them: see [Choose your default apps](https://docs.hyprnux.org/settings-app/default-apps/).

## Special workspaces

A new account gets one, Terminal: a workspace that drops from the top over the others and runs foot. **Settings, Personalization, Workspaces** adds others or removes it: see [Set up your workspaces](https://docs.hyprnux.org/settings-app/workspaces/).

## Window rules

Rules give some windows their place and size: file dialogs float in the middle of the screen, and picture-in-picture windows float, keep their shape and follow you to every workspace. Every rule has a name that starts with `hyprnux:`, so your own file can switch one off without copying it.

## Animations

Windows, panels and workspaces move on springs: a movement changed halfway keeps its speed instead of starting again. Fades and closing windows use plain curves. Settings and your own file change them.

## Touchpad gestures

| Fingers | Gesture | What it does |
|---|---|---|
| 3 | Swipe in any direction | Move the window |
| 3 | Pinch | Make the window full screen |
| 4 | Swipe left or right | Change workspace |
| 4 | Swipe up | Open the launcher |

**Settings, System, Mouse and touchpad, Gestures** changes them.

## Screens

Each screen gets its preferred mode and a scale chosen from its size and resolution, so a 4K screen is not tiny. A screen that reports no physical size, such as a projector, gets scale 1. **Settings, System, Displays** sets each screen: see [Set up your displays](https://docs.hyprnux.org/settings-app/displays/).

## Keyboard

The keyboard layout chosen at installation, US otherwise. **Settings, System, Keyboard, Layout** changes it: see [Language, region and keyboard layout](https://docs.hyprnux.org/settings-app/language-and-region/).

## Session services

Hyprland starts the Hyprnux session, which starts five services: the idle service (the automatic lock and the screen turning off), the clipboard history, a watcher for copied images, the location agent, and a watcher that gives a mouse or touchpad plugged in later its settings at once. [Turn off a session service](../customize-hyprland.md#turn-off-a-session-service) shows how to stop one.
