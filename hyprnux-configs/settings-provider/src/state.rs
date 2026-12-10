//! The `state` command's answer (and `sync`'s, with its outcome): what
//! Settings' Shortcuts page shows, as one JSON object on standard output.
//!
//! ```json
//! {"version": 1, "provider": "lua", "probe": {"state": "loaded", …},
//!  "file": {…}, "disk": {…}, "unreadable": null, "generation": "…",
//!  "actions": [{"source", "id", "label", …}], "rows": [{"id", "kind", …}]}
//! ```
//!
//! - `file` is `keybinds.json` as Settings edits it (the D39 migration
//!   done in memory), `disk` as it is on disk: Settings saves the
//!   difference between `disk` and its edited copy, through `provider`,
//!   so a migration is written by the first save, as before.
//! - `generation` is the one `keybinds.lua` gets from `file`: Hyprland
//!   runs the current shortcuts when the probe reports it.
//! - `actions` is every catalog action, for Settings' forms and checks.
//! - `rows` come unmarked: Settings marks the conflicts itself, the ones
//!   only the person's keyboard layout shows included.
//!
//! Settings refuses an answer whose `version` is not one it reads.

use serde::Serialize;

use crate::catalog::Catalogs;
use crate::combo::Combo;
use crate::compositor::{Probe, Provider};
use crate::generate;
use crate::live_binds::LiveBind;
use crate::model::{KeybindsFile, RemovedBind, Unreadable};
use crate::rows::{self, ProbeInfo, RowKind, Unmarked};
use crate::session::Session;
use crate::text::LiveText;

/// The version of this answer's shape.
pub const VERSION: u32 = 1;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct State {
    pub version: u32,
    /// `lua`, `legacy` (Hyprland runs a `.conf` config), or `none`
    /// (Hyprland isn't reachable, or this session refuses to reach it).
    pub provider: &'static str,
    pub probe: WireProbe,
    pub file: Option<KeybindsFile>,
    pub disk: Option<KeybindsFile>,
    /// Why `keybinds.json` can't be read (`file` and `disk` are `null`
    /// then): `invalidJson`, `unsupportedVersion` or `refused`.
    pub unreadable: Option<&'static str>,
    pub generation: String,
    pub actions: Vec<WireAction>,
    pub rows: Vec<WireRow>,
    /// `sync`'s own: what it wrote and reloaded.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub outcome: Option<crate::sync::Outcome>,
}

/// `hyprnux_keybinds` as the running Hyprland reports it.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "state", rename_all = "camelCase")]
pub enum WireProbe {
    /// The probe couldn't run (a legacy config, or `hyprctl` failed).
    Unknown,
    /// Hyprland hasn't loaded `keybinds.lua`.
    Missing,
    Loaded {
        generation: String,
        /// The combos Hyprland refused to bind.
        failed: Vec<String>,
    },
}

/// One catalog action.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WireAction {
    pub source: String,
    pub id: String,
    /// As the catalog writes it: a `$key` of a package's strings, or a
    /// literal.
    pub label: String,
    pub description: Option<String>,
    pub defaults: Vec<String>,
    /// It has a row of its own ("Hyprnux").
    pub pre_bound: bool,
    pub modifier_tap: bool,
    /// The "Add a shortcut…" form offers it.
    pub pickable: bool,
}

/// A combo as Hyprland's `modmask` and key.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct WireCombo {
    pub modmask: u32,
    pub key: String,
}

/// Which kind of row.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum WireKind {
    #[serde(rename_all = "camelCase")]
    Hyprnux {
        source: String,
        id: String,
        modifier_tap: bool,
    },
    #[serde(rename_all = "camelCase")]
    Yours {
        bind_id: String,
    },
    Foreign,
    Family {
        source: String,
        id: String,
    },
}

/// One row, before Settings marks the conflicts ([`Unmarked`]).
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WireRow {
    pub id: String,
    pub kind: WireKind,
    pub title: LiveText,
    pub subtitle: Option<LiveText>,
    pub keys: Vec<String>,
    pub enabled: Option<bool>,
    pub category: Option<String>,
    pub search_terms: Vec<String>,
    pub off_stops_others: bool,
    pub combo: Option<WireCombo>,
    pub submap: String,
    pub non_consuming: bool,
    pub description: String,
    pub main: bool,
    pub replaceable_subtitle: bool,
    pub removed: Vec<RemovedBind>,
}

/// What `state` prints for `session`.
pub fn read(session: &Session) -> State {
    let catalogs = session.catalogs();
    let provider = session.compositor.provider();
    let live = session.compositor.binds().unwrap_or_default();
    let probe = session.compositor.probe();
    build(provider, &live, &probe, session.load(), &catalogs)
}

