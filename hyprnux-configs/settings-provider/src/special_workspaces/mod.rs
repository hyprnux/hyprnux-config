//! The special workspaces engine: the part of Settings'
//! `specialWorkspaces` source the utility takes over. It keeps
//! `~/.config/hypr/hyprnux/special-workspaces.lua` in line with the
//! `special-workspaces` store (`~/.config/hyprnux/special-workspaces.json`,
//! the shell's file, which Settings saves) and reloads Hyprland when the
//! file changed: Hyprland never watches it.
//!
//! - [`model`]: the store read through the base's own rules (the twin of
//!   Settings', copied whole).
//! - [`lua`]: the file.
//! - [`command`]: the `special-workspaces` commands that run it.
//!
//! Settings keeps the rest: the page, the shortcut catalog
//! (`<user shortcuts.d>/hyprnux-special-workspaces.json`) and the
//! overrides of a removed workspace. It also resolves each app a
//! workspace starts into the words its `Exec=` runs (its app catalog and
//! `PATH` are Settings'): the utility gets those words (`--apps`) and
//! keeps only the ones the base takes ([`model::valid_command`]).
//!
//! **Applying** ([`apply`]): the base asked once, the file written (a file
//! that isn't ours is never replaced, an unchanged one is not written),
//! then one `hyprctl reload` when it changed, or when the last reload
//! failed and it is unchanged (`retry_reload`). Without the Hyprnux base
//! nothing reads the file: none is created, none is rewritten (a marked
//! file stays byte for byte as it is), no reload runs, and the problem
//! is `noBase` while the store holds at least one workspace. The
//! start-up reconcile brings the file in line once the base is back.

pub mod command;
pub mod lua;
// The twin of Settings' model, copied whole: what only the page and the
// catalog read (the names, the shown label) is Settings' build's to catch.
#[allow(dead_code)]
pub mod model;

#[cfg(test)]
mod tests;

use std::path::PathBuf;
use std::sync::Arc;

use crate::compositor::Compositor;
use crate::marked_lua::{LuaError, WriteOutcome};
use crate::update::FileWriter;

pub use model::Model;

/// The store's file, next to `keybinds.json` and `hyprland.json`.
pub const STORE_FILE: &str = "special-workspaces.json";

/// Everything an apply touches outside memory, decided once by the command
/// that runs it ([`crate::input_session::InputSession::special_workspaces_seams`])
/// or built by a test over its own folders.
#[derive(Clone)]
pub struct Seams {
    /// Decides every file written ([`FileWriter`]).
    pub writer: FileWriter,
    /// `$XDG_CONFIG_HOME`, where `hypr/hyprnux/special-workspaces.lua` is;
    /// `None` outside a Hyprland session or when no home folder is known.
    pub config_home: Option<PathBuf>,
    /// The reload seam ([`Compositor::reload`], behind
    /// `crate::compositor::decide`).
    pub compositor: Arc<Compositor>,
    /// Whether the Hyprnux base is loaded, asked once per apply.
    pub base: Arc<dyn Fn() -> bool + Send + Sync>,
}

/// Why the last apply didn't do all it should (`problem`): Settings'
/// codes, but the catalog's (`foreignCatalog`), which Settings writes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Problem {
    /// The Hyprnux base isn't loaded while the store holds a workspace:
    /// Hyprland doesn't read the file, so none of them is applied.
    NoBase,
    /// `special-workspaces.lua` was written by someone else (no marker):
    /// not replaced.
    ForeignFile,
    /// The file couldn't be written.
    WriteFailed,
    /// The file has no place: outside a Hyprland session, or no home
    /// folder known.
    NoHome,
    /// Written, but Hyprland didn't reload.
    ReloadFailed,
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
        }
    }
}

/// What one apply did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Report {
    /// The Hyprnux base wasn't loaded when the apply ran, and the store
    /// held at least one workspace: none of them reaches Hyprland.
    pub no_base: bool,
    /// `special-workspaces.lua`'s outcome.
    pub lua: Result<WriteOutcome, Problem>,
    /// A reload was asked, and how it went; `None`: none was.
    pub reload: Option<Result<(), String>>,
}

impl Report {
    /// The problem `problem` shows: the base missing for a workspace
    /// (nothing else reaches Hyprland then), else the file's, else a
    /// failed reload.
    pub fn problem(&self) -> Option<Problem> {
        if self.no_base {
            return Some(Problem::NoBase);
        }
        if let Err(problem) = self.lua {
            return Some(problem);
        }
        matches!(self.reload, Some(Err(_))).then_some(Problem::ReloadFailed)
    }
}

/// Runs one apply (see the module doc). `words_of` gives an app's words
/// by its desktop-file id, `None` for one that can't be started.
pub fn apply(
    seams: &Seams,
    model: &Model,
    words_of: &dyn Fn(&str) -> Option<Vec<String>>,
    retry_reload: bool,
) -> Report {
    let base_present = (seams.base)();
    let lua = match seams.config_home.as_deref() {
        None => Err(Problem::NoHome),
        Some(config_home) => lua::write(
            seams.writer,
            &lua::path(config_home),
            model,
            words_of,
            || base_present,
        )
        .map_err(|error| match error {
            LuaError::ForeignFile(_) => Problem::ForeignFile,
            LuaError::Update(_) | LuaError::NotData(_) => Problem::WriteFailed,
        }),
    };
    let reload = match lua {
        // Without the base nobody reads the file: no reload either.
        _ if !base_present => None,
        Ok(WriteOutcome::Written) => Some(seams.compositor.reload(None)),
        Ok(WriteOutcome::Unchanged) if retry_reload => Some(seams.compositor.reload(None)),
        _ => None,
    };
    Report {
        no_base: !base_present && !model.workspaces.is_empty(),
        lua,
        reload,
    }
}
