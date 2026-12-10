//! The write the Lua data files under `~/.config/hypr/hyprnux/` share
//! (`input.lua`, `gestures.lua`): a file that isn't ours is never
//! replaced, nothing is created or rewritten unless the Hyprnux base is
//! there to read the file, and nothing is written when the content is
//! unchanged. It goes
//! through `update::update_file`, so through the `FileWriter` seam.
//!
//! `hyprnux-settings`' `config::marked_lua`, with the `WriteOutcome` of its
//! `hyprland_settings`, taken over with the pointing and gestures engine.

use std::path::{Path, PathBuf};

use crate::lua_runtime::FormatError;
use crate::update::{update_file, FileWriter, UpdateError, Updated};

/// What a write did (`hyprnux-settings`' `hyprland_settings::WriteOutcome`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WriteOutcome {
    /// Same content, or nothing to create: no write.
    Unchanged,
    Written,
    /// The base isn't there to read the file: none created, none
    /// rewritten, an existing one left as it is.
    NoBase,
}

/// Why the file wasn't written.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LuaError {
    /// The file's first line isn't the marker: never replaced.
    ForeignFile(PathBuf),
    /// A value isn't data the file may hold.
    NotData(FormatError),
    Update(UpdateError),
}

impl From<UpdateError> for LuaError {
    fn from(error: UpdateError) -> Self {
        Self::Update(error)
    }
}

/// Writes `content` to `path`, a file whose first line is `marker` when it
/// exists. `empty` says the content changes nothing from the base's own
/// (no file is created for it). `base_present` is asked before anything is
/// written, a file that exists included: without the base nobody reads it,
/// so it is left byte for byte as it is ([`WriteOutcome::NoBase`]); the
/// start-up reconcile brings it in line once the base is back.
pub fn write_marked(
    writer: FileWriter,
    path: &Path,
    marker: &str,
    content: &str,
    empty: bool,
    base_present: impl FnOnce() -> bool,
) -> Result<WriteOutcome, LuaError> {
    if writer.may_write(path) && !base_present() {
        return Ok(WriteOutcome::NoBase);
    }
    let create = writer.may_write(path) && !path.exists();
    let updated = update_file(writer, path, create, |existing| match existing {
        Some(text) if text.lines().next() != Some(marker) => {
            Err(LuaError::ForeignFile(path.to_path_buf()))
        }
        Some(_) => Ok(Some(content.to_string())),
        // Nothing changed and no file: none created.
        None if empty => Ok(None),
        None => Ok(Some(content.to_string())),
    })?;
    Ok(match updated {
        Updated::Written => WriteOutcome::Written,
        Updated::Unchanged => WriteOutcome::Unchanged,
        Updated::Missing => WriteOutcome::NoBase,
    })
}
