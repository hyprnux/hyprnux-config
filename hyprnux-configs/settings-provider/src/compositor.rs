//! The one seam between this crate and the real Hyprland compositor:
//! every `hyprctl binds`/`reload`/`repl` call this feature
//! ever makes goes through [`Compositor`], and [`Compositor::Real`] is the
//! only variant that can actually run one.
//!
//! # Safety seam
//!
//! [`Compositor::from_env`] is the only constructor a running binary ever
//! calls, and it is deliberately paranoid: a `cfg(test)` build **always**
//! gets [`Compositor::Refuse`] — a test that wants live-looking data builds
//! a [`Compositor::Fixture`] by hand instead — and a *release* build
//! refuses outright (rather than silently falling back to [`Compositor::
//! Real`]) whenever a fixture/override env var is set that it has no way
//! to honor, including — night-review follow-up — another seam's own
//! (`crate::xdg::QA_FIXTURE_ENV_VARS`, the same list `shell_ipc` checks:
//! this seam has no fixture of its own for any of those either). A debug
//! build additionally refuses ([`decide_real`]) when the fixture path it
//! was given isn't absolute, or when neither fixture env var is set but
//! `$HOME` itself isn't the real, passwd-derived home
//! ([`crate::xdg::protected_home`], never the spoofable `$HOME` env var
//! itself — night-review follow-up: the old rule only ever compared
//! `XDG_CONFIG_HOME` against it, so `HOME` alone redirected with
//! `XDG_CONFIG_HOME` left unset — which falls back to `$HOME/.config`,
//! never compared against anything — read as "nothing redirected" and
//! passed, the exact gap `shell_ipc::decide` already closed for its own
//! seam) or `XDG_CONFIG_HOME` has been redirected away from the real
//! `$HOME/.config` (the generated files wouldn't be read by the real
//! compositor's config in that case anyway, so a real `hyprctl reload`
//! there could only do harm). This is the exact shape `config::write::
//! Elevation` already uses for `pkexec` — a fixture override that can't be
//! honoured must never fall back to touching the real thing.
//!
//! A release build applies Settings' own release rule ([`decide`] with
//! [`Build::Release`]), never the passwd home: the passwd home knows
//! neither an sssd, LDAP or systemd-homed account, and a custom
//! `XDG_CONFIG_HOME` is a real desktop's choice, so refusing there would
//! leave the Shortcuts page unavailable and Hyprland never reloaded.
//! It refuses when the environment makes Settings a
//! QA instance (`crate::xdg::qa_environment`: a QA or fixture variable, a
//! theme-forcing one, another Wayland app id, a redirected system bus) or
//! when the config folder is a bench's (`crate::xdg::bench_config`: the
//! folder `XDG_CONFIG_HOME`, else `$HOME/.config`, gives is unknown,
//! relative, has a `..`, or lies under a `hyprnux-qa/` folder, as written
//! or once resolved), Settings' `launch.rs` rule: a bench run on
//! its own config folder, with no fixture variable, never reaches the
//! person's session (an `input measure start` would slow their touchpad).
//! It reads `HOME` and `XDG_CONFIG_HOME` for that, nothing else of the
//! home.
//!
//! Between two commands (`state`, then `sync`, then `state` again), a
//! fixture keeps what it simulated in a session file next to the
//! redirected `keybinds.json` ([`Compositor::attach_session`]).

use std::path::{Path, PathBuf};
#[cfg(any(test, debug_assertions))]
use std::sync::Mutex;

use crate::catalog::Catalogs;
use crate::hyprctl::{is_ok_reply, run_hyprctl};
use crate::live_binds::{self, LiveBind};
use crate::model::KeybindsFile;
use crate::xdg::{bench_config, real_home, RealHome};

/// `HYPRNUX_SETTINGS_KEYBINDS_FIXTURE=<abs path to a hyprctl-binds.json>`
/// (debug builds only): selects [`Compositor::Fixture`].
pub const FIXTURE_ENV: &str = "HYPRNUX_SETTINGS_KEYBINDS_FIXTURE";
/// `HYPRNUX_SETTINGS_KEYBINDS_LOADED=yes|no` (default `yes`, debug builds
/// only, requires [`FIXTURE_ENV`]): the fixture's [`Compositor::probe`]
/// answer before any simulated reload has happened.
pub const LOADED_ENV: &str = "HYPRNUX_SETTINGS_KEYBINDS_LOADED";

/// What a non-test `from_env` needs of the process environment once
/// neither [`FIXTURE_ENV`] nor [`LOADED_ENV`] is set — captured once so
/// [`decide`] and [`decide_real`] never read `std::env` (same shape as
/// `shell_ipc::EnvSnapshot`, and for the same reason: a pure decision is
/// unit-tested directly with hand-built snapshots, no child process
/// needed).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub(crate) struct RealEnvSnapshot {
    /// `$HOME` as written.
    pub home: Option<PathBuf>,
    /// As written: [`decide`] and [`decide_real`] ignore an empty or
    /// relative value, as `crate::model::Paths` does (`crate::xdg::usable`).
    pub xdg_config_home: Option<PathBuf>,
    /// The environment makes Settings a QA instance
    /// (`crate::xdg::qa_environment`: one of `crate::xdg::QA_FIXTURE_ENV_VARS`
    /// or `THEME_QA_ENV_VARS` set, another Wayland app id, a redirected
    /// system bus).
    pub other_seam_env_var_set: bool,
}

/// Exactly which guard refused (mirrors `shell_ipc::Refusal`'s shape) —
/// not surfaced anywhere but a run's stderr line, but naming the
/// reason is what makes [`decide_real`] worth unit-testing on its own
/// terms rather than only as a single pass/fail bit.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum RealRefusal {
    OtherSeamEnvVarSet,
    NoProtectedHome,
    HomeNotProtected,
    XdgConfigHomeRedirected,
    BenchConfigFolder,
}

impl RealRefusal {
    #[cfg_attr(test, allow(dead_code))]
    fn message(self) -> &'static str {
        match self {
            Self::OtherSeamEnvVarSet => {
                "a QA/fixture env var for another seam is set; refusing to reload the real \
                 compositor in what looks like an otherwise-sandboxed session"
            }
            Self::NoProtectedHome => {
                "the real home directory can't be determined; refusing to reload the real \
                 compositor"
            }
            Self::HomeNotProtected => {
                "$HOME doesn't match the real home directory in this debug build; refusing to \
                 reload the real compositor (the generated files wouldn't be read by it anyway)"
            }
            Self::XdgConfigHomeRedirected => {
                "XDG_CONFIG_HOME is redirected away from $HOME/.config in this debug build; \
                 refusing to reload the real compositor (the generated files wouldn't be read \
                 by it anyway)"
            }
            Self::BenchConfigFolder => {
                "the config folder is unknown or a bench's (under a hyprnux-qa folder, relative \
                 or with a ..); refusing to touch the real compositor from what looks like a bench"
            }
        }
    }
}

/// Which rule [`decide`] applies: the profile the binary was built with
/// (`from_env` passes `cfg!(debug_assertions)`'s answer), a parameter so a
/// test build checks both.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Build {
    Debug,
    Release,
}

