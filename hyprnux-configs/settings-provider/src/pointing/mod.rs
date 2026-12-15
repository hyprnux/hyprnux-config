//! The input settings' engine (`hyprnux-settings`' `pointing` source,
//! the parts that read and write outside Settings' memory, taken over
//! by the utility): `~/.config/hypr/hyprnux/input.lua` written from the
//! `hyprland` store's `input` object, the running session handed only what
//! changed through the base's `hyprnux.input.live()` (or one reload that
//! keeps the zoom), what the person's own config sets and the one line a
//! setting can be taken back from, the devices plugged in.
//!
//! - [`settings`]: the settings, their keys in the store and in
//!   `input.lua`, their bounds and Hyprnux defaults: the one table
//!   (TRANSITIONAL until Settings drops its copy: Settings keeps a copy, its
//!   `src/hyprland_input/pointing_source/settings.rs`).
//! - [`lua`]: `input.lua`, the data file the Hyprnux base reads at start
//!   (its `M.input` consumer), and what the base's `live()` is handed.
//! - [`curve`]: the acceleration choices, their curves and the base's
//!   formula for what Hyprland receives (`crate::curve`).
//! - [`devices`]: the devices plugged in, from udev.
//! - [`buttons`]: the shortcuts the mouse's extra buttons and the horizontal
//!   scroll of its wheel run, in `mouse-buttons.lua`.
//! - [`custom`]: what the person's own config sets, read as the base reads
//!   it, and the one line a setting can be taken back from.
//! - [`command`]: the `input` commands that run it, over the
//!   session's commands ([`crate::hypr_session::SessionCommands`],
//!   implemented by [`crate::compositor::Compositor`]).

pub mod buttons;
pub mod command;
pub mod custom;
pub mod devices;
pub mod lua;
pub mod settings;

#[cfg(test)]
mod tests;

use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;
use std::sync::Arc;

use serde_json::Value;

use crate::curve;
use crate::hypr_session::SessionCommands;
use crate::hyprctl::HYPRCTL;
use crate::lua_runtime::{runtime_field, RuntimeValue};
use crate::marked_lua::WriteOutcome;
use crate::update::FileWriter;

pub use devices::Devices;
pub use lua::InputLua;
pub use settings::STORE_PREFIX;

use lua::{Defaults, LiveReply};
use settings::{Held, SETTINGS};

/// The keys this source serves.
///
/// TRANSITIONAL until Settings drops its copy: the page's keys
/// stay in Settings, which serves them; this copy is the twin of
/// Settings' `src/hyprland_input/pointing.rs` `keys`, kept for the check
/// that goes red when the two diverge (the twins contract). Nothing here
/// reads it yet.
#[allow(dead_code)]
pub mod keys {
    /// The last apply's problem (`Problem::code`), `""` for none.
    pub const PROBLEM: &str = "problem";
    /// What `live()` refused, one per line, or the unexpected answer;
    /// `""` for nothing.
    pub const PROBLEMS: &str = "problems";
    /// What `live()` only noted (a device udev hasn't set up), one per
    /// line; `""` for nothing.
    pub const NOTES: &str = "notes";
    /// `custom.<id>`: the file of the person's own Hyprland config that
    /// sets the setting `<id>` (`custom/general.lua`), `null` for none.
    pub const CUSTOM_PREFIX: &str = "custom.";
    /// The file whose `hl.device` names one of the touchpads plugged in
    /// (or a device by a name built at run time, which may be one).
    pub const CUSTOM_TOUCHPAD_DEVICE: &str = "custom.touchpadDevice";
    /// The same for the other pointers.
    pub const CUSTOM_MOUSE_DEVICE: &str = "custom.mouseDevice";
    /// The file that calls `hl.gesture`.
    pub const CUSTOM_GESTURES: &str = "custom.gestures";
    /// `takeBack.<id>`: whether the one line of the person's config that
    /// sets `<id>` can be commented out.
    pub const TAKE_BACK_PREFIX: &str = "takeBack.";
    /// What the last take-back found wrong (`TakeBackProblem::code`), `""`
    /// for nothing.
    pub const TAKE_BACK_PROBLEM: &str = "takeBack.problem";
    /// `present.<what>`: whether such a device is plugged in (`true` while
    /// the devices aren't known yet).
    pub const PRESENT_PREFIX: &str = "present.";
    /// The closed list of `<what>` words. The first five are kinds of
    /// device; `button275` to `button279` are the extra buttons a mouse
    /// plugged in says it has, by the kernel's code, and `horizontalWheel`
    /// the sideways scroll of its wheel. `extraButtons` is true when any
    /// of those six is.
    pub const PRESENT: [&str; 12] = [
        "touchpad",
        "clickpad",
        "touchscreen",
        "tablet",
        "otherPointer",
        "button275",
        "button276",
        "button277",
        "button278",
        "button279",
        "horizontalWheel",
        "extraButtons",
    ];
    /// The dpi a mouse plugged in says it has (libinput's reading), `null`
    /// for none.
    pub const MOUSE_DPI: &str = "mouse.dpi";
    /// The dpi the base's curves take while the page sets none.
    pub const BASE_DPI: &str = "mouse.baseDpi";
    /// `speedFactor.<mouse|touchpad>`: how much a curve's points are
    /// multiplied by at the speed set (or being dragged), `2^speed`, at a
    /// hundredth.
    pub const SPEED_FACTOR_PREFIX: &str = "speedFactor.";
    /// Whether turning the touchpads off asks first, on the spot: they're on
    /// and nothing else points (`false` while the devices aren't known).
    pub const TOUCHPAD_ASK_FIRST: &str = "touchpad.askFirst";
    /// The measured resolution the touchpad graph is drawn for: the first
    /// touchpad plugged in that has one; `null` for none.
    pub const GRAPH_RESOLUTION: &str = "touchpad.graphResolution";
    /// A measurement is under way.
    pub const MEASURE_ACTIVE: &str = "measure.active";
    /// The touchpad being measured (its own name).
    pub const MEASURE_PAD: &str = "measure.pad";
    /// The pixels per unit it moves the pointer by: a pass's identity.
    pub const MEASURE_FACTOR: &str = "measure.factor";
    /// What a measurement found wrong (`MeasureProblem::code`), `""` for
    /// nothing.
    pub const MEASURE_PROBLEM: &str = "measure.problem";
    /// The first touchpad plugged in that has no measurement yet, by its
    /// own name; `null` for none.
    pub const UNMEASURED: &str = "measure.unmeasured";
    /// The test area hands a measurement's swipes here (`Source::set`).
    pub const MEASURE_RESULT: &str = "measure.result";
    /// The touchpads plugged in (a list).
    pub const TOUCHPADS: &str = "touchpads";
}

