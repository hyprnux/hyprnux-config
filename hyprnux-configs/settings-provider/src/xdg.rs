//! The home and XDG folders, and the real-home guard of a debug build's
//! seams (`hyprnux-settings`' `home.rs`, `xdg` and the appearance
//! cascade's `config_home`, taken over with the keybinds engine).
//!
//! Settings' QA rule, as the release compositor seam applies it
//! (`crate::compositor::decide`): the QA conditions of Settings'
//! `qa_environment` ([`qa_environment`]) and its release rule for the
//! config folder ([`bench_config`]). TRANSITIONAL until Settings drops its copy: the bench
//! folder rule is a copy of Settings' `bench_folder`
//! (Settings' `src/launch.rs`) and `under_qa_dir`
//! (Settings' `src/users/roots.rs`), compared by their
//! text by the twins contract; both sides follow `docs/qa-vectors.json`
//! (Hyprnux Settings' own tests replay a frozen copy of it; this crate's
//! `compositor::tests::a_release_build_follows_the_shared_bench_vectors`
//! and `tests::the_qa_conditions_follow_the_shared_vectors` replay the file).

use std::path::{Component, Path, PathBuf};

/// The XDG base-directory rule: a value counts only when it is set,
/// non-empty and absolute (an empty path is never absolute).
pub fn usable(value: Option<&Path>) -> Option<&Path> {
    value.filter(|path| path.is_absolute())
}

/// `$XDG_CONFIG_HOME` as written (unset: `None`), never interpreted.
pub fn config_home_var() -> Option<PathBuf> {
    std::env::var_os("XDG_CONFIG_HOME").map(PathBuf::from)
}

/// `$XDG_STATE_HOME` as written (unset: `None`), never interpreted.
#[cfg_attr(test, allow(dead_code))]
pub fn state_home_var() -> Option<PathBuf> {
    std::env::var_os("XDG_STATE_HOME").map(PathBuf::from)
}

/// `$HOME` when it is absolute. The utility runs with the environment
/// Settings hands it (`HOME` among the few variables it passes): no
/// passwd lookup stands in for a missing one.
pub fn home_dir() -> Option<PathBuf> {
    usable(std::env::var_os("HOME").map(PathBuf::from).as_deref()).map(Path::to_path_buf)
}

/// `$XDG_CONFIG_HOME` per the XDG spec (an empty or relative value is
/// ignored, `$HOME/.config` applies); `None` with no home folder known.
pub fn config_home() -> Option<PathBuf> {
    config_home_of(config_home_var().as_deref(), home_dir().as_deref())
}

/// [`config_home`]'s rule for `XDG_CONFIG_HOME` and `HOME` as written:
/// the first when it is usable, else `<HOME>/.config` when `HOME` is.
pub fn config_home_of(xdg_config_home: Option<&Path>, home: Option<&Path>) -> Option<PathBuf> {
    usable(xdg_config_home)
        .map(Path::to_path_buf)
        .or_else(|| usable(home).map(|home| home.join(".config")))
}

/// `$XDG_STATE_HOME` per the XDG spec (an empty or relative value is
/// ignored, `$HOME/.local/state` applies); `None` with no home folder known.
/// The folder of what a Hyprnux program generates for the account and
/// nobody edits (the theme level of the window modes).
#[cfg_attr(test, allow(dead_code))]
pub fn state_home() -> Option<PathBuf> {
    state_home_of(state_home_var().as_deref(), home_dir().as_deref())
}

/// [`state_home`]'s rule for `XDG_STATE_HOME` and `HOME` as written, the
/// one of [`config_home_of`] with another default folder.
pub fn state_home_of(xdg_state_home: Option<&Path>, home: Option<&Path>) -> Option<PathBuf> {
    usable(xdg_state_home)
        .map(Path::to_path_buf)
        .or_else(|| usable(home).map(|home| home.join(".local").join("state")))
}