/// The pure decision `from_env` makes once neither [`FIXTURE_ENV`] nor
/// [`LOADED_ENV`] is set. Release: Settings' release rule (`launch.rs`),
/// a refusal while the environment makes Settings a QA instance, then
/// while the config folder `env.xdg_config_home` (else `env.home`'s
/// `.config`) gives is unknown or a bench's (`crate::xdg::bench_config`,
/// which resolves an existing folder on disk); `protected_home` is never
/// looked at (see the module doc). Debug: [`decide_real`].
pub(crate) fn decide(
    build: Build,
    env: &RealEnvSnapshot,
    protected_home: Option<&Path>,
) -> Result<(), RealRefusal> {
    match build {
        Build::Release if env.other_seam_env_var_set => Err(RealRefusal::OtherSeamEnvVarSet),
        Build::Release if bench_config(env.xdg_config_home.as_deref(), env.home.as_deref()) => {
            Err(RealRefusal::BenchConfigFolder)
        }
        Build::Release => Ok(()),
        Build::Debug => decide_real(env, protected_home),
    }
}

/// The debug rule of [`decide`]: `Ok(())` only while every guard holds.
/// `protected_home`: [`crate::xdg::protected_home`]'s
/// result, passed in rather than read here, for the same testability
/// reason `shell_ipc::decide`/`keybinds::roots::decide` take it as a
/// parameter.
///
/// Night-review follow-up: `$HOME` itself must be the real, passwd-derived
/// home, not only `XDG_CONFIG_HOME` — see the module doc for the gap this
/// closes (`HOME` alone redirected, `XDG_CONFIG_HOME` left unset). The
/// home rule is `shell_ipc::decide`'s, the one shared
/// [`crate::xdg::real_home`], since it closes the same shape of gap for
/// the same reason.
pub(crate) fn decide_real(
    env: &RealEnvSnapshot,
    protected_home: Option<&Path>,
) -> Result<(), RealRefusal> {
    if env.other_seam_env_var_set {
        return Err(RealRefusal::OtherSeamEnvVarSet);
    }
    let home = env.home.as_deref();
    match real_home(home, env.xdg_config_home.as_deref(), protected_home) {
        RealHome::Real => Ok(()),
        RealHome::Unknown => Err(RealRefusal::NoProtectedHome),
        RealHome::HomeRedirected => Err(RealRefusal::HomeNotProtected),
        RealHome::XdgConfigHomeRedirected => Err(RealRefusal::XdgConfigHomeRedirected),
    }
}

/// Debug, non-test: what [`decide_real`] reads, the passwd home included.
#[cfg(all(not(test), debug_assertions))]
fn real_env() -> (RealEnvSnapshot, Option<PathBuf>) {
    let env = RealEnvSnapshot {
        home: std::env::var_os("HOME").map(PathBuf::from),
        xdg_config_home: crate::xdg::config_home_var(),
        other_seam_env_var_set: crate::xdg::qa_environment(),
    };
    (env, crate::xdg::protected_home())
}

/// Release: the QA conditions, `HOME` and `XDG_CONFIG_HOME` as written;
/// passwd is never read (see the module doc).
#[cfg(all(not(test), not(debug_assertions)))]
fn real_env() -> (RealEnvSnapshot, Option<PathBuf>) {
    let env = RealEnvSnapshot {
        home: std::env::var_os("HOME").map(PathBuf::from),
        xdg_config_home: crate::xdg::config_home_var(),
        other_seam_env_var_set: crate::xdg::qa_environment(),
    };
    (env, None)
}

/// The one seam between this crate and the real compositor.
///
/// `Send + Sync` (the [`Self::Fixture`] variant's simulated state is a
/// [`Mutex`], not a `RefCell`) so the keybinds live-source state can share
/// one `Arc<Compositor>` with the background thread each call runs on
/// (each hyprctl call runs on its own thread) without the
/// call's *result* ever needing to carry the `Compositor` itself back
/// through an `iced::Task`/`Message` — which must stay plain `Clone` data.
pub enum Compositor {
    /// The live session: the only variant that actually runs `hyprctl`.
    Real,
    /// A debug/test stand-in, from a captured `hyprctl binds -j` file —
    /// never spawns anything; its `reload` applies [`crate::simulate::simulate`]
    /// in memory instead.
    #[cfg(any(test, debug_assertions))]
    Fixture {
        /// The [`crate::rows`]/probe answer before any reload: whether
        /// Hyprland's config `require`s `hyprnux.keybinds` at all.
        loaded: bool,
        sim: Mutex<Vec<LiveBind>>,
        /// The generation `reload` last computed — `None` until the first
        /// simulated reload, so [`Self::probe`] can answer `Missing` (the
        /// "generation of the file on disk", read back
        /// without needing a real `Paths` in this seam).
        last_generation: Mutex<Option<String>>,
        /// How many reloads were asked, of either kind (tests and QA read
        /// it to check a write reloaded exactly once).
        reloads: std::sync::atomic::AtomicUsize,
        /// Where [`Self::reload`] and the input engine's calls keep `sim`,
        /// `last_generation`, `reloads`, `commands` and `machine` for the
        /// next command ([`Self::attach_session`]); `None`: this process
        /// only.
        session: Mutex<Option<PathBuf>>,
        /// The input engine's `hyprctl` calls: what they were
        /// answered and what was asked ([`FixtureCommands`]). Boxed: the
        /// variant stays small beside `Real` (`clippy::large_enum_variant`).
        commands: Box<Mutex<FixtureCommands>>,
        /// The fake computer the `input` commands read the devices and the
        /// packages' Hyprland files from ([`Self::fixture_machine`]);
        /// `None`: none (no device known, no package file).
        machine: Mutex<Option<PathBuf>>,
    },
    /// Every call fails; nothing is ever spawned. The default in
    /// `cfg(test)`, and what a fixture/override env var that can't be
    /// honoured falls back to everywhere else (see the module doc).
    Refuse,
}

/// Whether Hyprland is reachable at all, and which config format it runs
/// (`Lua`, `Legacy` or none) — distinct from [`crate::hyprctl::ConfigProvider`] (`Lua`/
/// `Legacy` only, cached process-wide), which has no way to say "not
/// running/unreachable" and is never itself probed by anything but
/// [`Compositor::Real`] (so a test's [`Compositor::Fixture`]/[`Compositor::
/// Refuse`] never spawns a real `hyprctl` process just to answer this).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Provider {
    Lua,
    Legacy,
    /// `hyprctl` itself couldn't be reached — Hyprland isn't running (or
    /// this build refuses to touch it at all, [`Compositor::Refuse`]).
    None,
}

/// A read of `hyprnux_keybinds`'s state — kept local to this
/// module rather than depending on the `KeybindsState`/`Snapshot` types,
/// since [`Compositor::probe`] doesn't need them.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Probe {
    /// The probe couldn't be run at all (a legacy `.conf` setup, or the
    /// `hyprctl repl` call itself failed).
    Unknown,
    /// Hyprland hasn't loaded `keybinds.lua` (no `hyprnux_keybinds` global).
    Missing,
    Loaded {
        generation: String,
        failed: Vec<String>,
    },
}

