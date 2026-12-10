//! The one seam deciding whether a debug run's
//! `HYPRNUX_SETTINGS_KEYBINDS_FIXTURE`/`HYPRNUX_SETTINGS_SHORTCUTS_DIR` may
//! also redirect this crate's own `keybinds.json`/generated Lua paths and
//! `shortcuts.d` catalog roots — closing the hole where a fixture
//! compositor (which never runs a real `hyprctl` at all) still let
//! `model::save`/`model::load` read and write straight into the real
//! `$HOME/.config` (`~/.config/hypr` included — the one directory this
//! crate must never touch from a test or a QA script, see rule 1 of the
//! package's `CONTRIBUTING.md`) whenever `XDG_CONFIG_HOME` happened to be
//! unset or left pointing at the real thing, and where
//! `HYPRNUX_SETTINGS_SHORTCUTS_DIR` alone — with no fixture, no redirected
//! XDG, and no `Fixture` compositor — could still swap in a fake
//! `shortcuts.d` catalog set for a session that goes on to write the real
//! `keybinds.json`/Lua from it.
//!
//! [`decide`] is the pure decision: given a snapshot of the
//! environment it cares about, the real, protected home directory
//! ([`protected_home`], never the `$HOME` environment variable a child
//! process can set to anything), and whether the
//! [`crate::compositor::Compositor`] this session actually built is a
//! [`crate::compositor::Compositor::Fixture`], it returns the redirected
//! [`Roots`] or exactly which guard failed. It never reads `std::env`
//! itself, so it's unit-tested directly with hand-built snapshots — no
//! child process needed the way `crate::testing::isolated` is for code
//! that reads the real environment (a `cfg(test)` build doesn't even
//! compile [`roots_from_env`], the only thing that does).
//!
//! [`roots_from_env`] is the only caller that reads the real environment,
//! and only exists in a debug, non-test build — the same "paranoid by
//! construction" shape `compositor::Compositor::from_env` already uses:
//! see that module's own doc. A release build compiles none of the
//! guards: either variable refuses its session outright
//! (`session::resolve_roots`).

#[cfg(any(test, debug_assertions))]
use std::path::Path;
use std::path::PathBuf;

#[cfg(any(test, debug_assertions))]
use super::model::Paths;
// The real, protected home directory [`decide`]'s guards compare against
// — see `crate::xdg`'s own doc for why it must never be the spoofable
// `$HOME` environment variable. Shared with `crate::compositor`, which
// needs the exact same guard. Only `roots_from_env`
// (debug, non-test) actually calls it, hence the matching `cfg`.
#[cfg(all(not(test), debug_assertions))]
use crate::xdg::protected_home;

/// `HYPRNUX_SETTINGS_SHORTCUTS_DIR=<absolute dir>` (debug only): replaces
/// the discovered `shortcuts.d` catalog roots with exactly `[<dir>]` —
/// honoured only when [`decide`]'s guards all hold (the same ones
/// `HYPRNUX_SETTINGS_KEYBINDS_FIXTURE` needs): those fake catalogs feed
/// `generate::keybinds_lua`, and that output is written to disk, so a
/// session using them must be exactly as redirected/refused as one using
/// the fixture. The `dump` command reads its catalogs through
/// [`shortcuts_roots`], unguarded: it only ever reads
/// catalogs to print a report, never writes anything. `check-shortcuts`
/// with no `DIR` does not go through it: it reads
/// `catalog::tiered_paths()` and ignores this variable.
pub const SHORTCUTS_DIR_ENV: &str = "HYPRNUX_SETTINGS_SHORTCUTS_DIR";

/// What [`decide`] needs of the process environment — captured once so the
/// decision itself never reads `std::env` (see the module doc).
#[cfg(any(test, debug_assertions))]
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct EnvSnapshot {
    /// `crate::compositor::FIXTURE_ENV`, unparsed — `None` means the seam
    /// isn't in play at all (the ordinary, real `Paths::from_env` applies).
    pub fixture: Option<PathBuf>,
    pub xdg_config_home: Option<PathBuf>,
    /// [`SHORTCUTS_DIR_ENV`], unparsed — `None`: the ordinary discovered
    /// `catalog::paths()` apply, regardless of how the other two guards
    /// resolve.
    pub shortcuts_dir: Option<PathBuf>,
}