/// The rule a key of this source follows (`LiveSource::check_key`).
/// TRANSITIONAL until Settings drops its copy: the twin of Settings' (see [`keys`]).
#[allow(dead_code)]
pub const KEY_RULE: &str = "the pointing source's keys are \"problem\", \"problems\", \"notes\", \
     \"custom.<id>\" and \"takeBack.<id>\" (<id> a setting of its table a person's config can set; \
     custom.touchpadDevice, custom.mouseDevice, custom.gestures), \"takeBack.problem\", \
     \"present.<touchpad|clickpad|touchscreen|tablet|otherPointer|button275|button276|button277|\
     button278|button279|horizontalWheel|extraButtons>\", \"mouse.dpi\", \"mouse.baseDpi\", \
     \"speedFactor.<mouse|touchpad>\", \"touchpad.graphResolution\", \"touchpad.askFirst\", \
     \"measure.<active|pad|factor|problem|unmeasured|result>\" and the list \"touchpads\"";

/// The setting `<id>` of a `custom.<id>` or `takeBack.<id>` key: one a
/// person's config can set.
fn watched(id: &str) -> Option<&'static settings::Setting> {
    settings::setting(id).filter(|setting| !setting.options.is_empty())
}

/// Whether `key` is one of this source's keys. TRANSITIONAL until Settings drops its copy:
/// the twin of Settings' `check_key` (see [`keys`]).
#[allow(dead_code)]
pub fn check_key(key: &str) -> Result<(), &'static str> {
    let known = matches!(
        key,
        keys::PROBLEM
            | keys::PROBLEMS
            | keys::NOTES
            | keys::CUSTOM_TOUCHPAD_DEVICE
            | keys::CUSTOM_MOUSE_DEVICE
            | keys::CUSTOM_GESTURES
            | keys::TAKE_BACK_PROBLEM
            | keys::MOUSE_DPI
            | keys::BASE_DPI
            | keys::GRAPH_RESOLUTION
            | keys::TOUCHPAD_ASK_FIRST
            | keys::MEASURE_ACTIVE
            | keys::MEASURE_PAD
            | keys::MEASURE_FACTOR
            | keys::MEASURE_PROBLEM
            | keys::UNMEASURED
            | keys::MEASURE_RESULT
            | keys::TOUCHPADS
    ) || [keys::CUSTOM_PREFIX, keys::TAKE_BACK_PREFIX]
        .iter()
        .any(|prefix| {
            key.strip_prefix(prefix)
                .is_some_and(|id| watched(id).is_some())
        })
        || key
            .strip_prefix(keys::PRESENT_PREFIX)
            .is_some_and(|what| keys::PRESENT.contains(&what))
        || key
            .strip_prefix(keys::SPEED_FACTOR_PREFIX)
            .is_some_and(|device| curve::Device::from_word(device).is_some());
    known.then_some(()).ok_or(KEY_RULE)
}

