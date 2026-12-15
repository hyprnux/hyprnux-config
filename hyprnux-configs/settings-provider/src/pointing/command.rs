//! The `input` commands: what Settings' pointing pages read, and
//! the work its `pointing` source did outside its memory, over one
//! [`InputSession`]. Each prints one JSON object, `{"version": 1, …}`;
//! Settings refuses any other version.
//!
//! - `input state`: [`State`]: the session, `input.lua` and what it holds,
//!   what the person's own config sets, the devices plugged in.
//! - `input sync [--whole] [--retry-reload] [--forced ID]…`: after Settings
//!   saved the `hyprland` store, writes `input.lua` from its `input` object
//!   (read from disk, as `sync` reads `keybinds.json`) and tells the
//!   session ([`super::apply`]); prints a fresh [`State`] with its
//!   [`Outcome`]. The session is handed what changed from the file as it
//!   was before this write ([`super::lua::read_back`]); `--whole` (or a
//!   file that doesn't read back) hands it nothing and reloads a changed
//!   file instead. `--retry-reload`: the last reload failed. `--forced`:
//!   a setting handed over even unchanged (a slider let go after its
//!   preview). The same sync writes `mouse-buttons.lua` from the store's
//!   `input.mouse_buttons` object ([`super::buttons`]) and reloads once
//!   when it changed.
//! - `input preview <key> <value>`: a number setting's store key
//!   (`input.mouse.speed`) handed to the session's `live()` at `value`,
//!   nothing written ([`PreviewAnswer`]).
//! - `input measure start <touchpad> <pass>` and `input measure stop
//!   <touchpad>`: a touchpad (its Hyprland name) slowed down to a flat
//!   factor for measuring (pass 2 five times slower), then given back the
//!   profile the base gives it ([`MeasureAnswer`]). Settings keeps which
//!   touchpad is measured, and stops one before it starts another.
//! - `input take-back <id>`: the one line of the person's config that sets
//!   the setting `<id>` commented out after a dated copy, then a reload
//!   ([`TakeBackAnswer`]).
//!
//! A wrong command, an unknown setting or a pass other than 1 or 2 is a
//! usage error (exit 2); everything else answers, its problems inside.

use std::collections::BTreeMap;

use serde::Serialize;
use serde_json::Value;

use super::devices::{Device, Integration, Kind as DeviceKind};
use super::lua::{self, Defaults};
use super::settings::{self, Held, Kind, Setting};
use super::{CustomFiles, Devices, InputLua, Report, Seams, Session};
use crate::curve;
use crate::hypr_session::SessionCommands;
use crate::input_session::{read_data_file, InputSession, WireFile};
use crate::marked_lua::WriteOutcome;

/// The version of these answers' shape.
pub const VERSION: u32 = 1;

/// One `input` command, its arguments checked.
#[derive(Debug, Clone, PartialEq)]
pub enum Command {
    State,
    Sync {
        whole: bool,
        retry_reload: bool,
        forced: Vec<&'static str>,
    },
    Preview {
        setting: &'static Setting,
        value: f64,
    },
    MeasureStart {
        pad: String,
        pass: u8,
    },
    MeasureStop {
        pad: String,
    },
    TakeBack {
        id: &'static str,
    },
}

