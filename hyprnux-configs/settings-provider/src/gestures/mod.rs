//! The gestures engine: `hyprnux-settings`' `gestures` live source
//! without its page, the work the utility takes over. It keeps
//! `~/.config/hypr/hyprnux/gestures.lua` in line with the `hyprland`
//! store's `gestures.` keys and has the running session take the file
//! again through the base's `hyprnux.gestures.apply()`.
//!
//! - `model`: a gesture, read with the base's rules, and the conflicts
//!   ([`crate::gesture_model`], the utility's copy of Settings'
//!   `hyprland_input::gesture_model`).
//! - [`lua`]: the file, and the call that applies it.
//! - [`command`]: the `gestures` commands that run it.
//!
//! Applying is ([`apply`]): the file written (refused while an enabled
//! gesture duplicates another one: Hyprland would refuse it), then, if it
//! changed, `hyprctl repl` running the base's `apply()`
//! ([`lua::APPLY_CHUNK`]): exactly `ok` is success, its other lines are
//! problems. The person's own `custom.lua` or a package file calling
//! `hl.gesture` ([`Callers`]), or a session without `apply()`, gets one
//! `hyprctl reload` instead, which keeps the screen's zoom.
//!
//! Copied from Settings' former `src/gestures/mod.rs`. The page's state
//! (`GesturesState`, the form, the rows the page shows) stays in Settings,
//! its `src/hyprland_input/gestures_source.rs`, which asks this engine
//! through the `gestures` commands.

pub mod command;
pub mod lua;

#[cfg(test)]
mod tests;
#[cfg(test)]
pub(crate) mod vectors;

use std::sync::Arc;

use crate::gesture_model as model;
use crate::hypr_session::SessionCommands;
use crate::hyprctl::HYPRCTL;
use crate::marked_lua::WriteOutcome;
use crate::update::FileWriter;

use lua::{ApplyReply, GesturesLua};

/// The `hyprland` store's object this source observes.
pub const STORE_PREFIX: &str = "gestures";

/// The keys this source serves.
///
/// TRANSITIONAL until Settings drops its copy: the page's keys
/// stay in Settings, which serves them; this copy is the twin of
/// Settings' `src/hyprland_input/gestures_source.rs` `keys`, kept for the
/// check that goes red when the two diverge (the twins contract). Nothing
/// here reads it yet.
#[allow(dead_code)]
pub mod keys {
    /// The last apply's problem (`Problem::code`), `""` for none.
    pub const PROBLEM: &str = "problem";
    /// What `apply()` refused, one per line, or the unexpected answer.
    pub const PROBLEMS: &str = "problems";
    /// The file of the person's config, or a package's, that calls
    /// `hl.gesture`; `null` for none.
    pub const CUSTOM: &str = "custom";
    /// `custom.<option>` (`custom.swipe.distance`): the file of the
    /// person's config that sets that option, `null` for none.
    pub const CUSTOM_PREFIX: &str = "custom.";
    /// The shortcuts a gesture may run (options, `<source>/<id>`).
    pub const SHORTCUTS: &str = "shortcuts";
    /// The special workspaces a gesture may open (options, by name).
    pub const WORKSPACES: &str = "workspaces";
    /// The store holds a list of its own (not the defaults).
    pub const CHANGED: &str = "changed";
    /// An enabled gesture closes windows.
    pub const HAS_CLOSE: &str = "hasClose";
    /// The list is the defaults, and one of them is left out because its
    /// shortcut's app isn't there (the launcher without hyprnux-shell),
    /// as the base leaves it out.
    pub const NO_SHELL: &str = "noShell";
    /// The list is the defaults, and one of them is left out because its
    /// shortcut is turned off in Shortcuts (the launcher's).
    pub const SHORTCUT_OFF: &str = "shortcutOff";
    /// The drag waiting for the person's choice: `1` (three fingers), `2`
    /// (four), `0` for none.
    pub const DRAG_PENDING: &str = "drag.pending";
    /// The gestures (a list).
    pub const LIST: &str = "gestures";
    /// The gestures the waiting drag takes the fingers of (a list).
    pub const DRAG_AFFECTED: &str = "drag.affected";
}

