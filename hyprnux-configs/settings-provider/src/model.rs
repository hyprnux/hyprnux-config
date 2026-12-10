//! `keybinds.json` (v1): the truth Settings itself writes, plus
//! the paths every generated file lives at and the `load`/
//! [`write_generated`] pipeline that ties this file to `generate`'s two Lua
//! outputs. Settings alone writes `keybinds.json` (through `provider`);
//! this utility writes the two Lua files (`sync`).

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Deserializer, Serialize, Serializer};

use super::catalog::Catalogs;
use super::generate;

/// The only version this crate can read or write. A file with any other
/// `version` — or one that isn't valid JSON — is [`Unreadable`] and is
/// never overwritten.
pub const CURRENT_VERSION: u32 = 1;

/// Why [`load`] couldn't read `keybinds.json`. A *missing* file isn't this
/// — it loads as [`KeybindsFile::default`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Unreadable {
    InvalidJson(String),
    UnsupportedVersion(u32),
    /// The debug-only `HYPRNUX_SETTINGS_KEYBINDS_FIXTURE`/
    /// `HYPRNUX_SETTINGS_SHORTCUTS_DIR` seam couldn't be honoured safely
    /// (see `keybinds::roots::decide`) — no read, no write, ever, for this
    /// session. Sticks: nothing in `KeybindsState` ever moves a session out
    /// of this state once it's set.
    Refused,
}

/// One managed keybind (an entry of `binds[]`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Bind {
    pub id: String,
    /// Hyprland bind text, exactly as captured (`Shortcut::to_hyprland`).
    pub keys: String,
    /// Literal text: shown in the list, and written as the bind's own
    /// Hyprland `description` — it must stay stable across a language
    /// change.
    pub name: String,
    #[serde(default = "default_true")]
    pub enabled: bool,
    pub action: Action,
}

fn default_true() -> bool {
    true
}

/// What a "yours" bind does (`action.type`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum Action {
    /// A desktop-file id (with or without its `.desktop` suffix).
    App { app: String },
    /// A shell command line, run through `sh -c` as written.
    Command { command: String },
    /// Any catalog action that has a dispatcher, the shell's included.
    Catalog { source: String, id: String },
}

/// `overrides[source][id]`: either a list of combos that
/// replaces the catalog action's own defaults, or `false` to turn it off
/// entirely. An override equal to the defaults is dropped rather than kept
/// (a caller's job, not this type's).
#[derive(Debug, Clone, PartialEq)]
pub enum Override {
    Combos(Vec<String>),
    Off,
}

impl Serialize for Override {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        match self {
            Override::Combos(combos) => combos.serialize(serializer),
            Override::Off => false.serialize(serializer),
        }
    }
}

impl<'de> Deserialize<'de> for Override {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let value = serde_json::Value::deserialize(deserializer)?;
        match value {
            // `true` isn't a meaningful override value (the format only
            // ever writes `false`/a list), but reading it as "off" rather
            // than failing the whole file follows this format's general
            // rule of tolerating a hand edit rather than refusing it.
            serde_json::Value::Bool(_) => Ok(Override::Off),
            serde_json::Value::Array(_) => serde_json::from_value(value)
                .map(Override::Combos)
                .map_err(serde::de::Error::custom),
            other => Err(serde::de::Error::custom(format!(
                "expected a list of combos or false, got {other}"
            ))),
        }
    }
}

/// A combo `hl.unbind` removed (an entry of `disabled[]`). Its identity
/// is `(modmask, key.to_lowercase())`; `removed` records what was on that
/// combo *at the moment it was turned off* — catalog and "yours" binds
/// excluded (those are bound again as rebinds).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DisabledCombo {
    pub modmask: u32,
    pub key: String,
    #[serde(default)]
    pub removed: Vec<RemovedBind>,
}

/// One foreign bind recorded in a [`DisabledCombo`]'s `removed`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RemovedBind {
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub submap: String,
}

impl DisabledCombo {
    pub fn combo(&self) -> super::combo::Combo {
        super::combo::Combo::new(self.modmask, self.key.clone())
    }
}

/// `keybinds.json` (v1). Unknown top-level fields are kept
/// (`#[serde(flatten)] extra`) so a future version's fields aren't dropped
/// by a round trip through an older binary.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct KeybindsFile {
    pub version: u32,
    #[serde(default)]
    pub binds: Vec<Bind>,
    #[serde(default)]
    pub overrides: BTreeMap<String, BTreeMap<String, Override>>,
    #[serde(default)]
    pub disabled: Vec<DisabledCombo>,
    #[serde(flatten)]
    pub extra: serde_json::Map<String, serde_json::Value>,
}