/// [`read`] on what it gathered.
pub fn build(
    provider: Provider,
    live: &[LiveBind],
    probe: &Probe,
    disk: Result<KeybindsFile, Unreadable>,
    catalogs: &Catalogs,
) -> State {
    let actions = catalog_actions(catalogs);
    let (file, disk, unreadable) = match disk {
        Ok(disk) => {
            let mut file = disk.clone();
            file.migrate_legacy_sources(catalogs);
            (Some(file), Some(disk), None)
        }
        Err(why) => (None, None, Some(unreadable_name(&why))),
    };
    let (generation, rows) = match &file {
        Some(file) => {
            let (generation, failed) = match probe {
                Probe::Loaded { generation, failed } => (Some(generation.as_str()), &failed[..]),
                _ => (None, &[][..]),
            };
            let info = ProbeInfo { generation, failed };
            let rows = rows::reconcile_unmarked(live, file, catalogs, info)
                .into_iter()
                .map(wire_row)
                .collect();
            (generate::keybinds_lua(file, catalogs).1, rows)
        }
        None => (String::new(), Vec::new()),
    };
    State {
        version: VERSION,
        provider: provider_name(provider),
        probe: wire_probe(probe),
        file,
        disk,
        unreadable,
        generation,
        actions,
        rows,
        outcome: None,
    }
}

fn provider_name(provider: Provider) -> &'static str {
    match provider {
        Provider::Lua => "lua",
        Provider::Legacy => "legacy",
        Provider::None => "none",
    }
}

fn unreadable_name(why: &Unreadable) -> &'static str {
    match why {
        Unreadable::InvalidJson(_) => "invalidJson",
        Unreadable::UnsupportedVersion(_) => "unsupportedVersion",
        Unreadable::Refused => "refused",
    }
}

fn wire_probe(probe: &Probe) -> WireProbe {
    match probe {
        Probe::Unknown => WireProbe::Unknown,
        Probe::Missing => WireProbe::Missing,
        Probe::Loaded { generation, failed } => WireProbe::Loaded {
            generation: generation.clone(),
            failed: failed.clone(),
        },
    }
}

fn catalog_actions(catalogs: &Catalogs) -> Vec<WireAction> {
    catalogs
        .sources
        .iter()
        .flat_map(|catalog| {
            catalog.actions.iter().map(move |action| WireAction {
                source: catalog.source.clone(),
                id: action.id.clone(),
                label: action.label.clone(),
                description: action.description.clone(),
                defaults: action.defaults.clone(),
                pre_bound: action.is_pre_bound(),
                modifier_tap: action.is_modifier_tap,
                pickable: !action.is_modifier_tap,
            })
        })
        .collect()
}

fn wire_combo(combo: Combo) -> WireCombo {
    WireCombo {
        modmask: combo.modmask,
        key: combo.key,
    }
}