/// What [`decide`] returns once every guard holds: the redirected
/// `keybinds.json`/Lua [`Paths`], plus, only when [`EnvSnapshot::
/// shortcuts_dir`] was set and itself validated, the one directory that
/// replaces the ordinary discovered `shortcuts.d` catalog roots. `None`
/// there means "unset": the caller keeps the ordinary discovered roots —
/// `HYPRNUX_SETTINGS_KEYBINDS_FIXTURE` alone, with no `SHORTCUTS_DIR`, is
/// the existing, already-QA'd shape.
#[cfg(any(test, debug_assertions))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Roots {
    pub paths: Paths,
    pub shortcuts_dir: Option<PathBuf>,
}

/// Exactly which of [`decide`]'s guards failed — named precisely enough
/// for `roots_from_env`'s own stderr line (it prints
/// `hyprnux-settings: HYPRNUX_SETTINGS_SHORTCUTS_DIR refused: <rule>`,
/// generalized here to whichever env var is in play).
#[cfg(any(test, debug_assertions))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Refusal {
    /// Neither `HYPRNUX_SETTINGS_KEYBINDS_FIXTURE` nor
    /// `HYPRNUX_SETTINGS_SHORTCUTS_DIR` is set at all: nothing for this
    /// seam to redirect. [`decide`]'s real caller only ever calls it once
    /// it has already confirmed at least one of the two is set — but
    /// `decide` still checks it (an [`EnvSnapshot`] is just data, and a
    /// caller could build one with neither), so a direct call gets an
    /// honest answer instead of running the rest of the guards for
    /// nothing. Also what a `SHORTCUTS_DIR` set with no fixture refuses
    /// with: that variable alone counts as "the seam is in play" and
    /// needs every guard the fixture itself needs.
    NoFixture,
    XdgConfigHomeUnset,
    XdgConfigHomeNotAbsolute,
    XdgConfigHomeDoesNotCanonicalize,
    XdgConfigHomeUnderRealConfig,
    /// One of the three paths `keybinds.json`/`keybinds.lua`/
    /// `shortcut-overrides.lua` would actually be written to resolves, via
    /// its nearest existing ancestor, at or under the real protected
    /// config directory — whether that ancestor is `XDG_CONFIG_HOME/hypr`
    /// itself or a symlink several levels deeper (`..`/
    /// symlinks, including a symlinked `XDG_CONFIG_HOME/hyprnux`).
    WriteTargetResolvesIntoRealConfig,
    ShortcutsDirNotAbsolute,
    ShortcutsDirNotADirectory,
    CompositorNotFixture,
    /// The real, protected home directory couldn't be determined at all
    /// (no passwd entry for this uid) — refuses rather than
    /// falling back to a guessed path nothing could actually be "under".
    #[cfg_attr(test, allow(dead_code))]
    NoProtectedHome,
}

#[cfg(any(test, debug_assertions))]
impl Refusal {
    /// The reason a session's stderr line gives (never read by a test
    /// build, whose sessions are built by hand).
    #[cfg_attr(test, allow(dead_code))]
    pub fn message(self) -> &'static str {
        match self {
            Self::NoFixture => "no fixture is set",
            Self::XdgConfigHomeUnset => "XDG_CONFIG_HOME must be set and redirected",
            Self::XdgConfigHomeNotAbsolute => "XDG_CONFIG_HOME must be an absolute path",
            Self::XdgConfigHomeDoesNotCanonicalize => "XDG_CONFIG_HOME must exist",
            Self::XdgConfigHomeUnderRealConfig => {
                "XDG_CONFIG_HOME must not resolve into the real $HOME/.config"
            }
            Self::WriteTargetResolvesIntoRealConfig => {
                "a generated file's own path must not resolve into the real $HOME/.config \
                 (check for a symlink under XDG_CONFIG_HOME)"
            }
            Self::ShortcutsDirNotAbsolute => "HYPRNUX_SETTINGS_SHORTCUTS_DIR must be absolute",
            Self::ShortcutsDirNotADirectory => {
                "HYPRNUX_SETTINGS_SHORTCUTS_DIR must be an existing directory"
            }
            Self::CompositorNotFixture => {
                "the compositor built from this environment isn't a Fixture"
            }
            Self::NoProtectedHome => "the real home directory can't be determined",
        }
    }
}

