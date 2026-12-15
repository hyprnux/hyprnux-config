---
title: "hyprnux-configs"
audience: contributor
---

# hyprnux-configs

This folder holds the files of three packages:

- **hyprnux-hyprland**: Hyprnux's Hyprland configuration, everything below
  but the Settings utility and the Settings pages.
- **hyprnux-hyprland-settings**: the Settings utility
  (`/usr/bin/hyprnux-hyprland-settings`, built from `settings-provider/`)
  and the Settings pages of the Hyprland configuration (`settings.d/`). It
  needs only glibc and gcc-libs, so Settings and hyprnux-hyprland both
  depend on it, and Settings installs without Hyprland.
- **hyprnux-configs**: Hyprnux's defaults outside Hyprland, the fish shell
  and foot terminal setup (see below).

The recipe of each package is the PKGBUILD called by the package's name,
kept with the other Hyprnux package recipes.

## hyprnux-hyprland

Hyprnux's base Hyprland configuration: a Lua config for Hyprland 0.56 that
gives a fresh account a complete desktop (binds, window rules, animations,
monitors, the session services) and that every layer above it can refine
without editing it.

It installs to `/usr/share/hyprnux/hyprland/` and loads with one line:

```lua
require("/usr/share/hyprnux/hyprland/hyprland")
```

An account with no `~/.config/hypr/hyprland.lua` gets that line from
`/etc/xdg/hypr/hyprland.lua`, so nothing needs to be set up after install.

## Layers

The entry, `hyprland/hyprland.lua`, is the load order. Each layer beats the
ones before it: for options the last write wins, binds and rules add up.

1. **Defaults** (`hyprland/defaults/`): Hyprnux's own choices, one Hyprland
   domain per file, plus the binds catalog and the window rules.
2. **Packages** (`/usr/share/hyprnux/hyprland.d/*.lua`): drop-ins from other
   packages (the shell, the hyprglass plugin, third parties).
3. **This machine** (`/etc/hyprnux/hyprland.d/*.lua`): droplets and admin
   policy.
4. **Settings** (`~/.config/hypr/hyprnux/`): the files Hyprnux apps write
   (Settings, and the shell for the appearance): displays, shortcuts, apps,
   language, special workspaces (and `colors.lua`, an optional override read
   when present). Don't edit them: they are rewritten. The shell's desktop
   sync writes `desktop.lua` (loaded by the shell itself, in layer 2 today):
   fonts, rounding, the window frame (border size, border colors with the
   active one derived from the accent, gaps, shadow, blur), cursor, Bounce
   and Reduce motion.
5. **You** (`~/.config/hypr/custom.lua`): loaded last, so it always wins. New
   accounts get a commented starter file.

A file with an error is reported and stops there: what came before the error
still applies, the rest of that file is skipped (a syntax error skips the whole
file), and the other files still load.
If no bind at all could be made, Hyprland's own emergency binds take over.

## Customizing

Look in Settings first: displays, shortcuts and default apps write layer 4.
For the rest, `~/.config/hypr/custom.lua` takes any Hyprland Lua call:

```lua
hl.bind("SUPER + Y", hl.dsp.exec_cmd("my-command"), { description = "Utilities: My thing" })
hl.unbind("SUPER + X")                          -- free a Hyprnux combo first
hyprnux.lib.rules.disable("hyprnux:policy:pip") -- switch a named Hyprnux rule off
hyprnux.autostart({ "my-app", "--minimized" })  -- start an app once the shell is up, once per login
```

Bind digits and punctuation by key code (`SUPER + code:10` is the 1 key, see
`xkbcli interactive-wayland`): a named key such as `SUPER + 1` never fires in a layout
where it needs Shift (AZERTY). Letters and named keys (`Return`, `F1`) keep their names.

Every Hyprnux rule is named `hyprnux:…`, so a later layer can switch one off
without copying it. A bind's description (`Category: label`) is how Settings
and the cheatsheet find it.

## What hyprnux-hyprland and hyprnux-hyprland-settings ship

The rows for `settings.d/hyprnux-configs/` and `/usr/bin/hyprnux-hyprland-settings` are
hyprnux-hyprland-settings's; the others are hyprnux-hyprland's.