/// `hyprctl repl`'s argument: reads one global, never a
/// reload or a dispatch.
const PROBE_LUA: &str = "return hyprnux_keybinds and (hyprnux_keybinds.generation .. \"\\n\" .. table.concat(hyprnux_keybinds.failed, \"\\n\")) or \"\"";

impl Compositor {
    /// Always [`Self::Refuse`] in a test build — see the module doc.
    #[cfg(test)]
    pub fn from_env() -> Self {
        Self::Refuse
    }

    /// Honors [`FIXTURE_ENV`]/[`LOADED_ENV`] in a debug build (a release
    /// build refuses when either is set), and otherwise [`decide`] for
    /// this build's profile: a release build refuses in a QA environment
    /// or on a bench's config folder, a debug build applies
    /// [`decide_real`] (see the module doc).
    #[cfg(not(test))]
    pub fn from_env() -> Self {
        if std::env::var_os(FIXTURE_ENV).is_some() || std::env::var_os(LOADED_ENV).is_some() {
            return Self::fixture_from_env();
        }
        let build = if cfg!(debug_assertions) {
            Build::Debug
        } else {
            Build::Release
        };
        let (env, protected_home) = real_env();
        match decide(build, &env, protected_home.as_deref()) {
            Ok(()) => Self::Real,
            Err(refusal) => {
                eprintln!("hyprnux-hyprland-settings: {}", refusal.message());
                Self::Refuse
            }
        }
    }

    /// Debug, non-test: the fixture [`FIXTURE_ENV`] names, refusing rather
    /// than falling back to [`Self::Real`] whenever it can't be honoured.
    #[cfg(all(not(test), debug_assertions))]
    fn fixture_from_env() -> Self {
        match std::env::var_os(FIXTURE_ENV) {
            Some(value) => {
                let path = PathBuf::from(&value);
                if path.is_absolute() {
                    let loaded = std::env::var(LOADED_ENV).map(|v| v != "no").unwrap_or(true);
                    Self::fixture(path, loaded)
                } else {
                    eprintln!(
                        "hyprnux-hyprland-settings: {FIXTURE_ENV} must be an absolute path; \
                         the compositor won't be touched by this run: {}",
                        path.display()
                    );
                    Self::Refuse
                }
            }
            None => {
                eprintln!(
                    "hyprnux-hyprland-settings: {LOADED_ENV} is set without {FIXTURE_ENV}; \
                     the compositor won't be touched by this run"
                );
                Self::Refuse
            }
        }
    }

    /// Release: no fixture exists in this build (the variant itself is
    /// compiled out), so either of this seam's variables refuses rather
    /// than silently running for real (same rule as
    /// `config::write::Elevation::from_env`'s own release variant).
    #[cfg(all(not(test), not(debug_assertions)))]
    fn fixture_from_env() -> Self {
        eprintln!(
            "hyprnux-hyprland-settings: keybinds fixture overrides only work in a debug build; \
             the compositor won't be touched by this run"
        );
        Self::Refuse
    }

    /// Builds a [`Self::Fixture`] directly, reading `binds` once (`binds()`
    /// reads the file once, then `sim`). A missing or
    /// unparseable file starts from an empty list rather than failing —
    /// this is a QA/test convenience, not a user-facing path.
    #[cfg(any(test, debug_assertions))]
    pub fn fixture(binds: PathBuf, loaded: bool) -> Self {
        let initial = std::fs::read_to_string(&binds)
            .ok()
            .and_then(|text| live_binds::parse(&text).ok())
            .unwrap_or_default();
        Self::Fixture {
            loaded,
            sim: Mutex::new(initial),
            last_generation: Mutex::new(None),
            reloads: std::sync::atomic::AtomicUsize::new(0),
            session: Mutex::new(None),
            commands: Box::new(Mutex::new(FixtureCommands::default())),
            machine: Mutex::new(None),
        }
    }

    /// A [`Self::Fixture`] keeps its simulated state in `path` from now
    /// on, and starts from what an earlier command left there, when it
    /// left anything readable (a session file without `binds`, as a test
    /// seeds one, keeps the fixture's own). Nothing for the other variants.
    #[cfg(any(test, debug_assertions))]
    pub fn attach_session(&self, path: PathBuf) {
        let Self::Fixture {
            sim,
            last_generation,
            reloads,
            session,
            commands,
            machine,
            ..
        } = self
        else {
            return;
        };
        let saved = std::fs::read_to_string(&path)
            .ok()
            .and_then(|text| serde_json::from_str::<FixtureSession>(&text).ok());
        if let Some(saved) = saved {
            if let Some(binds) = saved.binds {
                *sim.lock().unwrap() = binds;
            }
            *last_generation.lock().unwrap() = saved.generation;
            reloads.store(saved.reloads, std::sync::atomic::Ordering::SeqCst);
            *commands.lock().unwrap() = saved.commands;
            *machine.lock().unwrap() = saved.machine.filter(|dir| dir.is_absolute());
        }
        *session.lock().unwrap() = Some(path);
    }

    /// The fake computer a [`Self::Fixture`] stands for: the folder its
    /// session file names (`machine`, absolute), whose `devices/` holds
    /// the input devices ([`crate::pointing::devices::Roots::under`]) and
    /// whose `usr/share/hyprnux/hyprland.d` and `etc/hyprnux/hyprland.d`
    /// the packages' Hyprland files. `None` for the other variants.
    #[cfg(any(test, debug_assertions))]
    pub fn fixture_machine(&self) -> Option<PathBuf> {
        match self {
            Self::Fixture { machine, .. } => machine.lock().unwrap().clone(),
            _ => None,
        }
    }

    /// The fixture with `commands` as its canned replies, simulated
    /// failure and session (a test's).
    #[cfg(test)]
    pub fn with_commands(self, canned: FixtureCommands) -> Self {
        if let Self::Fixture { commands, .. } = &self {
            *commands.lock().unwrap() = canned;
        }
        self
    }

    /// The fixture standing for the fake computer `dir` (a test's).
    #[cfg(test)]
    pub fn with_machine(self, dir: PathBuf) -> Self {
        if let Self::Fixture { machine, .. } = &self {
            *machine.lock().unwrap() = Some(dir);
        }
        self
    }

    /// What a [`Self::Fixture`] was asked and holds now (the default for
    /// the other variants, which keep nothing).
    #[cfg(test)]
    pub fn fixture_commands(&self) -> FixtureCommands {
        match self {
            Self::Fixture { commands, .. } => commands.lock().unwrap().clone(),
            _ => FixtureCommands::default(),
        }
    }

    /// Every `argv` a [`Self::Fixture`] was asked, in order.
    #[cfg(test)]
    pub fn command_log(&self) -> Vec<Vec<String>> {
        self.fixture_commands().log
    }