/// Settings' release rule for its config folder (`launch::decide` with no
/// QA signal and no strict folder, on the appearance cascade's
/// `<config home>/hyprnux`): that folder is unknown or a bench's
/// ([`bench_folder`]). `HOME` and `XDG_CONFIG_HOME` as written; Settings
/// takes the passwd home for a `HOME` that is unset or relative, the
/// utility never does, so it refuses there.
pub fn bench_config(xdg_config_home: Option<&Path>, home: Option<&Path>) -> bool {
    config_home_of(xdg_config_home, home)
        .map(|config| config.join("hyprnux"))
        .as_deref()
        .is_none_or(bench_folder)
}

/// Where every bench lives (Settings' `users::roots::QA_DIR_MARKER`,
/// a copy: see the module doc).
const QA_DIR_MARKER: &str = "/hyprnux-qa/";

/// An absolute, `..`-free path with `/hyprnux-qa/` in it (Settings'
/// `users::roots::under_qa_dir`, a copy: see the module doc).
pub fn under_qa_dir(path: &Path) -> bool {
    path.is_absolute()
        && !path.components().any(|c| c == Component::ParentDir)
        && path.to_string_lossy().contains(QA_DIR_MARKER)
}

/// A bench's config folder: relative, with a `..`, or under a
/// `hyprnux-qa` folder, as written or (when it exists) once resolved
/// (Settings' `launch::bench_folder`, a copy: see the module doc).
pub fn bench_folder(dir: &Path) -> bool {
    let plain = dir.is_absolute()
        && !dir
            .components()
            .any(|c| c == std::path::Component::ParentDir);
    !plain || under_qa_dir(dir) || std::fs::canonicalize(dir).is_ok_and(|real| under_qa_dir(&real))
}

/// `$XDG_CONFIG_HOME/hyprnux/<leaf>`; `None` with no home folder known.
pub fn user_config_dir(leaf: &str) -> Option<PathBuf> {
    Some(config_home()?.join("hyprnux").join(leaf))
}

/// The QA and fixture variables of Settings' seams, this utility's own
/// three first: any of them set means a sandboxed or QA session, where
/// the real compositor is never touched (the list of `hyprnux-settings`'
/// `home::QA_FIXTURE_ENV_VARS`, so a variable leaking from such a session
/// still stops this program).
pub const QA_FIXTURE_ENV_VARS: [&str; 32] = [
    "HYPRNUX_SETTINGS_KEYBINDS_FIXTURE",
    "HYPRNUX_SETTINGS_KEYBINDS_LOADED",
    "HYPRNUX_SETTINGS_SHORTCUTS_DIR",
    "HYPRNUX_SETTINGS_ELEVATE_CMD",
    "HYPRNUX_SETTINGS_SYSTEM_DIR",
    "HYPRNUX_SETTINGS_UDEV_DATA_DIR",
    "HYPRNUX_SETTINGS_QA_OPEN",
    "HYPRNUX_SETTINGS_HYPR_DIR",
    "HYPRNUX_SETTINGS_ACCOUNTS_ROOT",
    "HYPRNUX_SETTINGS_PASSWD_CMD",
    "HYPRNUX_SETTINGS_LOGIN_STATUS",
    "HYPRNUX_SETTINGS_OS_RELEASE",
    "HYPRNUX_SETTINGS_XKB_RULES",
    "HYPRNUX_SETTINGS_KEYBOARD_SESSION",
    "HYPRNUX_SETTINGS_CONSOLE_KEYMAPS",
    "HYPRNUX_SETTINGS_IMAGES_ROOT",
    "HYPRNUX_SETTINGS_LIBRARY_ROOT",
    "HYPRNUX_SETTINGS_MONITORS",
    "HYPRNUX_SETTINGS_LOCALECTL",
    "HYPRNUX_SETTINGS_TIMEDATECTL",
    "HYPRNUX_SETTINGS_SYSTEMD_UNITS",
    "HYPRNUX_SETTINGS_LOGIND",
    "HYPRNUX_SETTINGS_PRESENCE",
    "HYPRNUX_SETTINGS_APPS_STATE",
    "HYPRNUX_SETTINGS_REPOS_ROOT",
    "HYPRNUX_SETTINGS_FLATPAK_ROOT",
    "HYPRNUX_SETTINGS_ACTION_PROCESS",
    "HYPRNUX_SETTINGS_ACTION_COMPOSITOR",
    "HYPRNUX_SETTINGS_ACTION_SHELL_IPC",
    "HYPRNUX_SETTINGS_ACTION_STREAM",
    "HYPRNUX_SETTINGS_PROVIDER_STAND_IN",
    "HYPRNUX_SETTINGS_STORE_HEADLESS",
];

