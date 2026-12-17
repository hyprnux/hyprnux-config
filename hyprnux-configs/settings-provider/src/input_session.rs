//! What one `input`, `gestures`, `special-workspaces`, `workspaces` or
//! `apps` command works on: the shortcuts'
//! [`Session`] (the same compositor choice, `Compositor::from_env`, and the
//! same config folder), plus what the input engine reads of the machine.
//!
//! - The config folder is the one `keybinds.json` sits in
//!   (`$XDG_CONFIG_HOME`, or the fixture's redirected one): the `hyprland`
//!   store `hyprland.json` Settings saves there (read from disk, as `sync`
//!   reads `keybinds.json`), and the `special-workspaces` store
//!   `special-workspaces.json`, `hypr/hyprnux/input.lua`,
//!   `gestures.lua`, `special-workspaces.lua` and `settings.lua` written
//!   there, the person's `hypr/custom.lua` read there. No folder
//!   (`Session::paths` is `None`): the session is refused, nothing is read
//!   or written.
//! - In a Hyprland session only (as Settings runs these sources only
//!   then): the person's files are read, the data files written, a
//!   take-back made, the workspace rules and the screens asked.
//!   [`Compositor::Real`] is in one when Hyprland's socket
//!   is there (`crate::hyprctl::hyprland_running`), a
//!   [`Compositor::Fixture`] unless its session file plays none
//!   (`noHyprland`), [`Compositor::Refuse`] never.
//! - The machine: the devices plugged in and the packages' Hyprland
//!   folders ([`Machine`]): the system's for `Real`, the fake computer a
//!   fixture's session file names for `Fixture`, none for `Refuse`.

use std::path::PathBuf;
use std::sync::Arc;

use serde::Serialize;
use serde_json::Value;

use crate::catalog::Catalogs;
use crate::compositor::Compositor;
use crate::gesture_model::{self as model, Touchpad};
use crate::gestures::Callers;
use crate::hypr_session::SessionCommands;
use crate::model::{KeybindsFile, Override, Paths};
use crate::pointing::devices::{self, Devices, Roots};
use crate::pointing::{custom, CustomFiles};
use crate::session::Session;
use crate::update::{FileWriter, MAX_FILE_BYTES};

/// The `hyprland` store's file, next to `keybinds.json`.
pub const STORE_FILE: &str = "hyprland.json";

/// A data file the engine writes (`input.lua`, `gestures.lua`), as a
/// state answer gives it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct WireFile {
    pub path: String,
    pub exists: bool,
    /// Its first line isn't the engine's marker: never replaced.
    pub foreign: bool,
}

/// The data file at `path`, whose first line is `marker` when it's ours,
/// with its text (`None`: missing, unreadable, or over
/// [`MAX_FILE_BYTES`], as the write refuses it).
pub fn read_data_file(path: &std::path::Path, marker: &str) -> (WireFile, Option<String>) {
    let read = crate::files::read_bounded(path, MAX_FILE_BYTES);
    let exists = match &read {
        Ok(_) => true,
        Err(error) => error.kind() != std::io::ErrorKind::NotFound,
    };
    let text = read
        .ok()
        .filter(|bytes| bytes.len() as u64 <= MAX_FILE_BYTES)
        .and_then(|bytes| String::from_utf8(bytes).ok());
    let file = WireFile {
        path: path.display().to_string(),
        exists,
        foreign: text
            .as_deref()
            .is_some_and(|text| text.lines().next() != Some(marker)),
    };
    (file, text)
}

/// Where the input engine reads the computer.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Machine {
    /// The devices' files; `None`: no device is known.
    pub devices: Option<Roots>,
    /// The packages' Hyprland folders, read for a file calling
    /// `hl.gesture`.
    pub packages: Vec<PathBuf>,
}

impl Machine {
    /// The system's: `/proc`, `/sys`, udev's database, and
    /// `/usr/share/hyprnux/hyprland.d` then `/etc/hyprnux/hyprland.d`.
    pub fn system() -> Self {
        Self {
            devices: Some(Roots::system()),
            packages: vec![
                PathBuf::from(custom::PACKAGES_DIR),
                PathBuf::from(custom::MACHINE_DIR),
            ],
        }
    }