    /// Writes a [`Self::Fixture`]'s state to its session file, when it has
    /// one ([`Self::attach_session`]).
    #[cfg(any(test, debug_assertions))]
    fn save_session(&self) -> Result<(), String> {
        let Self::Fixture {
            sim,
            last_generation,
            reloads,
            session,
            commands,
            machine,
            ..
        } = self
        else {
            return Ok(());
        };
        let Some(path) = session.lock().unwrap().clone() else {
            return Ok(());
        };
        let saved = FixtureSession {
            binds: Some(sim.lock().unwrap().clone()),
            generation: last_generation.lock().unwrap().clone(),
            reloads: reloads.load(std::sync::atomic::Ordering::SeqCst),
            commands: commands.lock().unwrap().clone(),
            machine: machine.lock().unwrap().clone(),
        };
        let text = serde_json::to_vec_pretty(&saved).map_err(|e| e.to_string())?;
        crate::files::write_atomic(&path, &text).map_err(|e| e.to_string())
    }

    /// One input-engine call answered by a [`Self::Fixture`]
    /// ([`FixtureCommands`]): never a process. `output`: the caller reads
    /// the reply, which needs a Hyprland session, as the real one does.
    #[cfg(any(test, debug_assertions))]
    fn fixture_call(&self, argv: &[String], output: bool) -> Result<String, String> {
        let Self::Fixture {
            commands, reloads, ..
        } = self
        else {
            return Err(refused());
        };
        let answer = {
            let mut commands = commands.lock().unwrap();
            if output && commands.no_hyprland {
                return Err("no Hyprland session".to_string());
            }
            commands.answer(argv, reloads)
        };
        self.save_session()?;
        answer
    }

    /// How many reloads a [`Self::Fixture`] was asked for (always 0 for
    /// the other variants, which keep no count).
    #[cfg(test)]
    pub fn reload_count(&self) -> usize {
        match self {
            Self::Fixture { reloads, .. } => reloads.load(std::sync::atomic::Ordering::SeqCst),
            _ => 0,
        }
    }

    /// Which config format Hyprland runs, or [`Provider::None`] when it
    /// can't be reached — see [`Provider`]'s own doc for why this never
    /// spawns anything for [`Self::Fixture`]/[`Self::Refuse`].
    pub fn provider(&self) -> Provider {
        match self {
            // Not a Hyprland session (no signature, or its socket is gone):
            // "Hyprland isn't running", never "the older format".
            Self::Real if !crate::hyprctl::hyprland_running() => Provider::None,
            Self::Real => match crate::hyprctl::config_provider() {
                crate::hyprctl::ConfigProvider::Lua => Provider::Lua,
                crate::hyprctl::ConfigProvider::Legacy => Provider::Legacy,
            },
            #[cfg(any(test, debug_assertions))]
            Self::Fixture { .. } => Provider::Lua,
            Self::Refuse => Provider::None,
        }
    }

    /// `hyprctl binds -j`, parsed, then the plain `hyprctl
    /// binds`, read-only too, to name the key of each Lua `code:` bind the
    /// JSON leaves empty ([`live_binds::enrich`]). When the plain call
    /// fails or its text doesn't parse, the JSON binds are kept as they
    /// are (those keys stay unknown). [`Self::Fixture`] never runs it: its
    /// JSON carries `keycode` instead.
    pub fn binds(&self) -> Result<Vec<LiveBind>, String> {
        match self {
            Self::Real => {
                let stdout = run_hyprctl(&["binds", "-j"])?;
                let mut binds = live_binds::parse(&stdout).map_err(|e| e.to_string())?;
                if binds.iter().any(|bind| bind.key.is_empty()) {
                    if let Some(text) = run_hyprctl(&["binds"])
                        .ok()
                        .and_then(|text| live_binds::parse_text(&text))
                    {
                        live_binds::enrich(&mut binds, &text);
                    }
                }
                Ok(binds)
            }
            #[cfg(any(test, debug_assertions))]
            Self::Fixture { sim, .. } => Ok(sim.lock().unwrap().clone()),
            Self::Refuse => Err(refused()),
        }
    }

    /// `hyprctl workspacerules -j`'s answer: through
    /// [`crate::hypr_session::SessionCommands::output`], so [`Self::Real`]
    /// only once `decide` allowed it and in a Hyprland session,
    /// [`Self::Fixture`] from its canned replies, [`Self::Refuse`] never.
    pub fn workspace_rules(&self) -> Result<String, String> {
        self.hyprctl_output(&crate::hyprctl::WORKSPACE_RULES)
    }

    /// `hyprctl monitors all -j`'s answer, as
    /// [`Self::workspace_rules`].
    pub fn monitors(&self) -> Result<String, String> {
        self.hyprctl_output(&crate::hyprctl::MONITORS)
    }

    /// The base's state of the default apps: `hyprctl repl` with
    /// [`crate::apps::probe::STATE_LUA`], read-only, as
    /// [`Self::workspace_rules`]. A legacy `.conf` session has no Lua to
    /// ask: [`Self::Real`] answers nothing there, as Settings' probe did.
    pub fn apps_state(&self) -> Result<String, String> {
        if matches!(self, Self::Real)
            && crate::hyprctl::config_provider() == crate::hyprctl::ConfigProvider::Legacy
        {
            return Err("a legacy .conf session has no Lua to ask".to_string());
        }
        self.hyprctl_output(&["repl", crate::apps::probe::STATE_LUA])
    }

    /// `hyprctl <args>`'s answer through the input engine's seam.
    fn hyprctl_output(&self, args: &[&str]) -> Result<String, String> {
        let argv: Vec<String> = std::iter::once(crate::hyprctl::HYPRCTL)
            .chain(args.iter().copied())
            .map(str::to_string)
            .collect();
        crate::hypr_session::SessionCommands::output(self, &argv)
    }

    /// Reloads the compositor so it picks up freshly generated Lua files —
    /// the **only** place in this crate that runs a real `hyprctl reload`.
    /// `binds` is the `keybinds.json` model and catalogs a keybinds write
    /// just generated `keybinds.lua` from, `None` when the binds didn't
    /// change (another data file did: the default apps' `settings.lua`).
    /// Only the [`Self::Fixture`] seam's simulated reload reads them
    /// (`crate::simulate::simulate`; with `None` its binds stay as they
    /// are); [`Self::Real`] ignores them (Hyprland reads the files itself
    /// from disk).
    pub fn reload(&self, binds: Option<(&KeybindsFile, &Catalogs)>) -> Result<(), String> {
        // Only the fixture seam (debug/test builds) reads them.
        #[cfg(not(any(test, debug_assertions)))]
        let _ = binds;
        match self {
            Self::Real => {
                let stdout = run_hyprctl(&["reload"])?;
                if is_ok_reply(&stdout) {
                    Ok(())
                } else {
                    Err(stdout.trim().to_string())
                }
            }
            #[cfg(any(test, debug_assertions))]
            Self::Fixture {
                sim,
                last_generation,
                reloads,
                ..
            } => {
                reloads.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                if let Some((file, catalogs)) = binds {
                    let simulated = crate::simulate::simulate(&sim.lock().unwrap(), file, catalogs);
                    *sim.lock().unwrap() = simulated;
                    let (_, generation) = crate::generate::keybinds_lua(file, catalogs);
                    *last_generation.lock().unwrap() = Some(generation);
                }
                self.save_session()
            }
            Self::Refuse => Err(refused()),
        }
    }