/// What the person's own config sets, beside the pages.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CustomFiles {
    /// Which of the person's files sets each setting.
    pub options: BTreeMap<&'static str, String>,
    /// The settings one line of the person's config sets alone: they can
    /// be taken back.
    pub lines: BTreeSet<&'static str>,
    /// The whole reading: its `hl.device` and `hl.gesture` calls.
    pub scan: custom::CustomScan,
}

/// [`CustomFiles`] of the reading `scan`.
pub fn custom_files_of(scan: custom::CustomScan) -> CustomFiles {
    let mut files = CustomFiles::default();
    for setting in SETTINGS
        .iter()
        .filter(|setting| !setting.options.is_empty())
    {
        let keys = setting.option_keys();
        if let Some(file) = scan.file_setting(&keys) {
            files.options.insert(setting.id, file);
        }
        if scan.line_setting(&keys).is_some() {
            files.lines.insert(setting.id);
        }
    }
    files.scan = scan;
    files
}

/// Now, as a take-back's copy is named: `2026-10-15-024100` (UTC).
pub fn stamp_of_now() -> String {
    let seconds = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |since| since.as_secs());
    stamp(seconds)
}

/// `seconds` since 1970 as `YYYY-MM-DD-HHMMSS`, UTC.
fn stamp(seconds: u64) -> String {
    let days = (seconds / 86_400) as i64;
    let rest = seconds % 86_400;
    // Days to a civil date (Howard Hinnant's algorithm).
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    format!(
        "{year:04}-{month:02}-{day:02}-{:02}{:02}{:02}",
        rest / 3600,
        rest % 3600 / 60,
        rest % 60
    )
}

/// Everything the engine touches outside memory, decided once per command
/// ([`crate::input_session::InputSession::pointing_seams`]) or built by a
/// test over its own folders. What the person's own config sets and the
/// devices plugged in are read by the command itself, before the apply
/// (Settings' `Seams` read them through two more fields).
#[derive(Clone)]
pub struct Seams {
    /// Decides every file written ([`FileWriter`]).
    pub writer: FileWriter,
    /// `$XDG_CONFIG_HOME`, where `hypr/hyprnux/input.lua` is; `None` when
    /// no home folder is known.
    pub config_home: Option<PathBuf>,
    /// The person's Hyprland config folder, where a setting is taken back.
    pub hypr_dir: Option<PathBuf>,
    /// The session's commands (`hyprctl repl`, `eval`, `reload`).
    pub commands: Arc<dyn SessionCommands>,
    /// Whether the Hyprnux base is loaded, asked once per apply: without
    /// it nothing reads `input.lua`, so it isn't created.
    pub base: Arc<dyn Fn() -> bool + Send + Sync>,
    /// Now, as a take-back's copy is named ([`stamp_of_now`]).
    pub stamp: Arc<dyn Fn() -> String + Send + Sync>,
}

/// Why the last apply didn't do all it should (`problem`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Problem {
    /// The Hyprnux base isn't loaded while a setting is changed: Hyprland
    /// doesn't read `input.lua`.
    NoBase,
    /// `input.lua` was written by someone else (no marker): not replaced.
    ForeignFile,
    /// The file couldn't be written.
    WriteFailed,
    /// No home folder is known: the file has no place.
    NoHome,
    /// Written, but the session didn't take it (no reload either).
    ReloadFailed,
    /// The session refused some settings (`problems` says which).
    Refused,
    /// The session answered something that is neither `ok` nor the base's
    /// problems (`problems` holds it): the settings may not be applied.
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
            Self::ReloadFailed => "reloadFailed",
            Self::Refused => "refused",
            Self::Unexpected => "unexpected",
        }
    }
}

/// How the running session was told.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Session {
    /// `live()` took the changes: these are what it refused and what it
    /// only noted.
    Live {
        refused: Vec<String>,
        notes: Vec<String>,
    },
    /// A reload, and how it went.
    Reloaded(Result<(), String>),
    /// An answer that is no `live()` answer, as the page may show it.
    Unexpected(String),
}