    /// A fake computer under `dir` (a fixture's, a test's): its devices
    /// under `devices/` ([`Roots::under`]), its packages' folders at the
    /// system's paths under `dir`.
    #[cfg(any(test, debug_assertions))]
    pub fn under(dir: &std::path::Path) -> Self {
        let inside = |path: &str| dir.join(path.trim_start_matches('/'));
        Self {
            devices: Some(Roots::under(&dir.join("devices"))),
            packages: vec![inside(custom::PACKAGES_DIR), inside(custom::MACHINE_DIR)],
        }
    }
}

/// One `input`/`gestures` command's session.
pub struct InputSession {
    pub compositor: Arc<Compositor>,
    /// `keybinds.json`'s places; `None`: refused.
    pub paths: Option<Paths>,
    pub shortcuts_dirs: Vec<PathBuf>,
    /// In a Hyprland session (see the module doc).
    pub in_session: bool,
    pub machine: Machine,
    /// The state folder (`$XDG_STATE_HOME`, else `~/.local/state`) the
    /// window modes' theme level is under; `None` when the session is
    /// refused or no home folder is known. A test build has none (the host's
    /// own state folder is never read): a test sets it.
    pub state_home: Option<PathBuf>,
}

impl InputSession {
    /// The command's session: [`Session::from_env`] (refused in a test
    /// build), then the machine its compositor stands for.
    pub fn from_env() -> Self {
        Self::of(Session::from_env())
    }

    /// `session`, with what its compositor says of the session and the
    /// machine.
    pub fn of(session: Session) -> Self {
        let Session {
            compositor,
            paths,
            shortcuts_dirs,
        } = session;
        #[cfg(not(test))]
        let state_home = paths.as_ref().and_then(|_| crate::xdg::state_home());
        #[cfg(test)]
        let state_home = None;
        let (in_session, machine) = match &compositor {
            Compositor::Real => (crate::hyprctl::hyprland_running(), Machine::system()),
            #[cfg(any(test, debug_assertions))]
            Compositor::Fixture { .. } => (
                compositor.reaches_hyprland(),
                compositor
                    .fixture_machine()
                    .map(|dir| Machine::under(&dir))
                    .unwrap_or_default(),
            ),
            Compositor::Refuse => (false, Machine::default()),
        };
        Self {
            compositor: Arc::new(compositor),
            paths,
            shortcuts_dirs,
            in_session,
            machine,
            state_home,
        }
    }

    /// `$XDG_CONFIG_HOME` (the folder `hyprnux/keybinds.json` is in);
    /// `None`: refused.
    pub fn config_home(&self) -> Option<PathBuf> {
        let paths = self.paths.as_ref()?;
        Some(paths.keybinds_json.parent()?.parent()?.to_path_buf())
    }

    /// The config folder the data files are written under: only in a
    /// Hyprland session.
    pub fn lua_home(&self) -> Option<PathBuf> {
        self.config_home().filter(|_| self.in_session)
    }

    /// The person's Hyprland config folder (`hypr/` of the config
    /// folder): only in a Hyprland session.
    pub fn hypr_dir(&self) -> Option<PathBuf> {
        Some(self.lua_home()?.join("hypr"))
    }

    /// Whether files may be written at all: the session isn't refused.
    pub(crate) fn writer(&self) -> FileWriter {
        if self.paths.is_some() {
            FileWriter::Real
        } else {
            FileWriter::Refuse
        }
    }