impl Default for KeybindsFile {
    fn default() -> Self {
        Self {
            version: CURRENT_VERSION,
            binds: Vec::new(),
            overrides: BTreeMap::new(),
            disabled: Vec::new(),
            extra: serde_json::Map::new(),
        }
    }
}

/// The source of Settings' old pick-only catalog (`shortcuts.d/hyprland.json`),
/// replaced by [`CONFIGS_SOURCE`] (D39).
pub const LEGACY_HYPRLAND_SOURCE: &str = "hyprland";
/// The Hyprnux base's own catalog: it binds its rows itself and reads
/// Settings' overrides.
pub const CONFIGS_SOURCE: &str = "hyprnux-configs";

impl KeybindsFile {
    /// D39: carries what an older `keybinds.json` said about the old
    /// `"hyprland"` source over to `"hyprnux-configs"` — its `overrides` and
    /// its `binds[]` of a catalog action — for each id the new catalog also
    /// has (and the old one no longer does). An id that has no counterpart is
    /// left exactly as written, so its "yours" row shows the existing "action
    /// indisponible" state instead of vanishing. An entry the file already
    /// has under `"hyprnux-configs"` wins. Returns whether anything moved.
    pub fn migrate_legacy_sources(&mut self, catalogs: &Catalogs) -> bool {
        let known = |id: &str| {
            catalogs.action(LEGACY_HYPRLAND_SOURCE, id).is_none()
                && catalogs.action(CONFIGS_SOURCE, id).is_some()
        };
        let mut changed = false;
        if let Some(legacy) = self.overrides.get_mut(LEGACY_HYPRLAND_SOURCE) {
            let moving: Vec<String> = legacy.keys().filter(|id| known(id)).cloned().collect();
            let mut moved = Vec::new();
            for id in moving {
                if let Some(value) = legacy.remove(&id) {
                    moved.push((id, value));
                }
            }
            if legacy.is_empty() {
                self.overrides.remove(LEGACY_HYPRLAND_SOURCE);
            }
            if !moved.is_empty() {
                changed = true;
                let target = self
                    .overrides
                    .entry(CONFIGS_SOURCE.to_string())
                    .or_default();
                for (id, value) in moved {
                    target.entry(id).or_insert(value);
                }
            }
        }
        for bind in &mut self.binds {
            if let Action::Catalog { source, id } = &mut bind.action {
                if source == LEGACY_HYPRLAND_SOURCE && known(id) {
                    *source = CONFIGS_SOURCE.to_string();
                    changed = true;
                }
            }
        }
        changed
    }

    /// The override for a catalog action, if any.
    pub fn override_for(&self, source: &str, id: &str) -> Option<&Override> {
        self.overrides.get(source)?.get(id)
    }

    /// The combos a catalog action actually binds right now: its override,
    /// when it's a combo list, else its own `defaults`; empty when the
    /// override turns it [`Override::Off`].
    pub fn effective_combos(&self, source: &str, id: &str, defaults: &[String]) -> Vec<String> {
        match self.override_for(source, id) {
            Some(Override::Combos(combos)) => combos.clone(),
            Some(Override::Off) => Vec::new(),
            None => defaults.to_vec(),
        }
    }
}

/// Every generated file's path, resolved once from `$XDG_CONFIG_HOME`
/// (the appearance cascade's `config_home`: `$HOME/.config` when it is unset,
/// empty or relative — the same rule `manifest::loader::user_settings_dir`
/// uses, and the one the shell's own module follows to find
/// `shortcut-overrides.lua`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Paths {
    pub keybinds_json: PathBuf,
    pub keybinds_lua: PathBuf,
    pub overrides_lua: PathBuf,
    /// False outside a Hyprland session, where [`save`] writes
    /// `keybinds.json` only, never the two `.lua` files under `hypr/`.
    pub hypr_files: bool,
}

impl Paths {
    /// `None` with no home folder known: the files have no place, so the
    /// session is refused (no read, no write, `KeybindsState::paths`).
    pub fn from_env() -> Option<Self> {
        Some(Self::from_config_home(&config_home()?))
    }

    pub fn from_config_home(config_home: &Path) -> Self {
        Self {
            keybinds_json: config_home.join("hyprnux").join("keybinds.json"),
            keybinds_lua: config_home
                .join("hypr")
                .join("hyprnux")
                .join("keybinds.lua"),
            overrides_lua: config_home
                .join("hypr")
                .join("hyprnux")
                .join("shortcut-overrides.lua"),
            hypr_files: true,
        }
    }
}