/// What one apply did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Report {
    /// The Hyprnux base wasn't loaded when the apply ran, and a setting
    /// was changed: it doesn't reach Hyprland.
    pub no_base: bool,
    /// `input.lua`'s outcome.
    pub lua: Result<WriteOutcome, Problem>,
    /// How the session was told, if it was.
    pub session: Option<Session>,
}

impl Report {
    /// The problem `problem` shows: the base missing, else the file's,
    /// else a failed reload or an unexpected answer, else what `live()`
    /// refused.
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
            Some(Session::Live { refused, .. }) if !refused.is_empty() => Some(Problem::Refused),
            _ => None,
        }
    }

    /// What `problems` says: what `live()` refused, or the answer that
    /// wasn't one.
    pub fn refused(&self) -> Vec<String> {
        match &self.session {
            Some(Session::Live { refused, .. }) => refused.clone(),
            Some(Session::Unexpected(answer)) => vec![answer.clone()],
            _ => Vec::new(),
        }
    }

    /// What `live()` only noted.
    pub fn notes(&self) -> &[String] {
        match &self.session {
            Some(Session::Live { notes, .. }) => notes,
            _ => &[],
        }
    }
}

/// `hyprctl repl <chunk>`.
fn repl(chunk: String) -> Vec<String> {
    vec![HYPRCTL.to_string(), "repl".to_string(), chunk]
}

/// `hyprctl eval <chunk>`.
fn eval(chunk: String) -> Vec<String> {
    vec![HYPRCTL.to_string(), "eval".to_string(), chunk]
}

/// Hands `changes` to the session's `live()` and reads its answer (see
/// the module doc); a session whose base has no `live()` gets one reload
/// that keeps the zoom.
fn tell_session(seams: &Seams, changes: &lua::Changes) -> Session {
    if changes.needs_reload {
        return Session::Reloaded(reload(seams));
    }
    let chunk = match lua::live_chunk(&changes.entries) {
        Ok(chunk) => chunk,
        Err(error) => return Session::Unexpected(format!("not handed over: {error}")),
    };
    match seams.commands.output(&repl(chunk)) {
        Ok(answer) => match lua::read_live_reply(&answer) {
            LiveReply::Ok => Session::Live {
                refused: Vec::new(),
                notes: Vec::new(),
            },
            LiveReply::Problems { refused, notes } => Session::Live { refused, notes },
            LiveReply::Absent => Session::Reloaded(reload(seams)),
            LiveReply::Unexpected(answer) => Session::Unexpected(answer),
        },
        Err(error) => Session::Unexpected(lua::shown(&error)),
    }
}

/// What one apply is asked: what the session holds, the settings the
/// person's config sets, the defaults the base works out, the settings a
/// preview may have left behind.
pub struct Asked<'a> {
    /// What the session holds: each setting with its value in the file as
    /// it was before this write ([`lua::read_back`]; Settings kept the last
    /// `InputLua` it applied). `None`: not known (a file that doesn't read
    /// back, or `input sync --whole`): a changed file is reloaded.
    pub before: Option<&'a [(&'static settings::Setting, lua::LuaValue)]>,
    /// The last reload failed: reload even with an unchanged file.
    pub retry_reload: bool,
    /// The settings the person's own config sets, never handed over.
    pub skip: &'a dyn Fn(&str) -> bool,
    pub defaults: Defaults,
    /// Settings handed over even unchanged (a slider's value after its
    /// preview).
    pub forced: &'a [&'static str],
}

/// Runs one apply: the base asked, `input.lua` written, then the session
/// told, only while the base is loaded: without it nothing reads the file.
pub fn apply(seams: &Seams, input: &InputLua, asked: &Asked<'_>) -> Report {
    let base_present = (seams.base)();
    let written = match seams.config_home.as_deref() {
        None => Err(Problem::NoHome),
        Some(config_home) => lua::write(seams.writer, &lua::path(config_home), input, || {
            base_present
        })
        .map_err(|error| match error {
            lua::LuaError::ForeignFile(_) => Problem::ForeignFile,
            lua::LuaError::Update(_) | lua::LuaError::NotData(_) => Problem::WriteFailed,
        }),
    };
    let session = match (&written, asked.before) {
        _ if !base_present => None,
        (Err(_), _) => None,
        (Ok(outcome), None) => (*outcome == WriteOutcome::Written || asked.retry_reload)
            .then(|| Session::Reloaded(reload(seams))),
        (Ok(_), Some(before)) => {
            let mut changes = input.changes_from(before, asked.skip, asked.defaults);
            for id in asked.forced {
                if (asked.skip)(id) || changes.entries.iter().any(|(setting, _)| setting.id == *id)
                {
                    continue;
                }
                if let Some(entry) = input.value_or_default(id, asked.defaults) {
                    changes.entries.push(entry);
                }
            }
            changes
                .entries
                .sort_by_key(|(setting, _)| SETTINGS.iter().position(|s| s.id == setting.id));
            if changes.is_empty() {
                asked.retry_reload.then(|| Session::Reloaded(reload(seams)))
            } else {
                Some(tell_session(seams, &changes))
            }
        }
    };
    Report {
        no_base: !base_present && !input.is_empty(),
        lua: written,
        session,
    }
}

