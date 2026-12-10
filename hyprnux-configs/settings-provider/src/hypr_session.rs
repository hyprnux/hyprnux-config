//! What the input engine asks of the running session: the seam its applies
//! go through (`hyprnux-settings`' `locale::apply::SessionCommands`, the
//! three calls the pointing and gestures engine makes), the reload that
//! keeps the screen's zoom (its `reload_hyprland_keeping_zoom`), and the
//! question that says whether the Hyprnux base is loaded (its
//! `presence::BASE_LUA`). Taken over with the pointing and gestures engine.
//!
//! [`crate::compositor::Compositor`] implements [`SessionCommands`]: `Real`
//! through `crate::hyprctl::run_hyprctl`, `Fixture` answering from its
//! canned replies (`crate::compositor::FixtureCommands`), `Refuse`
//! refusing everything.

use crate::hyprctl::HYPRCTL;

/// The `hyprctl repl` question whose `true` says the Hyprnux base is
/// loaded in the running session (`hyprnux-settings`' `presence::BASE_LUA`,
/// a transitional twin until Settings asks through this utility).
pub const BASE_LUA: &str = "return hyprnux ~= nil and hyprnux.lib ~= nil";

/// Whether the running session loaded the Hyprnux base, as Settings'
/// `presence` asks it (`ask_base`, `parse_base_reply`): [`BASE_LUA`]
/// through `commands`, asked once more at once when the call fails or its
/// reply reads neither `true` nor `false`/`nil`; `false` when no reply
/// reads yes (no session, a refused or failed call included).
pub fn base_present(commands: &dyn SessionCommands) -> bool {
    for _ in 0..2 {
        let reply = commands.output(&argv(&[HYPRCTL, "repl"], [BASE_LUA.to_string()]));
        match reply.as_deref().map(str::trim) {
            Ok("true") => return true,
            Ok("false" | "nil") => return false,
            _ => continue,
        }
    }
    false
}

/// The session's commands, each an `argv` whose first word is
/// [`HYPRCTL`]: `hyprctl repl <chunk>`, `hyprctl eval <chunk>`,
/// `hyprctl getoption … -j`, `hyprctl reload`.
pub trait SessionCommands: Send + Sync {
    /// Runs `argv`; what it printed is dropped.
    fn run(&self, argv: &[String]) -> Result<(), String>;

    /// Runs `argv` and returns what it printed. Nothing runs outside a
    /// Hyprland session ([`Self::reaches_hyprland`]).
    fn output(&self, argv: &[String]) -> Result<String, String>;

    /// Whether a Hyprland session is there to reload.
    fn reaches_hyprland(&self) -> bool;
}

/// The cursor's zoom of the running session (`cursor:zoom_factor`), as
/// `hyprctl getoption -j` gives it; `None` when it can't be read.
fn zoom_factor(commands: &dyn SessionCommands) -> Option<f64> {
    let reply = commands
        .output(&argv(
            &[HYPRCTL, "getoption", "cursor:zoom_factor", "-j"],
            [],
        ))
        .ok()?;
    let value: serde_json::Value = serde_json::from_str(reply.trim()).ok()?;
    value["float"]
        .as_f64()
        .or_else(|| value["int"].as_f64())
        .filter(|zoom| zoom.is_finite())
}

/// One `hyprctl reload` through `commands`: Hyprland reads its config
/// again, every file it loads included (the account's `locale.lua`, the
/// computer's keyboard file, `input.lua`), keeping the screen's zoom: a
/// reload puts the cursor's zoom back to the configuration's, so a zoom
/// above 1 read just before is set again right after (`hyprctl repl`, a
/// number only). A zoom a gesture made on one screen alone is not kept.
/// Outside a Hyprland session there's nothing to reload (it reads them
/// when it next starts), so that's no error.
pub fn reload_hyprland_keeping_zoom(commands: &dyn SessionCommands) -> Result<(), String> {
    if !commands.reaches_hyprland() {
        return Ok(());
    }
    let zoom = zoom_factor(commands);
    commands.run(&argv(&[HYPRCTL, "reload"], []))?;
    match zoom {
        Some(zoom) if zoom > 1.0 && zoom <= 100.0 => {
            let zoom = (zoom * 10000.0).round() / 10000.0;
            let zoom = crate::lua_runtime::runtime_field(
                "zoom_factor",
                crate::lua_runtime::RuntimeValue::Number(zoom),
            )
            .map_err(|error| error.to_string())?;
            let chunk = format!("hl.config({{ cursor = {{ {zoom} }} }})");
            commands
                .output(&argv(&[HYPRCTL, "repl"], [chunk]))
                .map(|_| ())
        }
        _ => Ok(()),
    }
}