    /// The `hyprland` store as Settings saved it: `{}` while it doesn't
    /// exist; `Err` with why it can't be read (`refused`, `unreadable`,
    /// `invalidJson` for a text that isn't a JSON object).
    pub fn store(&self) -> Result<Value, &'static str> {
        self.read_store(STORE_FILE)
    }

    /// The store `file` of the config folder's `hyprnux/` as Settings
    /// saved it (`hyprland.json`, `special-workspaces.json`), read
    /// as [`Self::store`] reads the `hyprland` one.
    pub fn read_store(&self, file: &str) -> Result<Value, &'static str> {
        let Some(config_home) = self.config_home() else {
            return Err("refused");
        };
        let path = config_home.join("hyprnux").join(file);
        let text = match std::fs::read_to_string(&path) {
            Ok(text) => text,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                return Ok(Value::Object(Default::default()))
            }
            Err(_) => return Err("unreadable"),
        };
        match serde_json::from_str::<Value>(&text) {
            Ok(store @ Value::Object(_)) => Ok(store),
            _ => Err("invalidJson"),
        }
    }

    /// The person's own config, read as the base reads it (nothing outside
    /// a Hyprland session).
    pub fn scan(&self) -> custom::CustomScan {
        self.hypr_dir()
            .map(|dir| custom::scan(&dir))
            .unwrap_or_default()
    }

    /// What the person's own config sets (nothing outside a Hyprland
    /// session).
    pub fn custom(&self) -> CustomFiles {
        crate::pointing::custom_files_of(self.scan())
    }

    /// The devices plugged in (none known without the machine's files).
    pub fn devices(&self) -> Devices {
        self.machine
            .devices
            .as_ref()
            .map(devices::scan)
            .unwrap_or_default()
    }

    /// What the person's files (read once, `scan`) and the packages'
    /// files do with the gestures.
    pub fn callers(&self, scan: &custom::CustomScan) -> Callers {
        Callers::of(scan, || custom::gesture_caller_in(&self.machine.packages))
    }

    /// Whether the Hyprnux base is loaded: asked only in a Hyprland
    /// session ([`crate::hypr_session::base_present`]).
    pub fn base(&self) -> bool {
        self.in_session && crate::hypr_session::base_present(self.compositor.as_ref())
    }

    /// The commands the engine's applies go through.
    pub fn commands(&self) -> Arc<dyn SessionCommands> {
        self.compositor.clone()
    }

    /// The pointing engine's seams, the base's presence `base` asked once.
    pub fn pointing_seams(&self, base: bool) -> crate::pointing::Seams {
        crate::pointing::Seams {
            writer: self.writer(),
            config_home: self.lua_home(),
            hypr_dir: self.hypr_dir(),
            commands: self.commands(),
            base: Arc::new(move || base),
            stamp: Arc::new(crate::pointing::stamp_of_now),
        }
    }

    /// The gestures engine's seams, the base's presence `base` and the
    /// callers `callers` read once.
    pub fn gestures_seams(&self, base: bool, callers: Callers) -> crate::gestures::Seams {
        crate::gestures::Seams {
            writer: self.writer(),
            config_home: self.lua_home(),
            commands: self.commands(),
            base: Arc::new(move || base),
            callers: Arc::new(move || callers.clone()),
        }
    }

    /// The special workspaces engine's seams, the base's presence
    /// `base` asked once.
    pub fn special_workspaces_seams(&self, base: bool) -> crate::special_workspaces::Seams {
        crate::special_workspaces::Seams {
            writer: self.writer(),
            config_home: self.lua_home(),
            compositor: self.compositor.clone(),
            base: Arc::new(move || base),
        }
    }

    /// The default apps' seams: the base asked only when
    /// `settings.lua` would be created, and only in a Hyprland session.
    pub fn apps_seams(&self) -> crate::apps::Seams {
        let commands = self.commands();
        let in_session = self.in_session;
        crate::apps::Seams {
            writer: self.writer(),
            config_home: self.config_home(),
            in_session,
            compositor: self.compositor.clone(),
            base: Arc::new(move || {
                in_session && crate::hypr_session::base_present(commands.as_ref())
            }),
        }
    }

    /// The shortcuts a gesture may run, `<source>/<id>` (Settings'
    /// `KeybindsState::gesture_shortcuts`, TRANSITIONAL until Settings drops its copy): each
    /// catalog action a person can pick (not a modifier tap), but a
    /// `hyprnux-shell` one turned off entirely in `keybinds.json`, of that
    /// shape ([`model::shortcut_shape`]).
    pub fn gesture_shortcuts(&self) -> Vec<String> {
        let catalogs = crate::catalog::discover(&self.shortcuts_dirs);
        let file = self
            .paths
            .as_ref()
            .and_then(|paths| crate::model::load(paths).ok());
        gesture_shortcuts(&catalogs, file.as_ref())
    }
}