/// Whether any of [`QA_FIXTURE_ENV_VARS`] is set.
#[cfg_attr(test, allow(dead_code))]
pub fn any_qa_fixture_env_var_set() -> bool {
    QA_FIXTURE_ENV_VARS
        .iter()
        .any(|var| std::env::var_os(var).is_some())
}

/// The theme-forcing QA variables that make Settings a QA instance
/// (`hyprnux-ui`'s `theme_forced_by_qa_env`): a frozen day/night instant
/// and a palette read from a fixture. Settings counts the palette one
/// only when it names another file than the real palette; the utility
/// refuses on either one set at all.
pub const THEME_QA_ENV_VARS: [&str; 2] = ["HYPRNUX_DAYNIGHT_NOW", "HYPRNUX_PALETTE_FILE"];

/// The Wayland app id Settings' own window runs under (its `APP_ID`).
pub const SETTINGS_APP_ID: &str = "hyprnux-settings";

/// The variable that names a Wayland app id.
pub const APP_ID_ENV: &str = "WAYLAND_APP_ID";

/// Settings' `launch::qa_app_id_from`: [`APP_ID_ENV`] set to anything but
/// [`SETTINGS_APP_ID`], an empty value or one that is not UTF-8 included.
pub fn qa_app_id(var: Option<&std::ffi::OsStr>) -> bool {
    var.is_some_and(|id| id != SETTINGS_APP_ID)
}

/// The variable that names the system bus.
pub const BUS_ADDRESS_ENV: &str = "DBUS_SYSTEM_BUS_ADDRESS";

/// The addresses that name the real system bus (`/var/run` links to
/// `/run`), Settings' `system_bus::SYSTEM_BUS_ALIASES`.
const SYSTEM_BUS_ALIASES: [&str; 2] = [
    "unix:path=/run/dbus/system_bus_socket",
    "unix:path=/var/run/dbus/system_bus_socket",
];

/// Settings' `system_bus::redirected`: [`BUS_ADDRESS_ENV`] set (and read as
/// UTF-8) to anything but the real system bus.
pub fn bus_redirected(address: Option<&str>) -> bool {
    address.is_some_and(|address| !SYSTEM_BUS_ALIASES.contains(&address))
}

/// Whether this process's environment makes Settings a QA instance, as
/// Settings' `launch::qa_environment` reads it: one of
/// [`QA_FIXTURE_ENV_VARS`] or [`THEME_QA_ENV_VARS`] set, another Wayland
/// app id ([`qa_app_id`]) or a redirected system bus ([`bus_redirected`]).
/// Settings hands the utility none of these: only a run by hand or by a
/// bench carries them.
#[cfg_attr(test, allow(dead_code))]
pub fn qa_environment() -> bool {
    any_qa_fixture_env_var_set()
        || THEME_QA_ENV_VARS
            .iter()
            .any(|var| std::env::var_os(var).is_some())
        || qa_app_id(std::env::var_os(APP_ID_ENV).as_deref())
        || bus_redirected(std::env::var(BUS_ADDRESS_ENV).ok().as_deref())
}