/// The pure decision: `Ok(roots)` only while
/// every guard holds —
/// 1. a fixture is actually set (checked by the caller, `NoFixture` here
///    only for a direct call with neither env var set — `SHORTCUTS_DIR`
///    alone counts as "the seam is in play" too, so it refuses the same
///    way);
/// 2. `XDG_CONFIG_HOME` is set, absolute, and canonicalizes, and isn't the
///    real `$HOME/.config` or under it (an empty or relative value refuses
///    here: the config folder's rule ignores it, so the files would be the real
///    `$HOME/.config`'s);
/// 3. none of the three files this session would actually write
///    (`keybinds.json`, `keybinds.lua`, `shortcut-overrides.lua`) resolves
///    — through its own nearest existing ancestor — into the real
///    protected config directory (`..`/symlinks, at any
///    depth under `XDG_CONFIG_HOME`, not just `XDG_CONFIG_HOME/hypr`
///    itself);
/// 4. a set `HYPRNUX_SETTINGS_SHORTCUTS_DIR` is absolute, exists, and is a
///    directory;
/// 5. `compositor_is_fixture` is true (a relative fixture
///    path gives `Compositor::Refuse`, never `Fixture`).
///
/// "Debug build" is a compile-time property of
/// [`roots_from_env`] — the only caller — not something this pure function
/// can observe, so it isn't repeated here.
#[cfg(any(test, debug_assertions))]
pub fn decide(
    env: &EnvSnapshot,
    home: &Path,
    compositor_is_fixture: bool,
) -> Result<Roots, Refusal> {
    if env.fixture.is_none() {
        return Err(Refusal::NoFixture);
    }
    let Some(xdg) = &env.xdg_config_home else {
        return Err(Refusal::XdgConfigHomeUnset);
    };
    if !xdg.is_absolute() {
        return Err(Refusal::XdgConfigHomeNotAbsolute);
    }
    let Ok(canonical_xdg) = xdg.canonicalize() else {
        return Err(Refusal::XdgConfigHomeDoesNotCanonicalize);
    };
    let real_config = home.join(".config");
    let canonical_real_config = real_config.canonicalize().unwrap_or(real_config);
    if canonical_xdg == canonical_real_config || canonical_xdg.starts_with(&canonical_real_config) {
        return Err(Refusal::XdgConfigHomeUnderRealConfig);
    }
    let candidate_paths = Paths::from_config_home(xdg);
    for target in [
        &candidate_paths.keybinds_json,
        &candidate_paths.keybinds_lua,
        &candidate_paths.overrides_lua,
    ] {
        if nearest_ancestor_is_under(target, &canonical_real_config)
            || target_has_symlink_component(xdg, target)
        {
            return Err(Refusal::WriteTargetResolvesIntoRealConfig);
        }
    }
    let shortcuts_dir = match &env.shortcuts_dir {
        None => None,
        Some(dir) => {
            if !dir.is_absolute() {
                return Err(Refusal::ShortcutsDirNotAbsolute);
            }
            let Ok(canonical) = dir.canonicalize() else {
                return Err(Refusal::ShortcutsDirNotADirectory);
            };
            if !canonical.is_dir() {
                return Err(Refusal::ShortcutsDirNotADirectory);
            }
            Some(canonical)
        }
    };
    if !compositor_is_fixture {
        return Err(Refusal::CompositorNotFixture);
    }
    Ok(Roots {
        paths: candidate_paths,
        shortcuts_dir,
    })
}

