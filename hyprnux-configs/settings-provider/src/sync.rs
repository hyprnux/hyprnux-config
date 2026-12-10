//! The `sync` command: after Settings saved `keybinds.json`, generates
//! `keybinds.lua` and `shortcut-overrides.lua` from it, writes each one
//! whose content changed, reloads Hyprland when one did, then prints the
//! outcome with a fresh state ([`crate::state::State::outcome`]).
//!
//! The Lua files are derived: always rewritten whole from
//! `keybinds.json` and the catalogs, never edited, so a `sync` that finds
//! them current changes nothing and reloads nothing.

use serde::Serialize;

use crate::model;
use crate::session::Session;
use crate::state::{self, State};

/// What one `sync` did.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Outcome {
    /// `keybinds.lua` was written (its content changed).
    pub lua_changed: bool,
    /// `shortcut-overrides.lua` was written.
    pub overrides_changed: bool,
    /// Hyprland was asked to reload, and said it did.
    pub reloaded: bool,
    /// Why nothing was written: `keybinds.json` can't be read
    /// (`unreadable`), or a write failed (`write`).
    pub error: Option<&'static str>,
    /// The system's reason, for the log.
    pub detail: Option<String>,
    /// Why the reload failed, for the log (the files were written).
    pub reload_error: Option<String>,
}

/// What `sync` prints for `session`.
pub fn run(session: &Session) -> State {
    let outcome = write_and_reload(session);
    let mut fresh = state::read(session);
    fresh.outcome = Some(outcome);
    fresh
}

fn write_and_reload(session: &Session) -> Outcome {
    let (Some(paths), Ok(mut file)) = (&session.paths, session.load()) else {
        return Outcome {
            error: Some("unreadable"),
            ..Outcome::default()
        };
    };
    let catalogs = session.catalogs();
    // D39, as Settings would have saved it.
    file.migrate_legacy_sources(&catalogs);
    let written = match model::write_generated(paths, &file, &catalogs) {
        Ok(written) => written,
        Err(error) => {
            return Outcome {
                error: Some("write"),
                detail: Some(error.to_string()),
                ..Outcome::default()
            }
        }
    };
    let mut outcome = Outcome {
        lua_changed: written.lua_changed,
        overrides_changed: written.overrides_changed,
        ..Outcome::default()
    };
    if written.needs_reload() {
        match session.compositor.reload(Some((&file, &catalogs))) {
            Ok(()) => outcome.reloaded = true,
            Err(error) => outcome.reload_error = Some(error),
        }
    }
    outcome
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::catalog::Catalogs;
    use crate::compositor::Compositor;
    use crate::model::{DisabledCombo, KeybindsFile, Paths};

    fn session(dir: &std::path::Path, compositor: Compositor) -> Session {
        Session {
            compositor,
            paths: Some(Paths::from_config_home(dir)),
            shortcuts_dirs: Vec::new(),
        }
    }

    fn save(paths: &Paths, file: &KeybindsFile) {
        std::fs::create_dir_all(paths.keybinds_json.parent().unwrap()).unwrap();
        std::fs::write(
            &paths.keybinds_json,
            serde_json::to_vec_pretty(file).unwrap(),
        )
        .unwrap();
    }

    #[test]
    fn a_change_writes_the_lua_files_and_reloads_once() {
        let dir = crate::testing::test_dir("sync-change");
        let binds = dir.path().join("binds.json");
        std::fs::write(
            &binds,
            r#"[{"modmask": 64, "key": "q", "description": "x"}]"#,
        )
        .unwrap();
        let session = session(dir.path(), Compositor::fixture(binds, true));
        let paths = session.paths.clone().unwrap();
        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "Q".to_string(),
            removed: Vec::new(),
        });
        save(&paths, &file);

        let state = run(&session);
        let outcome = state.outcome.clone().unwrap();
        assert!(outcome.lua_changed && outcome.overrides_changed && outcome.reloaded);
        assert_eq!(outcome.error, None);
        assert_eq!(session.compositor.reload_count(), 1);
        assert!(paths.keybinds_lua.is_file() && paths.overrides_lua.is_file());
        let (lua, generation) = crate::generate::keybinds_lua(&file, &Catalogs::default());
        assert_eq!(std::fs::read_to_string(&paths.keybinds_lua).unwrap(), lua);
        assert_eq!(state.generation, generation);
        assert!(state.rows.is_empty(), "the simulated unbind removed q");

        // Nothing changed since: nothing written, no reload.
        let again = run(&session).outcome.unwrap();
        assert!(!again.lua_changed && !again.overrides_changed && !again.reloaded);
        assert_eq!(session.compositor.reload_count(), 1);
    }

    #[test]
    fn an_unreadable_file_writes_nothing() {
        let dir = crate::testing::test_dir("sync-unreadable");
        let session = session(dir.path(), Compositor::Refuse);
        let paths = session.paths.clone().unwrap();
        std::fs::create_dir_all(paths.keybinds_json.parent().unwrap()).unwrap();
        std::fs::write(&paths.keybinds_json, "{ not json").unwrap();
        let state = run(&session);
        assert_eq!(state.outcome.unwrap().error, Some("unreadable"));
        assert_eq!(state.unreadable, Some("invalidJson"));
        assert!(!paths.keybinds_lua.exists() && !paths.overrides_lua.exists());

        let refused = Session {
            paths: None,
            ..session
        };
        assert_eq!(run(&refused).outcome.unwrap().error, Some("unreadable"));
    }

    #[test]
    fn a_failed_reload_keeps_the_written_files_and_says_why() {
        let dir = crate::testing::test_dir("sync-refused-reload");
        let session = session(dir.path(), Compositor::Refuse);
        let paths = session.paths.clone().unwrap();
        save(&paths, &KeybindsFile::default());
        let outcome = run(&session).outcome.unwrap();
        assert!(outcome.lua_changed && !outcome.reloaded);
        assert!(outcome.reload_error.is_some());
        assert!(paths.keybinds_lua.is_file());
    }
}
