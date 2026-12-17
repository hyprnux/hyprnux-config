//! The one way the input engine writes a file (`hyprnux-settings`'
//! `xdg::update_file`, taken over with the pointing and gestures engine):
//! through a [`FileWriter`] seam, an existing file locked and read
//! bounded, the new text renamed into place by [`write_atomic`].

use std::fs::File;
use std::io::{self, Read};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};

use crate::files::write_atomic;

/// The seam every file the input engine writes goes through (Settings'
/// `launch::FileWriter`): [`Self::Real`] writes, [`Self::Refuse`] writes
/// nothing. A refusal is an error the caller reports, never a fallback to
/// another way of writing.
///
/// Settings' `Real` carries its launch's instance, a QA one writing only a
/// bench's files. This utility has no such instance: a QA or fixture
/// environment is refused once for the whole command by its session
/// (`crate::session::Session`, no paths, and `Compositor::from_env`), and
/// a test writes `Real` over its own `testing::test_dir` folder.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FileWriter {
    Real,
    Refuse,
}

impl FileWriter {
    /// Whether `path` may be written: never by [`Self::Refuse`].
    pub fn may_write(self, _path: &Path) -> bool {
        matches!(self, Self::Real)
    }
}

/// Linux's `O_NONBLOCK` (`asm-generic/fcntl.h`, x86_64 and aarch64): the
/// flag Settings takes from `libc`, which this crate doesn't depend on.
pub(crate) const O_NONBLOCK: i32 = 0o4000;

/// The largest file [`update_file`] reads (`mimeapps.list` and friends
/// are a few KiB): anything bigger is refused, never truncated.
pub const MAX_FILE_BYTES: u64 = 1 << 20;

/// Why [`update_file`] wrote nothing.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum UpdateError {
    /// The [`FileWriter`] seam refused this path: nothing was opened.
    Refused(PathBuf),
    /// Larger than [`MAX_FILE_BYTES`].
    TooLarge(PathBuf),
    /// Not UTF-8 text.
    NotText(PathBuf),
    /// Not a regular file (a folder, a FIFO, a device).
    NotAFile(PathBuf),
    /// The file kept being replaced while waiting for its lock.
    Busy(PathBuf),
    /// Reading or writing failed.
    Io { path: PathBuf, kind: io::ErrorKind },
}

impl UpdateError {
    fn io(path: &Path, error: &io::Error) -> Self {
        Self::Io {
            path: path.to_path_buf(),
            kind: error.kind(),
        }
    }
}

/// What [`update_file`] did.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Updated {
    /// The edit gave the same text (or nothing to write): no write.
    Unchanged,
    /// The file was (re)written.
    Written,
    /// The file doesn't exist and `create` was false: nothing done.
    Missing,
}

/// Rewrites `path` with `edit`, the one way this module writes a file.
///
/// - `writer` decides first: a refusal opens nothing.
/// - An existing file is opened (through a symlink, never blocking on a
///   FIFO), locked with `flock(LOCK_EX)`, checked to still be the file at
///   `path` once locked (another writer may have renamed a new one in
///   meanwhile: then it starts again), and read from that same handle,
///   bounded by [`MAX_FILE_BYTES`]. `edit` gets its text and returns the
///   new one, or `None` for no change; the lock is held until
///   [`write_atomic`] has renamed the new file into place.
/// - A missing file is created only when `create` is true (`edit` gets
///   `None`), never locked: there's nothing to lock yet.
///
/// The lock's limits:
/// - It only coordinates this module's own writers: `xdg-mime`, `gio` and
///   KDE take no lock, so one of them (or a browser rewriting
///   `mimeapps.list` itself) can still lose an update between the read
///   and the rename, the window being as short as the edit itself.
/// - A file such a writer replaced by a rename in the meantime is caught
///   by [`still_at`]: the read starts again on the new file.
/// - A missing file is created without the lock (there is no file to
///   lock): two Settings instances creating it at the same moment, the
///   last rename wins.
pub fn update_file<E: From<UpdateError>>(
    writer: FileWriter,
    path: &Path,
    create: bool,
    edit: impl FnOnce(Option<&str>) -> Result<Option<String>, E>,
) -> Result<Updated, E> {
    if !writer.may_write(path) {
        return Err(UpdateError::Refused(path.to_path_buf()).into());
    }
    let mut edit = Some(edit);
    for _ in 0..8 {
        let file = match open_regular(path) {
            Ok(file) => file,
            Err(Opened::Missing) if create => {
                let edit = edit.take().expect("called once");
                return match edit(None)? {
                    Some(content) => {
                        write_atomic(path, content.as_bytes())
                            .map_err(|e| UpdateError::io(path, &e))?;
                        Ok(Updated::Written)
                    }
                    None => Ok(Updated::Unchanged),
                };
            }
            Err(Opened::Missing) => return Ok(Updated::Missing),
            Err(Opened::Failed(error)) => return Err(error.into()),
        };
        lock(&file).map_err(|e| UpdateError::io(path, &e))?;
        if !still_at(&file, path) {
            continue;
        }
        let text = read_bounded(
            file.try_clone().map_err(|e| UpdateError::io(path, &e))?,
            path,
        )?;
        let edit = edit.take().expect("called once");
        let result = match edit(Some(&text))? {
            Some(content) if content != text => {
                write_atomic(path, content.as_bytes()).map_err(|e| UpdateError::io(path, &e))?;
                Updated::Written
            }
            _ => Updated::Unchanged,
        };
        // Unlocked only now, the new file in place.
        drop(file);
        return Ok(result);
    }
    Err(UpdateError::Busy(path.to_path_buf()).into())
}