/// The real home directory, from `/etc/passwd`'s entry for this
/// process's real uid — `None` when it can't be read: a caller refuses
/// rather than guessing. Only a debug build's guards read it: a test
/// build builds its commands' sessions by hand, and a release build never
/// compares the home with it (an sssd, LDAP or systemd-homed account has
/// no entry there; `crate::compositor`'s module doc).
#[cfg(all(not(test), debug_assertions))]
pub fn protected_home() -> Option<PathBuf> {
    let uid = real_uid()?;
    let passwd = std::fs::read_to_string("/etc/passwd").ok()?;
    for line in passwd.lines() {
        let fields: Vec<&str> = line.split(':').collect();
        // name:passwd:uid:gid:gecos:home:shell
        if fields.len() >= 6 && fields[2].parse::<u32>().ok() == Some(uid) {
            let home = fields[5];
            if !home.is_empty() {
                return Some(PathBuf::from(home));
            }
        }
    }
    None
}

/// Whether a session runs in the real home, and if not, which variable
/// moved it ([`real_home`]).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RealHome {
    /// `$HOME` is the protected home and `XDG_CONFIG_HOME` is unset (or
    /// empty or relative: ignored) or exactly `<protected home>/.config`.
    Real,
    /// The protected home can't be determined: never the real home.
    Unknown,
    /// `$HOME` isn't the protected home (unset, or redirected).
    HomeRedirected,
    /// `XDG_CONFIG_HOME` points anywhere but `<protected home>/.config`.
    XdgConfigHomeRedirected,
}

/// The real-home rule of a debug build's seams: compares `$HOME` and
/// `XDG_CONFIG_HOME` (as written) with the protected home, never with
/// `$HOME` itself, so `HOME=X XDG_CONFIG_HOME=X/.config` (both moved
/// together) is still a redirected home.
pub fn real_home(
    home: Option<&Path>,
    xdg_config_home: Option<&Path>,
    protected_home: Option<&Path>,
) -> RealHome {
    let Some(protected_home) = protected_home else {
        return RealHome::Unknown;
    };
    if home != Some(protected_home) {
        return RealHome::HomeRedirected;
    }
    match usable(xdg_config_home) {
        None => RealHome::Real,
        Some(xdg) if xdg == protected_home.join(".config") => RealHome::Real,
        Some(_) => RealHome::XdgConfigHomeRedirected,
    }
}

