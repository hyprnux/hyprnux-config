//! The `workspaces` command: what Settings' `workspacePins` source
//! served, read over one [`InputSession`]. It prints one JSON object,
//! `{"version": 1, …}` ([`State`]).
//!
//! - `workspaces state [--count N]`: the stored pins' problems, the
//!   effective rules of the person's own config that name another screen
//!   than the stored pin, and the automatic spread of the bar's `N`
//!   workspaces (1 to 99, [`super::DEFAULT_COUNT`] by default: Settings
//!   reads `bar.workspaceCount` from the `shell` store and passes it).
//!   Read-only: the pins are written to `settings.lua` with the default
//!   apps.

use std::collections::BTreeMap;

use serde::Serialize;
use serde_json::Value;

use super::outputs::parse_monitors;
use super::rules;
use crate::input_session::InputSession;

/// The version of this answer's shape.
pub const VERSION: u32 = 1;

/// One `workspaces` command.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Command {
    State { count: u8 },
}

/// The `workspaces` command `args`; `Err` says why it's a usage error.
pub fn parse(args: &[String]) -> Result<Command, String> {
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    match words.as_slice() {
        ["state"] => Ok(Command::State {
            count: super::DEFAULT_COUNT,
        }),
        ["state", "--count", count] => rules::workspace_id(count)
            .map(|count| Command::State { count })
            .ok_or_else(|| "--count takes a number from 1 to 99".to_string()),
        _ => Err("no such workspaces command".to_string()),
    }
}

/// Runs `command` over `session`: its answer.
pub fn run(command: Command, session: &InputSession) -> Value {
    let Command::State { count } = command;
    serde_json::to_value(state(session, count)).expect("an answer always serializes")
}

/// `workspaces state`'s answer. Every map is keyed by workspace id.
///
/// ```json
/// {"version": 1, "inSession": true, "error": null,
///  "pins": {"2": "virtual"},
///  "rules": {"1": "eDP-1"},
///  "elsewhere": {"1": "eDP-1"},
///  "spread": {"1": "desc:Samsung Display Corp. 0x4202", "2": "…"}}
/// ```
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct State {
    pub version: u32,
    /// In a Hyprland session: only then are Hyprland's rules and screens
    /// read.
    pub in_session: bool,
    /// Why the `hyprland` store can't be read (`refused`, `unreadable`,
    /// `invalidJson`): no pin is known then.
    pub error: Option<&'static str>,
    /// Each stored pin that names a screen (not `""`, not `null`) but is
    /// refused, with why ([`rules::PinProblem::code`]): it is left out of
    /// `settings.lua`. Settings' `pin.<n>.problem`.
    pub pins: BTreeMap<u8, &'static str>,
    /// The screen each workspace's effective Hyprland rule names
    /// (`hyprctl workspacerules -j`); `null` while not known (outside a
    /// session, or an answer that doesn't fit).
    pub rules: Option<BTreeMap<u8, String>>,
    /// Of `rules`, each one naming another screen than the valid stored
    /// pin (or one while none is stored): the person's own config pins
    /// it, and wins. The screen as a person reads it
    /// ([`rules::screen_label`]). Settings' `rule.<n>.elsewhere` and
    /// `rule.<n>.screen`; `null` with `rules`.
    pub elsewhere: Option<BTreeMap<u8, String>>,
    /// The spread of workspaces `1..=count` over the connected screens
    /// ([`rules::spread`]); `null` when there is nothing to spread over.
    /// Beyond `count`, Settings' `spread.<n>` is the stored pin as it is.
    pub spread: Option<BTreeMap<u8, String>>,
}

fn state(session: &InputSession, count: u8) -> State {
    let (error, stored) = match session.store() {
        Ok(store) => (None, store[super::STORE_KEY].clone()),
        Err(error) => (Some(error), Value::Null),
    };
    let pins = rules::stored_of(&stored)
        .into_iter()
        .filter(|(_, value)| !value.is_null() && value.as_str() != Some(""))
        .filter_map(|(id, value)| Some((id, rules::pin_problem(&value)?.code())))
        .collect();
    let valid = rules::pins_of(&stored);
    let effective = session
        .in_session
        .then(|| session.compositor.workspace_rules().ok())
        .flatten()
        .and_then(|json| rules::rule_monitors(&json));
    let elsewhere = effective.as_ref().map(|effective| {
        effective
            .iter()
            .filter(|(id, monitor)| valid.get(id) != Some(*monitor))
            .map(|(id, monitor)| (*id, rules::screen_label(monitor).to_string()))
            .collect()
    });
    let outputs = session
        .in_session
        .then(|| session.compositor.monitors().ok())
        .flatten()
        .map(|json| parse_monitors(&json))
        .unwrap_or_default();
    State {
        version: VERSION,
        in_session: session.in_session,
        error,
        pins,
        rules: effective,
        elsewhere,
        spread: rules::spread(&outputs, count),
    }
}

#[cfg(test)]
mod tests {
    use std::path::{Path, PathBuf};

    use serde_json::json;

    use super::*;
    use crate::compositor::{Compositor, FixtureCommands};
    use crate::input_session::tests::{fake, session};
    use crate::input_session::STORE_FILE;
    use crate::workspaces::rules::tests::RULES_FIXTURE;