enum Opened {
    Missing,
    Failed(UpdateError),
}

/// `path` opened for reading, through any symlink, refused unless a
/// regular file (`O_NONBLOCK`, so a FIFO planted there can't hang the
/// open; it has no effect on a regular file's reads).
fn open_regular(path: &Path) -> Result<File, Opened> {
    let file = std::fs::OpenOptions::new()
        .read(true)
        // `O_CLOEXEC` is the standard library's own default.
        .custom_flags(O_NONBLOCK)
        .open(path)
        .map_err(|e| match e.kind() {
            io::ErrorKind::NotFound => Opened::Missing,
            _ => Opened::Failed(UpdateError::io(path, &e)),
        })?;
    let meta = file
        .metadata()
        .map_err(|e| Opened::Failed(UpdateError::io(path, &e)))?;
    if !meta.is_file() {
        return Err(Opened::Failed(UpdateError::NotAFile(path.to_path_buf())));
    }
    Ok(file)
}

/// An exclusive advisory lock on `file`, waiting for it (retried after a
/// signal): `flock(LOCK_EX)` through the standard library's
/// [`File::lock`], as this crate forbids `unsafe`.
fn lock(file: &File) -> io::Result<()> {
    loop {
        match file.lock() {
            Ok(()) => return Ok(()),
            Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
            Err(error) => return Err(error),
        }
    }
}

/// Whether the locked `file` is still the one `path` names (through its
/// symlinks): a writer that held the lock before us may have renamed a
/// new file over it, which our lock doesn't cover.
fn still_at(file: &File, path: &Path) -> bool {
    match (file.metadata(), std::fs::metadata(path)) {
        (Ok(held), Ok(now)) => held.dev() == now.dev() && held.ino() == now.ino(),
        _ => false,
    }
}

