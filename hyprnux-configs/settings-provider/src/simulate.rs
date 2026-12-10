//! `Compositor::Fixture`'s simulated reload: a pure,
//! in-memory mirror of what `keybinds.lua` makes Hyprland
//! do, without spawning anything — remove every bind on a disabled combo
//! (in every submap built before it, matching `hl.unbind`'s own reach,
//! see [`LiveBind::reached_by_settings_unbind`]), then add
//! the rebinds and the enabled "yours" binds back, with their descriptions.
//! Mirrors `generate.rs`'s own matching rules exactly (same effective
//! combos, same resolution checks), since both must agree on what actually
//! ends up bound.

use super::catalog::Catalogs;
use super::combo::Combo;
use super::live_binds::LiveBind;
use super::model::{Action, KeybindsFile};

/// The live binds Hyprland would report right after loading a
/// `keybinds.lua` generated from `file`/`catalogs`, starting from `live`
/// (whatever else — the shell module, the user's own config — is already
/// bound).
pub fn simulate(live: &[LiveBind], file: &KeybindsFile, catalogs: &Catalogs) -> Vec<LiveBind> {
    let mut binds: Vec<LiveBind> = live
        .iter()
        .filter(|bind| match bind.combo() {
            Some(combo) if bind.reached_by_settings_unbind() => {
                !file.disabled.iter().any(|entry| entry.combo() == combo)
            }
            _ => true,
        })
        .cloned()
        .collect();

    for entry in &file.disabled {
        let combo = entry.combo();
        for (catalog, action) in catalogs.pre_bound() {
            if action.is_modifier_tap {
                continue;
            }
            let effective = file.effective_combos(&catalog.source, &action.id, &action.defaults);
            let matches = effective.iter().any(|text| {
                Combo::parse(text)
                    .map(|parsed| parsed == combo)
                    .unwrap_or(false)
            });
            if matches {
                binds.push(synthetic_bind(
                    &combo,
                    action.description.as_deref().unwrap_or_default(),
                ));
            }
        }
    }

    for bind in &file.binds {
        if !bind.enabled {
            continue;
        }
        let Ok(combo) = Combo::parse(&bind.keys) else {
            continue;
        };
        let resolves = match &bind.action {
            Action::App { .. } => true,
            Action::Command { command } => !command.trim().is_empty(),
            Action::Catalog { source, id } => catalogs.action(source, id).is_some(),
        };
        if resolves {
            binds.push(synthetic_bind(&combo, &bind.name));
        }
    }

    binds
}

fn synthetic_bind(combo: &Combo, description: &str) -> LiveBind {
    LiveBind {
        modmask: combo.modmask,
        key: combo.key.clone(),
        keycode: 0,
        submap: String::new(),
        description: description.to_string(),
        mouse: false,
        release: false,
        non_consuming: false,
        catch_all: false,
        // A Lua bind, as Hyprland reports it, with its key already known
        // (the shape `live_binds::enrich` leaves a `code:` bind in).
        dispatcher: "__lua".to_string(),
        arg: String::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::catalog::{Catalog, CatalogAction, Dispatch};
    use crate::model::{Bind, DisabledCombo};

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

    fn live_bind(modmask: u32, key: &str, submap: &str, description: &str) -> LiveBind {
        LiveBind {
            modmask,
            key: key.to_string(),
            keycode: 0,
            submap: submap.to_string(),
            description: description.to_string(),
            mouse: false,
            release: false,
            non_consuming: false,
            catch_all: false,
            ..LiveBind::default()
        }
    }

    #[test]
    fn turning_off_a_foreign_bind_removes_it_and_rebinds_the_catalog_action() {
        let live = vec![live_bind(64, "c", "", "App: Code editor")];
        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "C".to_string(),
            removed: vec![],
        });
        let result = simulate(&live, &file, &shell_catalog());
        assert!(!result.iter().any(|b| b.description == "App: Code editor"));
        assert!(result
            .iter()
            .any(|b| b.description == "Shell: Toggle control center"
                && b.modmask == 64
                && b.key == "C"));
    }

    #[test]
    fn unbind_reaches_every_submap() {
        let live = vec![
            live_bind(64, "c", "", "App: Code editor"),
            live_bind(64, "c", "lg", "App: Code editor (in lg)"),
        ];
        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "C".to_string(),
            removed: vec![],
        });
        let result = simulate(&live, &file, &Catalogs::default());
        assert!(
            result.is_empty(),
            "hl.unbind removes the combo in every submap"
        );
    }

    #[test]
    fn unbind_never_reaches_a_submap_built_after_it() {
        let live = vec![
            live_bind(64, "q", "", "Window: Close"),
            live_bind(64, "q", "virtual-machine", "Window: Close (in a VM)"),
            live_bind(64, "q", "hyprnux-tour", "Window: Close"),
        ];
        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "Q".to_string(),
            removed: vec![],
        });
        let result = simulate(&live, &file, &Catalogs::default());
        assert_eq!(result.len(), 1, "{result:?}");
        assert_eq!(result[0].submap, "hyprnux-tour");
    }

    #[test]
    fn an_enabled_yours_bind_appears_after_simulated_reload() {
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
        let result = simulate(&[], &file, &Catalogs::default());
        assert!(result
            .iter()
            .any(|b| b.description == "Firefox" && b.modmask == 64 + 8 && b.key == "F"));
    }

    #[test]
    fn a_disabled_yours_bind_does_not_appear() {
        let mut file = KeybindsFile::default();
        file.binds.push(Bind {
            id: "b1".to_string(),
            keys: "SUPER + ALT + F".to_string(),
            name: "Firefox".to_string(),
            enabled: false,
            action: Action::App {
                app: "firefox.desktop".to_string(),
            },
        });
        assert!(simulate(&[], &file, &Catalogs::default()).is_empty());
    }
}
