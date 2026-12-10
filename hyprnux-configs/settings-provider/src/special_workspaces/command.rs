//! The `special-workspaces` commands: the state of the file the
//! engine owns, and the apply Settings' `specialWorkspaces` source ran for
//! it, over one [`InputSession`]. Each prints one JSON object,
//! `{"version": 1, …}` ([`State`]).
//!
//! - `special-workspaces state`: the session and `special-workspaces.lua`.
//! - `special-workspaces sync [--retry-reload] [--apps JSON]`: after
//!   Settings saved the `special-workspaces` store, writes
//!   `special-workspaces.lua` from it (read from disk,
//!   `$XDG_CONFIG_HOME/hyprnux/special-workspaces.json`) and reloads
//!   Hyprland when it changed ([`super::apply`]); prints a fresh [`State`]
//!   with its [`Outcome`]. `--retry-reload`: the last reload failed.
//!   `--apps`: the words each app a workspace lists runs, as Settings
//!   resolved them, one JSON object `{"<desktop-file id>": ["word", …]}`
//!   (anything but a list of strings: that app can't be started). Without
//!   it, a store whose workspaces list an app writes nothing
//!   (`appsUnknown`): Settings applies nothing either while its app
//!   catalog hasn't loaded. Never the shortcut catalog: Settings writes
//!   it.

use std::collections::BTreeMap;

use serde::Serialize;
use serde_json::Value;

use super::{lua, Model, Report, STORE_FILE};
use crate::input_session::{read_data_file, InputSession, WireFile};
use crate::pointing::command::outcome_word;

/// The version of these answers' shape.
pub const VERSION: u32 = 1;

/// The words each app runs, by desktop-file id; `None`: it can't be
/// started.
pub type Apps = BTreeMap<String, Option<Vec<String>>>;

/// One `special-workspaces` command.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Command {
    State,
    Sync {
        retry_reload: bool,
        /// `None`: no `--apps` given.
        apps: Option<Apps>,
    },
}

/// The `special-workspaces` command `args`; `Err` says why it's a usage
/// error.
pub fn parse(args: &[String]) -> Result<Command, String> {
    match args.split_first() {
        Some((first, [])) if first == "state" => Ok(Command::State),
        Some((first, rest)) if first == "sync" => parse_sync(rest),
        _ => Err("no such special-workspaces command".to_string()),
    }
}

/// `sync`'s options, each at most once, in any order.
fn parse_sync(args: &[String]) -> Result<Command, String> {
    let mut retry_reload = false;
    let mut apps = None;
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--retry-reload" if !retry_reload => retry_reload = true,
            "--apps" if apps.is_none() => {
                let text = args.next().ok_or("--apps takes a JSON object")?;
                apps = Some(parse_apps(text)?);
            }
            _ => return Err("an unknown or repeated sync option".to_string()),
        }
    }
    Ok(Command::Sync { retry_reload, apps })
}

/// `--apps`' value: a JSON object, each value the app's words (a list of
/// strings) or anything else for an app that can't be started.
fn parse_apps(text: &str) -> Result<Apps, String> {
    let Ok(Value::Object(entries)) = serde_json::from_str::<Value>(text) else {
        return Err("--apps takes a JSON object".to_string());
    };
    Ok(entries
        .into_iter()
        .map(|(id, words)| {
            let words = serde_json::from_value::<Vec<String>>(words).ok();
            (id, words)
        })
        .collect())
}

/// Runs `command` over `session`: its answer.
pub fn run(command: Command, session: &InputSession) -> Value {
    let answer = match command {
        Command::State => state(session),
        Command::Sync { retry_reload, apps } => sync(session, apps.as_ref(), retry_reload),
    };
    serde_json::to_value(answer).expect("an answer always serializes")
}

/// `special-workspaces state`'s answer (`sync`'s, with its outcome).
///
/// ```json
/// {"version": 1, "inSession": true,
///  "file": {"path": "…/hypr/hyprnux/special-workspaces.lua", "exists": true, "foreign": false},
///  "outcome": {"error": null, "lua": "written", "problem": null, "reload": {"error": null}}}
/// ```
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct State {
    pub version: u32,
    /// In a Hyprland session: only then is the file written.
    pub in_session: bool,
    /// `special-workspaces.lua`; `null` outside a Hyprland session or
    /// refused.
    pub file: Option<WireFile>,
    /// `special-workspaces sync`'s own.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub outcome: Option<Outcome>,
}

/// What one `special-workspaces sync` did.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Outcome {
    /// Why nothing was applied: the store can't be read (`refused`,
    /// `unreadable`, `invalidJson`), holds another `version`
    /// (`otherVersion`: the file is left as it is), or lists an app
    /// without `--apps` (`appsUnknown`).
    pub error: Option<&'static str>,
    /// `special-workspaces.lua`: `written`, `unchanged`, `noBase`; `null`
    /// on a problem or an error.
    pub lua: Option<&'static str>,
    /// The page's `problem` ([`super::Problem::code`]: `noBase`,
    /// `foreignFile`, `writeFailed`, `noHome`, `reloadFailed`).
    pub problem: Option<&'static str>,
    /// The reload, when one was asked; `null`: none was (a reload still
    /// due stays due: pass `--retry-reload` next time).
    pub reload: Option<WireReload>,
}

/// How a reload went.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct WireReload {
    /// Why it failed; `null`: it didn't.
    pub error: Option<String>,
}

impl Outcome {
    fn of(report: &Report) -> Self {
        Self {
            error: None,
            lua: report.lua.ok().map(outcome_word),
            problem: report.problem().map(super::Problem::code),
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
            .map(|home| read_data_file(&lua::path(&home), lua::MARKER).0),
        outcome: None,
    }
}

/// `special-workspaces sync`.
fn sync(session: &InputSession, apps: Option<&Apps>, retry_reload: bool) -> State {
    let outcome = match session
        .read_store(STORE_FILE)
        .map(|root| Model::from_store(&root))
    {
        Err(error) => Outcome::error(error),
        Ok(None) => Outcome::error("otherVersion"),
        Ok(Some(model)) if model.lists_apps() && apps.is_none() => Outcome::error("appsUnknown"),
        Ok(Some(model)) => {
            let words_of = |id: &str| apps.and_then(|apps| apps.get(id).cloned().flatten());
            let seams = session.special_workspaces_seams(session.base());
            Outcome::of(&super::apply(&seams, &model, &words_of, retry_reload))
        }
    };
    State {
        outcome: Some(outcome),
        ..state(session)
    }
}