fn wire_row(item: Unmarked) -> WireRow {
    let row = item.row;
    let kind = match row.kind {
        RowKind::Hyprnux {
            source,
            id,
            modifier_tap,
        } => WireKind::Hyprnux {
            source,
            id,
            modifier_tap,
        },
        RowKind::Yours { bind_id } => WireKind::Yours { bind_id },
        RowKind::Foreign => WireKind::Foreign,
        RowKind::Family { source, id } => WireKind::Family { source, id },
    };
    WireRow {
        id: row.id,
        kind,
        title: row.title,
        subtitle: row.subtitle,
        keys: row.keys,
        enabled: row.enabled,
        category: row.category,
        search_terms: row.search_terms,
        off_stops_others: row.off_stops_others,
        combo: item.combo.map(wire_combo),
        submap: item.submap,
        non_consuming: item.non_consuming,
        description: item.description,
        main: item.main,
        replaceable_subtitle: item.replaceable_subtitle,
        removed: item.removed,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::catalog::{Catalog, CatalogAction, Dispatch};
    use crate::model::{Action, Bind, Override};
    use serde_json::json;

    fn catalogs() -> Catalogs {
        let action = |id: &str, defaults: &[&str], description: Option<&str>| CatalogAction {
            id: id.to_string(),
            label: format!("$configs.{id}"),
            dispatch: Dispatch::Global(format!("g:{id}")),
            defaults: defaults.iter().map(|s| s.to_string()).collect(),
            description: description.map(str::to_string),
            is_modifier_tap: false,
            prebound: false,
            flags: Vec::new(),
        };
        Catalogs {
            sources: vec![Catalog {
                source: "hyprnux-configs".to_string(),
                actions: vec![
                    action("browser", &["SUPER + W"], Some("App: Browser")),
                    action("lock", &[], None),
                ],
                families: Vec::new(),
            }],
        }
    }

    fn live(modmask: u32, key: &str, description: &str) -> LiveBind {
        LiveBind {
            modmask,
            key: key.to_string(),
            description: description.to_string(),
            ..LiveBind::default()
        }
    }

    #[test]
    fn a_state_carries_the_file_the_actions_and_unmarked_rows() {
        let mut disk = KeybindsFile::default();
        disk.binds.push(Bind {
            id: "b1".to_string(),
            keys: "SUPER + W".to_string(),
            name: "Mine".to_string(),
            enabled: true,
            action: Action::Command {
                command: "foot".to_string(),
            },
        });
        let state = build(
            Provider::Lua,
            &[live(64, "q", "Window: Close")],
            &Probe::Missing,
            Ok(disk.clone()),
            &catalogs(),
        );
        assert_eq!(state.version, 1);
        assert_eq!(state.provider, "lua");
        assert_eq!(state.file.as_ref(), Some(&disk));
        assert_eq!(state.unreadable, None);
        assert_eq!(
            state.generation,
            generate::keybinds_lua(&disk, &catalogs()).1
        );
        assert_eq!(state.actions.len(), 2);
        assert!(state.actions[0].pre_bound && !state.actions[1].pre_bound);
        let ids: Vec<&str> = state.rows.iter().map(|row| row.id.as_str()).collect();
        assert_eq!(
            ids,
            [
                "a:hyprnux-configs:browser",
                "b:b1",
                "f:|64|q|Window: Close|0"
            ]
        );
        // The browser and the bind share Super + W: Settings marks it.
        assert!(state.rows.iter().all(|row| row.subtitle.is_none()
            || row.subtitle.as_ref().unwrap().catalog_key()
                != Some("settings.keybinds.sharedWith")));
        let foreign = &state.rows[2];
        assert_eq!(
            foreign.combo,
            Some(WireCombo {
                modmask: 64,
                key: "q".to_string()
            })
        );
        assert_eq!(
            foreign.removed,
            [RemovedBind {
                description: "Window: Close".to_string(),
                submap: String::new()
            }]
        );
        let value = serde_json::to_value(&state).unwrap();
        assert_eq!(value["probe"], json!({"state": "missing"}));
        assert_eq!(
            value["rows"][1]["kind"],
            json!({"type": "yours", "bindId": "b1"})
        );
        assert_eq!(
            value["rows"][0]["title"],
            json!({"text": "$configs.browser"})
        );
        assert!(value.get("outcome").is_none());
    }

    #[test]
    fn the_file_is_migrated_and_the_disk_is_not() {
        let mut catalogs = catalogs();
        catalogs.sources[0].actions[1].id = "terminal".to_string();
        let mut disk = KeybindsFile::default();
        disk.overrides.insert(
            "hyprland".to_string(),
            [("terminal".to_string(), Override::Off)].into(),
        );
        let state = build(
            Provider::Lua,
            &[],
            &Probe::Unknown,
            Ok(disk.clone()),
            &catalogs,
        );
        assert_eq!(state.disk.as_ref(), Some(&disk));
        let file = state.file.unwrap();
        assert!(!file.overrides.contains_key("hyprland"));
        assert_eq!(
            file.override_for("hyprnux-configs", "terminal"),
            Some(&Override::Off)
        );
    }

    #[test]
    fn an_unreadable_file_has_no_rows_and_says_why() {
        for (why, name) in [
            (Unreadable::InvalidJson("x".to_string()), "invalidJson"),
            (Unreadable::UnsupportedVersion(2), "unsupportedVersion"),
            (Unreadable::Refused, "refused"),
        ] {
            let state = build(
                Provider::None,
                &[live(64, "q", "Window: Close")],
                &Probe::Unknown,
                Err(why),
                &catalogs(),
            );
            assert_eq!(state.unreadable, Some(name));
            assert_eq!((state.file, state.disk), (None, None));
            assert!(state.rows.is_empty());
            assert_eq!(state.generation, "");
            assert_eq!(state.provider, "none");
        }
    }

    #[test]
    fn a_loaded_probe_names_its_generation_and_failed_combos() {
        let probe = Probe::Loaded {
            generation: "g1".to_string(),
            failed: vec!["SUPER + W".to_string()],
        };
        let state = build(
            Provider::Lua,
            &[],
            &probe,
            Ok(KeybindsFile::default()),
            &catalogs(),
        );
        assert_eq!(
            serde_json::to_value(&state.probe).unwrap(),
            json!({"state": "loaded", "generation": "g1", "failed": ["SUPER + W"]})
        );
        assert_eq!(
            state.rows[0]
                .subtitle
                .as_ref()
                .and_then(LiveText::catalog_key),
            Some("settings.keybinds.rejected")
        );
    }
}
