# hyprnux-config

The configuration of the Hyprnux desktop, compositor by compositor. Hyprland is the first compositor it supports: its base configuration in Lua, and the utility and the pages through which Hyprnux Settings edits it. Other compositors, such as Niri, will come beside it, each with its own folder and its own packages. What does not depend on the compositor stays apart: the defaults of the fish shell and the foot terminal, with the starter files they give a new account. This repository holds code and documentation only. The recipes that build its packages live in https://github.com/hyprnux/hyprnux-packages.

## What it holds

| Folder | Compositor | What is in it |
|---|---|---|
| `hyprnux-configs/` | Hyprland, and what is common | The files of three packages: the Lua configuration of Hyprland (`hyprland/`), its system entry file (`xdg/`) and the Hyprland starter files of a new account (`skel/`), the Settings utility and its source (`settings-provider/`), the Settings pages (`settings.d/`), the shortcut catalog (`shortcuts.d/`), the session units (`systemd/`), the pacman hooks (`libalpm/`), the fish and foot defaults and their starter files (`airootfs/`), the tools and the tests. |
| `hyprnux-hyprland/` | Hyprland | One page that says where the files of the package `hyprnux-hyprland` are: in `hyprnux-configs/`. |
| `hyprnux-hyprland-settings/` | Hyprland | The same page for the package `hyprnux-hyprland-settings`. |
| `docs/` | Hyprland | The documentation of the Hyprland configuration: `hyprland/` (overview, defaults, files, behavior) and `customize-hyprland.md`, each with its French version. |

The packages built from `hyprnux-configs/` are `hyprnux-hyprland` (the base Hyprland configuration), `hyprnux-hyprland-settings` (the Settings utility and the Settings pages of the Hyprland configuration) and `hyprnux-configs` (the fish and foot defaults, which no compositor owns). Their recipes sit in the recipes repository under the three names. A compositor added later comes with its own folder here and its own recipes there.

## Licenses

| What | License | License text |
|---|---|---|
| All the code, the configuration and the Settings utility | GPL-3.0-or-later | `LICENSE-GPL-3.0` |
| The documentation in `docs/` | CC-BY-SA-4.0 | `LICENSE-CC-BY-SA-4.0` |

The three recipes declare no other license. The folder `hyprnux-configs/` keeps its own copy of the GPL text.

## Build and test

The packages built from this code install with pacman from the Hyprnux repository, once it is added (next section). They are built from the recipes of [hyprnux/hyprnux-packages](https://github.com/hyprnux/hyprnux-packages), which expect the code of each folder beside the recipe. To work on the code, start with `hyprnux-configs/README.md` and `hyprnux-configs/CONTRIBUTING.md`: they hold the rules of the package and its test commands.

## Add the Hyprnux repository

Hyprnux has its own pacman repository, named `hyprnux-testing`. It is signed, so pacman can check every package. You add it once per machine, in three steps:

1. **Show the key and check the fingerprint.** Get the repository key and look at it:

   ```bash
   curl -fsSLO https://www.hyprnux.org/hyprnux.gpg
   gpg --show-keys hyprnux.gpg
   ```

   `pub` is the first line of the key's description; the line under it must read:

   ```text
   BF3FA18AE63F226028A83A2E3DA59F85B9821E2C
   ```

   That line is the key's fingerprint, its identifier. If yours is different, stop.

2. **Trust the key.** Tell pacman to trust it:

   ```bash wrap
   sudo pacman-key --add hyprnux.gpg
   sudo pacman-key --lsign-key BF3FA18AE63F226028A83A2E3DA59F85B9821E2C
   ```

3. **Add the repository to `pacman.conf`.** Add this to `/etc/pacman.conf`, above the line `[core]`. Hyprnux's own packages are found first, because pacman takes a package from the first repository that has it.

   ```ini
   [hyprnux-testing]
   SigLevel = Required DatabaseRequired
   Server = https://repo.hyprnux.org/$repo/os/$arch
   ```
