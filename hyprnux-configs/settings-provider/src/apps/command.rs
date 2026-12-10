//! The `apps` commands: the default apps' Hyprland part, over one
//! [`InputSession`]. Each prints one JSON object, `{"version": 1, …}`
//! ([`State`]).
//!
//! - `apps state`: the session, `settings.lua`, and what the base resolved
//!   for each role ([`super::probe`]). Read-only.
//! - `apps sync [--retry-reload] [--command ROLE COMMAND]…`: after Settings
//!   saved the `hyprland` store, writes `settings.lua` from every chosen
//!   role's command and the store's workspace pins (read from disk,
//!   `$XDG_CONFIG_HOME/hyprnux/hyprland.json`, `workspacePins`, as
//!   stored, and `desktopsVertical`, only `true` counts: the file's
//!   `desks_vertical = true`), reloads Hyprland when it changed
//!   ([`super::apply`]), then
//!   prints a fresh [`State`] with its [`Outcome`]. One `--command` per
//!   chosen role, the command as Settings built it from the app's `Exec=`
//!   (each one argument, so no quoting); a role on « Automatic » has none.
//!   Every call names every chosen role: a role left out is written as
//!   « Automatic ». The guard checks each command again (module doc of
//!   [`super`]): an empty one is refused like a blank one, so the role is
//!   left out as on « Automatic » and answered `unsupportedCommand`
//!   (Settings' action names every role, `""` for one without a command,
//!   and reads that answer only for a role it gave a command);
//!   `--retry-reload`: the last reload failed.

use std::collections::BTreeMap;

use serde::Serialize;
use serde_json::Value;

use super::probe::{self, BaseState};
use super::{Report, Request, Seams};
use crate::input_session::{read_data_file, InputSession, WireFile};
use crate::pointing::command::outcome_word;
use crate::special_workspaces::command::WireReload;

/// The version of these answers' shape.
pub const VERSION: u32 = 1;

/// One `apps` command.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Command {
    State,
    Sync {
        retry_reload: bool,
        /// Role → command, as given.
        commands: BTreeMap<String, String>,
    },
}

/// The `apps` command `args`; `Err` says why it's a usage error.
pub fn parse(args: &[String]) -> Result<Command, String> {
    match args.split_first() {
        Some((first, [])) if first == "state" => Ok(Command::State),
        Some((first, rest)) if first == "sync" => parse_sync(rest),
        _ => Err("no such apps command".to_string()),
    }
}

/// `sync`'s options: `--retry-reload` at most once, `--command ROLE
/// COMMAND` at most once per role, in any order.
fn parse_sync(args: &[String]) -> Result<Command, String> {
    let mut retry_reload = false;
    let mut commands = BTreeMap::new();
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--retry-reload" if !retry_reload => retry_reload = true,
            "--command" => {
                let (Some(role), Some(command)) = (args.next(), args.next()) else {
                    return Err("--command takes a role and its command".to_string());
                };
                if commands.insert(role.clone(), command.clone()).is_some() {
                    return Err("a role with two commands".to_string());
                }
            }
            _ => return Err("an unknown or repeated sync option".to_string()),
        }
    }
    Ok(Command::Sync {
        retry_reload,
        commands,
    })
}

/// Runs `command` over `session`: its answer.
pub fn run(command: Command, session: &InputSession) -> Value {
    let answer = match command {
        Command::State => state(session),
        Command::Sync {
            retry_reload,
            commands,
        } => sync(session, commands, retry_reload),
    };
    serde_json::to_value(answer).expect("an answer always serializes")
}

/// `apps state`'s answer (`sync`'s, with its outcome).
///
/// ```json
/// {"version": 1, "inSession": true,
///  "file": {"path": "…/hypr/hyprnux/settings.lua", "exists": true, "foreign": false},
///  "base": {"loaded": true, "roles": {"terminal": {"command": "foot", "source": "default"}, …}},
///  "outcome": {"error": null, "lua": "written", "problem": null,
///              "problems": {"browser": "unsupportedCommand"},
///              "commands": {"terminal": "/usr/bin/kitty"}, "reload": {"error": null}}}
/// ```
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct State {
    pub version: u32,
    /// In a Hyprland session: only then is the file written and the base
    /// asked.
    pub in_session: bool,
    /// `settings.lua`; `null` outside a Hyprland session or refused.
    pub file: Option<WireFile>,
    /// What the base resolved for each role; `null` when there is no
    /// answer (outside a session, refused, failed, a legacy session, a
    /// reply that doesn't fit).
    pub base: Option<WireBase>,
    /// `apps sync`'s own.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub outcome: Option<Outcome>,
}

