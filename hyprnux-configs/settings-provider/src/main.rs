//! `hyprnux-hyprland-settings`: Settings' utility for Hyprnux's Hyprland
//! configuration. It owns the shortcuts: the `shortcuts.d`
//! catalogs, `~/.config/hyprnux/keybinds.json`, the Lua generated from it,
//! and what the running Hyprland reports. Settings reads and saves its
//! Shortcuts page through it; nothing of Hyprland stays in Settings.
//!
//! Commands:
//!
//! - `state`: prints the page's state as JSON ([`state::State`]): the
//!   file, the catalog actions, the rows, what Hyprland reports;
//! - `sync`: after Settings saved `keybinds.json`, writes the Lua files
//!   that changed, reloads Hyprland when one did, prints the outcome and a
//!   fresh state ([`sync`]);
//! - `provider`: protocol 1 of the settings standard for the format
//!   `hyprnux-keybinds`, on standard input and output ([`provider`]);
//! - `window-modes-provider`: protocol 1 for the format
//!   `hyprnux-window-modes`, the desktop modes' data file
//!   `~/.config/hypr/hyprnux/window-modes.lua` ([`window_modes`]); the
//!   Window modes page of this package runs it through a wrapper;
//! - `window-modes reload`: one reload of the Hyprland config, run by the
//!   user unit `hyprnux-window-modes.service` once Settings saved that file
//!   (the same `Compositor::reload` as the `sync` commands), after the copy
//!   of the general mode into the `hyprland` store (`windowModeGeneral`)
//!   ([`window_modes`]);
//! - `window-modes sync-store`: only that copy, without a reload, run once at
//!   the start of the session by the user unit
//!   `hyprnux-window-modes-store.service` ([`window_modes`]);
//! - `window-modes theme-set`, `window-modes effective`,
//!   `window-modes person-clear`, `window-modes person-restore`: the theme
//!   level of the window modes (what an active desktop theme says of the general
//!   mode and the scrolling peek, one level under the person's file),
//!   JSON on standard input and output, one line on standard error and a
//!   non-zero exit code on a failure ([`window_modes`]);
//! - `check-shortcuts [--pages DIR]… [DIR…]`: the `shortcuts.d` catalogs'
//!   consistency report, exit 1 on an error ([`checker`]); with `DIR`s,
//!   only those catalogs; with `--pages`, only those page folders for the
//!   declared categories (by default the installed and the user's pages);
//! - `dump`: the rows in plain text, then the two generated Lua texts.
//!   Read-only.
//!
//! It also owns the input settings and the gestures: the `input`
//! and `gestures` commands write `~/.config/hypr/hyprnux/input.lua` and
//! `gestures.lua` from the `hyprland` store Settings saves, and tell the
//! running session ([`pointing::command`], [`gestures::command`]):
//!
//! - `input state`, `input sync [--whole] [--retry-reload] [--forced ID]…`,
//!   `input preview KEY VALUE`, `input measure start TOUCHPAD PASS`,
//!   `input measure stop TOUCHPAD`, `input take-back ID`;
//! - `gestures state`, `gestures sync [--retry-reload]`.
//!
//! And the workspaces: `special-workspaces` writes
//! `~/.config/hypr/hyprnux/special-workspaces.lua` from the
//! `special-workspaces` store Settings saves and reloads Hyprland
//! ([`special_workspaces::command`]); `workspaces` reads what the
//! workspace pins page shows of Hyprland ([`workspaces::command`]):
//!
//! - `special-workspaces state`,
//!   `special-workspaces sync [--retry-reload] [--apps JSON]`;
//! - `workspaces state [--count N]`.
//!
//! And the default apps' Hyprland part: `apps` writes
//! `~/.config/hypr/hyprnux/settings.lua` from the commands Settings built
//! for each chosen role (checked again here) and the workspace pins of the
//! `hyprland` store, reloads Hyprland, and reads what the base resolved
//! for each role ([`apps::command`]):
//!
//! - `apps state`, `apps sync [--retry-reload] [--command ROLE COMMAND]...`.

mod apps;
mod catalog;
mod checker;
mod combo;
mod compositor;
// `curve` and `gesture_model` are the twins of Settings': copied whole, they carry what
// the pages draw (the graph's formulas, a gesture's shown words, the
// editor's free slots) that only Settings calls. Their dead code is
// Settings' build's to catch, where it's used.
#[allow(dead_code)]
mod curve;
#[cfg(test)]
mod e2e_tests;
mod files;
mod generate;
#[allow(dead_code)]
mod gesture_model;
mod gestures;
mod hypr_session;
mod hyprctl;
mod input_session;
mod live_binds;
mod lua;
mod lua_runtime;
mod marked_lua;
mod model;
mod names;
mod pointing;
mod provider;
mod roots;
mod rows;
mod session;
// The fixture compositor's simulated reload: debug and test builds only.
#[cfg(any(test, debug_assertions))]
mod simulate;
mod special_workspaces;
mod state;
mod sync;
#[cfg(test)]
mod testing;
mod text;
mod update;
mod window_modes;
mod workspaces;
mod xdg;

