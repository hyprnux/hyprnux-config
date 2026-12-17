//! File helpers this utility took over from Settings with the keybinds
//! engine: the atomic write of `hyprnux-settings`'
//! `config::write`, and the discovery walk's pieces of its
//! `manifest::loader` (tiers, sorted entries, the folders a walk entered).

use std::collections::HashSet;
use std::fs;
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

/// A package's translation folder next to its catalogs: never a catalog.
pub const LOCALES_DIR: &str = "locales";

/// Which group of discovery roots a folder belongs to, in load order.
/// Within a tier, two definitions of the same source are an authoring or
/// packaging bug; across tiers, the earlier tier simply shadows the later
/// one, the "first found wins" rule Settings' pages follow too.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, PartialOrd, Ord)]
pub enum Tier {
    /// Folders given on the command line.
    Extra,
    /// A source checkout's trees (only ever given on the command line or
    /// by a test: the utility itself has no dev tier).
    #[default]
    Dev,
    /// `/usr/share/hyprnux/shortcuts.d`, where packages install.
    System,
    /// `$XDG_CONFIG_HOME/hyprnux/shortcuts.d`.
    User,
}

/// A discovery root and the [`Tier`] it belongs to.
pub type TieredRoot = (PathBuf, Tier);

/// Puts every path of `paths` in `tier`.
pub fn in_tier(paths: Vec<PathBuf>, tier: Tier) -> Vec<TieredRoot> {
    paths.into_iter().map(|path| (path, tier)).collect()
}

/// The folders one recursive discovery walk has entered, by
/// `(device, inode)`: a folder symlink is followed, but a folder reached
/// again (a symlink loop, or two links to one folder) is walked once.
#[derive(Default)]
pub struct Visited(HashSet<(u64, u64)>);

impl Visited {
    /// A set that already holds `root`, the folder a walk starts from, so
    /// a link back to it is not walked again.
    pub fn from_root(root: &Path) -> Self {
        let mut visited = Self::default();
        visited.first_visit(root);
        visited
    }

    /// Whether `dir` (symlinks followed) is entered for the first time,
    /// recording it. A folder whose metadata can't be read is not entered.
    pub fn first_visit(&mut self, dir: &Path) -> bool {
        use std::os::unix::fs::MetadataExt;
        fs::metadata(dir).is_ok_and(|meta| self.0.insert((meta.dev(), meta.ino())))
    }
}

/// The entries of `dir`, sorted by path so discovery order (and so "first
/// wins" deduplication) doesn't depend on the filesystem.
pub fn sorted_entries(dir: &Path) -> Vec<PathBuf> {
    let mut entries: Vec<PathBuf> = fs::read_dir(dir)
        .map(|entries| entries.flatten().map(|entry| entry.path()).collect())
        .unwrap_or_default();
    entries.sort();
    entries
}

/// At most `max` + 1 bytes of the regular file at `path`, so a caller that
/// refuses more than `max` never reads further. A symlink is followed, as
/// [`write_atomic`] follows it (dotfiles), and the open never waits: opening
/// a named pipe for reading blocks until a writer comes, so `O_NONBLOCK`
/// makes it return and the open descriptor's own metadata refuses anything
/// but a regular file (a pipe, a folder, a device).
pub(crate) fn read_bounded(path: &Path, max: u64) -> io::Result<Vec<u8>> {
    use std::os::unix::fs::OpenOptionsExt;

    let file = fs::OpenOptions::new()
        .read(true)
        .custom_flags(crate::update::O_NONBLOCK)
        .open(path)?;
    if !file.metadata()?.is_file() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "not a regular file",
        ));
    }
    let limit = max.saturating_add(1);
    let mut bytes = Vec::new();
    file.take(limit).read_to_end(&mut bytes)?;
    Ok(bytes)
}

/// Distinguishes the temp files of concurrent writes from one process.
static TEMP_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Writes `content` to a temp file next to `path`, flushes it, then
/// renames it over `path`: Hyprland, the shell's watcher and a crash
/// mid-write never see half a file. A symlinked file (dotfiles) is written
/// through, keeping the link, and an existing file keeps its permissions.
/// On any failure the temp file is removed and `path` is left as it was.
pub fn write_atomic(path: &Path, content: &[u8]) -> io::Result<()> {
    let target = follow_symlinks(path);
    let dir = match target.parent() {
        Some(dir) if !dir.as_os_str().is_empty() => dir.to_path_buf(),
        _ => PathBuf::from("."),
    };
    fs::create_dir_all(&dir)?;
    let name = target
        .file_name()
        .map(|name| name.to_string_lossy().into_owned())
        .unwrap_or_else(|| "config".into());

    let existing = fs::metadata(&target).ok().map(|m| m.permissions());
    let (temp_path, mut file) = create_temp(&dir, &name, existing.as_ref())?;

    let written = (|| {
        file.write_all(content)?;
        file.sync_all()?;
        drop(file);
        fs::rename(&temp_path, &target)
    })();
    if written.is_err() {
        let _ = fs::remove_file(&temp_path);
        return written;
    }
    // Makes the rename itself durable; a failure here leaves a complete
    // file either way, so it isn't reported.
    if let Ok(dir) = fs::File::open(&dir) {
        let _ = dir.sync_all();
    }
    Ok(())
}