/// The `input` command `args` (the words after `input`); `Err` says why
/// it's a usage error.
pub fn parse(args: &[String]) -> Result<Command, String> {
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    match words.as_slice() {
        ["state"] => Ok(Command::State),
        ["sync", flags @ ..] => {
            let (mut whole, mut retry_reload, mut forced) = (false, false, Vec::new());
            let mut flags = flags.iter();
            while let Some(flag) = flags.next() {
                match *flag {
                    "--whole" => whole = true,
                    "--retry-reload" => retry_reload = true,
                    "--forced" => {
                        let id = flags.next().ok_or("--forced takes a setting")?;
                        let setting =
                            settings::setting(id).ok_or(format!("no setting is called {id:?}"))?;
                        if !forced.contains(&setting.id) {
                            forced.push(setting.id);
                        }
                    }
                    other => return Err(format!("sync doesn't take {other:?}")),
                }
            }
            Ok(Command::Sync {
                whole,
                retry_reload,
                forced,
            })
        }
        ["preview", key, value] => {
            let setting = settings::setting_of_key(key)
                .filter(|(setting, below)| {
                    below.is_empty()
                        && matches!(setting.kind, Kind::Number { .. } | Kind::Integer { .. })
                })
                .map(|(setting, _)| setting)
                .ok_or(format!("{key:?} is no number setting's store key"))?;
            let value = value
                .parse::<f64>()
                .ok()
                .filter(|value| value.is_finite())
                .ok_or(format!("{value:?} is no number"))?;
            Ok(Command::Preview { setting, value })
        }
        ["measure", "start", pad, pass] => {
            let pass = match *pass {
                "1" => 1,
                "2" => 2,
                other => return Err(format!("a pass is 1 or 2, not {other:?}")),
            };
            Ok(Command::MeasureStart {
                pad: pad.to_string(),
                pass,
            })
        }
        ["measure", "stop", pad] => Ok(Command::MeasureStop {
            pad: pad.to_string(),
        }),
        ["take-back", id] => super::watched(id)
            .map(|setting| Command::TakeBack { id: setting.id })
            .ok_or(format!("{id:?} is no setting a person's config can set")),
        _ => Err("no such input command".to_string()),
    }
}

/// Runs `command` over `session`: its answer.
pub fn run(command: &Command, session: &InputSession) -> Value {
    match command {
        Command::State => to_value(&state(session, &session.custom(), &session.devices())),
        Command::Sync {
            whole,
            retry_reload,
            forced,
        } => to_value(&sync(session, *whole, *retry_reload, forced)),
        Command::Preview { setting, value } => to_value(&preview(session, setting, *value)),
        Command::MeasureStart { pad, pass } => to_value(&measure_start(session, pad, *pass)),
        Command::MeasureStop { pad } => to_value(&measure_stop(session, pad)),
        // The base isn't asked: a take-back doesn't need it.
        Command::TakeBack { id } => {
            to_value(&take_back(session, &session.pointing_seams(false), id))
        }
    }
}

fn to_value(answer: &impl Serialize) -> Value {
    serde_json::to_value(answer).expect("an answer always serializes")
}

/// `input state`'s answer (`input sync`'s, with its outcome).
///
/// ```json
/// {"version": 1, "inSession": true,
///  "file": {"path": "…/hypr/hyprnux/input.lua", "exists": true, "foreign": false},
///  "values": {"mouse.speed": 0.5},
///  "custom": {"options": {"pointer.focus": "custom.lua"}, "takeBack": ["pointer.focus"],
///             "touchpadDevice": null, "mouseDevice": null, "gestures": null},
///  "devices": {"known": true, "list": [{"name": "…", "hyprName": "…", "kind": "touchpad", …}],
///              "present": {"touchpad": true, …}, "mouseDpi": null, "baseDpi": 1000}}
/// ```
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct State {
    pub version: u32,
    /// In a Hyprland session: only then are the person's files read and
    /// `input.lua` written.
    pub in_session: bool,
    /// `input.lua`; `null` outside a Hyprland session or refused.
    pub file: Option<WireFile>,
    /// What `input.lua` holds, by setting id (the values `live()` was
    /// handed or the base loaded); `null` when it holds nothing of ours
    /// (missing, foreign, or written by another version).
    pub values: Option<BTreeMap<&'static str, Value>>,
    pub custom: WireCustom,
    pub devices: WireDevices,
    /// `input sync`'s own.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub outcome: Option<Outcome>,
}

/// What the person's own config sets.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WireCustom {
    /// The file of the person's config that sets each setting.
    pub options: BTreeMap<&'static str, String>,
    /// The settings one line sets alone: they can be taken back.
    pub take_back: Vec<&'static str>,
    /// The file whose `hl.device` names one of the touchpads plugged in.
    pub touchpad_device: Option<String>,
    /// The same for a mouse or a pointing stick.
    pub mouse_device: Option<String>,
    /// The file of the person's config that calls `hl.gesture`.
    pub gestures: Option<String>,
    /// Each touchpad plugged in whose acceleration the person's own
    /// `hl.device` sets, by its Hyprland name, with that file: `input
    /// measure start` refuses it (`customFile`), and Settings says so on
    /// its row before it is asked.
    pub accel_profile: BTreeMap<String, String>,
}