    /// Reads `hyprnux_keybinds` — a read-only `hyprctl repl`
    /// statement, never a reload or a dispatch.
    pub fn probe(&self) -> Probe {
        match self {
            Self::Real => {
                if crate::hyprctl::config_provider() == crate::hyprctl::ConfigProvider::Legacy {
                    return Probe::Unknown;
                }
                match run_hyprctl(&["repl", PROBE_LUA]) {
                    Ok(reply) => parse_probe_reply(&reply),
                    Err(_) => Probe::Unknown,
                }
            }
            #[cfg(any(test, debug_assertions))]
            Self::Fixture {
                loaded,
                last_generation,
                ..
            } => {
                if !*loaded {
                    return Probe::Missing;
                }
                match last_generation.lock().unwrap().clone() {
                    Some(generation) => Probe::Loaded {
                        generation,
                        failed: Vec::new(),
                    },
                    None => Probe::Missing,
                }
            }
            Self::Refuse => Probe::Unknown,
        }
    }
}

fn refused() -> String {
    "refused: no compositor call is allowed in this build/session".to_string()
}

/// What a [`Compositor::Fixture`] keeps between two commands
/// ([`Compositor::attach_session`]): its simulated live binds (absent in a
/// file a test seeds: the fixture's own stay), the generation its last
/// reload loaded, how many reloads it was asked (`hyprctl reload` from the
/// input engine included), the input engine's canned replies and log, and
/// the fake computer it stands for.
#[cfg(any(test, debug_assertions))]
#[derive(serde::Serialize, serde::Deserialize)]
struct FixtureSession {
    #[serde(default)]
    binds: Option<Vec<LiveBind>>,
    #[serde(default)]
    generation: Option<String>,
    #[serde(default)]
    reloads: usize,
    #[serde(default)]
    commands: FixtureCommands,
    #[serde(default)]
    machine: Option<PathBuf>,
}

/// What a [`Compositor::Fixture`] answers the input engine's `hyprctl`
/// calls with ([`crate::hypr_session::SessionCommands`]), and what
/// it was asked: Settings' `locale::apply::Recorder`, kept in the session
/// file between two commands. Nothing here ever spawns a process.
#[cfg(any(test, debug_assertions))]
#[derive(Debug, Clone, Default, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct FixtureCommands {
    /// Every `argv` asked, in order, `hyprctl`'s absolute path first.
    pub log: Vec<Vec<String>>,
    /// Canned replies, `(needle, reply)`: the first whose needle the
    /// `argv` (its words joined by spaces) holds answers, so a needle
    /// `repl return hyprnux` answers that prefix of a `repl` chunk and
    /// `eval hl.device` every `eval` of a device; none: an empty reply.
    pub replies: Vec<(String, String)>,
    /// A simulated failure: an `argv` holding this text is logged, then
    /// fails (Settings' `Recorder::fail` named `argv[0]`: the text
    /// `/usr/bin/hyprctl` still fails every call).
    pub fail: Option<String>,
    /// The session without Hyprland: `reaches_hyprland` is false and a
    /// call whose reply is read fails, unlogged, as the real one does.
    pub no_hyprland: bool,
    /// The cursor's zoom (`cursor:zoom_factor`) the fake compositor holds:
    /// `hyprctl getoption cursor:zoom_factor -j` reads it (unless a canned
    /// reply answers first), `hyprctl reload` puts it back to the
    /// configuration's 1, and a `repl` setting `zoom_factor = Z` sets it.
    /// `None`: no zoom to read (an empty reply).
    pub zoom: Option<f64>,
}

#[cfg(any(test, debug_assertions))]
impl FixtureCommands {
    /// Logs `argv`, counts a `reload` into `reloads`, then fails it
    /// ([`Self::fail`]) or answers it.
    fn answer(
        &mut self,
        argv: &[String],
        reloads: &std::sync::atomic::AtomicUsize,
    ) -> Result<String, String> {
        self.log.push(argv.to_vec());
        let words = argv.join(" ");
        let verb = argv.get(1).map(String::as_str);
        if verb == Some("reload") {
            reloads.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        }
        if self
            .fail
            .as_deref()
            .is_some_and(|fail| words.contains(fail))
        {
            return Err(format!("simulated failure: {words}"));
        }
        if let Some((_, reply)) = self
            .replies
            .iter()
            .find(|(needle, _)| words.contains(needle.as_str()))
        {
            return Ok(reply.clone());
        }
        Ok(match verb {
            Some("reload") => {
                self.zoom = self.zoom.map(|_| 1.0);
                "ok".to_string()
            }
            Some("getoption") if words.contains("cursor:zoom_factor") => self
                .zoom
                .map(|zoom| {
                    serde_json::json!({ "option": "cursor:zoom_factor", "float": zoom, "set": true })
                        .to_string()
                })
                .unwrap_or_default(),
            Some("repl") => {
                if let Some(zoom) = zoom_set_by(&words) {
                    self.zoom = Some(zoom);
                }
                String::new()
            }
            _ => String::new(),
        })
    }
}

/// The zoom a `repl` chunk sets (`zoom_factor = Z`), as
/// [`crate::hypr_session::reload_hyprland_keeping_zoom`] writes it.
#[cfg(any(test, debug_assertions))]
fn zoom_set_by(words: &str) -> Option<f64> {
    let (_, after) = words.split_once("zoom_factor = ")?;
    let number: String = after
        .chars()
        .take_while(|c| c.is_ascii_digit() || *c == '.')
        .collect();
    number.parse().ok()
}

/// The input engine's seam: [`Compositor::Real`] runs `hyprctl`
/// through [`run_hyprctl`] (nothing outside a Hyprland session, nothing in
/// a test build), [`Compositor::Fixture`] answers from its
/// [`FixtureCommands`], [`Compositor::Refuse`] refuses every call.
impl crate::hypr_session::SessionCommands for Compositor {
    fn run(&self, argv: &[String]) -> Result<(), String> {
        match self {
            Self::Real => real_call(argv).map(|_| ()),
            #[cfg(any(test, debug_assertions))]
            Self::Fixture { .. } => self.fixture_call(argv, false).map(|_| ()),
            Self::Refuse => Err(refused()),
        }
    }

    fn output(&self, argv: &[String]) -> Result<String, String> {
        match self {
            Self::Real => real_call(argv),
            #[cfg(any(test, debug_assertions))]
            Self::Fixture { .. } => self.fixture_call(argv, true),
            Self::Refuse => Err(refused()),
        }
    }

    /// `Refuse` says yes, as Settings' did: a reload is then asked, and
    /// refused, so the page says it failed rather than "nothing to do".
    fn reaches_hyprland(&self) -> bool {
        match self {
            Self::Real => crate::hyprctl::hyprland_running(),
            #[cfg(any(test, debug_assertions))]
            Self::Fixture { commands, .. } => !commands.lock().unwrap().no_hyprland,
            Self::Refuse => true,
        }
    }
}