| Path | What |
|---|---|
| `/usr/share/hyprnux/hyprland/` | the base config: entry, `lib/`, `defaults/`, `scripts/` (brightness) |
| `/usr/share/hyprnux/shortcuts.d/hyprnux-configs.json` | the binds catalog Settings › Shortcuts reads, with its labels in `settings.d/hyprnux-configs/locales/` |
| `/usr/share/hyprnux/settings.d/hyprnux-configs/` | Settings' Shortcuts page (`keyboard/shortcuts.json`), the four pointing pages (`pointing/`: Mouse, Touchpad, Pointer, Gestures), the Workspaces page (`desktop/workspaces.json`, shown with the base), the Window modes page (`desktop/window-modes.json`: Tiled, Scrolling or Floating in general and per workspace, the preview of the neighboring windows of a scrolling workspace, apps that always float; its provider is `/usr/lib/hyprnux-hyprland-settings/window-modes-provider`, and it writes `~/.config/hypr/hyprnux/window-modes.lua`, which a user path unit sees and has Hyprland reload through `hyprnux-hyprland-settings window-modes reload`; `window-modes sync-store`, run once at the start of the session by `hyprnux-window-modes-store.service`, only copies the general mode into the settings store). An active desktop theme can set the general mode and the scrolling peek one level below that file, in `~/.local/state/hyprnux/theme/window-modes.lua`, which the same path unit watches: a key of `window-modes.lua` wins, a key it does not carry follows the theme, and `hyprnux-hyprland-settings window-modes theme-set`, `effective`, `person-clear` and `person-restore` keep the two levels apart), the extension that adds the volume mixer and the task manager to Settings' Default apps page (`apps/default-apps-hyprland.json`, shown with the base, in the page's « System » section right after the terminal's own defaults) and the translations of the catalog's labels (`locales/`). The six version 1 pages and the extension are signed at hyprnux-hyprland-settings's build; their own labels stay in Settings' catalogs for now, outside their signature. A change of `locales/` changes the six files' digest, so the next build signs them again |
| `/usr/bin/hyprnux-hyprland-settings` | the utility the Shortcuts and pointing pages go through, built from `settings-provider/`: it reads the shortcuts and what Hyprland reports, writes the Lua generated from `keybinds.json` and reloads Hyprland, checks the `shortcuts.d` catalogs (`check-shortcuts`), writes `input.lua` and `gestures.lua` from the `hyprland` store and tells the running session (`input …`, `gestures …`), writes `special-workspaces.lua` from the `special-workspaces` store (`special-workspaces …`), and reads the workspace pins' rules and screens (`workspaces state`). See [Settings utility internals](docs/settings-utility.md) |
| `/usr/lib/systemd/user/hyprnux-session.target` | the session target Hyprland starts, and the units it brings up (idle lock, clipboard history, location agent) |
| `/usr/share/libalpm/hooks/` | a pacman guard that pauses Hyprland's config autoreload while an update replaces these files |
| `/etc/xdg/hypr/hyprland.lua`, `/etc/skel/.config/hypr/custom.lua` | the default entry and the new account's starter file |
| `/etc/skel/.config/hypr/hyprnux/{special-workspaces,shortcut-overrides}.lua`, `/etc/skel/.config/hyprnux/{special-workspaces.json,keybinds.json,shortcuts.d/hyprnux-special-workspaces.json}` | the new account's Terminal: a special workspace dropping from the top on SUPER and the key left of 1, running foot. Settings' store and keybinds.json with the files Settings generates from them, byte for byte (Settings' tests check the special workspaces files, the utility's the shortcut files), so Settings' first start rewrites nothing |

## What hyprnux-configs ships

Its sources are in `airootfs/`, laid out as they install.

