//! What one command of this utility works on: the compositor seam, where
//! `keybinds.json` and the generated Lua files live, and the `shortcuts.d`
//! roots its catalogs come from (the rules
//! `hyprnux-settings`' `KeybindsState::new` followed).

use std::path::PathBuf;

use crate::catalog::{self, Catalogs};
use crate::compositor::Compositor;
use crate::model::{self, KeybindsFile, Paths, Unreadable};

/// The name of a debug fixture's session file, next to the redirected
/// `keybinds.json` ([`Compositor::attach_session`]).
#[cfg(all(not(test), debug_assertions))]
pub const FIXTURE_SESSION_FILE: &str = "keybinds-fixture-session.json";

pub struct Session {
    pub compositor: Compositor,
    /// `None` exactly when this session is refused: no read, no write of
    /// any file.
    pub paths: Option<Paths>,
    pub shortcuts_dirs: Vec<PathBuf>,
}

impl Session {
    /// The real thing: [`Compositor::from_env`], then the paths and roots
    /// it allows.
    #[cfg(not(test))]
    pub fn from_env() -> Self {
        let compositor = Compositor::from_env();
        let (paths, shortcuts_dirs) = resolve_roots(&compositor);
        #[cfg(debug_assertions)]
        if let Some(paths) = &paths {
            compositor.attach_session(paths.keybinds_json.with_file_name(FIXTURE_SESSION_FILE));
        }
        Self {
            compositor,
            paths,
            shortcuts_dirs,
        }
    }

    /// Refused in a test build, like [`Compositor::from_env`]: a test
    /// builds its session by hand.
    #[cfg(test)]
    pub fn from_env() -> Self {
        Self {
            compositor: Compositor::Refuse,
            paths: None,
            shortcuts_dirs: Vec::new(),
        }
    }

    pub fn catalogs(&self) -> Catalogs {
        catalog::discover(&self.shortcuts_dirs)
    }

    /// `keybinds.json` as it is on disk (a missing one is the default).
    pub fn load(&self) -> Result<KeybindsFile, Unreadable> {
        match &self.paths {
            Some(paths) => model::load(paths),
            None => Err(Unreadable::Refused),
        }
    }
}

/// [`Paths`] and the `shortcuts.d` roots: the ordinary
/// `Paths::from_env`/`catalog::paths()` when neither
/// `compositor::FIXTURE_ENV` nor `roots::SHORTCUTS_DIR_ENV` is set, else
/// [`crate::roots::decide`]'s verdict (debug builds) or an outright refusal
/// (release builds). A set `SHORTCUTS_DIR` counts as "the seam is in
/// play" exactly like the fixture does: both go through the same
/// `decide()` call, so a `SHORTCUTS_DIR` set without a fixture, or with an
/// unredirected `XDG_CONFIG_HOME`, refuses the whole session rather than
/// mixing fake catalogs into real `Paths`.
#[cfg(all(not(test), debug_assertions))]
fn resolve_roots(compositor: &Compositor) -> (Option<Paths>, Vec<PathBuf>) {
    let fixture_set = std::env::var_os(crate::compositor::FIXTURE_ENV).is_some();
    let shortcuts_dir_set = std::env::var_os(crate::roots::SHORTCUTS_DIR_ENV).is_some();
    if !fixture_set && !shortcuts_dir_set {
        return (Paths::from_env(), catalog::paths());
    }
    let compositor_is_fixture = matches!(compositor, Compositor::Fixture { .. });
    match crate::roots::roots_from_env(compositor_is_fixture) {
        Ok(result) => {
            let shortcuts_dirs = result
                .shortcuts_dir
                .map(|dir| vec![dir])
                .unwrap_or_else(catalog::paths);
            (Some(result.paths), shortcuts_dirs)
        }
        Err(refusal) => {
            let var = if fixture_set {
                crate::compositor::FIXTURE_ENV
            } else {
                crate::roots::SHORTCUTS_DIR_ENV
            };
            eprintln!(
                "hyprnux-hyprland-settings: {var}: refused: {}",
                refusal.message()
            );
            (None, Vec::new())
        }
    }
}

#[cfg(all(not(test), not(debug_assertions)))]
fn resolve_roots(_compositor: &Compositor) -> (Option<Paths>, Vec<PathBuf>) {
    let fixture_set = std::env::var_os(crate::compositor::FIXTURE_ENV).is_some();
    let shortcuts_dir_set = std::env::var_os(crate::roots::SHORTCUTS_DIR_ENV).is_some();
    if !fixture_set && !shortcuts_dir_set {
        return (Paths::from_env(), catalog::paths());
    }
    let var = if fixture_set {
        crate::compositor::FIXTURE_ENV
    } else {
        crate::roots::SHORTCUTS_DIR_ENV
    };
    eprintln!("hyprnux-hyprland-settings: {var}: refused: not a debug build");
    (None, Vec::new())
}
