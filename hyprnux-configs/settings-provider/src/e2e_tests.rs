//! End-to-end: the full `model::save` +
//! `Compositor::Fixture` pipeline, under an isolated `XDG_CONFIG_HOME`
//! (`crate::testing::isolated`) — never the real `~/.config`, and never
//! a real `hyprctl` call (the `Fixture` seam's `reload` only ever mutates
//! its own in-memory `sim`, and a fresh `Compositor::fixture(...)` is
//! built by hand rather than through `from_env`, since the isolated child
//! deliberately redirects `XDG_CONFIG_HOME` away from `$HOME/.config` —
//! exactly the situation `from_env` itself must refuse in, per the module
//! doc on `compositor::Compositor`).

use std::collections::BTreeMap;

use super::catalog::{Catalog, CatalogAction, Catalogs, Dispatch};
use super::model::{self, Action, Bind, DisabledCombo, KeybindsFile, Override, Paths};
use super::rows::{reconcile, ProbeInfo, RowKind};
use crate::compositor::{Compositor, Probe};

fn shell_catalog() -> Catalogs {
    Catalogs {
        sources: vec![Catalog {
            source: "hyprnux-shell".to_string(),
            actions: vec![CatalogAction {
                id: "controlCenterToggle".to_string(),
                label: "$shell.shortcuts.controlCenterToggle".to_string(),
                dispatch: Dispatch::Global("quickshell:controlCenterToggle".to_string()),
                defaults: vec!["SUPER + C".to_string()],
                description: Some("Shell: Toggle control center".to_string()),
                is_modifier_tap: false,
                prebound: false,
                flags: Vec::new(),
            }],
            families: Vec::new(),
        }],
    }
}

/// A fixture reading `content` as its live binds, with the folder that
/// holds them: the test keeps it (`let (_dir, …)`, never `_`) until it
/// ends, and its drop removes the folder.
fn fixture_at(name: &str, content: &str) -> (tempfile::TempDir, Compositor) {
    let dir = crate::testing::test_dir(name);
    let path = dir.path().join("binds.json");
    std::fs::write(&path, content).unwrap();
    (dir, Compositor::fixture(path, true))
}

#[test]
fn adding_an_app_bind_writes_both_files_and_shows_up_after_a_simulated_reload() {
    crate::testing::isolated(
        "e2e_tests::adding_an_app_bind_writes_both_files_and_shows_up_after_a_simulated_reload",
        |_home| {
            let paths = Paths::from_env().expect("a home in tests");
            let (_dir, compositor) = fixture_at("e2e-add-app-bind", "[]");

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
            let outcome = model::save(&paths, &file, &Catalogs::default()).unwrap();
            assert!(outcome.lua_changed);
            assert!(paths.keybinds_json.is_file());
            assert!(paths.keybinds_lua.is_file());
            assert!(paths.overrides_lua.is_file());

            compositor
                .reload(Some((&file, &Catalogs::default())))
                .unwrap();
            let live = compositor.binds().unwrap();
            let rows = reconcile(&live, &file, &Catalogs::default(), ProbeInfo::default());
            assert!(
                rows.main
                    .iter()
                    .any(|r| matches!(&r.kind, RowKind::Yours { .. })),
                "the new bind shows up under \"yours\" after the simulated reload"
            );
        },
    );
}

#[test]
fn turning_off_a_foreign_super_c_rebinds_control_center_and_keeps_overrides_empty() {
    crate::testing::isolated(
        "e2e_tests::turning_off_a_foreign_super_c_rebinds_control_center_and_keeps_overrides_empty",
        |_home| {
            let paths = Paths::from_env().expect("a home in tests");
            let (_dir, compositor) = fixture_at(
                "e2e-turn-off-super-c",
                r#"[{"modmask": 64, "key": "c", "description": "App: Code editor"}]"#,
            );

            let mut file = KeybindsFile::default();
            file.disabled.push(DisabledCombo {
                modmask: 64,
                key: "C".to_string(),
                removed: vec![],
            });
            let outcome = model::save(&paths, &file, &shell_catalog()).unwrap();
            assert!(outcome.lua_changed);
            compositor.reload(Some((&file, &shell_catalog()))).unwrap();

            let lua = std::fs::read_to_string(&paths.keybinds_lua).unwrap();
            assert!(lua.contains(r#"hl.unbind("SUPER + C")"#));
            assert!(lua.contains("quickshell:controlCenterToggle"));
            let overrides = std::fs::read_to_string(&paths.overrides_lua).unwrap();
            assert!(overrides.trim_end().ends_with("return {}"));

            let live = compositor.binds().unwrap();
            assert!(live
                .iter()
                .any(|b| b.description == "Shell: Toggle control center"));
            assert!(!live.iter().any(|b| b.description == "App: Code editor"));
        },
    );
}

#[test]
fn changing_only_an_override_touches_only_the_overrides_file() {
    crate::testing::isolated(
        "e2e_tests::changing_only_an_override_touches_only_the_overrides_file",
        |_home| {
            let paths = Paths::from_env().expect("a home in tests");
            let mut file = KeybindsFile::default();
            let first = model::save(&paths, &file, &shell_catalog()).unwrap();
            assert!(
                first.lua_changed,
                "the first write always changes an empty-or-missing file"
            );

            file.overrides.insert(
                "hyprnux-shell".to_string(),
                BTreeMap::from([(
                    "controlCenterToggle".to_string(),
                    Override::Combos(vec!["SUPER + ALT + C".to_string()]),
                )]),
            );
            let second = model::save(&paths, &file, &shell_catalog()).unwrap();
            assert!(
                !second.lua_changed,
                "an override alone doesn't touch keybinds.lua"
            );
            let overrides = std::fs::read_to_string(&paths.overrides_lua).unwrap();
            assert!(overrides.contains("SUPER + ALT + C"));
        },
    );
}

#[test]
fn a_fixture_reporting_not_loaded_never_reports_a_generation() {
    crate::testing::isolated(
        "e2e_tests::a_fixture_reporting_not_loaded_never_reports_a_generation",
        |_home| {
            let dir = crate::testing::test_dir("e2e-not-loaded");
            let path = dir.path().join("binds.json");
            std::fs::write(&path, "[]").unwrap();
            let compositor = Compositor::fixture(path, false);
            assert_eq!(compositor.probe(), Probe::Missing);
            compositor
                .reload(Some((&KeybindsFile::default(), &Catalogs::default())))
                .unwrap();
            assert_eq!(
                compositor.probe(),
                Probe::Missing,
                "loaded: false means Hyprland's config never requires the generated file at all, \
                 independent of any simulated reload having run"
            );
        },
    );
}
