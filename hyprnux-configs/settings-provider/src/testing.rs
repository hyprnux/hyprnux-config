//! Test helpers (`hyprnux-settings`' `config::testing`, the two this
//! engine's tests use).

use std::path::Path;

/// Set in the child process [`isolated`] starts, to the test it runs.
const ISOLATED_ENV: &str = "HYPRNUX_HYPRLAND_SETTINGS_ISOLATED_TEST";
/// Set in that child too, to its test folder.
const ISOLATED_DIR_ENV: &str = "HYPRNUX_HYPRLAND_SETTINGS_ISOLATED_DIR";

/// The root of the Hyprnux checkout or build tree around this crate: the
/// folder that holds `packages/hyprnux-shell`, three folders up when the
/// crate sits in `packages/hyprnux-configs/settings-provider`, four when it
/// sits in the `hyprnux-config` component of a checkout
/// (`components/hyprnux-config/hyprnux-configs/settings-provider`). `None`
/// when the component stands alone.
fn checkout_root() -> Option<std::path::PathBuf> {
    let manifest = Path::new(env!("CARGO_MANIFEST_DIR"));
    [3_usize, 4]
        .into_iter()
        .filter_map(|up| manifest.ancestors().nth(up))
        .find(|root| {
            root.join("packages/hyprnux-shell").is_dir()
                || root.join("components/hyprnux-shell/hyprnux-shell").is_dir()
        })
        .map(Path::to_path_buf)
}

/// Where the package `name` may be in the checkout, in the order of the
/// lookup: its `packages/` folder, then the repositories that hold packages
/// of their own (`components/hyprnux-toolkit`, `components/hyprnux-pets`),
/// then `components/<name>`, a package that is a project of its own. Empty
/// without a checkout.
fn package_dirs(name: &str) -> Vec<std::path::PathBuf> {
    let Some(root) = checkout_root() else {
        return Vec::new();
    };
    let components = root.join("components");
    vec![
        root.join("packages").join(name),
        components.join("hyprnux-toolkit").join(name),
        components.join("hyprnux-pets").join(name),
        components.join("hyprnux-shell").join(name),
        components.join(name),
    ]
}

/// The file or folder `relative` of the package `name`, a package that is not
/// this one: the first of its folders (`packages/` first) that has it. When
/// the package is nowhere, a line on stderr says so and `None` comes back:
/// the calling test then compares nothing and does not fail. When the package
/// is there without `relative`, the test fails: that is a missing file, not a
/// missing package.
pub fn package_path(name: &str, relative: &str) -> Option<std::path::PathBuf> {
    let dirs: Vec<std::path::PathBuf> = package_dirs(name)
        .into_iter()
        .filter(|dir| dir.is_dir())
        .collect();
    if dirs.is_empty() {
        eprintln!("skipped: packages/{name}/{relative} is not in this repository");
        return None;
    }
    let Some(found) = dirs
        .iter()
        .map(|dir| dir.join(relative))
        .find(|path| path.exists())
    else {
        panic!("packages/{name} is here but has no {relative}");
    };
    Some(found)
}

/// A published example of the standard, given by its path below the
/// standard's `docs/standard` folder. That folder is not part of this crate:
/// it is three folders up when the crate sits in `packages/` of a Hyprnux
/// checkout or build tree, and four when it sits in the `hyprnux-config`
/// component of such a checkout. When neither has the folder (the component
/// stands alone), a line on stderr says so and `None` comes back: the calling
/// test then compares nothing and does not fail. When the folder is there
/// without the example, the test fails.
pub fn standard_file(relative: &str) -> Option<std::path::PathBuf> {
    let manifest = Path::new(env!("CARGO_MANIFEST_DIR"));
    // hyprnux-inputs: docs/standard
    let standard = ["../../../docs/standard", "../../../../docs/standard"]
        .iter()
        .map(|candidate| manifest.join(candidate))
        .find(|folder| folder.is_dir());
    let Some(standard) = standard else {
        eprintln!("skipped: docs/standard/{relative} is not in this repository");
        return None;
    };
    let path = standard.join(relative);
    assert!(path.exists(), "docs/standard is here but has no {relative}");
    Some(path)
}