/// [`InputSession::gesture_shortcuts`] of `catalogs` and `file` (`None`:
/// `keybinds.json` unreadable, nothing turned off).
pub fn gesture_shortcuts(catalogs: &Catalogs, file: Option<&KeybindsFile>) -> Vec<String> {
    let off = |source: &str, id: &str| {
        source == model::SHELL_SOURCE
            && file.is_some_and(|file| {
                file.overrides
                    .get(source)
                    .and_then(|actions| actions.get(id))
                    == Some(&Override::Off)
            })
    };
    catalogs
        .sources
        .iter()
        .flat_map(|catalog| {
            catalog
                .actions
                .iter()
                .filter(|action| !action.is_modifier_tap && !off(&catalog.source, &action.id))
                .map(|action| format!("{}/{}", catalog.source, action.id))
        })
        .filter(|id| model::shortcut_shape(id))
        .collect()
}

/// The touchpad's multi-finger drag and tap to click as the store holds
/// them, the base's defaults when it doesn't (Settings'
/// `gestures_touchpad`): what the gestures' conflicts depend on.
pub fn touchpad_of(store: &Value) -> Touchpad {
    let default = Touchpad::default();
    let touchpad = &store["input"]["touchpad"];
    Touchpad {
        drag: touchpad["drag_3fg"]
            .as_u64()
            .and_then(|drag| u8::try_from(drag).ok())
            .filter(|drag| *drag <= 2)
            .unwrap_or(default.drag),
        tap_to_click: touchpad["tap_to_click"]
            .as_bool()
            .unwrap_or(default.tap_to_click),
    }
}

/// Whether the store's `desktopsVertical` is on: the boolean
/// `true` and nothing else, as the base reads `desks_vertical`.
pub fn desktops_vertical_of(store: &Value) -> bool {
    store[crate::apps::DESKTOPS_VERTICAL_KEY].as_bool() == Some(true)
}

/// Whether the desktops sit one above the other, as the base decides it
/// (`lib/modes.lua`, `M.vertical`): the general window mode is Scrolling
/// (the copy of it Window modes keeps in the store, `windowModeGeneral`,
/// [`crate::window_modes::GENERAL_MODE_KEY`]) or `desktopsVertical` is on.
/// No copy reads as not Scrolling. This is the axis the gestures' defaults
/// follow ([`model::defaults`]).
pub fn vertical_axis_of(store: &Value) -> bool {
    desktops_vertical_of(store)
        || store[crate::window_modes::GENERAL_MODE_KEY].as_str() == Some("scrolling")
}

#[cfg(test)]
pub(crate) mod tests {
    use std::path::Path;

    use super::*;
    use crate::compositor::FixtureCommands;

    /// A session over `config` (its `hyprnux/keybinds.json` folder's
    /// parent) with `compositor`, the fake computer `machine`.
    pub(crate) fn session(
        config: &Path,
        compositor: Compositor,
        machine: Option<&Path>,
    ) -> InputSession {
        let compositor = match machine {
            Some(dir) => compositor.with_machine(dir.to_path_buf()),
            None => compositor,
        };
        InputSession::of(Session {
            compositor,
            paths: Some(Paths::from_config_home(config)),
            shortcuts_dirs: Vec::new(),
        })
    }

    /// A named pipe where a data file belongs is there but unreadable: the
    /// read answers at once, with no text and not as a foreign file.
    #[test]
    fn a_data_file_that_is_a_named_pipe_exists_with_no_text() {
        let dir = crate::testing::test_dir("data-fifo");
        let path = dir.path().join("input.lua");
        crate::testing::make_fifo(&path);
        let (file, text) = read_data_file(&path, "-- marker");
        assert!(file.exists);
        assert!(!file.foreign);
        assert_eq!(text, None);
    }