/// The devices plugged in.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WireDevices {
    /// The list was read (`false`: no machine to read, a refused session).
    pub known: bool,
    pub list: Vec<WireDevice>,
    /// `touchpad`, `clickpad`, `touchscreen`, `tablet`, `otherPointer`:
    /// such a device is plugged in; `button275` to `button279` and
    /// `horizontalWheel`: a mouse plugged in declares that button (the
    /// kernel's code) or the wheel's sideways scroll; `extraButtons`: one
    /// of those six is (all `true` while the list isn't known).
    pub present: BTreeMap<&'static str, bool>,
    /// The dpi a mouse plugged in says it has, as libinput reads it.
    pub mouse_dpi: Option<u32>,
    /// The dpi the base's curves take without `mouse.dpi`.
    pub base_dpi: u32,
}

/// One input node (`devices::Device`), with whether it can be measured.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WireDevice {
    pub name: String,
    pub hypr_name: Option<String>,
    pub event: String,
    /// `touchpad`, `pointingStick`, `touchscreen`, `tablet`, `mouse`,
    /// `other`.
    pub kind: &'static str,
    pub mouse: bool,
    /// `internal`, `external`, or `null`.
    pub integration: Option<&'static str>,
    pub bus: Option<String>,
    pub clickpad: bool,
    pub width_mm: Option<f64>,
    pub dpi: Option<u32>,
    pub base_dpi: Option<u32>,
    pub keys: bool,
    pub same_name: usize,
    pub measurable: bool,
}

impl WireDevice {
    fn of(device: &Device) -> Self {
        Self {
            name: device.name.clone(),
            hypr_name: device.hypr_name.clone(),
            event: device.event.clone(),
            kind: match device.kind {
                DeviceKind::Touchpad => "touchpad",
                DeviceKind::PointingStick => "pointingStick",
                DeviceKind::Touchscreen => "touchscreen",
                DeviceKind::Tablet => "tablet",
                DeviceKind::Mouse => "mouse",
                DeviceKind::Other => "other",
            },
            mouse: device.mouse,
            integration: device.integration.map(|integration| match integration {
                Integration::Internal => "internal",
                Integration::External => "external",
            }),
            bus: device.bus.clone(),
            clickpad: device.clickpad,
            width_mm: device.width_mm,
            dpi: device.dpi,
            base_dpi: device.base_dpi,
            keys: device.keys,
            same_name: device.same_name,
            measurable: device.measurable(),
        }
    }
}

/// What one `input sync` did.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Outcome {
    /// Why nothing was applied: the store can't be read (`refused`,
    /// `unreadable`, `invalidJson`).
    pub error: Option<&'static str>,
    /// What the session was compared with: `file` (the file before this
    /// write), `whole` (`--whole`, or a file that didn't read back: a
    /// changed file is reloaded).
    pub compared: Option<&'static str>,
    /// `input.lua`: `written`, `unchanged`, `noBase` (no file, none
    /// created without the base); `null` on a problem.
    pub lua: Option<&'static str>,
    /// `mouse-buttons.lua` ([`super::buttons`]): `written`, `unchanged`,
    /// `noBase` (no file, none created without the base); `null` on a
    /// problem. Its problems join `problem`, which keeps the first.
    pub buttons: Option<&'static str>,
    /// The page's `problem` (`noBase`, `foreignFile`, `writeFailed`,
    /// `noHome`, `reloadFailed`, `refused`, `unexpected`).
    pub problem: Option<&'static str>,
    /// What `live()` refused, or the answer that wasn't one.
    pub problems: Vec<String>,
    /// What `live()` only noted.
    pub notes: Vec<String>,
    /// How the session was told; `null`: it wasn't.
    pub session: Option<WireSession>,
}

/// How the session was told.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum WireSession {
    /// `live()` took the changes (`problems`, `notes`).
    Live,
    /// A reload; `error`: it failed (pass `--retry-reload` next time).
    Reloaded { error: Option<String> },
    /// An answer that is no `live()` answer (in `problems`).
    Unexpected,
}