fn config_home() -> Option<PathBuf> {
    crate::xdg::config_home()
}

/// Reads `keybinds.json`. A missing file is `Ok(KeybindsFile::default())` —
/// nothing has ever been saved yet, not a broken file.
pub fn load(paths: &Paths) -> Result<KeybindsFile, Unreadable> {
    let content = match std::fs::read_to_string(&paths.keybinds_json) {
        Ok(content) => content,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(KeybindsFile::default()),
        Err(e) => return Err(Unreadable::InvalidJson(e.to_string())),
    };
    let file: KeybindsFile =
        serde_json::from_str(&content).map_err(|e| Unreadable::InvalidJson(e.to_string()))?;
    if file.version != CURRENT_VERSION {
        return Err(Unreadable::UnsupportedVersion(file.version));
    }
    Ok(file)
}

/// What one [`save`] changed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ApplyOutcome {
    /// Whether `keybinds.lua`'s content changed.
    pub lua_changed: bool,
    /// Whether `shortcut-overrides.lua`'s content changed. Hyprland watches
    /// only the files its config `require`s: the base reads this one as
    /// data, so a change here alone is never picked up without a reload.
    pub overrides_changed: bool,
    pub generation: String,
}

impl ApplyOutcome {
    /// Whether the compositor must reload for this write to take effect:
    /// either generated file changed.
    pub fn needs_reload(&self) -> bool {
        self.lua_changed || self.overrides_changed
    }
}

/// Why a file couldn't be written: its path and the system's reason.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WriteError {
    pub path: PathBuf,
    pub reason: String,
}

impl std::fmt::Display for WriteError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {}", self.path.display(), self.reason)
    }
}

fn write_file(path: &Path, content: &[u8]) -> Result<(), WriteError> {
    crate::files::write_atomic(path, content).map_err(|e| WriteError {
        path: path.to_path_buf(),
        reason: e.to_string(),
    })
}

/// Writes `keybinds.json`, then [`write_generated`]: what a save did when
/// Settings still wrote every file itself, kept for the tests that start
/// from a saved file.
#[cfg(test)]
pub fn save(
    paths: &Paths,
    file: &KeybindsFile,
    catalogs: &Catalogs,
) -> Result<ApplyOutcome, WriteError> {
    let json = serde_json::to_vec_pretty(file).expect("KeybindsFile always serializes");
    write_file(&paths.keybinds_json, &json)?;
    write_generated(paths, file, catalogs)
}

/// Writes both generated Lua files — each one only when its freshly
/// generated content differs from what's already on disk (never with
/// [`Paths::hypr_files`] false). Every write is atomic
/// ([`crate::files::write_atomic`]). `keybinds.json` is never written here.
pub fn write_generated(
    paths: &Paths,
    file: &KeybindsFile,
    catalogs: &Catalogs,
) -> Result<ApplyOutcome, WriteError> {
    let (lua_text, generation) = generate::keybinds_lua(file, catalogs);
    let overrides_text = generate::overrides_lua(file);

    // Neither is written outside a Hyprland session.
    let lua_changed = paths.hypr_files && write_if_changed(&paths.keybinds_lua, &lua_text)?;
    let overrides_changed =
        paths.hypr_files && write_if_changed(&paths.overrides_lua, &overrides_text)?;

    Ok(ApplyOutcome {
        lua_changed,
        overrides_changed,
        generation,
    })
}