/// Creates the temp file for [`write_atomic`], never followed through a
/// pre-existing path (`create_new`), with its final permissions set before
/// any byte is written: an existing target's mode (the file born `0600`
/// meanwhile), or the usual `0666 & !umask` for a new one.
fn create_temp(
    dir: &Path,
    name: &str,
    existing: Option<&fs::Permissions>,
) -> io::Result<(PathBuf, fs::File)> {
    use std::os::unix::fs::OpenOptionsExt;

    let birth_mode = if existing.is_some() { 0o600 } else { 0o666 };
    loop {
        let candidate = dir.join(format!(
            ".{name}.{}.{}.tmp",
            std::process::id(),
            TEMP_COUNTER.fetch_add(1, Ordering::Relaxed)
        ));
        match fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(birth_mode)
            .open(&candidate)
        {
            Ok(file) => {
                if let Some(permissions) = existing {
                    if let Err(e) = file.set_permissions(permissions.clone()) {
                        drop(file);
                        let _ = fs::remove_file(&candidate);
                        return Err(e);
                    }
                }
                return Ok((candidate, file));
            }
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(e),
        }
    }
}

/// The file `path` finally points to, through any chain of symlinks (even
/// a dangling one): a rename over the link itself would replace it with a
/// plain file and cut it off from its dotfiles repository.
fn follow_symlinks(path: &Path) -> PathBuf {
    let mut current = path.to_path_buf();
    // A symlink loop gives up where it is, like the kernel's own limit.
    for _ in 0..40 {
        match fs::read_link(&current) {
            Ok(target) if target.is_absolute() => current = target,
            Ok(target) => {
                current = current
                    .parent()
                    .map(|dir| dir.join(&target))
                    .unwrap_or(target)
            }
            Err(_) => break,
        }
    }
    current
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_atomic_write_keeps_the_link_and_the_mode() {
        use std::os::unix::fs::PermissionsExt;
        let dir = crate::testing::test_dir("files-atomic");
        let real = dir.path().join("real.lua");
        fs::write(&real, "old").unwrap();
        fs::set_permissions(&real, fs::Permissions::from_mode(0o640)).unwrap();
        let link = dir.path().join("link.lua");
        std::os::unix::fs::symlink(&real, &link).unwrap();
        write_atomic(&link, b"new").unwrap();
        assert!(fs::symlink_metadata(&link)
            .unwrap()
            .file_type()
            .is_symlink());
        assert_eq!(fs::read_to_string(&real).unwrap(), "new");
        assert_eq!(
            fs::metadata(&real).unwrap().permissions().mode() & 0o777,
            0o640
        );
    }

    #[test]
    fn a_bounded_read_gives_a_regular_file_and_one_past_the_limit() {
        let dir = crate::testing::test_dir("files-bounded");
        let path = dir.path().join("level.lua");
        fs::write(&path, "abcdef").unwrap();
        assert_eq!(read_bounded(&path, 100).unwrap(), b"abcdef");
        assert_eq!(read_bounded(&path, 3).unwrap(), b"abcd");
    }

    #[test]
    fn a_bounded_read_follows_a_link_to_a_regular_file() {
        let dir = crate::testing::test_dir("files-bounded-link");
        let real = dir.path().join("real.lua");
        fs::write(&real, "dotfile").unwrap();
        let link = dir.path().join("link.lua");
        std::os::unix::fs::symlink(&real, &link).unwrap();
        assert_eq!(read_bounded(&link, 100).unwrap(), b"dotfile");
    }

    #[test]
    fn a_bounded_read_refuses_a_folder() {
        let dir = crate::testing::test_dir("files-bounded-folder");
        let error = read_bounded(dir.path(), 100).unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::InvalidInput);
    }

    #[test]
    fn a_bounded_read_refuses_a_named_pipe_without_waiting() {
        let dir = crate::testing::test_dir("files-bounded-fifo");
        let path = dir.path().join("level.lua");
        crate::testing::make_fifo(&path);
        let (sender, receiver) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let _ = sender.send(read_bounded(&path, 100));
        });
        let result = receiver
            .recv_timeout(std::time::Duration::from_secs(10))
            .expect("the read waited on the pipe");
        assert_eq!(result.unwrap_err().kind(), io::ErrorKind::InvalidInput);
    }

    #[test]
    fn an_atomic_write_creates_the_missing_folders() {
        let dir = crate::testing::test_dir("files-atomic-new");
        let path = dir.path().join("hypr/hyprnux/keybinds.lua");
        write_atomic(&path, b"x").unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "x");
    }
}
