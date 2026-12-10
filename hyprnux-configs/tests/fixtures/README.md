# Test fixture homes (synthetic)

Each directory is a `$HOME` with a `.config/hypr/` tree. None of them is a copy of a real
config, and none may become one: real configs hold secrets. The tests write the entry file
(`~/.config/hypr/hyprland.lua`, one `require` of this package's `hyprland/hyprland.lua`) at run
time, so the fixtures work from any checkout.

| Fixture | What it covers |
|---|---|
| `empty` (no directory) | a fresh install: nothing in `~/.config/hypr` |
| `user-shaped` | a migrated personal setup: `custom.lua` requiring `custom/*.lua` (the optional ones through `pcall`, one of them absent), special workspaces, unbinds, a submap, a display tool's `monitors.lua`, Settings' `hyprnux/display.lua` (same output as `general.lua`/`monitors.lua`, to check the layer 4 vs layer 5 merge order), Settings' other files |
| `broken` | a failing nested module, a code-carrying data file, a failing `custom.lua`; `expect` lists what must be reported |
| `generated` | every Settings-generated file: colors, settings (apps, rules_off, window_classes), shortcut overrides, keybinds, display (the Displays page's monitor layout), locale (the account's language and formats); and desktop fonts, which the base does not load yet (the shell still does), so its golden has no font key |

`tests/golden.lua` runs each one in hyprsim and compares with `tests/golden/<name>.json`;
`tests/verify-config.sh` runs each one through `Hyprland --verify-config`.