/// The rule a key of this source follows (`LiveSource::check_key`).
/// TRANSITIONAL until Settings drops its copy: the twin of Settings' (see [`keys`]).
#[allow(dead_code)]
pub const KEY_RULE: &str = "the gestures source's keys are \"problem\", \"problems\", \"custom\", \
     \"custom.<option>\" (<option> an option of gestures.lua, swipe.distance), \"changed\", \
     \"hasClose\", \"noShell\", \"shortcutOff\", \"drag.pending\", the lists \"gestures\" and \"drag.affected\" and the options \
     \"shortcuts\" and \"workspaces\"";

/// Whether `key` is one of this source's keys. TRANSITIONAL until Settings drops its copy:
/// the twin of Settings' `check_key` (see [`keys`]).
#[allow(dead_code)]
pub fn check_key(key: &str) -> Result<(), &'static str> {
    let known = matches!(
        key,
        keys::PROBLEM
            | keys::PROBLEMS
            | keys::CUSTOM
            | keys::CHANGED
            | keys::HAS_CLOSE
            | keys::NO_SHELL
            | keys::SHORTCUT_OFF
            | keys::DRAG_PENDING
            | keys::LIST
            | keys::DRAG_AFFECTED
            | keys::SHORTCUTS
            | keys::WORKSPACES
    ) || key
        .strip_prefix(keys::CUSTOM_PREFIX)
        .is_some_and(|path| lua::OPTIONS.iter().any(|option| option.key == path));
    known.then_some(()).ok_or(KEY_RULE)
}

/// What the person's own Hyprland config and the packages' files do that
/// the page must say.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Callers {
    /// The file of the person's config, or of a package, that calls
    /// `hl.gesture`.
    pub gestures: Option<String>,
    /// Each option of `gestures.lua` (`swipe.distance`) a file of the
    /// person's config sets, with that file: the base never sends it.
    pub options: Vec<(&'static str, String)>,
}

impl Callers {
    /// What `scan` (the person's `custom.lua` chain) says; the packages'
    /// files, read by `packages`, only when the person's own don't call
    /// `hl.gesture`.
    pub fn of(
        scan: &crate::pointing::custom::CustomScan,
        packages: impl FnOnce() -> Option<String>,
    ) -> Self {
        let gestures = if scan.all {
            Some(crate::pointing::custom::ROOT_FILE.to_string())
        } else {
            scan.gestures.clone()
        };
        let options = model::OPTION_SPECS
            .iter()
            .filter_map(|spec| Some((spec.path, scan.file_setting(&[spec.hypr.to_string()])?)))
            .collect();
        Self {
            gestures: gestures.or_else(packages),
            options,
        }
    }
}

/// Everything the engine touches outside memory, decided once by the
/// command that runs it ([`crate::input_session::InputSession::gestures_seams`])
/// or built by a test over its own folders.
#[derive(Clone)]
pub struct Seams {
    /// Decides every file written ([`FileWriter`]).
    pub writer: FileWriter,
    /// `$XDG_CONFIG_HOME`; `None` when no home folder is known.
    pub config_home: Option<std::path::PathBuf>,
    /// The session's commands (`hyprctl repl`, `reload`). A QA run never
    /// reaches the real session: that is the implementor's choice
    /// (Settings refused it here, `refused_for_qa`).
    pub commands: Arc<dyn SessionCommands>,
    /// Whether the Hyprnux base is loaded, asked off the UI thread.
    pub base: Arc<dyn Fn() -> bool + Send + Sync>,
    /// What the person's config and the packages' files do
    /// ([`crate::input_session::InputSession::callers`]).
    pub callers: Arc<dyn Fn() -> Callers + Send + Sync>,
}

/// Why the last apply didn't do all it should (`problem`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Problem {
    /// The Hyprnux base isn't loaded while the gestures are changed.
    NoBase,
    /// `gestures.lua` was written by someone else: not replaced.
    ForeignFile,
    WriteFailed,
    NoHome,
    /// An enabled gesture duplicates another one: nothing written.
    Duplicate,
    /// Written, but the reload failed.
    ReloadFailed,
    /// `apply()` refused some gestures (`problems` says which).
    Refused,
    /// The session answered something else (`problems` holds it).
    Unexpected,
}

impl Problem {
    /// The code a manifest condition compares (`problem`).
    pub fn code(self) -> &'static str {
        match self {
            Self::NoBase => "noBase",
            Self::ForeignFile => "foreignFile",
            Self::WriteFailed => "writeFailed",
            Self::NoHome => "noHome",
            Self::Duplicate => "duplicate",
            Self::ReloadFailed => "reloadFailed",
            Self::Refused => "refused",
            Self::Unexpected => "unexpected",
        }
    }
}