| Path | What |
|---|---|
| `/usr/share/fish/vendor_conf.d/hyprnux.fish` | fish's defaults: no greeting, the prompt (starship), `ls` (eza), `z` (zoxide), the `Ctrl+R`/`Ctrl+T`/`Alt+C` keys (fzf, with a bat preview in the desktop's light or dark colors), a few abbreviations, `EDITOR`, `~/.local/bin`, autosuggestion. fish loads it itself, before `~/.config/fish/config.fish` |
| `/usr/share/hyprnux/fzf/preview.sh` | fzf's `Ctrl+T` preview, run with `sh`: a file through bat in the light or dark theme the desktop's color-scheme picks (unless `BAT_THEME` or bat's config sets `--theme`), a folder listed by ls |
| `/usr/share/fish/vendor_functions.d/{mkcd,extract}.fish` | the two functions, loaded on first use |
| `/etc/skel/.config/fish/config.fish` | the new account's starter file: comments only |
| `/etc/hyprnux/fish-base.fish` | empty on purpose: older accounts' `config.fish` still sources it |
| `/usr/share/hyprnux/starship/starship.toml` | the prompt's look (below) |
| `/usr/share/hyprnux/foot/hyprnux.ini` | foot's defaults (below) |
| `/etc/skel/.config/foot/foot.ini` | the new account's starter file: one `include=` line to the defaults |
| `/usr/share/applications/hyprland-mimeapps.list` | the app each file type opens with in the Hyprland session, before any choice in Settings (below) |
| `/etc/skel/.config/hyprnux/appearance.json` | the new account's starter appearance: foot behind the « Hyprnux Terminal » glass look |

The `/usr/share` files follow the package, so an update changes them for everyone; the
`/etc/skel` files are copied once, when an account is created, and an existing account keeps
what it has.

**fish.** A file of the same name in `~/.config/fish/conf.d/` (an empty one is enough) makes fish
skip `hyprnux.fish`; a function in `~/.config/fish/functions/` replaces `mkcd` or `extract`.
In a graphical terminal (not the Linux console, which has no icon font) the prompt is starship
with Hyprnux's look, on two lines: the folder in an accent pill, how long the last command took
past 2 s, then a triangle, blue or red after an error, with the git branch on the right; a
finished command's prompt keeps only the triangle. Every color is one of the terminal's 16, so
the prompt follows foot's dark or light colors. Your own `~/.config/starship.toml`,
`STARSHIP_CONFIG` or `~/.config/fish/functions/fish_prompt.fish` wins. `ls` is `eza --icons`
unless you have a `~/.config/fish/functions/ls.fish`. fish's greeting is off; one you set
yourself, even with `set -U`, is kept.

**foot.** `hyprnux.ini` makes the terminal transparent (`alpha=0`, for Hyprglass to blur) and
binds copy and paste to Control+c and Control+v. The cost: Control+c no longer interrupts a
program (Control+Shift+c does), and Control+v no longer reaches neovim or readline (it
pastes). A user's keys go after the include line and win, except for a key combination the
defaults already bind: foot refuses it, so the include line has to go. Hyprnux does not ship
`/etc/xdg/foot/foot.ini`: that file belongs to the foot package, and a user's `foot.ini` masks
it. The include line is exactly `include=/usr/share/hyprnux/foot/hyprnux.ini`; foot accepts a
`#` comment after it when a space comes first, and refuses to start if the file is missing.
The defaults also set the font (JetBrainsMono Nerd Font 11, whose icons draw the prompt), 25 px
of padding, 10000 lines of scrollback, a bar cursor, Hyprnux's colors in `[colors-dark]` and
`[colors-light]` (foot starts in the dark ones; `initial-color-theme=light` starts in the
light ones), Control+f to search the scrollback (F3 and Shift+F3 for the next and previous
match), and Page_Up and Page_Down to scroll it at the prompt.
A new account's `~/.config/hyprnux/appearance.json` starts with one key, `glass.apps.foot` =
`hyprnux-terminal`: the glass look Hyprglass draws behind foot, dark or light with the theme.
Settings' Glass page changes it; an account created before keeps the look it had.

**Default apps for files.** `hyprland-mimeapps.list` names, for each file type, the first
candidate of its role in `hyprland/defaults/prefs.lua`: text in GNOME Text Editor, images in
Loupe, video in Showtime, music in Amberol, PDF and other documents in Xreader, archives in File
Roller. XDG reads it only when `XDG_CURRENT_DESKTOP` is `Hyprland`; the user's
`~/.config/mimeapps.list`, which Settings › Applications › Default apps writes, wins type by
type. `tests/test-mimeapps.sh` checks it through GIO with stand-in `.desktop` files.
A type is named only for an app whose `.desktop` declares it, as GIO reads it with the
shared-mime-info aliases (Amberol declares `audio/x-flac`, which GIO reads as `audio/flac`).
Checked on the Arch packages: Showtime declares no audio type, so audio has its own role,
`audioPlayer`; Loupe declares `image/heic` but not `image/heif`; Amberol declares neither
`audio/ogg` nor `audio/opus`, only `audio/x-vorbis+ogg` and `audio/x-opus+ogg`, under which most
`.ogg` and `.opus` files are detected. `image/heif`, `audio/ogg` and `audio/opus` stay in their
role in Settings, with no app here.

## Development

[CONTRIBUTING.md](CONTRIBUTING.md) holds the package's rules and how it is tested; the Hyprland
facts the configuration relies on are cited in the code and the tests as F1–F16.

```bash
tests/run-all.sh                  # every gate, one PASS/FAIL/SKIP line each
lua tests/unit/run.lua [filter]   # unit tests (Lua 5.5, no Hyprland needed)
lua tests/golden.lua [--update]   # snapshots of the fixture configs
lua tools/gen-catalog.lua         # regenerate the catalog after editing the JSON
lua tools/check-settings.lua FILE # check a hyprnux/settings.lua as the base reads it
cargo test --manifest-path settings-provider/Cargo.toml   # the Settings utility's tests
```

Packages are built from a commit, never from the working tree, by Hyprnux's packaging tooling from an
exported folder (not part of this repository). hyprnux-hyprland-settings ships signed Settings pages, so its
build needs the Settings signing key or the attestations cached for it, never `makepkg` alone; how to build
without the release key is described by that same tooling.