/// The word of a write's outcome.
pub fn outcome_word(outcome: WriteOutcome) -> &'static str {
    match outcome {
        WriteOutcome::Unchanged => "unchanged",
        WriteOutcome::Written => "written",
        WriteOutcome::NoBase => "noBase",
    }
}

impl Outcome {
    fn of(report: &Report, compared: &'static str) -> Self {
        Self {
            error: None,
            compared: Some(compared),
            lua: report.lua.ok().map(outcome_word),
            buttons: None,
            problem: report.problem().map(super::Problem::code),
            problems: report.refused(),
            notes: report.notes().to_vec(),
            session: report.session.as_ref().map(|session| match session {
                Session::Live { .. } => WireSession::Live,
                Session::Reloaded(done) => WireSession::Reloaded {
                    error: done.clone().err(),
                },
                Session::Unexpected(_) => WireSession::Unexpected,
            }),
        }
    }
}

impl Outcome {
    /// Adds what `mouse-buttons.lua` did. A changed file is a reload,
    /// unless the apply of `input.lua` that came after it did one already
    /// (Hyprland binds at load time); a reload that fails or a problem of
    /// the file is the page's `problem` when the apply found none.
    fn add_buttons(&mut self, seams: &Seams, written: Result<WriteOutcome, super::Problem>) {
        let mut problem = None;
        match written {
            Ok(outcome) => {
                self.buttons = Some(outcome_word(outcome));
                let reloaded = matches!(self.session, Some(WireSession::Reloaded { .. }));
                if outcome == WriteOutcome::Written && !reloaded && super::reload(seams).is_err() {
                    problem = Some(super::Problem::ReloadFailed);
                }
            }
            Err(error) => problem = Some(error),
        }
        if self.problem.is_none() {
            self.problem = problem.map(super::Problem::code);
        }
    }
}

/// [`State`] of `session`, the person's files `custom` and the devices
/// `devices` read once.
pub fn state(session: &InputSession, custom: &CustomFiles, devices: &Devices) -> State {
    let read = session
        .lua_home()
        .map(|home| read_data_file(&lua::path(&home), lua::MARKER));
    let values = read
        .as_ref()
        .and_then(|(file, text)| text.as_deref().filter(|_| !file.foreign))
        .and_then(lua::read_back)
        .map(|entries| {
            entries
                .iter()
                .map(|(setting, value)| (setting.id, value.json()))
                .collect()
        });
    State {
        version: VERSION,
        in_session: session.in_session,
        file: read.map(|(file, _)| file),
        values,
        custom: wire_custom(custom, devices),
        devices: wire_devices(devices),
        outcome: None,
    }
}

/// What the person's files set, the device files named for the devices
/// plugged in (Settings' `custom.touchpadDevice`/`custom.mouseDevice`).
pub fn wire_custom(custom: &CustomFiles, devices: &Devices) -> WireCustom {
    let device_file = |of: &dyn Fn(&Device) -> bool| {
        devices
            .list
            .iter()
            .filter(|device| of(device))
            .filter_map(|device| device.hypr_name.as_deref())
            .find_map(|name| custom.scan.device_file(name, None))
    };
    WireCustom {
        options: custom
            .options
            .iter()
            .map(|(id, file)| (*id, file.clone()))
            .collect(),
        take_back: custom.lines.iter().copied().collect(),
        touchpad_device: device_file(&|device| device.kind == DeviceKind::Touchpad),
        mouse_device: device_file(&|device| {
            matches!(device.kind, DeviceKind::Mouse | DeviceKind::PointingStick)
        }),
        gestures: custom.scan.gestures.clone(),
        accel_profile: devices
            .list
            .iter()
            .filter(|device| device.kind == DeviceKind::Touchpad)
            .filter_map(|device| device.hypr_name.as_deref())
            .filter_map(|name| {
                let file = custom.scan.device_file(name, Some("accel_profile"))?;
                Some((name.to_string(), file))
            })
            .collect(),
    }
}