/// How the running session was told.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Session {
    /// `apply()` ran: what it refused (empty for `ok`).
    Applied(Vec<String>),
    /// A reload, and how it went.
    Reloaded(Result<(), String>),
    /// An answer that is no `apply()` answer, as the page may show it.
    Unexpected(String),
}

/// What one apply did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Report {
    /// The base wasn't loaded and the store holds a change.
    pub no_base: bool,
    /// The file's outcome.
    pub lua: Result<WriteOutcome, Problem>,
    /// How the session was told, if it was.
    pub session: Option<Session>,
    /// The callers, as read for this apply.
    pub callers: Callers,
}

impl Report {
    pub fn problem(&self) -> Option<Problem> {
        if self.no_base {
            return Some(Problem::NoBase);
        }
        if let Err(problem) = self.lua {
            return Some(problem);
        }
        match &self.session {
            Some(Session::Reloaded(Err(_))) => Some(Problem::ReloadFailed),
            Some(Session::Unexpected(_)) => Some(Problem::Unexpected),
            Some(Session::Applied(refused)) if !refused.is_empty() => Some(Problem::Refused),
            _ => None,
        }
    }

    pub fn refused(&self) -> Vec<String> {
        match &self.session {
            Some(Session::Applied(refused)) => refused.clone(),
            Some(Session::Unexpected(answer)) => vec![answer.clone()],
            _ => Vec::new(),
        }
    }
}

/// `hyprctl repl <chunk>`.
fn repl(chunk: &str) -> Vec<String> {
    vec![HYPRCTL.to_string(), "repl".to_string(), chunk.to_string()]
}

/// The one reload, keeping the zoom.
fn reload(seams: &Seams) -> Result<(), String> {
    crate::hypr_session::reload_hyprland_keeping_zoom(seams.commands.as_ref())
}

/// Has the session take the file: a reload when a file of the person's
/// or a package calls `hl.gesture` (`reload_only`) or the base has no
/// `apply()`, else `apply()` and its answer.
fn tell_session(seams: &Seams, reload_only: bool) -> Session {
    if reload_only {
        return Session::Reloaded(reload(seams));
    }
    match seams.commands.output(&repl(lua::APPLY_CHUNK)) {
        Ok(answer) => match lua::read_apply_reply(&answer) {
            ApplyReply::Ok => Session::Applied(Vec::new()),
            ApplyReply::Problems(lines) => Session::Applied(lines),
            ApplyReply::Absent => Session::Reloaded(reload(seams)),
            ApplyReply::Unexpected(answer) => Session::Unexpected(answer),
        },
        Err(error) => Session::Unexpected(lua::shown(&error)),
    }
}

/// What one apply is handed: the file's content, or the duplicate that
/// keeps it from being written.
#[derive(Debug, Clone, PartialEq)]
pub enum Content {
    File(GesturesLua),
    Duplicate,
}

/// Runs one apply (see the module doc). `retry_reload`: the last reload
/// failed, the session is told even with an unchanged file.
pub fn apply(seams: &Seams, content: &Content, retry_reload: bool) -> Report {
    let base_present = (seams.base)();
    let callers = (seams.callers)();
    let file = match content {
        Content::File(file) => file,
        Content::Duplicate => {
            return Report {
                no_base: false,
                lua: Err(Problem::Duplicate),
                session: None,
                callers,
            }
        }
    };
    let written = match seams.config_home.as_deref() {
        None => Err(Problem::NoHome),
        Some(config_home) => {
            lua::write(seams.writer, &lua::path(config_home), file, || base_present).map_err(
                |error| match error {
                    lua::LuaError::ForeignFile(_) => Problem::ForeignFile,
                    lua::LuaError::Update(_) | lua::LuaError::NotData(_) => Problem::WriteFailed,
                },
            )
        }
    };
    let session = match &written {
        _ if !base_present => None,
        Ok(outcome) if *outcome == WriteOutcome::Written || retry_reload => {
            Some(tell_session(seams, callers.gestures.is_some()))
        }
        _ => None,
    };
    Report {
        no_base: !base_present && !file.is_empty(),
        lua: written,
        session,
        callers,
    }
}
