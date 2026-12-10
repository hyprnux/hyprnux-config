---
title: Hyprland configuration behavior
description: What the Hyprnux Hyprland configuration does at login, on a reload, on an update and on a new account, and what happens when a file has an error.
audience: user
---

# Hyprland configuration behavior

## At login

Hyprland reads the configuration, then starts the Hyprnux session. The session starts its services once, when Hyprland starts, and stops them when Hyprland exits. A reload never starts them again.

## On a change

Hyprland reloads its configuration by itself when one of its files changes. Settings writes its files, Hyprland reloads, and the change shows at once. A change to `custom.lua` shows as soon as you save it.

## On an update

- The package's own files change for every account at once.
- While pacman replaces them, the automatic reload is held in every running session; afterwards each session reloads once. A half-written configuration is never loaded.
- `custom.lua` and the other files of your account are never touched.

## On a new account

A new account gets its starter files once (see [Files](3-files.md#what-a-new-account-gets)). An existing account keeps its own: a later version of the starter files does not reach it.

## When a file has an error

The other files still load, and Hyprland shows the error. [When a file has an error](../customize-hyprland.md#when-a-file-has-an-error) says what still applies and how to see it. If no shortcut could be made at all, Hyprland's own emergency shortcuts take over.