    /// A fake compositor answering `replies`, the base loaded unless a
    /// reply to [`crate::hypr_session::BASE_LUA`] (`hyprnux.lib ~= nil`)
    /// says otherwise first.
    pub(crate) fn fake(replies: &[(&str, &str)]) -> Compositor {
        let mut replies: Vec<(String, String)> = replies
            .iter()
            .map(|(needle, reply)| (needle.to_string(), reply.to_string()))
            .collect();
        replies.push(("hyprnux.lib ~= nil".to_string(), "true".to_string()));
        Compositor::fixture(PathBuf::new(), true).with_commands(FixtureCommands {
            replies,
            ..FixtureCommands::default()
        })
    }

    /// The session's places follow `keybinds.json`'s; a refused one has
    /// none and reads nothing; outside a Hyprland session neither the
    /// person's files nor the data files have a place, and the base isn't
    /// asked.
    #[test]
    fn the_places_follow_keybinds_json_and_the_session() {
        let dir = crate::testing::test_dir("input-session-places");
        let config = dir.path().join("config");
        let inside = session(&config, fake(&[]), None);
        assert_eq!(inside.config_home(), Some(config.clone()));
        assert_eq!(inside.hypr_dir(), Some(config.join("hypr")));
        assert!(inside.in_session && inside.base());
        assert_eq!(inside.store(), Ok(serde_json::json!({})));
        std::fs::create_dir_all(config.join("hyprnux")).unwrap();
        std::fs::write(config.join("hyprnux").join(STORE_FILE), "[1]").unwrap();
        assert_eq!(inside.store(), Err("invalidJson"));

        let outside = session(
            &config,
            Compositor::fixture(PathBuf::new(), true).with_commands(FixtureCommands {
                no_hyprland: true,
                ..FixtureCommands::default()
            }),
            None,
        );
        assert!(!outside.in_session);
        assert_eq!((outside.lua_home(), outside.hypr_dir()), (None, None));
        assert!(!outside.base());
        assert!(outside.compositor.command_log().is_empty());

        let refused = InputSession::of(Session {
            compositor: Compositor::Refuse,
            paths: None,
            shortcuts_dirs: Vec::new(),
        });
        assert_eq!(refused.store(), Err("refused"));
        assert_eq!(refused.config_home(), None);
        assert!(!refused.in_session && !refused.base());
        assert_eq!(refused.machine, Machine::default());
        assert!(!refused.devices().known);
    }