/// This process' own real (not effective) uid, from `/proc/self/status`'s
/// `Uid:` line (`real\teffective\tsaved\tfs`), without a `libc` dependency.
pub fn real_uid() -> Option<u32> {
    let status = std::fs::read_to_string("/proc/self/status").ok()?;
    for line in status.lines() {
        if let Some(rest) = line.strip_prefix("Uid:") {
            return rest.split_whitespace().next()?.parse().ok();
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_real_home_rule() {
        let home = Path::new("/home/someone");
        let real = |h: Option<&str>, x: Option<&str>| {
            real_home(h.map(Path::new), x.map(Path::new), Some(home))
        };
        assert_eq!(real(Some("/home/someone"), None), RealHome::Real);
        assert_eq!(real(Some("/home/someone"), Some("")), RealHome::Real);
        assert_eq!(real(Some("/home/someone"), Some("rel")), RealHome::Real);
        assert_eq!(
            real(Some("/home/someone"), Some("/home/someone/.config")),
            RealHome::Real
        );
        assert_eq!(
            real(Some("/home/someone"), Some("/elsewhere")),
            RealHome::XdgConfigHomeRedirected
        );
        assert_eq!(real(Some("/elsewhere"), None), RealHome::HomeRedirected);
        assert_eq!(real(None, None), RealHome::HomeRedirected);
        assert_eq!(real_home(Some(home), None, None), RealHome::Unknown);
    }

    /// Settings' two QA conditions that are not a variable's name, on the
    /// cases Settings' own are held to as well (`docs/qa-vectors.json`,
    /// `appId` and `systemBus`; Settings'
    /// `hyprland_input::testing::qa::settings_follows_the_shared_qa_vectors`):
    /// Settings' own app id and the real bus are not QA, anything else is.
    #[test]
    fn the_qa_conditions_follow_the_shared_vectors() {
        use std::ffi::OsStr;
        use std::os::unix::ffi::OsStrExt;
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../docs/qa-vectors.json");
        let text = std::fs::read_to_string(&path)
            .unwrap_or_else(|error| panic!("{}: {error}", path.display()));
        let vectors: serde_json::Value = serde_json::from_str(&text).expect("JSON");
        let app_ids = vectors["appId"].as_array().expect("appId");
        for case in app_ids {
            let qa = qa_app_id(case["value"].as_str().map(OsStr::new));
            assert_eq!(qa, case["qa"].as_bool().expect("qa"), "{case}");
        }
        let buses = vectors["systemBus"].as_array().expect("systemBus");
        for case in buses {
            let qa = bus_redirected(case["value"].as_str());
            assert_eq!(qa, case["qa"].as_bool().expect("qa"), "{case}");
        }
        assert!(app_ids.len() >= 4 && buses.len() >= 4);
        // Not UTF-8: no JSON case can hold it.
        assert!(qa_app_id(Some(OsStr::from_bytes(b"hyprnux-settings\xff"))));
    }

    /// Settings' release rule for its config folder follows the folder the
    /// utility itself reads and writes under (`config_home`).
    #[test]
    fn the_bench_rule_reads_the_config_home_s_hyprnux_folder() {
        let bench = Path::new("/home/someone/hyprnux-qa");
        assert!(bench_config(Some(bench), None));
        assert!(!bench_folder(bench));
        assert!(bench_folder(&bench.join("hyprnux")));
        assert_eq!(
            config_home_of(Some(Path::new("")), Some(Path::new("/home/someone"))),
            Some(PathBuf::from("/home/someone/.config"))
        );
        assert_eq!(config_home_of(Some(Path::new("rel")), None), None);
    }

    /// The state folder follows the config folder's rule: the variable when
    /// it is absolute, else `<HOME>/.local/state`.
    #[test]
    fn the_state_home_is_the_variable_when_usable_else_the_home_s_local_state() {
        let home = Some(Path::new("/users/someone"));
        let local = Some(PathBuf::from("/users/someone/.local/state"));
        assert_eq!(
            state_home_of(Some(Path::new("/var/st")), home),
            Some(PathBuf::from("/var/st"))
        );
        assert_eq!(state_home_of(None, home), local);
        assert_eq!(state_home_of(Some(Path::new("")), home), local);
        assert_eq!(state_home_of(Some(Path::new("rel/st")), home), local);
        assert_eq!(state_home_of(Some(Path::new("rel/st")), None), None);
        assert_eq!(state_home_of(None, Some(Path::new("relative"))), None);
        assert_eq!(
            state_home_of(Some(Path::new("/var/st")), None),
            Some(PathBuf::from("/var/st"))
        );
    }

    /// A `hyprnux-qa` folder is a bench; the former scratch folder of the
    /// meta repository (built here, so no file spells it) no longer is.
    #[test]
    fn the_qa_marker_is_the_hyprnux_qa_folder() {
        let bench = Path::new("/home/someone/src/repo/hyprnux-qa/bench/config");
        assert!(under_qa_dir(bench));
        assert!(bench_folder(bench));
        let former = format!(
            "/home/someone/src/repo/{}/tmp/bench/config",
            [".", "claude"].concat()
        );
        let former = Path::new(&former);
        assert!(!under_qa_dir(former));
        assert!(!bench_folder(former));
    }

    #[test]
    fn the_utility_s_own_variables_lead_the_qa_list() {
        assert_eq!(
            &QA_FIXTURE_ENV_VARS[..3],
            &[
                crate::compositor::FIXTURE_ENV,
                crate::compositor::LOADED_ENV,
                crate::roots::SHORTCUTS_DIR_ENV
            ]
        );
    }
}