/// The one reload, through the session commands, keeping the zoom. (In
/// Settings, a QA instance on the real session is refused here; this
/// utility refuses a QA environment's real compositor once, in
/// `Compositor::from_env`.)
fn reload(seams: &Seams) -> Result<(), String> {
    crate::hypr_session::reload_hyprland_keeping_zoom(seams.commands.as_ref())
}

/// Why a setting wasn't taken back (`takeBack.problem`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TakeBackProblem {
    /// The line isn't there alone any more: nothing written.
    NoLine,
    /// The copy or the file couldn't be written.
    WriteFailed,
    /// Done, but the session wasn't reloaded.
    ReloadFailed,
}

impl TakeBackProblem {
    pub fn code(self) -> &'static str {
        match self {
            Self::NoLine => "noLine",
            Self::WriteFailed => "writeFailed",
            Self::ReloadFailed => "reloadFailed",
        }
    }
}

/// `hyprctl eval` of `hl.device({ name = <pad>, accel_profile = <profile> })`,
/// both through the runtime literals; `None` when either is refused.
fn device_profile_argv(hypr_name: &str, profile: &str) -> Option<Vec<String>> {
    let name = runtime_field("name", RuntimeValue::Text(hypr_name)).ok()?;
    let profile = runtime_field("accel_profile", RuntimeValue::Text(profile)).ok()?;
    Some(eval(format!("hl.device({{ {name}, {profile} }})")))
}

/// The `accel_profile` the base gives the touchpad `hypr_name` for the
/// store's settings (`store_input`, the `hyprland` store's `input`
/// object): `flat`, `adaptive`, or its curve once measured (the base's
/// formula).
fn base_profile(store_input: &Value, hypr_name: &str) -> String {
    let input = InputLua::from_store(store_input);
    let speed = match input.get("touchpad.speed") {
        Some(Held::Number(speed)) => *speed,
        _ => 0.0,
    };
    let resolution = match input.get("touchpad.resolution") {
        Some(Held::Resolutions(pads)) => pads
            .iter()
            .find(|(name, _)| name == hypr_name)
            .map(|(_, resolution)| *resolution),
        _ => None,
    };
    let model = match input.get("touchpad.acceleration") {
        Some(Held::Acceleration(acceleration)) => curve::Model {
            speed,
            resolution,
            handles: acceleration.handles_for(curve::Device::Touchpad),
            ..curve::Model::of(curve::Device::Touchpad, acceleration.profile)
        },
        _ => curve::Model::of(curve::Device::Touchpad, curve::Profile::Standard),
    };
    model
        .received_text()
        .unwrap_or_else(|| match model.applied_profile() {
            curve::Profile::None => "flat".to_string(),
            _ => "adaptive".to_string(),
        })
}

/// What puts the touchpad `hypr_name` back after a measurement.
fn restore_argv(store_input: &Value, hypr_name: &str) -> Option<Vec<String>> {
    device_profile_argv(hypr_name, &base_profile(store_input, hypr_name))
}

/// Comments out the one line of the person's config that sets `id`, then
/// reloads keeping the zoom (the work of Settings'
/// `PointingState::take_back`, which then reads the person's files again).
/// `None` when `id` is no setting a person's config can set.
fn take_back(seams: &Seams, id: &str) -> Option<Result<(), TakeBackProblem>> {
    let setting = watched(id)?;
    let Some(hypr_dir) = seams.hypr_dir.clone() else {
        return Some(Err(TakeBackProblem::NoLine));
    };
    let keys = setting.option_keys();
    let stamp = (seams.stamp)();
    Some(
        match custom::take_back(seams.writer, &hypr_dir, &keys, &stamp) {
            Err(custom::TakeBackError::NoLine) => Err(TakeBackProblem::NoLine),
            Err(custom::TakeBackError::Write(_)) => Err(TakeBackProblem::WriteFailed),
            Ok(_) => reload(seams).map_err(|_| TakeBackProblem::ReloadFailed),
        },
    )
}