fn argv(parts: &[&str], tail: impl IntoIterator<Item = String>) -> Vec<String> {
    parts
        .iter()
        .map(|part| part.to_string())
        .chain(tail)
        .collect()
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;
    use crate::compositor::{Compositor, FixtureCommands};

    /// A fake compositor answering from `commands` (Settings' `Recorder`).
    fn fake(commands: FixtureCommands) -> Compositor {
        Compositor::fixture(PathBuf::new(), true).with_commands(commands)
    }

    /// The reload on its own (what follows a save of the computer's
    /// keyboard): in a session, the zoom read then one `hyprctl reload`;
    /// nothing outside one, and an error where commands are refused (a
    /// test, a QA run) or fail.
    #[test]
    fn a_reload_alone_runs_one_hyprctl_reload_in_a_session_only() {
        let recorder = fake(FixtureCommands::default());
        assert_eq!(reload_hyprland_keeping_zoom(&recorder), Ok(()));
        assert_eq!(
            recorder.command_log(),
            [
                vec![HYPRCTL, "getoption", "cursor:zoom_factor", "-j"],
                vec![HYPRCTL, "reload"]
            ]
        );
        assert_eq!(recorder.reload_count(), 1);
        assert!(reload_hyprland_keeping_zoom(&Compositor::Refuse).is_err());
        let failing = fake(FixtureCommands {
            fail: Some(HYPRCTL.to_string()),
            ..FixtureCommands::default()
        });
        assert!(reload_hyprland_keeping_zoom(&failing).is_err());
    }

    /// A reload that keeps the zoom: the zoom read first, the reload, then
    /// the zoom set again when it was above 1; nothing more at 1, nothing
    /// when it can't be read, nothing outside a session.
    #[test]
    fn a_reload_keeping_the_zoom_sets_it_again_after() {
        let run = |reply: &str| {
            let recorder = fake(FixtureCommands {
                replies: vec![("getoption".into(), reply.into())],
                ..FixtureCommands::default()
            });
            let done = reload_hyprland_keeping_zoom(&recorder);
            (done, recorder.command_log())
        };
        let getoption = vec![HYPRCTL, "getoption", "cursor:zoom_factor", "-j"];
        let (done, log) =
            run("{\"option\": \"cursor:zoom_factor\", \"float\": 2.5, \"set\": true}");
        assert_eq!(done, Ok(()));
        assert_eq!(
            log,
            [
                getoption.clone(),
                vec![HYPRCTL, "reload"],
                vec![
                    HYPRCTL,
                    "repl",
                    "hl.config({ cursor = { zoom_factor = 2.5 } })"
                ],
            ]
        );
        for reply in ["{\"float\": 1.0}", "not json", "{\"float\": 1e9}"] {
            let (done, log) = run(reply);
            assert_eq!(done, Ok(()), "{reply}");
            assert_eq!(log, [getoption.clone(), vec![HYPRCTL, "reload"]], "{reply}");
        }
        let outside = fake(FixtureCommands {
            no_hyprland: true,
            ..FixtureCommands::default()
        });
        assert_eq!(reload_hyprland_keeping_zoom(&outside), Ok(()));
        assert!(outside.command_log().is_empty());
        assert!(reload_hyprland_keeping_zoom(&Compositor::Refuse).is_err());
    }

    /// The fake compositor holds a zoom: a reload puts it back to 1, and
    /// the reload that keeps it leaves it where it was.
    #[test]
    fn the_fake_compositor_keeps_its_zoom_through_the_reload() {
        let zoomed = fake(FixtureCommands {
            zoom: Some(2.5),
            ..FixtureCommands::default()
        });
        assert_eq!(reload_hyprland_keeping_zoom(&zoomed), Ok(()));
        assert_eq!(zoomed.fixture_commands().zoom, Some(2.5));
        assert_eq!(zoomed.command_log().len(), 3);
        crate::hypr_session::SessionCommands::run(&zoomed, &argv(&[HYPRCTL, "reload"], []))
            .unwrap();
        assert_eq!(zoomed.fixture_commands().zoom, Some(1.0), "a bare reload");
        assert_eq!(zoomed.reload_count(), 2);
    }

    /// The base is there when the session says `true`; asked again once
    /// on an unreadable reply; absent on `false`, `nil`, a refusal, no
    /// session or two unreadable replies.
    #[test]
    fn the_base_is_present_only_on_a_true_reply() {
        let asked = |reply: &str| {
            let recorder = fake(FixtureCommands {
                replies: vec![("hyprnux.lib".into(), reply.into())],
                ..FixtureCommands::default()
            });
            (base_present(&recorder), recorder.command_log().len())
        };
        assert_eq!(asked("true\n"), (true, 1));
        assert_eq!(asked("false"), (false, 1));
        assert_eq!(asked("nil"), (false, 1));
        assert_eq!(asked("error: boom"), (false, 2));
        assert!(!base_present(&Compositor::Refuse));
        let outside = fake(FixtureCommands {
            no_hyprland: true,
            replies: vec![("hyprnux.lib".into(), "true".into())],
            ..FixtureCommands::default()
        });
        assert!(!base_present(&outside));
        assert_eq!(
            fake(FixtureCommands::default()).command_log(),
            Vec::<Vec<String>>::new()
        );
    }
}