fn wire_devices(devices: &Devices) -> WireDevices {
    let present = |has: bool| !devices.known || has;
    let declared = devices.declared_by_mice();
    let [button275, button276, button277, button278, button279] = declared.buttons;
    let wheel = declared.horizontal_wheel;
    WireDevices {
        known: devices.known,
        list: devices.list.iter().map(WireDevice::of).collect(),
        present: [
            ("touchpad", present(devices.has_touchpad())),
            ("clickpad", present(devices.has_clickpad())),
            ("touchscreen", present(devices.has_touchscreen())),
            ("tablet", present(devices.has_tablet())),
            ("otherPointer", present(devices.has_other_pointer())),
            ("button275", present(button275)),
            ("button276", present(button276)),
            ("button277", present(button277)),
            ("button278", present(button278)),
            ("button279", present(button279)),
            ("horizontalWheel", present(wheel)),
            (
                "extraButtons",
                present(declared.buttons.contains(&true) || wheel),
            ),
        ]
        .into(),
        mouse_dpi: devices.mouse_dpi(),
        base_dpi: devices.base_dpi(),
    }
}

/// What `input.lua` held before this write: each setting with its value
/// (none without a file); `None` when it can't be read back.
fn before_write(session: &InputSession) -> Option<Vec<(&'static Setting, lua::LuaValue)>> {
    let Some(home) = session.lua_home() else {
        return Some(Vec::new());
    };
    let (file, text) = read_data_file(&lua::path(&home), lua::MARKER);
    match text {
        _ if !file.exists => Some(Vec::new()),
        Some(text) if !file.foreign => lua::read_back(&text),
        _ => None,
    }
}

/// `input sync`.
fn sync(session: &InputSession, whole: bool, retry_reload: bool, forced: &[&'static str]) -> State {
    let custom = session.custom();
    let devices = session.devices();
    let outcome = match session.store() {
        Err(error) => Outcome {
            error: Some(error),
            ..Outcome::default()
        },
        Ok(store) => {
            let input = InputLua::from_store(&store[super::STORE_PREFIX]);
            let before = if whole { None } else { before_write(session) };
            let skip = |id: &str| custom.options.contains_key(id);
            let asked = super::Asked {
                before: before.as_deref(),
                retry_reload,
                skip: &skip,
                defaults: Defaults {
                    mouse_dpi: devices.base_dpi(),
                },
                forced,
            };
            let seams = session.pointing_seams(session.base());
            // First, so that a reload of the apply below binds them too. The
            // catalogs are read only when a row is set: nothing needs them
            // to write the file without a line.
            let chosen = &store[super::STORE_PREFIX][super::buttons::STORE_KEY];
            let catalogs = if chosen.as_object().is_some_and(|rows| !rows.is_empty()) {
                crate::catalog::discover(&session.shortcuts_dirs)
            } else {
                Default::default()
            };
            let buttons = super::buttons::apply(&seams, chosen, &catalogs);
            let report = super::apply(&seams, &input, &asked);
            let mut outcome = Outcome::of(&report, if before.is_some() { "file" } else { "whole" });
            outcome.add_buttons(&seams, buttons);
            outcome
        }
    };
    State {
        outcome: Some(outcome),
        ..state(session, &custom, &devices)
    }
}

/// `input preview`'s answer.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PreviewAnswer {
    pub version: u32,
    /// The value was handed to the session's `live()`.
    pub handed: bool,
    /// Why not: `custom` (the person's config sets it), `value` (outside
    /// its bounds), `noBase` (no base loaded, or no Hyprland session).
    pub skipped: Option<&'static str>,
    /// The session's error, for the log (Settings never shows it).
    pub error: Option<String>,
}

/// `input preview`: Settings' `PointingState::preview`, its work.
fn preview(session: &InputSession, setting: &'static Setting, value: f64) -> PreviewAnswer {
    let answer = |skipped: Option<&'static str>, error: Option<String>| PreviewAnswer {
        version: VERSION,
        handed: skipped.is_none() && error.is_none(),
        skipped,
        error,
    };
    if session.custom().options.contains_key(setting.id) {
        return answer(Some("custom"), None);
    }
    let entry = match setting.accept(&serde_json::json!(value)) {
        Some(Held::Number(number)) => lua::LuaValue::Number(number),
        Some(Held::Integer(number)) => lua::LuaValue::Integer(number),
        _ => return answer(Some("value"), None),
    };
    let Ok(chunk) = lua::live_chunk(&[(setting, entry)]) else {
        return answer(Some("value"), None);
    };
    if !session.base() {
        return answer(Some("noBase"), None);
    }
    match session.compositor.output(&super::repl(chunk)) {
        Ok(_) => answer(None, None),
        Err(error) => answer(None, Some(error)),
    }
}