    const INTERNAL: &str = "desc:Samsung Display Corp. 0x4202";
    const DELL: &str = "desc:Dell Inc. DELL U2725QE 12MQC84";

    /// `hyprctl monitors all -j`: the laptop's panel and the Dell, side by
    /// side, and a bench's headless output.
    const MONITORS: &str = r#"[
        {"id": 0, "name": "eDP-1", "description": "Samsung Display Corp. 0x4202",
         "width": 3840, "height": 2400, "x": 0, "y": 0, "mirrorOf": "none"},
        {"id": 1, "name": "DP-6", "description": "Dell Inc. DELL U2725QE 12MQC84",
         "width": 3840, "height": 2160, "x": 2400, "y": 0, "mirrorOf": "none"},
        {"id": 2, "name": "HEADLESS-1", "description": "", "width": 1920, "height": 1080,
         "x": 9000, "y": 0}
    ]"#;

    fn words(args: &[&str]) -> Vec<String> {
        args.iter().map(|arg| arg.to_string()).collect()
    }

    fn write_store(config: &Path, pins: Value) {
        std::fs::create_dir_all(config.join("hyprnux")).unwrap();
        std::fs::write(
            config.join("hyprnux").join(STORE_FILE),
            json!({ "workspacePins": pins }).to_string(),
        )
        .unwrap();
    }

    #[test]
    fn the_command_takes_a_count_from_1_to_99() {
        assert_eq!(parse(&words(&["state"])), Ok(Command::State { count: 10 }));
        assert_eq!(
            parse(&words(&["state", "--count", "3"])),
            Ok(Command::State { count: 3 })
        );
        for bad in [
            &["state", "--count", "0"][..],
            &["state", "--count", "100"],
            &["state", "--count", "03"],
            &["state", "--count"],
            &["state", "extra"],
            &["sync"],
            &[],
        ] {
            assert!(parse(&words(bad)).is_err(), "{bad:?}");
        }
    }

    /// In a session: the problems of the pins stored, the rules of the
    /// person's own config that disagree with them, the spread over the
    /// two real screens; both reads went through the seam.
    #[test]
    fn the_state_reads_the_pins_the_rules_and_the_screens() {
        let dir = crate::testing::test_dir("workspaces-state");
        let config = dir.path();
        write_store(
            config,
            json!({ "1": INTERNAL, "2": "HEADLESS-1", "3": "", "4": 7, "6": DELL }),
        );
        let compositor = fake(&[
            ("workspacerules", RULES_FIXTURE),
            ("monitors all", MONITORS),
        ]);
        let session = session(config, compositor, None);
        let answer = run(Command::State { count: 4 }, &session);
        assert_eq!(
            answer,
            json!({
                "version": 1,
                "inSession": true,
                "error": null,
                "pins": { "2": "virtual", "4": "shape" },
                "rules": { "1": "eDP-1", "6": DELL },
                "elsewhere": { "1": "eDP-1" },
                "spread": { "1": INTERNAL, "2": INTERNAL, "3": DELL, "4": DELL },
            })
        );
        let asked: Vec<String> = session
            .compositor
            .command_log()
            .iter()
            .map(|argv| argv.join(" "))
            .collect();
        assert_eq!(
            asked,
            [
                "/usr/bin/hyprctl workspacerules -j",
                "/usr/bin/hyprctl monitors all -j"
            ]
        );
    }

    /// Answers that don't fit are no answer: the rules unknown, nothing to
    /// spread over.
    #[test]
    fn answers_that_do_not_fit_leave_the_rules_unknown() {
        let dir = crate::testing::test_dir("workspaces-bad-answers");
        let session = session(
            dir.path(),
            fake(&[("workspacerules", "not json"), ("monitors all", "{}")]),
            None,
        );
        let answer = run(Command::State { count: 10 }, &session);
        assert_eq!(answer["rules"], json!(null));
        assert_eq!(answer["elsewhere"], json!(null));
        assert_eq!(answer["spread"], json!(null));
        assert_eq!(answer["pins"], json!({}));
        assert_eq!(answer["error"], json!(null), "no store reads as {{}}");
    }

    /// Outside a Hyprland session nothing is asked of Hyprland; a refused
    /// session reads no store either.
    #[test]
    fn outside_a_session_nothing_is_asked() {
        let dir = crate::testing::test_dir("workspaces-outside");
        let config = dir.path();
        write_store(config, json!({ "5": "desc:" }));
        let outside = session(
            config,
            Compositor::fixture(PathBuf::new(), true).with_commands(FixtureCommands {
                no_hyprland: true,
                ..FixtureCommands::default()
            }),
            None,
        );
        let answer = run(Command::State { count: 10 }, &outside);
        assert_eq!(answer["inSession"], json!(false));
        assert_eq!(answer["pins"], json!({ "5": "description" }));
        assert_eq!(answer["rules"], json!(null));
        assert_eq!(answer["spread"], json!(null));
        assert!(outside.compositor.command_log().is_empty());

        let refused = InputSession::of(crate::session::Session {
            compositor: Compositor::Refuse,
            paths: None,
            shortcuts_dirs: Vec::new(),
        });
        let answer = run(Command::State { count: 10 }, &refused);
        assert_eq!(answer["error"], json!("refused"));
        assert_eq!(answer["pins"], json!({}));
        assert_eq!(answer["rules"], json!(null));
    }
}