/// Walks up from `path` to its nearest existing ancestor (a fresh file's
/// own leaf directories need not exist yet) and reports whether *that*
/// ancestor canonicalizes at or under `protected` — so a symlink several
/// levels below `XDG_CONFIG_HOME` (e.g. `XDG_CONFIG_HOME/hyprnux` itself,
/// not just `XDG_CONFIG_HOME/hypr`) is still caught even though the file
/// under it doesn't exist yet.
#[cfg(any(test, debug_assertions))]
fn nearest_ancestor_is_under(path: &Path, protected: &Path) -> bool {
    let mut candidate = path;
    loop {
        if let Ok(canonical) = candidate.canonicalize() {
            return canonical == protected || canonical.starts_with(protected);
        }
        match candidate.parent() {
            Some(parent) if parent != candidate => candidate = parent,
            _ => return false,
        }
    }
}

/// Review fix (two gaps in the check above): whether any path component
/// from `xdg` down to `target` (`target` always `xdg` plus `hypr/hyprnux`
/// or `hyprnux`, by construction — see [`Paths::from_config_home`]) is
/// itself a symlink, checked with [`std::fs::symlink_metadata`] rather
/// than [`Path::canonicalize`] so this catches two things
/// [`nearest_ancestor_is_under`] alone misses:
///
/// 1. A dotfiles-style setup where `~/.config/hypr` (or `~/.config/
///    hyprnux`) is itself an absolute symlink elsewhere (e.g. into a
///    dotfiles repo), and the sandboxed `XDG_CONFIG_HOME` was seeded by
///    copying or re-linking that same subdir (`cp -a ~/.config/hypr $XDG/`
///    or `ln -s ~/.config/hypr $XDG/hypr`) — `$XDG/hypr` then
///    canonicalizes *outside* the real `~/.config` entirely (into the
///    dotfiles path), so the ancestor check above never fires, yet
///    `write_atomic` still follows that same symlink onto the file
///    Hyprland really loads.
/// 2. A dangling leaf symlink (`$XDG/hyprnux/keybinds.json` pointing at a
///    real `~/.config/hyprnux/keybinds.json` that doesn't exist yet):
///    `canonicalize` fails on it, so the ancestor check walks straight
///    past it to its parent directory, which is a real, unrelated
///    directory — but `write_atomic`'s own `follow_symlinks` deliberately
///    follows a dangling link too, and renames the generated file onto
///    its target.
///
/// `symlink_metadata` succeeds on a dangling link (unlike `metadata`/
/// `canonicalize`, which follow it and fail if the target is missing), so
/// checking every component this way — including the leaf itself — closes
/// both gaps at once, stricter than trying to resolve where a symlink
/// actually points: any symlink anywhere in the path refuses, full stop.
#[cfg(any(test, debug_assertions))]
fn target_has_symlink_component(xdg: &Path, target: &Path) -> bool {
    let Ok(relative) = target.strip_prefix(xdg) else {
        // Can't happen for a candidate built by `Paths::from_config_home`,
        // but a stray absolute target that escaped `xdg` entirely is
        // exactly the shape this function exists to be suspicious of.
        return true;
    };
    let mut candidate = xdg.to_path_buf();
    for component in relative.components() {
        candidate.push(component);
        if std::fs::symlink_metadata(&candidate).is_ok_and(|meta| meta.file_type().is_symlink()) {
            return true;
        }
    }
    false
}

/// Reads the real environment and calls [`decide`] — the only thing that
/// does, and only in a debug, non-test build (a `cfg(test)` build can't
/// exercise this at all: `crate::testing::isolated` re-runs the whole
/// `cfg(test)` binary in a child process, where this code doesn't exist —
/// see that function's own doc). `compositor_is_fixture`: whether the
/// [`crate::compositor::Compositor`] this same session already built from
/// this same environment is a `Fixture`.
#[cfg(all(not(test), debug_assertions))]
pub fn roots_from_env(compositor_is_fixture: bool) -> Result<Roots, Refusal> {
    let env = EnvSnapshot {
        fixture: std::env::var_os(crate::compositor::FIXTURE_ENV).map(PathBuf::from),
        xdg_config_home: crate::xdg::config_home_var(),
        shortcuts_dir: std::env::var_os(SHORTCUTS_DIR_ENV).map(PathBuf::from),
    };
    let Some(home) = protected_home() else {
        return Err(Refusal::NoProtectedHome);
    };
    decide(&env, &home, compositor_is_fixture)
}