use std::io::Write;
use std::path::PathBuf;
use std::process::ExitCode;

const USAGE: &str = "usage: hyprnux-hyprland-settings state | sync | provider | window-modes-provider | dump\n       \
                     hyprnux-hyprland-settings check-shortcuts [--pages DIR]... [DIR...]\n       \
                     hyprnux-hyprland-settings input state | input sync [--whole] [--retry-reload] [--forced ID]...\n       \
                     hyprnux-hyprland-settings input preview KEY VALUE | input take-back ID\n       \
                     hyprnux-hyprland-settings input measure start TOUCHPAD 1|2 | input measure stop TOUCHPAD\n       \
                     hyprnux-hyprland-settings gestures state | gestures sync [--retry-reload]\n       \
                     hyprnux-hyprland-settings special-workspaces state\n       \
                     hyprnux-hyprland-settings special-workspaces sync [--retry-reload] [--apps JSON]\n       \
                     hyprnux-hyprland-settings window-modes reload | window-modes sync-store\n       \
                     hyprnux-hyprland-settings window-modes theme-set | window-modes person-restore (JSON on standard input)\n       \
                     hyprnux-hyprland-settings window-modes effective | window-modes person-clear\n       \
                     hyprnux-hyprland-settings workspaces state [--count N]\n       \
                     hyprnux-hyprland-settings apps state | apps sync [--retry-reload] [--command ROLE COMMAND]...";

/// Where `check-shortcuts` reads the pages' categories by default: the
/// installed pages, then the user's.
const SYSTEM_PAGES: &str = "/usr/share/hyprnux/settings.d";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some((command, rest)) = args.split_first() else {
        return usage();
    };
    match (command.as_str(), rest) {
        ("state", []) => print_json(&state::read(&session::Session::from_env())),
        ("sync", []) => print_json(&sync::run(&session::Session::from_env())),
        ("provider", []) => match provider::serve_stdio() {
            Ok(()) => ExitCode::SUCCESS,
            Err(fault) => {
                eprintln!("hyprnux-hyprland-settings: provider: {fault}");
                ExitCode::FAILURE
            }
        },
        ("window-modes-provider", []) => match window_modes::serve_stdio() {
            Ok(()) => ExitCode::SUCCESS,
            Err(fault) => {
                eprintln!("hyprnux-hyprland-settings: window-modes-provider: {fault}");
                ExitCode::FAILURE
            }
        },
        ("window-modes", [word]) if word == "reload" => {
            let answer = window_modes::reload(&input_session::InputSession::from_env());
            let failed = answer.failed();
            let printed = print_json(&answer);
            // A failed reload (or copy of the general mode) fails the unit that ran it (systemd shows it); the next save asks again.
            if failed {
                ExitCode::FAILURE
            } else {
                printed
            }
        }
        ("window-modes", [word]) if word == "sync-store" => {
            let answer = window_modes::sync_store(&input_session::InputSession::from_env());
            let failed = answer.failed();
            let printed = print_json(&answer);
            // Same rule as `reload`: a failed copy is the exit code of the unit's run (its journal says why).
            if failed {
                ExitCode::FAILURE
            } else {
                printed
            }
        }
        ("window-modes", [word]) if word == "theme-set" => {
            let session = input_session::InputSession::from_env();
            answer(
                "theme-set",
                read_stdin().and_then(|input| window_modes::theme_set(&session, &input)),
            )
        }
        ("window-modes", [word]) if word == "effective" => answer(
            "effective",
            window_modes::effective(&input_session::InputSession::from_env()),
        ),
        ("window-modes", [word]) if word == "person-clear" => answer(
            "person-clear",
            window_modes::person_clear(&input_session::InputSession::from_env()),
        ),
        ("window-modes", [word]) if word == "person-restore" => {
            let session = input_session::InputSession::from_env();
            answer(
                "person-restore",
                read_stdin().and_then(|input| window_modes::person_restore(&session, &input)),
            )
        }
        ("window-modes", _) => usage_because("window-modes", "no such window-modes command"),
        ("check-shortcuts", rest) => check_shortcuts(rest),
        ("dump", []) => print_text(&dump()),
        ("input", rest) => match pointing::command::parse(rest) {
            Ok(command) => print_json(&pointing::command::run(
                &command,
                &input_session::InputSession::from_env(),
            )),
            Err(why) => usage_because("input", &why),
        },
        ("gestures", rest) => match gestures::command::parse(rest) {
            Ok(command) => print_json(&gestures::command::run(
                command,
                &input_session::InputSession::from_env(),
            )),
            Err(why) => usage_because("gestures", &why),
        },
        ("special-workspaces", rest) => match special_workspaces::command::parse(rest) {
            Ok(command) => print_json(&special_workspaces::command::run(
                command,
                &input_session::InputSession::from_env(),
            )),
            Err(why) => usage_because("special-workspaces", &why),
        },
        ("workspaces", rest) => match workspaces::command::parse(rest) {
            Ok(command) => print_json(&workspaces::command::run(
                command,
                &input_session::InputSession::from_env(),
            )),
            Err(why) => usage_because("workspaces", &why),
        },
        ("apps", rest) => match apps::command::parse(rest) {
            Ok(command) => print_json(&apps::command::run(
                command,
                &input_session::InputSession::from_env(),
            )),
            Err(why) => usage_because("apps", &why),
        },
        _ => usage(),
    }
}