/// Writes `content` to `path` only when it differs from what's already
/// there (or the file doesn't exist yet); returns whether it wrote.
fn write_if_changed(path: &Path, content: &str) -> Result<bool, WriteError> {
    if std::fs::read_to_string(path).ok().as_deref() == Some(content) {
        return Ok(false);
    }
    write_file(path, content.as_bytes())?;
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::catalog::Catalogs;

    fn tmp_paths() -> (tempfile::TempDir, Paths) {
        let dir = crate::testing::test_dir("keybinds-model");
        let paths = Paths::from_config_home(dir.path());
        (dir, paths)
    }

    #[test]
    fn a_missing_file_loads_as_the_default() {
        let (_dir, paths) = tmp_paths();
        assert_eq!(load(&paths).unwrap(), KeybindsFile::default());
    }

    #[test]
    fn round_trips_through_save_and_load() {
        let (_dir, paths) = tmp_paths();
        let mut file = KeybindsFile::default();
        file.binds.push(Bind {
            id: "b3f9a41c2".to_string(),
            keys: "SUPER + ALT + F".to_string(),
            name: "Firefox".to_string(),
            enabled: true,
            action: Action::App {
                app: "firefox.desktop".to_string(),
            },
        });
        save(&paths, &file, &Catalogs::default()).unwrap();
        assert_eq!(load(&paths).unwrap(), file);
    }

    #[test]
    fn unknown_top_level_fields_are_kept() {
        let (_dir, paths) = tmp_paths();
        std::fs::create_dir_all(paths.keybinds_json.parent().unwrap()).unwrap();
        std::fs::write(
            &paths.keybinds_json,
            r#"{"version": 1, "binds": [], "somethingFuture": {"a": 1}}"#,
        )
        .unwrap();
        let file = load(&paths).unwrap();
        assert_eq!(
            file.extra.get("somethingFuture"),
            Some(&serde_json::json!({"a": 1}))
        );
        save(&paths, &file, &Catalogs::default()).unwrap();
        let reloaded = load(&paths).unwrap();
        assert_eq!(
            reloaded.extra.get("somethingFuture"),
            file.extra.get("somethingFuture")
        );
    }

    #[test]
    fn an_unsupported_version_is_unreadable_and_untouched() {
        let (_dir, paths) = tmp_paths();
        std::fs::create_dir_all(paths.keybinds_json.parent().unwrap()).unwrap();
        std::fs::write(&paths.keybinds_json, r#"{"version": 2, "binds": []}"#).unwrap();
        assert_eq!(load(&paths).unwrap_err(), Unreadable::UnsupportedVersion(2));
        // Untouched: still readable back as the same bytes.
        let bytes = std::fs::read_to_string(&paths.keybinds_json).unwrap();
        assert!(bytes.contains("\"version\": 2"));
    }

    #[test]
    fn broken_json_is_unreadable() {
        let (_dir, paths) = tmp_paths();
        std::fs::create_dir_all(paths.keybinds_json.parent().unwrap()).unwrap();
        std::fs::write(&paths.keybinds_json, "{not json").unwrap();
        assert!(matches!(load(&paths), Err(Unreadable::InvalidJson(_))));
    }

    /// A worked example of the file, as a fixture: every
    /// `Action` variant, an active and an "off" override, and a disabled
    /// combo with a recorded `removed` entry.
    #[test]
    fn the_design_s_own_example_file_loads() {
        let (_dir, paths) = tmp_paths();
        std::fs::create_dir_all(paths.keybinds_json.parent().unwrap()).unwrap();
        std::fs::copy(
            Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/data/keybinds/keybinds.json"),
            &paths.keybinds_json,
        )
        .unwrap();
        let file = load(&paths).unwrap();
        assert_eq!(file.binds.len(), 3);
        assert!(!file.binds[2].enabled);
        assert_eq!(
            file.override_for("hyprnux-shell", "controlCenterToggle"),
            Some(&Override::Combos(vec!["SUPER + ALT + C".to_string()]))
        );
        assert_eq!(
            file.override_for("hyprnux-shell", "lock"),
            Some(&Override::Off)
        );
        assert_eq!(file.disabled.len(), 1);
        assert_eq!(file.disabled[0].removed[0].description, "App: Code editor");
    }

    #[test]
    fn an_override_equal_or_not_round_trips_as_written() {
        let (_dir, paths) = tmp_paths();
        let mut file = KeybindsFile::default();
        file.overrides.insert(
            "hyprnux-shell".to_string(),
            BTreeMap::from([
                (
                    "controlCenterToggle".to_string(),
                    Override::Combos(vec!["SUPER + ALT + C".to_string()]),
                ),
                ("lock".to_string(), Override::Off),
            ]),
        );
        save(&paths, &file, &Catalogs::default()).unwrap();
        let reloaded = load(&paths).unwrap();
        assert_eq!(reloaded, file);
        let raw = std::fs::read_to_string(&paths.keybinds_json).unwrap();
        assert!(raw.contains("\"lock\": false"));
    }

    fn configs_catalog_with(ids: &[&str]) -> Catalogs {
        use crate::catalog::{Catalog, CatalogAction, Dispatch};
        Catalogs {
            sources: vec![Catalog {
                source: CONFIGS_SOURCE.to_string(),
                actions: ids
                    .iter()
                    .map(|id| CatalogAction {
                        id: id.to_string(),
                        label: id.to_string(),
                        dispatch: Dispatch::Global("g".to_string()),
                        defaults: vec!["SUPER + Q".to_string()],
                        description: Some("Window: X".to_string()),
                        is_modifier_tap: false,
                        prebound: false,
                        flags: Vec::new(),
                    })
                    .collect(),
                families: Vec::new(),
            }],
        }
    }

    /// D39: an override and a "yours" bind under the old `"hyprland"` source
    /// move to `"hyprnux-configs"` when the new catalog has the id; one it
    /// doesn't have stays put (its row then says "action indisponible").
    #[test]
    fn legacy_hyprland_entries_move_to_hyprnux_configs_when_the_id_exists() {
        let mut file = KeybindsFile::default();
        file.overrides.insert(
            LEGACY_HYPRLAND_SOURCE.to_string(),
            BTreeMap::from([
                (
                    "windowClose".to_string(),
                    Override::Combos(vec!["SUPER + W".to_string()]),
                ),
                ("goneAction".to_string(), Override::Off),
            ]),
        );
        for (bind_id, id) in [("b1", "windowClose"), ("b2", "goneAction")] {
            file.binds.push(Bind {
                id: bind_id.to_string(),
                keys: "SUPER + ALT + X".to_string(),
                name: id.to_string(),
                enabled: true,
                action: Action::Catalog {
                    source: LEGACY_HYPRLAND_SOURCE.to_string(),
                    id: id.to_string(),
                },
            });
        }
        let catalogs = configs_catalog_with(&["windowClose"]);
        assert!(file.migrate_legacy_sources(&catalogs));

        assert_eq!(
            file.override_for(CONFIGS_SOURCE, "windowClose"),
            Some(&Override::Combos(vec!["SUPER + W".to_string()]))
        );
        assert_eq!(
            file.override_for(LEGACY_HYPRLAND_SOURCE, "windowClose"),
            None
        );
        assert_eq!(
            file.override_for(LEGACY_HYPRLAND_SOURCE, "goneAction"),
            Some(&Override::Off),
            "an id with no counterpart is left as written"
        );
        assert_eq!(
            file.binds[0].action,
            Action::Catalog {
                source: CONFIGS_SOURCE.to_string(),
                id: "windowClose".to_string()
            }
        );
        assert_eq!(
            file.binds[1].action,
            Action::Catalog {
                source: LEGACY_HYPRLAND_SOURCE.to_string(),
                id: "goneAction".to_string()
            },
            "an unmappable bind stays, so its row can say it is unavailable"
        );
        // Idempotent.
        assert!(!file.migrate_legacy_sources(&catalogs));
    }

    #[test]
    fn a_legacy_override_never_replaces_one_already_under_hyprnux_configs() {
        let mut file = KeybindsFile::default();
        file.overrides.insert(
            LEGACY_HYPRLAND_SOURCE.to_string(),
            BTreeMap::from([("windowClose".to_string(), Override::Off)]),
        );
        file.overrides.insert(
            CONFIGS_SOURCE.to_string(),
            BTreeMap::from([(
                "windowClose".to_string(),
                Override::Combos(vec!["SUPER + W".to_string()]),
            )]),
        );
        file.migrate_legacy_sources(&configs_catalog_with(&["windowClose"]));
        assert_eq!(
            file.override_for(CONFIGS_SOURCE, "windowClose"),
            Some(&Override::Combos(vec!["SUPER + W".to_string()]))
        );
        assert!(!file.overrides.contains_key(LEGACY_HYPRLAND_SOURCE));
    }

    #[test]
    fn save_writes_each_generated_file_only_when_its_content_changed() {
        let (_dir, paths) = tmp_paths();
        let mut file = KeybindsFile::default();
        file.binds.push(Bind {
            id: "b1".to_string(),
            keys: "SUPER + ALT + F".to_string(),
            name: "Firefox".to_string(),
            enabled: true,
            action: Action::App {
                app: "firefox.desktop".to_string(),
            },
        });
        let first = save(&paths, &file, &Catalogs::default()).unwrap();
        assert!(
            first.lua_changed,
            "the first write always changes an empty-or-missing file"
        );

        let second = save(&paths, &file, &Catalogs::default()).unwrap();
        assert!(!second.lua_changed, "identical content: nothing to rewrite");
        assert_eq!(first.generation, second.generation);

        file.overrides.insert(
            "hyprnux-shell".to_string(),
            BTreeMap::from([(
                "controlCenterToggle".to_string(),
                Override::Combos(vec!["SUPER + ALT + C".to_string()]),
            )]),
        );
        let third = save(&paths, &file, &Catalogs::default()).unwrap();
        assert!(
            !third.lua_changed,
            "an override alone doesn't touch keybinds.lua, only shortcut-overrides.lua"
        );
        assert!(third.overrides_changed);
        assert!(
            third.needs_reload(),
            "the base reads shortcut-overrides.lua as data: only a reload applies it"
        );
        let overrides_text = std::fs::read_to_string(&paths.overrides_lua).unwrap();
        assert!(overrides_text.contains("controlCenterToggle"));
    }
}