    /// The gestures' shortcuts: every catalog action but a modifier tap
    /// and a `hyprnux-shell` one turned off; the touchpad from the store.
    #[test]
    fn the_gesture_shortcuts_leave_out_a_shell_action_turned_off() {
        let dir = crate::testing::test_dir("input-session-shortcuts");
        let catalogs_dir = dir.path().join("shortcuts.d");
        std::fs::create_dir_all(&catalogs_dir).unwrap();
        std::fs::write(
            catalogs_dir.join("hyprnux-shell.json"),
            r#"{"source": "hyprnux-shell", "actions": [
                {"id": "launcher", "label": "Launcher", "global": "a"},
                {"id": "overview", "label": "Overview", "global": "b"}]}"#,
        )
        .unwrap();
        let catalogs = crate::catalog::discover(&[catalogs_dir]);
        assert!(!catalogs.sources.is_empty(), "the catalog reads");
        let all = gesture_shortcuts(&catalogs, None);
        assert_eq!(all, ["hyprnux-shell/launcher", "hyprnux-shell/overview"]);
        let mut file = KeybindsFile::default();
        file.overrides.insert(
            "hyprnux-shell".to_string(),
            [("launcher".to_string(), Override::Off)].into(),
        );
        assert_eq!(
            gesture_shortcuts(&catalogs, Some(&file)),
            ["hyprnux-shell/overview"]
        );
        assert_eq!(touchpad_of(&serde_json::json!({})), Touchpad::default());
        assert_eq!(
            touchpad_of(&serde_json::json!({ "input": { "touchpad": {
                "drag_3fg": 2, "tap_to_click": false } } })),
            Touchpad {
                drag: 2,
                tap_to_click: false
            }
        );
        assert_eq!(
            touchpad_of(&serde_json::json!({ "input": { "touchpad": { "drag_3fg": 3 } } })),
            Touchpad::default()
        );
    }

    /// The desktops' axis: vertical for a general Scrolling mode
    /// (the store's copy of it) or the setting, each alone or both; the
    /// setting only as the boolean `true`; no copy is not Scrolling.
    #[test]
    fn the_axis_is_vertical_for_scrolling_or_the_setting() {
        use serde_json::json;
        assert!(!vertical_axis_of(&json!({})));
        assert!(!desktops_vertical_of(&json!({})));
        for (store, setting, axis) in [
            (json!({ "windowModeGeneral": "tiling" }), false, false),
            (json!({ "windowModeGeneral": "floating" }), false, false),
            (json!({ "windowModeGeneral": "scrolling" }), false, true),
            (json!({ "windowModeGeneral": "Scrolling" }), false, false),
            (json!({ "windowModeGeneral": 3 }), false, false),
            (json!({ "desktopsVertical": true }), true, true),
            (json!({ "desktopsVertical": false }), false, false),
            (json!({ "desktopsVertical": "true" }), false, false),
            (json!({ "desktopsVertical": 1 }), false, false),
            (json!({ "desktopsVertical": null }), false, false),
            (
                json!({ "desktopsVertical": true, "windowModeGeneral": "scrolling" }),
                true,
                true,
            ),
            (
                json!({ "desktopsVertical": true, "windowModeGeneral": "tiling" }),
                true,
                true,
            ),
            (
                json!({ "desktopsVertical": false, "windowModeGeneral": "scrolling" }),
                false,
                true,
            ),
        ] {
            assert_eq!(desktops_vertical_of(&store), setting, "{store}");
            assert_eq!(vertical_axis_of(&store), axis, "{store}");
        }
        // Not an object (a store is never read as one): not vertical.
        assert!(!vertical_axis_of(&json!([1])));
        assert!(!vertical_axis_of(&Value::Null));
    }

    /// Neither `Fixture` nor `Refuse` ever spawns a process: every `input`
    /// and `gestures` command, and each seam the engines call directly,
    /// over a fake compositor (answering, outside a Hyprland session,
    /// failing every call) and a refused one (with places and without),
    /// leaves [`crate::hyprctl::run_hyprctl`], the only place this utility
    /// spawns one, unentered. The control: `Real` enters it (and is refused
    /// there, as in every test build).
    #[test]
    fn neither_fixture_nor_refuse_spawns_a_process() {
        use crate::gesture_model::{Action, Direction, Gesture};
        use crate::hyprctl::{calls_on_this_thread, HYPRCTL};

        let before = calls_on_this_thread();
        let failing = || {
            Compositor::fixture(PathBuf::new(), true).with_commands(FixtureCommands {
                fail: Some(HYPRCTL.to_string()),
                ..FixtureCommands::default()
            })
        };
        let outside = || {
            Compositor::fixture(PathBuf::new(), true).with_commands(FixtureCommands {
                no_hyprland: true,
                ..FixtureCommands::default()
            })
        };
        let answering = || {
            fake(&[
                ("hyprnux.input.live", "ok"),
                ("hyprnux.gestures.apply", "ok"),
            ])
        };
        let gesture = Gesture::new(3, Direction::Up, Action::Close).to_entry();
        let store = serde_json::json!({
            "input": { "mouse": { "speed": 0.5 }, "touchpad": { "speed": 0.2 } },
            "gestures": { "list": [gesture] },
        });
        let pad = "ven_06cb:00-06cb:cff9-touchpad";
        let input_commands: [&[&str]; 7] = [
            &["state"],
            &["sync"],
            &["sync", "--whole", "--retry-reload"],
            &["preview", "input.mouse.speed", "0.4"],
            &["measure", "start", pad, "1"],
            &["measure", "stop", pad],
            &["take-back", "pointer.focus"],
        ];
        let gestures_commands: [&[&str]; 3] = [&["state"], &["sync"], &["sync", "--retry-reload"]];
        let special_commands: [&[&str]; 3] = [
            &["state"],
            &["sync"],
            &["sync", "--retry-reload", "--apps", "{}"],
        ];
        let workspaces_commands: [&[&str]; 2] = [&["state"], &["state", "--count", "3"]];
        let apps_commands: [&[&str]; 3] = [
            &["state"],
            &["sync"],
            &["sync", "--retry-reload", "--command", "terminal", "foot"],
        ];
        let words = |args: &[&str]| args.iter().map(|arg| arg.to_string()).collect::<Vec<_>>();

        let refused = || Compositor::Refuse;
        let makers: [(&str, &dyn Fn() -> Compositor); 4] = [
            ("answering", &answering),
            ("outside", &outside),
            ("failing", &failing),
            ("refused", &refused),
        ];
        for (label, make) in makers {
            for places in [true, false] {
                let dir = crate::testing::test_dir("input-session-no-spawn");
                let config = dir.path();
                crate::pointing::devices::tests::fixture(&config.join("devices"));
                std::fs::create_dir_all(config.join("hyprnux")).unwrap();
                std::fs::write(config.join("hyprnux").join(STORE_FILE), store.to_string()).unwrap();
                std::fs::create_dir_all(config.join("hypr")).unwrap();
                std::fs::write(
                    config.join("hypr/custom.lua"),
                    "hl.config({\n    input = {\n        follow_mouse = 2,\n    },\n})\n",
                )
                .unwrap();
                let compositor = match make() {
                    Compositor::Refuse => Compositor::Refuse,
                    fixture => fixture.with_machine(config.to_path_buf()),
                };
                let session = InputSession::of(Session {
                    compositor,
                    paths: places.then(|| Paths::from_config_home(config)),
                    shortcuts_dirs: Vec::new(),
                });
                for args in input_commands {
                    let command = crate::pointing::command::parse(&words(args)).unwrap();
                    let _ = crate::pointing::command::run(&command, &session);
                }
                for args in gestures_commands {
                    let command = crate::gestures::command::parse(&words(args)).unwrap();
                    let _ = crate::gestures::command::run(command, &session);
                }
                std::fs::write(
                    config
                        .join("hyprnux")
                        .join(crate::special_workspaces::STORE_FILE),
                    r#"{"version": 1, "workspaces": {"term": {"launch": ["foot"]}}}"#,
                )
                .unwrap();
                for args in special_commands {
                    let command = crate::special_workspaces::command::parse(&words(args)).unwrap();
                    let _ = crate::special_workspaces::command::run(command, &session);
                }
                for args in workspaces_commands {
                    let command = crate::workspaces::command::parse(&words(args)).unwrap();
                    let _ = crate::workspaces::command::run(command, &session);
                }
                for args in apps_commands {
                    let command = crate::apps::command::parse(&words(args)).unwrap();
                    let _ = crate::apps::command::run(command, &session);
                }
                let _ = session.compositor.workspace_rules();
                let _ = session.compositor.monitors();
                let _ = session.compositor.apps_state();
                let _ = crate::apps::apply(&session.apps_seams(), &Default::default());
                let commands = session.commands();
                let reload = vec![HYPRCTL.to_string(), "reload".to_string()];
                let _ = commands.run(&reload);
                let _ = commands.output(&reload);
                let _ = commands.reaches_hyprland();
                let _ = crate::hypr_session::reload_hyprland_keeping_zoom(commands.as_ref());
                let _ = crate::hypr_session::base_present(commands.as_ref());
                let input = crate::pointing::InputLua::from_store(&store["input"]);
                let asked = crate::pointing::Asked {
                    before: None,
                    retry_reload: true,
                    skip: &|_| false,
                    defaults: crate::pointing::lua::Defaults::default(),
                    forced: &[],
                };
                let _ = crate::pointing::apply(&session.pointing_seams(true), &input, &asked);
                let content = crate::gestures::command::content_of(
                    &store["gestures"],
                    &[],
                    Touchpad::default(),
                    vertical_axis_of(&store),
                );
                let callers = session.callers(&session.scan());
                let _ =
                    crate::gestures::apply(&session.gestures_seams(true, callers), &content, true);
                assert_eq!(
                    calls_on_this_thread(),
                    before,
                    "{label}, places {places}: run_hyprctl entered"
                );
            }
        }

        // The control: the count does move when `run_hyprctl` is entered.
        let _ = SessionCommands::output(
            &Compositor::Real,
            &[HYPRCTL.to_string(), "reload".to_string()],
        );
        assert_eq!(calls_on_this_thread(), before + 1);
    }
}