/// The real folders of `dir`.
fn subfolders(dir: &Path) -> Vec<std::path::PathBuf> {
    std::fs::read_dir(dir)
        .map(|entries| {
            entries
                .flatten()
                .map(|entry| entry.path())
                .filter(|path| path.is_dir())
                .collect::<Vec<_>>()
        })
        .unwrap_or_default()
}

/// The `name` folder (`shortcuts.d`, `settings.d`) of every package folder
/// around this crate, one per package, sorted by package name: this crate's own
/// package first and the folders beside it (the package folders of the same
/// `packages/` or of the same component), then the checkout's `packages/`
/// and the folders of its component repositories (`components/<repository>/`,
/// and `components/<package>` itself for a package that is a project of its own).
/// The same package name is kept once, from the first place that has it. The
/// source trees only, never the installed or the user's own folders.
pub fn dev_trees(name: &str) -> Vec<std::path::PathBuf> {
    let own = Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .expect("this crate sits in a package folder");
    let mut folders: Vec<std::path::PathBuf> = vec![own.to_path_buf()];
    if let Some(beside) = own.parent() {
        folders.extend(subfolders(beside));
    }
    // hyprnux-inputs: packages/hyprnux-shell/shortcuts.d packages/hyprnux-shell/settings.d -- the other package's catalog and pages the walk is held to
    if let Some(root) = checkout_root() {
        folders.extend(subfolders(&root.join("packages")));
        for repository in subfolders(&root.join("components")) {
            folders.extend(subfolders(&repository));
            folders.push(repository);
        }
    }
    let mut trees: Vec<(std::ffi::OsString, std::path::PathBuf)> = Vec::new();
    for folder in folders {
        let tree = folder.join(name);
        let Some(package) = folder.file_name() else {
            continue;
        };
        if tree.is_dir() && !trees.iter().any(|(kept, _)| kept == package) {
            trees.push((package.to_os_string(), tree));
        }
    }
    trees.sort();
    trees.into_iter().map(|(_, tree)| tree).collect()
}

/// A fresh folder under the temporary directory (`TMPDIR`), removed when
/// dropped.
pub fn test_dir(label: &str) -> tempfile::TempDir {
    tempfile::Builder::new()
        .prefix(&format!("hhs-{label}-"))
        .tempdir()
        .expect("a test folder")
}

/// Runs `body` in a child copy of this test binary whose
/// `XDG_CONFIG_HOME`, `XDG_STATE_HOME` and `HOME` point into a fresh test
/// folder (given to `body`): for code that reads the environment. Setting
/// those variables in this process instead would race with every other
/// test reading them, and could reach the real `~/.config`.
///
/// `test` is the calling test's full name (`roots::tests::name`), which
/// the child runs alone.
pub fn isolated(test: &str, body: impl FnOnce(&Path)) {
    isolated_with(test, &[], body);
}

/// [`isolated`], the child also getting the variables of `set`. None of
/// `crate::xdg::QA_FIXTURE_ENV_VARS` reaches the child unless `set` names
/// it: a developer's own shell never changes what a test sees.
pub fn isolated_with(test: &str, set: &[(&str, &str)], body: impl FnOnce(&Path)) {
    if std::env::var(ISOLATED_ENV).as_deref() == Ok(test) {
        let dir = std::env::var_os(ISOLATED_DIR_ENV).expect("set by the parent");
        return body(Path::new(&dir));
    }
    let dir = test_dir("isolated");
    let mut command = std::process::Command::new(std::env::current_exe().unwrap());
    for var in crate::xdg::QA_FIXTURE_ENV_VARS {
        command.env_remove(var);
    }
    let output = command
        .envs(set.iter().copied())
        .args([test, "--exact", "--nocapture", "--test-threads=1"])
        .env(ISOLATED_ENV, test)
        .env(ISOLATED_DIR_ENV, dir.path())
        .env("XDG_CONFIG_HOME", dir.path().join("config"))
        .env("XDG_STATE_HOME", dir.path().join("state"))
        .env("HOME", dir.path().join("home"))
        .output()
        .expect("the test binary runs");
    let stdout = String::from_utf8_lossy(&output.stdout);
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(
        output.status.success() && stdout.contains("1 passed"),
        "isolated test {test} failed:\n{stdout}\n{stderr}"
    );
}
