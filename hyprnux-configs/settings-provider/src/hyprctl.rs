//! The one way this utility runs `hyprctl` (`hyprnux-settings`'
//! `hyprland::run_hyprctl`, `config_provider` and
//! `presence::hyprland_running`, taken over with the keybinds engine).
//! Only [`crate::compositor::Compositor::Real`] calls it.

use std::path::{Component, Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::OnceLock;

/// `hyprctl`, by absolute path (never through `PATH`).
pub const HYPRCTL: &str = "/usr/bin/hyprctl";

/// `hyprctl workspacerules -j`'s arguments: the effective workspace rules
/// (the workspace pins). Read-only.
pub const WORKSPACE_RULES: [&str; 2] = ["workspacerules", "-j"];

/// `hyprctl monitors all -j`'s arguments: every screen, a mirror included
/// (`monitors -j` leaves it out), as Settings' `detect_monitors` reads
/// them (the workspace pins' spread). Read-only.
pub const MONITORS: [&str; 3] = ["monitors", "all", "-j"];

/// coreutils' `timeout`, which bounds each `hyprctl` call: a frozen
/// Hyprland never answers.
const TIMEOUT: &str = "/usr/bin/timeout";

/// How long one `hyprctl` call may take before it is killed, in seconds.
const HYPRCTL_TIMEOUT_SECS: &str = "3";

/// `$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket.sock`, the
/// socket `hyprctl` talks to (`/run/user/<uid>` standing for an unset
/// `XDG_RUNTIME_DIR`, as `hyprctl` itself does). `None` without a
/// signature, or with one that isn't a single plain folder name.
pub fn hyprland_socket() -> Option<PathBuf> {
    let signature = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE")?;
    let runtime = match std::env::var_os("XDG_RUNTIME_DIR") {
        Some(dir) => PathBuf::from(dir),
        None => PathBuf::from(format!("/run/user/{}", crate::xdg::real_uid()?)),
    };
    let signature = Path::new(&signature);
    let plain = matches!(
        signature.components().collect::<Vec<_>>().as_slice(),
        [Component::Normal(_)]
    );
    plain.then(|| runtime.join("hypr").join(signature).join(".socket.sock"))
}

/// Whether Hyprland runs in this session: its control socket is there.
pub fn hyprland_running() -> bool {
    hyprland_socket().is_some_and(|socket| socket.exists())
}

/// Runs `hyprctl <args>` with no shell in between, returning its stdout.
/// Outside a Hyprland session it spawns nothing and fails at once; the
/// call is killed after three seconds. `Err` means the *process* failed;
/// a rejected command Hyprland still replied to is `Ok` with the error
/// text as its stdout — check that with [`is_ok_reply`].
pub fn run_hyprctl(args: &[&str]) -> Result<String, String> {
    #[cfg(test)]
    CALLS.with(|calls| calls.set(calls.get() + 1));
    if !hyprland_running() {
        return Err("Hyprland isn't running in this session".to_string());
    }
    // A test never reaches the live compositor.
    if cfg!(test) {
        return Err("refused: no hyprctl call in a test build".to_string());
    }
    let output = Command::new(TIMEOUT)
        .args(["--kill-after=1", HYPRCTL_TIMEOUT_SECS, HYPRCTL])
        .args(args)
        .stdin(Stdio::null())
        .output()
        .map_err(|e| format!("failed to run {HYPRCTL}: {e}"))?;
    let stdout = String::from_utf8_lossy(&output.stdout).into_owned();
    match output.status.code() {
        Some(0) => Ok(stdout),
        Some(124) | Some(137) => Err(format!("{HYPRCTL} timed out; killed it")),
        _ => {
            let stderr = String::from_utf8_lossy(&output.stderr);
            Err(if stderr.trim().is_empty() {
                stdout
            } else {
                stderr.into_owned()
            })
        }
    }
}

#[cfg(test)]
thread_local! {
    /// How many times [`run_hyprctl`], the only place this utility spawns
    /// a process outside its tests, was entered on this thread (the
    /// proof that `Fixture` and `Refuse` never reach it).
    static CALLS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

/// [`run_hyprctl`]'s calls on this thread so far.
#[cfg(test)]
pub fn calls_on_this_thread() -> usize {
    CALLS.with(std::cell::Cell::get)
}

/// hyprctl's own success marker on `keyword`/`dispatch`/`eval`/`reload`
/// replies: exactly `"ok"`, whatever the process exit code.
pub fn is_ok_reply(stdout: &str) -> bool {
    stdout.trim() == "ok"
}

/// Which parser the running Hyprland uses for its config.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ConfigProvider {
    /// The classic `hyprland.conf` (hyprlang) tree.
    Legacy,
    /// `hyprland.lua`: `hyprctl eval` works.
    Lua,
}

static PROVIDER: OnceLock<ConfigProvider> = OnceLock::new();

/// The running Hyprland's [`ConfigProvider`], asked once per process:
/// `hyprctl eval "return 1"` only works under the Lua parser, and the
/// statement changes nothing. Outside a Hyprland session nothing is
/// spawned: [`ConfigProvider::Legacy`].
pub fn config_provider() -> ConfigProvider {
    *PROVIDER.get_or_init(|| match run_hyprctl(&["eval", "return 1"]) {
        Ok(stdout) if is_ok_reply(&stdout) => ConfigProvider::Lua,
        _ => ConfigProvider::Legacy,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_ok_is_an_ok_reply() {
        assert!(is_ok_reply("ok\n"));
        assert!(!is_ok_reply("invalid command"));
    }

    #[test]
    fn a_test_build_never_runs_hyprctl() {
        let before = calls_on_this_thread();
        assert!(run_hyprctl(&["binds", "-j"]).is_err());
        assert_eq!(calls_on_this_thread(), before + 1, "the counter counts");
    }
}