/// `input measure start` and `stop`'s answer.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MeasureAnswer {
    pub version: u32,
    /// The measurement started; `null` when none did, and after `stop`.
    pub measuring: Option<Measuring>,
    /// Why none started: `customFile` (the person's own `hl.device` sets
    /// its acceleration), `refused` (the session refused, or no base to
    /// put it back with), `notMeasurable` (no such touchpad plugged in
    /// that can be measured: Settings starts nothing).
    pub problem: Option<&'static str>,
    /// The session's error, for the log.
    pub error: Option<String>,
}

/// A touchpad being measured.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Measuring {
    /// Its Hyprland name.
    pub pad: String,
    /// Its own name.
    pub name: String,
    pub width_mm: f64,
    /// The pixels per unit it moves the pointer by: a pass's identity.
    pub factor: f64,
    pub pass: u8,
}

/// `input measure start`: the core of Settings' `start_measure` (Settings
/// stops another touchpad's measurement first, with `measure stop`).
fn measure_start(session: &InputSession, pad: &str, pass: u8) -> MeasureAnswer {
    let answer = |measuring, problem, error| MeasureAnswer {
        version: VERSION,
        measuring,
        problem,
        error,
    };
    let devices = session.devices();
    let Some(device) = devices.touchpad(pad).filter(|device| device.measurable()) else {
        return answer(None, Some("notMeasurable"), None);
    };
    let name = device.hypr_name.clone().expect("measurable");
    if session
        .scan()
        .device_file(&name, Some("accel_profile"))
        .is_some()
    {
        return answer(None, Some("customFile"), None);
    }
    let width_mm = device.width_mm.expect("measurable");
    let mut factor = curve::measure_factor(width_mm);
    if pass > 1 {
        factor /= 5.0;
    }
    let profile = format!("custom {}", curve::points_text(1.0, &[0.0, factor]));
    let Some(argv) = super::device_profile_argv(&name, &profile) else {
        return answer(None, Some("refused"), None);
    };
    // Without the base, nothing would put the touchpad back.
    if !session.base() {
        let error = "the Hyprnux base isn't loaded".to_string();
        return answer(None, Some("refused"), Some(error));
    }
    match session.compositor.output(&argv) {
        Ok(_) => answer(
            Some(Measuring {
                pad: name,
                name: device.name.clone(),
                width_mm,
                factor,
                pass,
            }),
            None,
            None,
        ),
        Err(error) => answer(None, Some("refused"), Some(error)),
    }
}

/// `input measure stop`: the touchpad `pad` gets back the profile the
/// base gives it for the store's settings (none when the store can't be
/// read, which `error` says).
fn measure_stop(session: &InputSession, pad: &str) -> MeasureAnswer {
    let (input, store_error) = match session.store() {
        Ok(store) => (store[super::STORE_PREFIX].clone(), None),
        Err(error) => (Value::Null, Some(format!("the store: {error}"))),
    };
    let error = match super::restore_argv(&input, pad) {
        None => Some("the touchpad's name can't be handed to the session".to_string()),
        Some(argv) => session.compositor.output(&argv).err(),
    };
    MeasureAnswer {
        version: VERSION,
        measuring: None,
        problem: None,
        error: error.or(store_error),
    }
}

/// `input take-back`'s answer.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TakeBackAnswer {
    pub version: u32,
    /// Why it wasn't (all) done: `noLine` (nothing written), `writeFailed`,
    /// `reloadFailed` (taken back, the session not reloaded).
    pub problem: Option<&'static str>,
    /// What the person's files set now.
    pub custom: WireCustom,
}

/// `input take-back <id>` through `seams` (their `stamp` names the copy).
pub fn take_back(session: &InputSession, seams: &Seams, id: &str) -> TakeBackAnswer {
    let problem = super::take_back(seams, id)
        .and_then(Result::err)
        .map(super::TakeBackProblem::code);
    TakeBackAnswer {
        version: VERSION,
        problem,
        custom: wire_custom(&session.custom(), &session.devices()),
    }
}