/// The `shortcuts.d` catalog roots for the `dump` command:
/// [`SHORTCUTS_DIR_ENV`] read straight, unguarded — this is read-only (a
/// report is printed, nothing is ever written), unlike the `state` and
/// `sync` commands' own resolution, which goes through [`decide`]'s full
/// guard set because their catalogs feed real writes.
#[cfg(debug_assertions)]
pub fn shortcuts_roots() -> Vec<PathBuf> {
    match std::env::var_os(SHORTCUTS_DIR_ENV) {
        Some(dir) => vec![PathBuf::from(dir)],
        None => super::catalog::paths(),
    }
}

#[cfg(not(debug_assertions))]
pub fn shortcuts_roots() -> Vec<PathBuf> {
    super::catalog::paths()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp_dir(name: &str) -> tempfile::TempDir {
        crate::testing::test_dir(name)
    }

    fn fixture_env(xdg: PathBuf) -> EnvSnapshot {
        EnvSnapshot {
            fixture: Some(PathBuf::from("/abs/binds.json")),
            xdg_config_home: Some(xdg),
            shortcuts_dir: None,
        }
    }

    #[test]
    fn no_fixture_set_refuses_with_no_fixture() {
        let env = EnvSnapshot::default();
        assert_eq!(
            decide(&env, Path::new("/home/x"), true),
            Err(Refusal::NoFixture)
        );
    }

    #[test]
    fn xdg_unset_refuses() {
        let env = EnvSnapshot {
            fixture: Some(PathBuf::from("/abs/binds.json")),
            xdg_config_home: None,
            shortcuts_dir: None,
        };
        assert_eq!(
            decide(&env, Path::new("/home/x"), true),
            Err(Refusal::XdgConfigHomeUnset)
        );
    }

    #[test]
    fn a_relative_xdg_refuses() {
        let env = fixture_env(PathBuf::from("relative/xdg"));
        assert_eq!(
            decide(&env, Path::new("/home/x"), true),
            Err(Refusal::XdgConfigHomeNotAbsolute)
        );
    }

    #[test]
    fn an_xdg_that_does_not_exist_refuses() {
        let env = fixture_env(PathBuf::from("/definitely/not/a/real/path/xyz"));
        assert_eq!(
            decide(&env, Path::new("/home/x"), true),
            Err(Refusal::XdgConfigHomeDoesNotCanonicalize)
        );
    }

    #[test]
    fn xdg_equal_to_the_real_config_home_refuses() {
        let home = tmp_dir("roots-home-eq");
        let config = home.path().join(".config");
        std::fs::create_dir_all(&config).unwrap();
        let env = fixture_env(config.clone());
        assert_eq!(
            decide(&env, home.path(), true),
            Err(Refusal::XdgConfigHomeUnderRealConfig)
        );
    }

    #[test]
    fn xdg_under_the_real_config_home_refuses() {
        let home = tmp_dir("roots-home-under");
        let nested = home.path().join(".config").join("nested");
        std::fs::create_dir_all(&nested).unwrap();
        let env = fixture_env(nested);
        assert_eq!(
            decide(&env, home.path(), true),
            Err(Refusal::XdgConfigHomeUnderRealConfig)
        );
    }

    /// A symlinked `XDG_CONFIG_HOME/hypr` that resolves back
    /// into the real `~/.config/hypr` refuses too, even though the
    /// top-level `XDG_CONFIG_HOME` itself is a perfectly fine, unrelated
    /// redirected directory.
    #[test]
    fn a_symlinked_hypr_subdir_resolving_into_the_real_one_refuses() {
        let home = tmp_dir("roots-symlink-home");
        let real_hypr = home.path().join(".config").join("hypr");
        std::fs::create_dir_all(&real_hypr).unwrap();
        let redirected = tmp_dir("roots-symlink-xdg");
        #[cfg(unix)]
        std::os::unix::fs::symlink(&real_hypr, redirected.path().join("hypr")).unwrap();
        let env = fixture_env(redirected.path().to_path_buf());
        assert_eq!(
            decide(&env, home.path(), true),
            Err(Refusal::WriteTargetResolvesIntoRealConfig)
        );
    }

    /// Deeper than the module's own `hypr` check used to go: a symlinked
    /// `XDG_CONFIG_HOME/hyprnux` — the directory
    /// `keybinds.json` itself would land in — resolving into the real
    /// `~/.config/hyprnux` refuses, even with `XDG_CONFIG_HOME/hypr`
    /// itself a perfectly ordinary, unrelated directory.
    #[test]
    fn a_symlinked_hyprnux_subdir_resolving_into_the_real_one_refuses() {
        let home = tmp_dir("roots-symlink-hyprnux-home");
        let real_hyprnux = home.path().join(".config").join("hyprnux");
        std::fs::create_dir_all(&real_hyprnux).unwrap();
        let redirected = tmp_dir("roots-symlink-hyprnux-xdg");
        #[cfg(unix)]
        std::os::unix::fs::symlink(&real_hyprnux, redirected.path().join("hyprnux")).unwrap();
        let env = fixture_env(redirected.path().to_path_buf());
        assert_eq!(
            decide(&env, home.path(), true),
            Err(Refusal::WriteTargetResolvesIntoRealConfig)
        );
    }

    /// Review fix: a dotfiles-style setup where the real `~/.config/hypr`
    /// is itself an absolute symlink into another directory, and the
    /// sandboxed `XDG_CONFIG_HOME` was seeded by re-linking that same
    /// subdir (`ln -s ~/.config/hypr $XDG/hypr`) — `$XDG/hypr` then
    /// canonicalizes into the dotfiles target, *outside* the real
    /// `~/.config` entirely, so the plain ancestor check alone would let
    /// it through even though `write_atomic` still follows the symlink
    /// onto the file Hyprland really loads.
    #[test]
    fn a_dotfiles_symlinked_hypr_escaping_the_real_config_entirely_still_refuses() {
        let home = tmp_dir("roots-dotfiles-home");
        let dotfiles_hypr = tmp_dir("roots-dotfiles-target");
        // The real ~/.config/hypr is itself a symlink (dotbot-style).
        std::fs::create_dir_all(home.path().join(".config")).unwrap();
        #[cfg(unix)]
        std::os::unix::fs::symlink(dotfiles_hypr.path(), home.path().join(".config/hypr")).unwrap();

        let redirected = tmp_dir("roots-dotfiles-xdg");
        // The sandbox was seeded by re-linking the same subdir — it
        // resolves into the dotfiles target, not under the real
        // ~/.config, so `nearest_ancestor_is_under` alone would pass it.
        #[cfg(unix)]
        std::os::unix::fs::symlink(dotfiles_hypr.path(), redirected.path().join("hypr")).unwrap();

        let env = fixture_env(redirected.path().to_path_buf());
        assert_eq!(
            decide(&env, home.path(), true),
            Err(Refusal::WriteTargetResolvesIntoRealConfig)
        );
    }

    /// Review fix: a dangling leaf symlink (`$XDG/hyprnux/keybinds.json`
    /// pointing at a real `~/.config/hyprnux/keybinds.json` that doesn't
    /// exist yet) — `canonicalize` fails on it, so the plain ancestor
    /// check walks straight past it to a real, unrelated parent directory,
    /// even though `write_atomic`'s own `follow_symlinks` deliberately
    /// follows a dangling link and writes through it.
    #[test]
    fn a_dangling_leaf_symlink_into_the_real_config_still_refuses() {
        let home = tmp_dir("roots-dangling-home");
        // The real target doesn't exist yet — only its parent directory.
        std::fs::create_dir_all(home.path().join(".config/hyprnux")).unwrap();

        let redirected = tmp_dir("roots-dangling-xdg");
        std::fs::create_dir_all(redirected.path().join("hyprnux")).unwrap();
        #[cfg(unix)]
        std::os::unix::fs::symlink(
            home.path().join(".config/hyprnux/keybinds.json"),
            redirected.path().join("hyprnux/keybinds.json"),
        )
        .unwrap();

        let env = fixture_env(redirected.path().to_path_buf());
        assert_eq!(
            decide(&env, home.path(), true),
            Err(Refusal::WriteTargetResolvesIntoRealConfig)
        );
    }

    #[test]
    fn compositor_not_fixture_refuses_even_with_good_xdg() {
        let home = tmp_dir("roots-not-fixture-home");
        let redirected = tmp_dir("roots-not-fixture-xdg");
        let env = fixture_env(redirected.path().to_path_buf());
        assert_eq!(
            decide(&env, home.path(), false),
            Err(Refusal::CompositorNotFixture)
        );
    }

    #[test]
    fn every_guard_passing_is_honoured() {
        let home = tmp_dir("roots-honoured-home");
        let redirected = tmp_dir("roots-honoured-xdg");
        let env = fixture_env(redirected.path().to_path_buf());
        let roots = decide(&env, home.path(), true).expect("every guard holds");
        assert_eq!(
            roots.paths.keybinds_json,
            redirected.path().join("hyprnux").join("keybinds.json")
        );
        assert_eq!(roots.shortcuts_dir, None, "SHORTCUTS_DIR wasn't set");
    }

    // -- SHORTCUTS_DIR (it was honoured with none of these
    // guards at all) --

    #[test]
    fn shortcuts_dir_set_without_a_fixture_refuses() {
        let env = EnvSnapshot {
            fixture: None,
            xdg_config_home: None,
            shortcuts_dir: Some(PathBuf::from("/abs/shortcuts.d")),
        };
        assert_eq!(
            decide(&env, Path::new("/home/x"), false),
            Err(Refusal::NoFixture),
            "SHORTCUTS_DIR alone counts as the seam being in play too"
        );
    }

    #[test]
    fn a_relative_shortcuts_dir_refuses_even_with_a_good_fixture() {
        let home = tmp_dir("roots-shortcuts-relative-home");
        let redirected = tmp_dir("roots-shortcuts-relative-xdg");
        let mut env = fixture_env(redirected.path().to_path_buf());
        env.shortcuts_dir = Some(PathBuf::from("relative/shortcuts.d"));
        assert_eq!(
            decide(&env, home.path(), true),
            Err(Refusal::ShortcutsDirNotAbsolute)
        );
    }

    #[test]
    fn a_shortcuts_dir_that_is_not_a_directory_refuses() {
        let home = tmp_dir("roots-shortcuts-notdir-home");
        let redirected = tmp_dir("roots-shortcuts-notdir-xdg");
        let file = redirected.path().join("not-a-dir.json");
        std::fs::write(&file, "{}").unwrap();
        let mut env = fixture_env(redirected.path().to_path_buf());
        env.shortcuts_dir = Some(file);
        assert_eq!(
            decide(&env, home.path(), true),
            Err(Refusal::ShortcutsDirNotADirectory)
        );
    }

    #[test]
    fn a_valid_shortcuts_dir_is_honoured_alongside_the_redirected_paths() {
        let home = tmp_dir("roots-shortcuts-honoured-home");
        let redirected = tmp_dir("roots-shortcuts-honoured-xdg");
        let shortcuts = tmp_dir("roots-shortcuts-honoured-dir");
        let mut env = fixture_env(redirected.path().to_path_buf());
        env.shortcuts_dir = Some(shortcuts.path().to_path_buf());
        let roots = decide(&env, home.path(), true).expect("every guard holds");
        assert_eq!(
            roots.shortcuts_dir.as_deref(),
            Some(shortcuts.path().canonicalize().unwrap().as_path())
        );
    }
}