fn usage() -> ExitCode {
    eprintln!("{USAGE}");
    ExitCode::from(2)
}

/// The usage, then why `command`'s arguments are wrong.
fn usage_because(command: &str, why: &str) -> ExitCode {
    eprintln!("{USAGE}\nhyprnux-hyprland-settings: {command}: {why}");
    ExitCode::from(2)
}

fn print_text(text: &str) -> ExitCode {
    let mut out = std::io::stdout().lock();
    match out.write_all(text.as_bytes()).and_then(|()| out.flush()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("hyprnux-hyprland-settings: stdout: {error}");
            ExitCode::FAILURE
        }
    }
}

/// What a command that takes JSON gives: `value` as one JSON line (exit 0),
/// or one line on standard error and a non-zero exit code.
fn answer(command: &str, value: Result<impl serde::Serialize, String>) -> ExitCode {
    match value {
        Ok(value) => print_json(&value),
        Err(why) => {
            let line = why.replace(['\n', '\r'], " ");
            eprintln!("hyprnux-hyprland-settings: window-modes {command}: {line}");
            ExitCode::FAILURE
        }
    }
}

/// Standard input, bounded ([`window_modes::read_input`]).
fn read_stdin() -> Result<String, String> {
    window_modes::read_input(std::io::stdin().lock())
}

fn print_json(value: &impl serde::Serialize) -> ExitCode {
    let mut text = serde_json::to_string(value).expect("a state always serializes");
    text.push('\n');
    print_text(&text)
}

/// `check-shortcuts [--pages DIR]… [DIR…]`.
fn check_shortcuts(args: &[String]) -> ExitCode {
    let mut pages = Vec::new();
    let mut dirs = Vec::new();
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--pages" => match args.next() {
                Some(dir) => pages.push(PathBuf::from(dir)),
                None => return usage(),
            },
            flag if flag.starts_with("--") => return usage(),
            dir => dirs.push(PathBuf::from(dir)),
        }
    }
    if pages.is_empty() {
        pages.push(PathBuf::from(SYSTEM_PAGES));
        pages.extend(xdg::user_config_dir("settings.d"));
    }
    let roots = if dirs.is_empty() {
        catalog::tiered_paths()
    } else {
        files::in_tier(dirs, files::Tier::Extra)
    };
    let report = checker::check_tiered(&roots, &pages);
    let printed = print_text(&report.to_string());
    if report.has_errors() {
        ExitCode::FAILURE
    } else {
        printed
    }
}

/// The `dump` command: what `state` reads, as text — each row with its
/// exact clashes marked (`[!]`), its texts as their catalog keys
/// ([`text::LiveText::plain`]), then the two Lua texts `sync` would write.
/// Its catalogs come from [`roots::shortcuts_roots`].
fn dump() -> String {
    let session = session::Session::from_env();
    let catalogs = catalog::discover(&roots::shortcuts_roots());
    if session.paths.is_none() {
        return "keybinds.json has no place: this session is refused\n".to_string();
    }
    let file = match session.load() {
        Ok(file) => file,
        Err(error) => return format!("keybinds.json can't be read: {error:?}\n"),
    };
    let live = session.compositor.binds().unwrap_or_default();
    let probe = session.compositor.probe();
    let (generation, failed) = match &probe {
        compositor::Probe::Loaded { generation, failed } => {
            (Some(generation.as_str()), failed.as_slice())
        }
        _ => (None, &[][..]),
    };
    let info = rows::ProbeInfo { generation, failed };
    let reconciled = rows::reconcile(&live, &file, &catalogs, info);
    let mut out = format!("probe: {probe:?}\n\n");
    for (name, group) in [("main", &reconciled.main), ("other", &reconciled.other)] {
        out.push_str(&format!("-- {name} --\n"));
        for row in group {
            let subtitle = row.subtitle.as_ref().map(|s| s.plain()).unwrap_or_default();
            let warning = if row.warning { " [!]" } else { "" };
            out.push_str(&format!(
                "{:<24} {:<28} keys={:?} enabled={:?} {}{}\n",
                row.id,
                row.title.plain(),
                row.keys,
                row.enabled,
                subtitle,
                warning
            ));
        }
    }
    out.push_str("\n-- keybinds.lua --\n");
    out.push_str(&generate::keybinds_lua(&file, &catalogs).0);
    out.push_str("\n-- shortcut-overrides.lua --\n");
    out.push_str(&generate::overrides_lua(&file));
    out
}