/// The whole of `file` as UTF-8 text, refused past [`MAX_FILE_BYTES`].
fn read_bounded(file: File, path: &Path) -> Result<String, UpdateError> {
    let mut bytes = Vec::new();
    file.take(MAX_FILE_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|e| UpdateError::io(path, &e))?;
    if bytes.len() as u64 > MAX_FILE_BYTES {
        return Err(UpdateError::TooLarge(path.to_path_buf()));
    }
    String::from_utf8(bytes).map_err(|_| UpdateError::NotText(path.to_path_buf()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::test_dir;

    /// Settings' tests write as a QA instance over their bench folder;
    /// here, the real writer over a test folder.
    const QA: FileWriter = FileWriter::Real;

    #[derive(Debug, PartialEq)]
    enum TestError {
        Update(UpdateError),
    }

    impl From<UpdateError> for TestError {
        fn from(error: UpdateError) -> Self {
            Self::Update(error)
        }
    }

    fn append(
        suffix: &'static str,
    ) -> impl FnOnce(Option<&str>) -> Result<Option<String>, TestError> {
        move |text| Ok(Some(format!("{}{suffix}", text.unwrap_or_default())))
    }

    #[test]
    fn a_refused_writer_opens_nothing() {
        let dir = test_dir("xdg-update-refused");
        let path = dir.path().join("list");
        let result = update_file(FileWriter::Refuse, &path, true, append("x"));
        assert_eq!(
            result,
            Err(TestError::Update(UpdateError::Refused(path.clone())))
        );
        assert!(!path.exists());
    }

    #[test]
    fn create_missing_unchanged_and_written() {
        let dir = test_dir("xdg-update");
        let path = dir.path().join("sub/list");
        assert_eq!(
            update_file(QA, &path, false, append("x")),
            Ok(Updated::Missing)
        );
        assert!(!path.exists());
        assert_eq!(
            update_file(QA, &path, true, append("a\n")),
            Ok(Updated::Written)
        );
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "a\n");
        assert_eq!(
            update_file(QA, &path, true, |text: Option<&str>| Ok::<_, TestError>(
                text.map(str::to_string)
            )),
            Ok(Updated::Unchanged)
        );
        assert_eq!(
            update_file(QA, &path, false, append("b\n")),
            Ok(Updated::Written)
        );
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "a\nb\n");
    }

    #[test]
    fn a_symlink_is_written_through_and_the_mode_kept() {
        use std::os::unix::fs::PermissionsExt;
        let dir = test_dir("xdg-update-link");
        let real = dir.path().join("dotfiles/list");
        std::fs::create_dir_all(real.parent().unwrap()).unwrap();
        std::fs::write(&real, "a\n").unwrap();
        std::fs::set_permissions(&real, std::fs::Permissions::from_mode(0o600)).unwrap();
        let link = dir.path().join("list");
        std::os::unix::fs::symlink(&real, &link).unwrap();
        assert_eq!(
            update_file(QA, &link, true, append("b\n")),
            Ok(Updated::Written)
        );
        assert!(std::fs::symlink_metadata(&link)
            .unwrap()
            .file_type()
            .is_symlink());
        assert_eq!(std::fs::read_to_string(&real).unwrap(), "a\nb\n");
        assert_eq!(
            std::fs::metadata(&real).unwrap().permissions().mode() & 0o777,
            0o600
        );
    }

    #[test]
    fn too_large_binary_and_non_files_are_refused() {
        let dir = test_dir("xdg-update-refusals");
        let big = dir.path().join("big");
        std::fs::write(&big, vec![b'a'; MAX_FILE_BYTES as usize + 1]).unwrap();
        assert_eq!(
            update_file(QA, &big, true, append("x")),
            Err(TestError::Update(UpdateError::TooLarge(big.clone())))
        );
        let binary = dir.path().join("binary");
        std::fs::write(&binary, [0xff, 0xfe, b'\n']).unwrap();
        assert_eq!(
            update_file(QA, &binary, true, append("x")),
            Err(TestError::Update(UpdateError::NotText(binary.clone())))
        );
        let folder = dir.path().join("folder");
        std::fs::create_dir(&folder).unwrap();
        assert_eq!(
            update_file(QA, &folder, true, append("x")),
            Err(TestError::Update(UpdateError::NotAFile(folder.clone())))
        );
        // A FIFO is refused without blocking the open.
        let fifo = dir.path().join("fifo");
        // mkfifo(1), as this crate forbids `unsafe`.
        assert!(std::process::Command::new("mkfifo")
            .arg("-m")
            .arg("600")
            .arg(&fifo)
            .status()
            .unwrap()
            .success());
        assert_eq!(
            update_file(QA, &fifo, true, append("x")),
            Err(TestError::Update(UpdateError::NotAFile(fifo.clone())))
        );
    }

    /// The edit runs while the lock is held: another `flock` on the file
    /// can't be taken from inside it.
    #[test]
    fn the_edit_runs_under_the_lock() {
        let dir = test_dir("xdg-update-lock");
        let path = dir.path().join("list");
        std::fs::write(&path, "a\n").unwrap();
        let result = update_file(QA, &path, true, |text: Option<&str>| {
            let other = File::open(&path).unwrap();
            // flock(LOCK_EX | LOCK_NB), through the standard library.
            assert!(
                matches!(other.try_lock(), Err(std::fs::TryLockError::WouldBlock)),
                "the file is locked during the edit"
            );
            Ok::<_, TestError>(Some(format!("{}b\n", text.unwrap())))
        });
        assert_eq!(result, Ok(Updated::Written));
        // Released afterwards.
        let other = File::open(&path).unwrap();
        assert!(other.try_lock().is_ok());
    }
}