/// `argv` through [`run_hyprctl`]: its first word must be
/// [`crate::hyprctl::HYPRCTL`], the rest its arguments.
fn real_call(argv: &[String]) -> Result<String, String> {
    match argv.split_first() {
        Some((program, args)) if program == crate::hyprctl::HYPRCTL => {
            let args: Vec<&str> = args.iter().map(String::as_str).collect();
            run_hyprctl(&args)
        }
        _ => Err(format!("not a hyprctl call: {argv:?}")),
    }
}

/// Parses [`PROBE_LUA`]'s reply: an empty (or `nil`/`false`)
/// trimmed reply is [`Probe::Missing`]; otherwise the first line is the
/// generation and the rest is `failed`.
fn parse_probe_reply(reply: &str) -> Probe {
    let trimmed = reply.trim();
    if trimmed.is_empty() || trimmed == "nil" || trimmed == "false" {
        return Probe::Missing;
    }
    let mut lines = trimmed.lines();
    let generation = lines.next().unwrap_or_default().to_string();
    let failed = lines.map(str::to_string).collect();
    Probe::Loaded { generation, failed }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::DisabledCombo;

    #[test]
    fn from_env_always_refuses_in_a_test_build() {
        assert!(matches!(Compositor::from_env(), Compositor::Refuse));
    }

    #[test]
    fn refuse_spawns_nothing_and_every_call_errs() {
        let compositor = Compositor::Refuse;
        assert!(compositor.binds().is_err());
        assert!(compositor
            .reload(Some((&KeybindsFile::default(), &Catalogs::default())))
            .is_err());
        assert_eq!(compositor.probe(), Probe::Unknown);
        assert_eq!(compositor.provider(), Provider::None);
    }

    /// The real seam outside a Hyprland session (a test build has
    /// none) says "Hyprland isn't running", never "the older format", and
    /// spawns nothing.
    #[test]
    fn the_real_seam_outside_hyprland_is_none_not_legacy() {
        let compositor = Compositor::Real;
        assert_eq!(compositor.provider(), Provider::None);
        assert!(compositor.binds().is_err());
        assert_eq!(compositor.probe(), Probe::Unknown);
    }

    /// A fixture always answers `Lua` — it never spawns a real `hyprctl`
    /// process (see [`Provider`]'s own doc) just to answer this.
    #[test]
    fn a_fixture_s_provider_is_always_lua() {
        let dir = crate::testing::test_dir("compositor-fixture-provider");
        let compositor = Compositor::fixture(dir.path().join("binds.json"), true);
        assert_eq!(compositor.provider(), Provider::Lua);
    }

    #[test]
    fn a_debug_from_env_with_a_relative_fixture_path_refuses() {
        // `from_env` reads process env, which every other test could also
        // be reading concurrently — this must run alone, in its own
        // process, never touching the real `~/.config`.
        crate::testing::isolated_with(
            "compositor::tests::a_debug_from_env_with_a_relative_fixture_path_refuses",
            &[(FIXTURE_ENV, "relative/binds.json")],
            |_home| {
                assert!(matches!(Compositor::from_env(), Compositor::Refuse));
            },
        );
    }

    #[test]
    fn a_debug_from_env_with_a_redirected_xdg_config_home_and_no_fixture_refuses() {
        crate::testing::isolated(
            "compositor::tests::a_debug_from_env_with_a_redirected_xdg_config_home_and_no_fixture_refuses",
            |_home| {
                // `crate::testing::isolated` itself redirects
                // XDG_CONFIG_HOME away from `$HOME/.config` on purpose, and
                // passes neither fixture variable — exactly the situation
                // this seam must refuse in.
                assert!(matches!(Compositor::from_env(), Compositor::Refuse));
            },
        );
    }

    // -- `decide_real`: the pure debug-build decision once neither
    // FIXTURE_ENV nor LOADED_ENV is set, unit-tested directly (same
    // reasoning as `shell_ipc`'s own `decide` tests: the two `isolated`
    // tests above only cover "both HOME and XDG_CONFIG_HOME redirected
    // together" — `crate::testing::isolated` always sets both — never a
    // partial redirection, no child process needed here). --

    fn real_home() -> PathBuf {
        PathBuf::from("/home/real")
    }

    fn env_at_home() -> RealEnvSnapshot {
        RealEnvSnapshot {
            home: Some(real_home()),
            xdg_config_home: None,
            other_seam_env_var_set: false,
        }
    }

    #[test]
    fn decide_real_allows_the_real_home_with_no_xdg_override() {
        assert_eq!(decide_real(&env_at_home(), Some(&real_home())), Ok(()));
    }

    #[test]
    fn decide_real_allows_xdg_config_home_set_to_exactly_the_real_config_dir() {
        let env = RealEnvSnapshot {
            xdg_config_home: Some(real_home().join(".config")),
            ..env_at_home()
        };
        assert_eq!(decide_real(&env, Some(&real_home())), Ok(()));
    }

    #[test]
    fn decide_real_refuses_when_another_seam_s_env_var_is_set() {
        let env = RealEnvSnapshot {
            other_seam_env_var_set: true,
            ..env_at_home()
        };
        assert_eq!(
            decide_real(&env, Some(&real_home())),
            Err(RealRefusal::OtherSeamEnvVarSet)
        );
    }

    #[test]
    fn decide_real_refuses_when_the_real_home_can_t_be_determined() {
        assert_eq!(
            decide_real(&env_at_home(), None),
            Err(RealRefusal::NoProtectedHome)
        );
    }

    /// Night-review follow-up (item 4): `$HOME` alone redirected, with
    /// `XDG_CONFIG_HOME` left unset — the exact gap the old rule (which
    /// only ever compared `XDG_CONFIG_HOME` against the real home) missed,
    /// since an unset `XDG_CONFIG_HOME` was never compared against
    /// anything at all and fell straight through to `Self::Real`.
    #[test]
    fn decide_real_refuses_when_home_alone_is_redirected_and_xdg_is_unset() {
        let env = RealEnvSnapshot {
            home: Some(PathBuf::from("/home/spoofed")),
            xdg_config_home: None,
            other_seam_env_var_set: false,
        };
        assert_eq!(
            decide_real(&env, Some(&real_home())),
            Err(RealRefusal::HomeNotProtected)
        );
    }

    /// The exact spoof `dirs::home_dir()`-based rule missed (`shell_ipc`'s
    /// own review fix, same shape here): both `$HOME` and `XDG_CONFIG_HOME`
    /// redirected together, so `XDG_CONFIG_HOME == $HOME/.config` held even
    /// though neither was the real thing.
    #[test]
    fn decide_real_refuses_when_home_itself_is_not_the_real_one_even_if_xdg_matches_it() {
        let spoofed_home = PathBuf::from("/home/spoofed");
        let env = RealEnvSnapshot {
            home: Some(spoofed_home.clone()),
            xdg_config_home: Some(spoofed_home.join(".config")),
            other_seam_env_var_set: false,
        };
        assert_eq!(
            decide_real(&env, Some(&real_home())),
            Err(RealRefusal::HomeNotProtected)
        );
    }

    #[test]
    fn decide_real_refuses_a_redirected_xdg_config_home_with_the_real_home_intact() {
        let env = RealEnvSnapshot {
            xdg_config_home: Some(PathBuf::from("/somewhere/else")),
            ..env_at_home()
        };
        assert_eq!(
            decide_real(&env, Some(&real_home())),
            Err(RealRefusal::XdgConfigHomeRedirected)
        );
    }

    /// The XDG spec ignores an empty or relative `XDG_CONFIG_HOME`, and so
    /// does `model::Paths`: the verdict is the unset one, so the real
    /// desktop isn't taken for a bench, and a redirected `HOME` still
    /// refuses.
    #[test]
    fn decide_real_treats_an_empty_or_relative_xdg_config_home_as_unset() {
        for home in [real_home(), PathBuf::from("/home/spoofed")] {
            let unset = RealEnvSnapshot {
                home: Some(home),
                ..env_at_home()
            };
            let expected = decide_real(&unset, Some(&real_home()));
            for value in ["", "rel/dir"] {
                let env = RealEnvSnapshot {
                    xdg_config_home: Some(PathBuf::from(value)),
                    ..unset.clone()
                };
                assert_eq!(decide_real(&env, Some(&real_home())), expected, "{value:?}");
            }
        }
        assert_eq!(decide_real(&env_at_home(), Some(&real_home())), Ok(()));
    }

    // -- `decide`: the rule of each profile. --

    /// A release build reaches the real compositor from a real
    /// desktop's home, as Settings' own engine did — an account passwd
    /// doesn't list (sssd, LDAP, systemd-homed), a `HOME` other than
    /// passwd's, a custom `XDG_CONFIG_HOME` — none of them a bench's.
    #[test]
    fn a_release_build_never_refuses_a_real_desktop_s_home() {
        let cases = [
            ("no passwd entry", env_at_home(), None),
            (
                "HOME other than passwd's",
                RealEnvSnapshot {
                    home: Some(PathBuf::from("/home/elsewhere")),
                    ..env_at_home()
                },
                Some(real_home()),
            ),
            (
                "custom XDG_CONFIG_HOME",
                RealEnvSnapshot {
                    xdg_config_home: Some(PathBuf::from("/data/config")),
                    ..env_at_home()
                },
                Some(real_home()),
            ),
        ];
        for (label, env, protected_home) in cases {
            assert_eq!(
                decide(Build::Release, &env, protected_home.as_deref()),
                Ok(()),
                "{label}"
            );
            assert!(
                decide(Build::Debug, &env, protected_home.as_deref()).is_err(),
                "{label}: a debug build still refuses it"
            );
        }
    }

    #[test]
    fn a_release_build_refuses_when_another_seam_s_env_var_is_set() {
        let env = RealEnvSnapshot {
            other_seam_env_var_set: true,
            ..env_at_home()
        };
        for protected_home in [Some(real_home()), None] {
            assert_eq!(
                decide(Build::Release, &env, protected_home.as_deref()),
                Err(RealRefusal::OtherSeamEnvVarSet)
            );
        }
    }

    /// A release build refuses a bench's config folder, as
    /// Settings' release launch is a QA instance there (`launch.rs`):
    /// `XDG_CONFIG_HOME` under a `hyprnux-qa/` folder, `HOME` under one
    /// with `XDG_CONFIG_HOME` unset, empty or relative (both ignored), a
    /// `..`, no folder known. A debug build refuses them all too.
    #[test]
    fn a_release_build_refuses_a_bench_s_config_folder() {
        let bench_home = "/home/real/src/repo/hyprnux-qa/bench/home";
        let cases = [
            (
                "XDG_CONFIG_HOME under hyprnux-qa",
                Some("/home/real"),
                Some("/home/real/src/repo/hyprnux-qa/bench/config"),
            ),
            (
                "HOME under hyprnux-qa, no XDG_CONFIG_HOME",
                Some(bench_home),
                None,
            ),
            (
                "HOME under hyprnux-qa, an empty XDG_CONFIG_HOME",
                Some(bench_home),
                Some(""),
            ),
            (
                "HOME under hyprnux-qa, a relative XDG_CONFIG_HOME",
                Some(bench_home),
                Some("rel"),
            ),
            (
                "a .. in XDG_CONFIG_HOME",
                Some("/home/real"),
                Some("/home/real/a/../.config"),
            ),
            ("a .. in HOME", Some("/home/real/../real"), None),
            ("no folder known", None, None),
            (
                "a relative HOME, no XDG_CONFIG_HOME",
                Some("rel/home"),
                None,
            ),
        ];
        for (label, home, xdg_config_home) in cases {
            let env = RealEnvSnapshot {
                home: home.map(PathBuf::from),
                xdg_config_home: xdg_config_home.map(PathBuf::from),
                other_seam_env_var_set: false,
            };
            for protected_home in [Some(real_home()), None] {
                assert_eq!(
                    decide(Build::Release, &env, protected_home.as_deref()),
                    Err(RealRefusal::BenchConfigFolder),
                    "{label}"
                );
                assert!(
                    decide(Build::Debug, &env, protected_home.as_deref()).is_err(),
                    "{label}: a debug build refuses it too"
                );
            }
        }
        // A QA variable is still named first.
        let env = RealEnvSnapshot {
            home: None,
            xdg_config_home: None,
            other_seam_env_var_set: true,
        };
        assert_eq!(
            decide(Build::Release, &env, None),
            Err(RealRefusal::OtherSeamEnvVarSet)
        );
    }

    /// A `hyprnux-qa` folder is a bench; the former scratch folder of the
    /// meta repository (built here, so no file spells it) is not one any
    /// more, so a release build no longer refuses a config folder there.
    #[test]
    fn a_release_build_refuses_hyprnux_qa_and_not_the_former_scratch_folder() {
        let former = format!(
            "/home/real/src/repo/{}/tmp/bench/config",
            [".", "claude"].concat()
        );
        let release = |config: &str| {
            decide(
                Build::Release,
                &RealEnvSnapshot {
                    home: Some(real_home()),
                    xdg_config_home: Some(PathBuf::from(config)),
                    other_seam_env_var_set: false,
                },
                None,
            )
        };
        assert_eq!(
            release("/home/real/src/repo/hyprnux-qa/bench/config"),
            Err(RealRefusal::BenchConfigFolder)
        );
        assert_eq!(release(&former), Ok(()));
    }

    /// The resolved half of the rule: a config folder outside any
    /// `hyprnux-qa/` as written, whose link leads under one, is a bench's.
    /// Everything lives in this test's own folder: the bench is a
    /// `hyprnux-qa` folder made inside it.
    #[cfg(unix)]
    #[test]
    fn a_release_build_refuses_a_config_folder_whose_link_leads_to_a_bench() {
        let dir = crate::testing::test_dir("compositor-bench-link");
        let bench = dir.path().join("checkout/hyprnux-qa/bench/config");
        let plain = dir.path().join("plain");
        let link = dir.path().join("link");
        std::fs::create_dir_all(bench.join("hyprnux")).unwrap();
        std::fs::create_dir_all(plain.join("hyprnux")).unwrap();
        std::os::unix::fs::symlink(&bench, &link).unwrap();
        let release = |config: &Path| {
            decide(
                Build::Release,
                &RealEnvSnapshot {
                    home: Some(real_home()),
                    xdg_config_home: Some(config.to_path_buf()),
                    other_seam_env_var_set: false,
                },
                None,
            )
        };
        assert_eq!(release(&bench), Err(RealRefusal::BenchConfigFolder));
        assert_eq!(release(&link), Err(RealRefusal::BenchConfigFolder));
        // A test folder outside any `hyprnux-qa/` (the series' TMPDIR):
        // the link alone makes the difference.
        if !crate::xdg::under_qa_dir(dir.path()) {
            assert!(!crate::xdg::under_qa_dir(&link.join("hyprnux")));
            assert_eq!(release(&plain), Ok(()));
        }
    }

    /// The release rule on the cases Settings' release launch is held to
    /// as well (`docs/qa-vectors.json`, `benchFolder`; Settings'
    /// `hyprland_input::testing::qa::settings_follows_the_shared_qa_vectors`):
    /// the real compositor is refused exactly where Settings is a QA
    /// instance.
    #[test]
    fn a_release_build_follows_the_shared_bench_vectors() {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../docs/qa-vectors.json");
        let text = std::fs::read_to_string(&path)
            .unwrap_or_else(|error| panic!("{}: {error}", path.display()));
        let vectors: serde_json::Value = serde_json::from_str(&text).expect("JSON");
        let cases = vectors["benchFolder"].as_array().expect("benchFolder");
        assert!(cases.len() >= 12, "{}", cases.len());
        for case in cases {
            let env = RealEnvSnapshot {
                home: case["home"].as_str().map(PathBuf::from),
                xdg_config_home: case["xdgConfigHome"].as_str().map(PathBuf::from),
                other_seam_env_var_set: false,
            };
            let expected = match case["bench"].as_bool().expect("bench") {
                true => Err(RealRefusal::BenchConfigFolder),
                false => Ok(()),
            };
            assert_eq!(
                decide(Build::Release, &env, None),
                expected,
                "{}",
                case["case"]
            );
        }
    }

    /// A debug build's verdict is `decide_real`'s, case for case.
    #[test]
    fn a_debug_build_decides_with_decide_real() {
        let spoofed = PathBuf::from("/home/spoofed");
        let envs = [
            env_at_home(),
            RealEnvSnapshot {
                other_seam_env_var_set: true,
                ..env_at_home()
            },
            RealEnvSnapshot {
                home: Some(spoofed.clone()),
                ..env_at_home()
            },
            RealEnvSnapshot {
                home: Some(spoofed.clone()),
                xdg_config_home: Some(spoofed.join(".config")),
                other_seam_env_var_set: false,
            },
            RealEnvSnapshot {
                xdg_config_home: Some(PathBuf::from("/somewhere/else")),
                ..env_at_home()
            },
        ];
        for env in &envs {
            for protected_home in [Some(real_home()), None] {
                let protected_home = protected_home.as_deref();
                assert_eq!(
                    decide(Build::Debug, env, protected_home),
                    decide_real(env, protected_home),
                    "{env:?} {protected_home:?}"
                );
            }
        }
    }

    #[test]
    fn fixture_binds_reads_the_file_once() {
        let dir = crate::testing::test_dir("compositor-fixture");
        let path = dir.path().join("binds.json");
        std::fs::write(
            &path,
            r#"[{"modmask": 64, "key": "c", "description": "App: Code editor"}]"#,
        )
        .unwrap();
        let compositor = Compositor::fixture(path, true);
        let binds = compositor.binds().unwrap();
        assert_eq!(binds.len(), 1);
        assert_eq!(binds[0].key, "c");
    }

    #[test]
    fn fixture_reload_never_spawns_anything_and_applies_simulate() {
        let dir = crate::testing::test_dir("compositor-fixture-reload");
        let path = dir.path().join("binds.json");
        std::fs::write(
            &path,
            r#"[{"modmask": 64, "key": "c", "description": "App: Code editor"}]"#,
        )
        .unwrap();
        let compositor = Compositor::fixture(path, true);

        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "C".to_string(),
            removed: vec![],
        });
        compositor
            .reload(Some((&file, &Catalogs::default())))
            .unwrap();

        let binds = compositor.binds().unwrap();
        assert!(binds.is_empty(), "the unbind removed the only live bind");
        match compositor.probe() {
            Probe::Loaded { failed, .. } => assert!(failed.is_empty()),
            other => panic!("expected Loaded, got {other:?}"),
        }
    }

    #[test]
    fn fixture_probe_is_missing_when_not_loaded() {
        let dir = crate::testing::test_dir("compositor-fixture-not-loaded");
        let path = dir.path().join("binds.json");
        std::fs::write(&path, "[]").unwrap();
        let compositor = Compositor::fixture(path, false);
        assert_eq!(compositor.probe(), Probe::Missing);
        compositor
            .reload(Some((&KeybindsFile::default(), &Catalogs::default())))
            .unwrap();
        // Still Missing: `loaded` reflects whether Hyprland's config even
        // requires the file, independent of the simulated reload having run.
        assert_eq!(compositor.probe(), Probe::Missing);
    }

    /// `sync` reloads in one process, the next `state` reads in
    /// another; the session file carries the simulated binds, the loaded
    /// generation and the reload count from one to the other.
    #[test]
    fn a_fixture_session_carries_its_reload_to_the_next_command() {
        let dir = crate::testing::test_dir("compositor-fixture-session");
        let binds = dir.path().join("binds.json");
        std::fs::write(
            &binds,
            r#"[{"modmask": 64, "key": "c", "description": "App: Code editor"}]"#,
        )
        .unwrap();
        let session = dir.path().join("session.json");
        let first = Compositor::fixture(binds.clone(), true);
        first.attach_session(session.clone());
        assert_eq!(first.probe(), Probe::Missing);
        let mut file = KeybindsFile::default();
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "C".to_string(),
            removed: vec![],
        });
        first.reload(Some((&file, &Catalogs::default()))).unwrap();

        let next = Compositor::fixture(binds, true);
        assert_eq!(next.binds().unwrap().len(), 1, "no session yet: the file");
        next.attach_session(session);
        assert!(next.binds().unwrap().is_empty(), "the unbind, carried over");
        assert_eq!(next.reload_count(), 1);
        let (_, generation) = crate::generate::keybinds_lua(&file, &Catalogs::default());
        assert_eq!(
            next.probe(),
            Probe::Loaded {
                generation,
                failed: Vec::new()
            }
        );
    }

    #[test]
    fn probe_reply_parsing() {
        assert_eq!(parse_probe_reply(""), Probe::Missing);
        assert_eq!(parse_probe_reply("  \n"), Probe::Missing);
        assert_eq!(parse_probe_reply("false"), Probe::Missing);
        assert_eq!(
            parse_probe_reply("9f2c41d07ab3e815"),
            Probe::Loaded {
                generation: "9f2c41d07ab3e815".to_string(),
                failed: vec![]
            }
        );
        assert_eq!(
            parse_probe_reply("9f2c41d07ab3e815\nSUPER + ALT + F\nSUPER + Q"),
            Probe::Loaded {
                generation: "9f2c41d07ab3e815".to_string(),
                failed: vec!["SUPER + ALT + F".to_string(), "SUPER + Q".to_string()]
            }
        );
    }
}
