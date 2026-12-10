//! The `gestures` commands: the state the gestures engine owns,
//! and the apply Settings' `gestures` source ran, over one
//! [`InputSession`]. Each prints one JSON object, `{"version": 1, …}`.
//!
//! - `gestures state`: [`State`]: the session, `gestures.lua`, the files
//!   of the person's config or of a package that call `hl.gesture` or set
//!   an option of the file. Not the page's rows: Settings builds those
//!   from the store itself (decision of 2026-11-24).
//! - `gestures sync [--retry-reload]`: after Settings saved the `hyprland`
//!   store, writes `gestures.lua` from its `gestures` object (read from
//!   disk) and has the session take it ([`super::apply`]); prints a fresh
//!   [`State`] with its [`Outcome`]. `--retry-reload`: the last reload
//!   failed.

use std::collections::BTreeMap;

use serde::Serialize;
use serde_json::Value;

use super::lua::{self, GesturesLua};
use super::{Callers, Content, Report, Session, STORE_PREFIX};
use crate::gesture_model::{self as model, Conflict, Gesture, Known, Touchpad};
use crate::input_session::{read_data_file, touchpad_of, vertical_axis_of, InputSession, WireFile};
use crate::pointing::command::outcome_word;

/// The version of these answers' shape.
pub const VERSION: u32 = 1;

/// The store's `gestures` key that holds the list (Settings' `LIST_KEY`).
const LIST: &str = "list";

/// One `gestures` command.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Command {
    State,
    Sync { retry_reload: bool },
}

/// The `gestures` command `args`; `Err` says why it's a usage error.
pub fn parse(args: &[String]) -> Result<Command, String> {
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    match words.as_slice() {
        ["state"] => Ok(Command::State),
        ["sync"] => Ok(Command::Sync {
            retry_reload: false,
        }),
        ["sync", "--retry-reload"] => Ok(Command::Sync { retry_reload: true }),
        _ => Err("no such gestures command".to_string()),
    }
}

/// Runs `command` over `session`: its answer.
pub fn run(command: Command, session: &InputSession) -> Value {
    let callers = session.callers(&session.scan());
    let answer = match command {
        Command::State => state(session, &callers),
        Command::Sync { retry_reload } => sync(session, callers, retry_reload),
    };
    serde_json::to_value(answer).expect("an answer always serializes")
}

/// `gestures state`'s answer (`gestures sync`'s, with its outcome).
///
/// ```json
/// {"version": 1, "inSession": true,
///  "file": {"path": "…/hypr/hyprnux/gestures.lua", "exists": false, "foreign": false},
///  "callers": {"gestures": null, "options": {"swipe.distance": "custom.lua"}}}
/// ```
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct State {
    pub version: u32,
    /// In a Hyprland session: only then are the person's files read and
    /// `gestures.lua` written.
    pub in_session: bool,
    /// `gestures.lua`; `null` outside a Hyprland session or refused.
    pub file: Option<WireFile>,
    pub callers: WireCallers,
    /// `gestures sync`'s own.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub outcome: Option<Outcome>,
}

/// What the person's config and the packages' files do with the gestures.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct WireCallers {
    /// The file of the person's config, or of a package, that calls
    /// `hl.gesture`: an apply is then one reload.
    pub gestures: Option<String>,
    /// Each option of `gestures.lua` (`swipe.distance`) a file of the
    /// person's config sets, with that file.
    pub options: BTreeMap<&'static str, String>,
}

impl WireCallers {
    fn of(callers: &Callers) -> Self {
        Self {
            gestures: callers.gestures.clone(),
            options: callers
                .options
                .iter()
                .map(|(option, file)| (*option, file.clone()))
                .collect(),
        }
    }
}

/// What one `gestures sync` did.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Outcome {
    /// Why nothing was applied: the store can't be read (`refused`,
    /// `unreadable`, `invalidJson`).
    pub error: Option<&'static str>,
    /// `gestures.lua`: `written`, `unchanged`, `noBase`; `null` on a
    /// problem.
    pub lua: Option<&'static str>,
    /// The page's `problem` (`noBase`, `foreignFile`, `writeFailed`,
    /// `noHome`, `duplicate`, `reloadFailed`, `refused`, `unexpected`).
    pub problem: Option<&'static str>,
    /// What `apply()` refused, or the answer that wasn't one.
    pub problems: Vec<String>,
    /// How the session was told; `null`: it wasn't.
    pub session: Option<WireSession>,
}

/// How the session was told.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum WireSession {
    /// `apply()` ran (what it refused is in `problems`).
    Applied,
    /// A reload; `error`: it failed (pass `--retry-reload` next time).
    Reloaded { error: Option<String> },
    /// An answer that is no `apply()` answer (in `problems`).
    Unexpected,
}

impl Outcome {
    fn of(report: &Report) -> Self {
        Self {
            error: None,
            lua: report.lua.ok().map(outcome_word),
            problem: report.problem().map(super::Problem::code),
            problems: report.refused(),
            session: report.session.as_ref().map(|session| match session {
                Session::Applied(_) => WireSession::Applied,
                Session::Reloaded(done) => WireSession::Reloaded {
                    error: done.clone().err(),
                },
                Session::Unexpected(_) => WireSession::Unexpected,
            }),
        }
    }
}

fn state(session: &InputSession, callers: &Callers) -> State {
    State {
        version: VERSION,
        in_session: session.in_session,
        file: session
            .lua_home()
            .map(|home| read_data_file(&lua::path(&home), lua::MARKER).0),
        callers: WireCallers::of(callers),
        outcome: None,
    }
}

/// What the store's `gestures` object `root` has written (Settings'
/// `GesturesState::content`): its list, the valid entries only (or the
/// base's defaults when it holds none, the ones whose shortcut isn't in
/// `shortcuts` left out), or the duplicate that keeps it from being
/// written. `shortcuts` empty: the catalog isn't known, every shortcut
/// counts. `vertical`: the desktops' axis, which picks the defaults
/// ([`model::defaults`]; [`vertical_axis_of`]).
pub fn content_of(
    root: &Value,
    shortcuts: &[String],
    touchpad: Touchpad,
    vertical: bool,
) -> Content {
    let is_known = |id: &str| shortcuts.iter().any(|known| known == id);
    let known: Known = (!shortcuts.is_empty()).then_some(&is_known as &dyn Fn(&str) -> bool);
    let stored = root.get(LIST).and_then(Value::as_array);
    let valid: Vec<Gesture> = match stored {
        None => model::defaults_known(known, vertical),
        Some(list) => list
            .iter()
            .filter_map(|entry| model::parse_entry(entry, known).ok())
            .map(|(gesture, _)| gesture)
            .collect(),
    };
    if model::conflicts(&valid, touchpad)
        .iter()
        .flatten()
        .any(Conflict::blocks)
    {
        return Content::Duplicate;
    }
    Content::File(GesturesLua::from_store(root, stored.map(|_| valid)))
}

/// `gestures sync`.
fn sync(session: &InputSession, callers: Callers, retry_reload: bool) -> State {
    let outcome = match session.store() {
        Err(error) => Outcome {
            error: Some(error),
            ..Outcome::default()
        },
        Ok(store) => {
            let content = content_of(
                &store[STORE_PREFIX],
                &session.gesture_shortcuts(),
                touchpad_of(&store),
                vertical_axis_of(&store),
            );
            let seams = session.gestures_seams(session.base(), callers.clone());
            Outcome::of(&super::apply(&seams, &content, retry_reload))
        }
    };
    State {
        outcome: Some(outcome),
        ..state(session, &callers)
    }
}