/// The probe's answer.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct WireBase {
    /// The base is loaded; `false`: its reply was empty, and `roles` too.
    pub loaded: bool,
    /// Every role of the base's `M.ROLES`, by name.
    pub roles: BTreeMap<&'static str, WireRole>,
}

/// One role's line.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct WireRole {
    /// Empty when nothing is installed.
    pub command: String,
    /// `settings`, `default` or `none`.
    pub source: &'static str,
}

impl WireBase {
    fn of(state: BaseState) -> Self {
        match state {
            BaseState::NoBase => Self {
                loaded: false,
                roles: BTreeMap::new(),
            },
            BaseState::Loaded(roles) => Self {
                loaded: true,
                roles: roles
                    .into_iter()
                    .map(|(role, state)| {
                        let line = WireRole {
                            command: state.command,
                            source: state.source.word(),
                        };
                        (role, line)
                    })
                    .collect(),
            },
        }
    }
}

/// What one `apps sync` did.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Outcome {
    /// Why nothing was applied: the `hyprland` store can't be read
    /// (`refused`, `unreadable`, `invalidJson`): its pins are unknown, so
    /// the file is left as it is.
    pub error: Option<&'static str>,
    /// `settings.lua`: `written`, `unchanged`, `noBase` (no file, and the
    /// base isn't there to read one), `noSession` (outside a Hyprland
    /// session: neither read nor written); `null` on a problem or an
    /// error.
    pub lua: Option<&'static str>,
    /// The file's problem, every chosen role's and the pins'
    /// ([`super::FileProblem::code`]: `foreignFile`, `writeFailed`,
    /// `noHome`, `reloadFailed`).
    pub problem: Option<&'static str>,
    /// Each role whose command the guard refused, with
    /// [`super::UNSUPPORTED_COMMAND`]: left out of the file.
    pub problems: BTreeMap<String, &'static str>,
    /// Each role's command, exactly as the file holds it.
    pub commands: BTreeMap<&'static str, String>,
    /// The reload, when one was asked; `null`: none was (a reload still
    /// due stays due: pass `--retry-reload` next time).
    pub reload: Option<WireReload>,
}

impl Outcome {
    fn of(report: &Report) -> Self {
        Self {
            error: None,
            lua: match report.lua {
                Ok(Some(outcome)) => Some(outcome_word(outcome)),
                Ok(None) => Some("noSession"),
                Err(_) => None,
            },
            problem: report.file_problem().map(super::FileProblem::code),
            problems: report
                .refused
                .iter()
                .map(|role| (role.clone(), super::UNSUPPORTED_COMMAND))
                .collect(),
            commands: report.commands.clone(),
            reload: report.reload.as_ref().map(|done| WireReload {
                error: done.clone().err(),
            }),
        }
    }

    fn error(error: &'static str) -> Self {
        Self {
            error: Some(error),
            ..Self::default()
        }
    }
}

fn state(session: &InputSession) -> State {
    State {
        version: VERSION,
        in_session: session.in_session,
        file: session
            .lua_home()
            .map(|home| read_data_file(&super::path(&home), super::MARKER).0),
        base: probe::read(&session.compositor, session.in_session).map(WireBase::of),
        outcome: None,
    }
}

/// `apps sync`: the apply, then the state read again (the probe follows
/// the reload).
fn sync(session: &InputSession, commands: BTreeMap<String, String>, retry_reload: bool) -> State {
    let outcome = match session.store() {
        Err(error) => Outcome::error(error),
        Ok(store) => {
            let request = Request {
                commands,
                pins: store[crate::workspaces::STORE_KEY].clone(),
                desktops_vertical: crate::input_session::desktops_vertical_of(&store),
                retry_reload,
            };
            let seams: Seams = session.apps_seams();
            Outcome::of(&super::apply(&seams, &request))
        }
    };
    State {
        outcome: Some(outcome),
        ..state(session)
    }
}
