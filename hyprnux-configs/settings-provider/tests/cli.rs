//! The utility's commands, run the way Settings runs them: the built
//! binary, an emptied environment, a home and XDG folders inside a test
//! folder, and (debug builds) the fixture compositor. No test here ever
//! reaches the session's Hyprland or the real configuration: without the
//! fixture, a debug build refuses a home that is not the real one, and in
//! either build the emptied environment has no `HYPRLAND_INSTANCE_SIGNATURE`,
//! so the real compositor finds no session to call.

use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};

use hyprnux_settings_provider::message::bytes_from_result;
use hyprnux_settings_provider::{Call, Edit, Response};
use serde_json::{json, Value};

const BIN: &str = env!("CARGO_BIN_EXE_hyprnux-hyprland-settings");
const FIXTURE_ENV: &str = "HYPRNUX_SETTINGS_KEYBINDS_FIXTURE";
const SHORTCUTS_DIR_ENV: &str = "HYPRNUX_SETTINGS_SHORTCUTS_DIR";

/// This crate's package folder (`hyprnux-configs`), at the same place in
/// every layout.
fn configs_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .expect("this crate sits in a package folder")
        .to_path_buf()
}

/// The checkout around this crate: the folder that holds
/// `packages/hyprnux-shell`, three folders up when the crate sits in
/// `packages/hyprnux-configs/settings-provider`, four when it sits in the
/// `hyprnux-config` component of a checkout. `None` when the component stands
/// alone.
fn checkout_root() -> Option<PathBuf> {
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

/// The real folders of `dir`.
fn subfolders(dir: &Path) -> Vec<PathBuf> {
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

/// The `name` folder of every package around this crate, one per package name
/// (the first place that has it wins), sorted by package name: this crate's
/// package, the folders beside it, then the checkout's `packages/` and the
/// folders of its component repositories. Same walk as the crate's own
/// `testing::dev_trees`, which an integration test cannot reach.
fn dev_trees(root: &Path, name: &str) -> Vec<PathBuf> {
    let own = configs_dir();
    let mut folders = vec![own.clone()];
    if let Some(beside) = own.parent() {
        folders.extend(subfolders(beside));
    }
    // hyprnux-inputs: packages/hyprnux-shell/shortcuts.d packages/hyprnux-shell/settings.d -- the other package's catalog and pages
    folders.extend(subfolders(&root.join("packages")));
    for repository in subfolders(&root.join("components")) {
        folders.extend(subfolders(&repository));
        folders.push(repository);
    }
    let mut trees: Vec<(std::ffi::OsString, PathBuf)> = Vec::new();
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

/// The number of actions in the `*.json` catalogs directly in `folders`.
fn catalog_actions(folders: &[PathBuf]) -> usize {
    let mut total = 0;
    for folder in folders {
        for entry in std::fs::read_dir(folder).unwrap().flatten() {
            let path = entry.path();
            if path.extension().is_none_or(|ext| ext != "json") {
                continue;
            }
            let text = std::fs::read_to_string(&path).unwrap();
            let catalog: Value = serde_json::from_str(&text)
                .unwrap_or_else(|_| panic!("{} is not valid JSON", path.display()));
            total += catalog["actions"]
                .as_array()
                .unwrap_or_else(|| panic!("{} has no \"actions\" array", path.display()))
                .len();
        }
    }
    total
}

/// A test folder holding `home/`, `config/` (`XDG_CONFIG_HOME`) and
/// `state/` (`XDG_STATE_HOME`).
struct Sandbox {
    dir: tempfile::TempDir,
}

impl Sandbox {
    fn new(label: &str) -> Self {
        let dir = tempfile::Builder::new()
            .prefix(&format!("hhs-cli-{label}-"))
            .tempdir()
            .unwrap();
        for sub in ["home", "config", "state"] {
            std::fs::create_dir_all(dir.path().join(sub)).unwrap();
        }
        Self { dir }
    }

    fn path(&self, relative: &str) -> PathBuf {
        self.dir.path().join(relative)
    }

    fn write(&self, relative: &str, content: &str) {
        let path = self.path(relative);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, content).unwrap();
    }

    /// The binary with only the variables Settings passes it (and this
    /// test folder's home and XDG folders).
    fn command(&self, args: &[&str]) -> Command {
        let mut command = Command::new(BIN);
        command
            .args(args)
            .env_clear()
            .env("PATH", "/usr/bin")
            .env("LANG", "C.UTF-8")
            .env("HOME", self.path("home"))
            .env("XDG_CONFIG_HOME", self.path("config"))
            .env("XDG_STATE_HOME", self.path("state"))
            .stdin(Stdio::null());
        command
    }

    /// [`Self::command`] with the fixture compositor, whose binds are
    /// `binds.json`, and `hyprnux-configs`' catalog as the only one.
    fn fixture(&self, args: &[&str]) -> Command {
        let mut command = self.command(args);
        command
            .env(FIXTURE_ENV, self.path("binds.json"))
            .env(SHORTCUTS_DIR_ENV, configs_dir().join("shortcuts.d"));
        command
    }

    /// The fixture session file the debug compositor keeps.
    #[cfg(debug_assertions)]
    fn reloads(&self) -> u64 {
        let text =
            std::fs::read_to_string(self.path("config/hyprnux/keybinds-fixture-session.json"))
                .unwrap();
        serde_json::from_str::<Value>(&text).unwrap()["reloads"]
            .as_u64()
            .unwrap()
    }
}

fn json_of(output: Output) -> Value {
    assert!(output.status.success(), "{output:?}");
    serde_json::from_slice(&output.stdout).unwrap()
}

#[cfg(debug_assertions)]
fn row<'a>(state: &'a Value, id: &str) -> Option<&'a Value> {
    state["rows"]
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["id"] == id)
}

/// A bind of the person's, and one foreign bind in the running Hyprland.
fn seed(sandbox: &Sandbox) {
    sandbox.write(
        "config/hyprnux/keybinds.json",
        &serde_json::to_string_pretty(&json!({
            "version": 1,
            "binds": [{"id": "b1", "keys": "SUPER + ALT + F", "name": "Firefox",
                "enabled": true, "action": {"type": "app", "app": "firefox.desktop"}}]
        }))
        .unwrap(),
    );
    sandbox.write(
        "binds.json",
        r#"[{"modmask": 64, "key": "x", "description": "Mine: Something",
             "dispatcher": "exec", "arg": "foo"}]"#,
    );
}

#[cfg(debug_assertions)]
#[test]
fn state_gives_the_file_the_catalog_and_the_rows() {
    let sandbox = Sandbox::new("state");
    seed(&sandbox);
    let state = json_of(sandbox.fixture(&["state"]).output().unwrap());
    assert_eq!(state["version"], 1);
    assert_eq!(state["provider"], "lua");
    assert_eq!(state["probe"]["state"], "missing", "nothing was synced yet");
    assert_eq!(state["unreadable"], Value::Null);
    assert_eq!(state["file"]["binds"][0]["id"], "b1");
    assert_eq!(state["disk"], state["file"]);
    let actions = state["actions"].as_array().unwrap();
    assert!(actions
        .iter()
        .any(|a| a["source"] == "hyprnux-configs" && a["id"] == "windowClose"));
    assert_eq!(row(&state, "b:b1").unwrap()["kind"]["type"], "yours");
    assert!(row(&state, "a:hyprnux-configs:windowClose").is_some());
    let foreign = state["rows"]
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["kind"]["type"] == "foreign");
    assert_eq!(foreign.unwrap()["description"], "Mine: Something");
    assert!(
        !sandbox.path("config/hypr").exists(),
        "state writes nothing"
    );
}

#[cfg(debug_assertions)]
#[test]
fn sync_writes_the_lua_reloads_once_and_the_next_state_sees_it() {
    let sandbox = Sandbox::new("sync");
    seed(&sandbox);
    let synced = json_of(sandbox.fixture(&["sync"]).output().unwrap());
    let outcome = &synced["outcome"];
    assert_eq!(outcome["luaChanged"], true);
    assert_eq!(outcome["reloaded"], true);
    assert_eq!(outcome["error"], Value::Null);
    assert!(sandbox.path("config/hypr/hyprnux/keybinds.lua").is_file());
    assert!(sandbox
        .path("config/hypr/hyprnux/shortcut-overrides.lua")
        .is_file());
    assert_eq!(sandbox.reloads(), 1);
    assert_eq!(synced["probe"]["state"], "loaded");
    assert_eq!(synced["probe"]["generation"], synced["generation"]);

    // The next command starts from what this one's reload left.
    let state = json_of(sandbox.fixture(&["state"]).output().unwrap());
    assert_eq!(state["probe"]["state"], "loaded");
    assert_eq!(state["probe"]["generation"], synced["generation"]);
    assert_eq!(state["outcome"], Value::Null);

    let again = json_of(sandbox.fixture(&["sync"]).output().unwrap());
    assert_eq!(again["outcome"]["luaChanged"], false);
    assert_eq!(again["outcome"]["reloaded"], false);
    assert_eq!(sandbox.reloads(), 1, "nothing changed, no reload");
}

#[cfg(debug_assertions)]
#[test]
fn a_fixture_without_a_redirected_config_home_is_refused() {
    let sandbox = Sandbox::new("unredirected");
    seed(&sandbox);
    let mut command = sandbox.fixture(&["sync"]);
    command.env_remove("XDG_CONFIG_HOME");
    let output = command.output().unwrap();
    let synced = json_of(output.clone());
    assert_eq!(synced["unreadable"], "refused");
    assert_eq!(synced["outcome"]["error"], "unreadable");
    assert!(String::from_utf8_lossy(&output.stderr).contains("refused"));
    assert!(!sandbox.path("home/.config").exists(), "nothing written");
}

/// Debug: the compositor refuses the test home. Release: it refuses a test
/// folder under a `hyprnux-qa/` one; elsewhere it is the real
/// one, which finds no Hyprland session in the emptied environment and
/// spawns nothing.
#[test]
fn without_a_fixture_a_test_home_never_reaches_hyprland() {
    let sandbox = Sandbox::new("no-fixture");
    seed(&sandbox);
    let state = json_of(sandbox.command(&["state"]).output().unwrap());
    assert_eq!(state["provider"], "none");
    assert_eq!(state["probe"]["state"], "unknown");
    let synced = json_of(sandbox.command(&["sync"]).output().unwrap());
    assert_eq!(synced["outcome"]["reloaded"], false);
    assert!(synced["outcome"]["reloadError"].is_string());
}

/// A release build has no fixture: its variable refuses the session.
#[cfg(not(debug_assertions))]
#[test]
fn a_release_build_refuses_the_fixture() {
    let sandbox = Sandbox::new("release-fixture");
    seed(&sandbox);
    let state = json_of(sandbox.fixture(&["state"]).output().unwrap());
    assert_eq!(state["provider"], "none");
    assert_eq!(state["unreadable"], "refused");
}

#[test]
fn provider_answers_settings_on_its_standard_input() {
    let sandbox = Sandbox::new("provider");
    let before = br#"{"version": 1, "binds": []}"#;
    let options = json!({});
    let edits = [Edit::Set {
        key: "override.hyprnux-configs/windowClose".to_string(),
        value: json!(false),
    }];
    let calls = [
        Call::Hello {
            engine: "hyprnux-settings/0.0.0",
        },
        Call::Accepts {
            format: "hyprnux-keybinds",
            options: &options,
            bytes: Some(before),
        },
        Call::Apply {
            format: "hyprnux-keybinds",
            options: &options,
            bytes: Some(before),
            edits: &edits,
        },
    ];
    let mut input = String::new();
    for (id, call) in calls.iter().enumerate() {
        input.push_str(&call.request(id as u64).unwrap().to_string());
        input.push('\n');
    }
    let mut child = sandbox
        .command(&["provider"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    std::io::Write::write_all(&mut child.stdin.take().unwrap(), input.as_bytes()).unwrap();
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success(), "{output:?}");
    let answers: Vec<Response> = String::from_utf8(output.stdout)
        .unwrap()
        .lines()
        .map(|line| Response::parse(&serde_json::from_str(line).unwrap()).unwrap())
        .collect();
    let results: Vec<&serde_json::Map<String, Value>> = answers
        .iter()
        .map(|answer| match answer {
            Response::Result { result, .. } => result,
            other => panic!("{other:?}"),
        })
        .collect();
    assert_eq!(results[0]["name"], "hyprnux-hyprland-settings");
    assert_eq!(results[0]["formats"], json!(["hyprnux-keybinds"]));
    assert_eq!(results[1]["ok"], true);
    let after: Value = serde_json::from_slice(&bytes_from_result(results[2]).unwrap()).unwrap();
    assert_eq!(
        after["overrides"],
        json!({"hyprnux-configs": {"windowClose": false}})
    );
}

/// The tracked catalogs against the tracked pages' categories, the
/// report kept in `tests/golden/check-shortcuts.txt`
/// (`HYPRNUX_GOLDEN=bless` writes it). Some catalogs belong to other
/// packages, so the action count is read from the catalogs passed here: the
/// golden holds the placeholder `{actions}` in its place.
#[test]
fn check_shortcuts_passes_on_the_tracked_catalogs() {
    // The golden counts the shell's catalog too: without a checkout around
    // the crate (the component alone) there is nothing to compare.
    let Some(root) = checkout_root() else {
        eprintln!("skipped: packages/hyprnux-shell/shortcuts.d is not in this repository");
        return;
    };
    let sandbox = Sandbox::new("check");
    let mut args: Vec<String> = vec!["check-shortcuts".to_string()];
    for pages in dev_trees(&root, "settings.d") {
        args.push("--pages".to_string());
        args.push(pages.display().to_string());
    }
    let catalog_folders = dev_trees(&root, "shortcuts.d");
    for catalogs in &catalog_folders {
        args.push(catalogs.display().to_string());
    }
    let actions = catalog_actions(&catalog_folders);
    assert!(actions > 0, "the catalogs hold no action");
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let output = sandbox.command(&args).output().unwrap();
    let report = String::from_utf8(output.stdout).unwrap();
    let golden = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/golden/check-shortcuts.txt");
    const PLACEHOLDER: &str = "{actions}";
    if std::env::var("HYPRNUX_GOLDEN").as_deref() == Ok("bless") {
        std::fs::create_dir_all(golden.parent().unwrap()).unwrap();
        let counted = format!(", {actions} actions,");
        let blessed = report.replacen(&counted, &format!(", {PLACEHOLDER} actions,"), 1);
        std::fs::write(&golden, blessed).unwrap();
    }
    let template = std::fs::read_to_string(&golden).unwrap();
    assert_eq!(
        template.matches(PLACEHOLDER).count(),
        1,
        "the golden must hold {PLACEHOLDER} exactly once"
    );
    let expected = template.replace(PLACEHOLDER, &actions.to_string());
    assert_eq!(report, expected);
    assert_eq!(output.status.code(), Some(0), "{report}");
}

#[test]
fn check_shortcuts_fails_on_a_broken_catalog() {
    let sandbox = Sandbox::new("check-broken");
    sandbox.write("catalogs/broken.json", "{ not json");
    let catalogs = sandbox.path("catalogs").display().to_string();
    let pages = sandbox.path("pages").display().to_string();
    let output = sandbox
        .command(&["check-shortcuts", "--pages", &pages, &catalogs])
        .output()
        .unwrap();
    assert_eq!(output.status.code(), Some(1));
    let report = String::from_utf8(output.stdout).unwrap();
    assert!(report.starts_with("hyprnux-hyprland-settings shortcuts check\n"));
    assert!(report.contains("invalid-json"), "{report}");
}

#[cfg(debug_assertions)]
#[test]
fn dump_prints_the_rows_and_the_two_lua_texts() {
    let sandbox = Sandbox::new("dump");
    seed(&sandbox);
    let output = sandbox.fixture(&["dump"]).output().unwrap();
    assert!(output.status.success(), "{output:?}");
    let text = String::from_utf8(output.stdout).unwrap();
    assert!(text.starts_with("probe: Missing\n"), "{text}");
    assert!(text.contains("\nb:b1 "), "{text}");
    assert!(text.contains("\n-- keybinds.lua --\n"));
    assert!(text.contains("\n-- shortcut-overrides.lua --\n"));
    assert!(!sandbox.path("config/hypr").exists(), "dump writes nothing");
}

#[test]
fn a_wrong_command_prints_the_usage() {
    let sandbox = Sandbox::new("usage");
    for args in [
        &[][..],
        &["nope"],
        &["state", "extra"],
        &["check-shortcuts", "--pages"],
        &["window-modes"],
        &["window-modes", "nope"],
        &["window-modes", "sync-store", "extra"],
    ] {
        let output = sandbox.command(args).output().unwrap();
        assert_eq!(output.status.code(), Some(2), "{args:?}");
        assert!(String::from_utf8_lossy(&output.stderr).starts_with("usage: "));
    }
}

// -- The `input` and `gestures` commands. --

/// The study's internal touchpad, by its Hyprland name.
#[cfg(debug_assertions)]
const PAD: &str = "ven_06cb:00-06cb:cff9-touchpad";

/// [`seed`], the `hyprland` store `store`, and the fixture's session file
/// (beside `keybinds.json`) answering `live()`, `apply()` and the base's
/// question, standing for the fake computer `machine/`: the study's
/// internal touchpad plugged in.
#[cfg(debug_assertions)]
fn seed_input(sandbox: &Sandbox, store: Value) {
    seed(sandbox);
    sandbox.write("config/hyprnux/hyprland.json", &store.to_string());
    sandbox.write(
        "config/hyprnux/keybinds-fixture-session.json",
        &json!({
            "commands": { "replies": [
                ["hyprnux.input.live", "ok"],
                ["hyprnux.gestures.apply", "ok"],
                ["hyprnux.lib ~= nil", "true"],
            ] },
            "machine": sandbox.path("machine"),
        })
        .to_string(),
    );
    sandbox.write(
        "machine/devices/proc-devices",
        "I: Bus=0018 Vendor=06cb Product=cff9 Version=0100\nN: Name=\"VEN_06CB:00 06CB:CFF9 Touchpad\"\nP: Phys=\nS: Sysfs=/devices/x\nU: Uniq=\nH: Handlers=mouse0 event13 \nB: PROP=5\nB: EV=b\n\n",
    );
    sandbox.write("machine/devices/sys/class/input/event13/dev", "13:77\n");
    sandbox.write(
        "machine/devices/udev/c13:77",
        "E:ID_INPUT=1\nE:ID_INPUT_TOUCHPAD=1\nE:ID_INPUT_WIDTH_MM=115\nE:ID_INPUT_TOUCHPAD_INTEGRATION=internal\nE:LIBINPUT_DEVICE_GROUP=18/6cb/cff9\n",
    );
}

#[cfg(debug_assertions)]
impl Sandbox {
    /// The fixture's session file.
    fn session(&self) -> Value {
        let text =
            std::fs::read_to_string(self.path("config/hyprnux/keybinds-fixture-session.json"))
                .unwrap();
        serde_json::from_str(&text).unwrap()
    }

    /// The commands the fixture was asked, `hyprctl`'s path left out (none
    /// while no command asked it anything: the seeded file has no log).
    fn asked(&self) -> Vec<String> {
        self.session()["commands"]["log"]
            .as_array()
            .cloned()
            .unwrap_or_default()
            .iter()
            .map(|argv| {
                let words: Vec<&str> = argv
                    .as_array()
                    .unwrap()
                    .iter()
                    .map(|word| word.as_str().unwrap())
                    .collect();
                assert_eq!(words[0], "/usr/bin/hyprctl");
                words[1..].join(" ")
            })
            .collect()
    }
}

#[cfg(debug_assertions)]
#[test]
fn input_state_reads_the_fake_computer_and_writes_nothing() {
    let sandbox = Sandbox::new("input-state");
    seed_input(&sandbox, json!({}));
    let output = sandbox.fixture(&["input", "state"]).output().unwrap();
    assert_eq!(output.status.code(), Some(0));
    let state = json_of(output);
    assert_eq!(state["version"], 1);
    assert_eq!(state["inSession"], true);
    assert_eq!(state["file"]["exists"], false);
    assert_eq!(state["values"], Value::Null);
    assert_eq!(state["devices"]["known"], true);
    assert_eq!(state["devices"]["list"][0]["hyprName"], PAD);
    assert_eq!(state["devices"]["list"][0]["measurable"], true);
    assert_eq!(state["devices"]["present"]["touchpad"], true);
    assert!(
        !sandbox.path("config/hypr").exists(),
        "state writes nothing"
    );
    assert!(sandbox.asked().is_empty(), "state asks the session nothing");
}

#[cfg(debug_assertions)]
#[test]
fn input_sync_writes_input_lua_and_tells_the_session() {
    let sandbox = Sandbox::new("input-sync");
    seed_input(&sandbox, json!({ "input": { "mouse": { "speed": 0.5 } } }));
    let synced = json_of(sandbox.fixture(&["input", "sync"]).output().unwrap());
    let outcome = &synced["outcome"];
    assert_eq!(outcome["lua"], "written");
    assert_eq!(outcome["compared"], "file");
    assert_eq!(outcome["session"], json!({ "kind": "live" }));
    assert_eq!(outcome["problem"], Value::Null);
    assert_eq!(synced["values"], json!({ "mouse.speed": 0.5 }));
    let file = sandbox.path("config/hypr/hyprnux/input.lua");
    assert!(std::fs::read_to_string(&file)
        .unwrap()
        .contains("speed = 0.5"));
    let asked = sandbox.asked();
    assert!(
        asked.last().unwrap().starts_with("repl ")
            && asked
                .last()
                .unwrap()
                .contains("tostring(live({ version = 1, mouse = { speed = 0.5 } }))"),
        "{asked:?}"
    );

    // `--whole`: the changed file is reloaded, nothing handed.
    sandbox.write(
        "config/hyprnux/hyprland.json",
        &json!({ "input": { "mouse": { "speed": 0.3 } } }).to_string(),
    );
    let synced = json_of(
        sandbox
            .fixture(&["input", "sync", "--whole"])
            .output()
            .unwrap(),
    );
    assert_eq!(synced["outcome"]["compared"], "whole");
    assert_eq!(
        synced["outcome"]["session"],
        json!({ "kind": "reloaded", "error": null })
    );
    assert_eq!(sandbox.reloads(), 1);
    assert_eq!(
        sandbox
            .asked()
            .iter()
            .filter(|c| c.contains("live("))
            .count(),
        1
    );
}

#[cfg(debug_assertions)]
#[test]
fn input_preview_measure_and_take_back_go_through_the_fixture() {
    let sandbox = Sandbox::new("input-live");
    seed_input(&sandbox, json!({}));
    sandbox.write(
        "config/hypr/custom.lua",
        "hl.config({\n    cursor = { no_warps = true },\n})\n",
    );
    let preview = json_of(
        sandbox
            .fixture(&["input", "preview", "input.mouse.speed", "0.4"])
            .output()
            .unwrap(),
    );
    assert_eq!(
        preview,
        json!({ "version": 1, "handed": true, "skipped": null, "error": null })
    );
    assert!(
        !sandbox.path("config/hypr/hyprnux").exists(),
        "nothing written"
    );

    let started = json_of(
        sandbox
            .fixture(&["input", "measure", "start", PAD, "1"])
            .output()
            .unwrap(),
    );
    assert_eq!(started["measuring"]["pad"], PAD);
    assert_eq!(started["problem"], Value::Null);
    let stopped = json_of(
        sandbox
            .fixture(&["input", "measure", "stop", PAD])
            .output()
            .unwrap(),
    );
    assert_eq!(stopped["measuring"], Value::Null);
    assert_eq!(stopped["error"], Value::Null);
    let evals: Vec<String> = sandbox
        .asked()
        .into_iter()
        .filter(|c| c.starts_with("eval "))
        .collect();
    assert_eq!(evals.len(), 2, "{evals:?}");
    assert!(evals[0].starts_with(&format!(
        "eval hl.device({{ name = \"{PAD}\", accel_profile = \"custom "
    )));
    assert_eq!(
        evals[1],
        format!("eval hl.device({{ name = \"{PAD}\", accel_profile = \"adaptive\" }})")
    );

    let taken = json_of(
        sandbox
            .fixture(&["input", "take-back", "pointer.warp"])
            .output()
            .unwrap(),
    );
    assert_eq!(taken["problem"], "noLine");
    assert_eq!(taken["custom"]["options"]["pointer.warp"], "custom.lua");
}

#[cfg(debug_assertions)]
#[test]
fn gestures_state_and_sync_go_through_the_fixture() {
    let sandbox = Sandbox::new("gestures");
    seed_input(
        &sandbox,
        json!({ "gestures": { "list": [
            { "fingers": 3, "direction": "up", "action": "close" }
        ] } }),
    );
    let state = json_of(sandbox.fixture(&["gestures", "state"]).output().unwrap());
    assert_eq!(state["version"], 1);
    assert_eq!(state["inSession"], true);
    assert_eq!(state["file"]["exists"], false);
    assert_eq!(state["callers"], json!({ "gestures": null, "options": {} }));
    let synced = json_of(sandbox.fixture(&["gestures", "sync"]).output().unwrap());
    assert_eq!(synced["outcome"]["lua"], "written");
    assert_eq!(synced["outcome"]["session"], json!({ "kind": "applied" }));
    assert!(sandbox.path("config/hypr/hyprnux/gestures.lua").is_file());
    assert!(sandbox
        .asked()
        .iter()
        .any(|c| c.starts_with("repl ") && c.contains("hyprnux.gestures.apply")));
}

/// `window-modes sync-store`, the copy run at the start of the
/// session: a missing data file is nothing to do, the general mode of a
/// present one goes into the `hyprland` store (the other keys kept), the same
/// mode twice is no second write, and Hyprland is never asked anything.
#[cfg(debug_assertions)]
#[test]
fn window_modes_sync_store_copies_the_general_mode_and_asks_hyprland_nothing() {
    let sandbox = Sandbox::new("window-modes-sync-store");
    seed_input(&sandbox, json!({ "input": { "mouse": { "speed": 0.5 } } }));
    let store = sandbox.path("config/hyprnux/hyprland.json");
    let seeded = std::fs::read(&store).unwrap();
    let run = || {
        json_of(
            sandbox
                .fixture(&["window-modes", "sync-store"])
                .output()
                .unwrap(),
        )
    };

    assert_eq!(
        run(),
        json!({"version": 1, "inSession": true, "modeCopy": "noFile", "modeCopyError": null})
    );
    assert_eq!(std::fs::read(&store).unwrap(), seeded, "no file: no write");

    sandbox.write(
        "config/hypr/hyprnux/window-modes.lua",
        "-- generated by Hyprnux Settings.\nreturn {\n    mode = \"scrolling\",\n}\n",
    );
    assert_eq!(run()["modeCopy"], "written");
    let copied: Value = serde_json::from_slice(&std::fs::read(&store).unwrap()).unwrap();
    assert_eq!(
        copied,
        json!({"input": {"mouse": {"speed": 0.5}}, "windowModeGeneral": "scrolling"})
    );
    let after = std::fs::read(&store).unwrap();
    assert_eq!(run()["modeCopy"], "unchanged");
    assert_eq!(std::fs::read(&store).unwrap(), after, "same mode: no write");
    assert!(
        sandbox.asked().is_empty(),
        "the copy only, no reload: {:?}",
        sandbox.asked()
    );
}

/// The first line of the person's file when Settings wrote it: a file that
/// starts with anything else was written by hand, and is never rewritten.
#[cfg(debug_assertions)]
const MODES_HEADER: &str =
    "-- ~/.config/hypr/hyprnux/window-modes.lua — generated by Hyprnux Settings. Do not edit this file.";

/// The four commands of the theme level of the window modes, run the way
/// `hyprnux-theme` runs them: JSON on standard input, one JSON line on
/// standard output, and on a failure one line on standard error, nothing on
/// standard output and a non-zero exit code.
#[cfg(debug_assertions)]
#[test]
fn window_modes_theme_commands_speak_json_on_stdin_and_stdout() {
    use std::io::Write;

    let sandbox = Sandbox::new("window-modes-theme");
    seed(&sandbox);
    let run = |verb: &str, input: &str| -> Output {
        let mut child = sandbox
            .fixture(&["window-modes", verb])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        // The commands that take no input never read it: a closed pipe is no failure.
        let _ = child.stdin.take().unwrap().write_all(input.as_bytes());
        child.wait_with_output().unwrap()
    };
    let theme = sandbox.path("state/hyprnux/theme/window-modes.lua");
    let person = sandbox.path("config/hypr/hyprnux/window-modes.lua");

    // Nothing anywhere: the base's own values.
    assert_eq!(
        json_of(run("effective", "{}")),
        json!({
            "mode": {"value": "tiling", "origin": "default", "person": null, "theme": null},
            "scrolling_peek": {"value": 44, "origin": "default", "person": null, "theme": null}
        })
    );

    // The theme level is written once, and a second identical call writes nothing.
    let both = r#"{"mode":"scrolling","scrolling_peek":32}"#;
    assert_eq!(json_of(run("theme-set", both)), json!({"changed": true}));
    assert!(theme.is_file());
    assert_eq!(json_of(run("theme-set", both)), json!({"changed": false}));
    assert_eq!(
        json_of(run("effective", "{}")),
        json!({
            "mode": {"value": "scrolling", "origin": "theme", "person": null, "theme": "scrolling"},
            "scrolling_peek": {"value": 32, "origin": "theme", "person": null, "theme": 32}
        })
    );

    // The person's own mode wins, key by key.
    let own = format!("{MODES_HEADER}\nreturn {{\n    mode = \"floating\",\n}}\n");
    sandbox.write("config/hypr/hyprnux/window-modes.lua", &own);
    let effective = json_of(run("effective", "{}"));
    assert_eq!(effective["mode"]["origin"], "person");
    assert_eq!(effective["mode"]["value"], "floating");
    assert_eq!(effective["mode"]["theme"], "scrolling");
    assert_eq!(effective["scrolling_peek"]["origin"], "theme");

    // Clearing the person's keys answers what they were, and putting them
    // back brings the same bytes again.
    let cleared = json_of(run("person-clear", "{}"));
    assert_eq!(
        cleared,
        json!({"mode": "floating", "scrolling_peek": null, "kept": false})
    );
    assert_ne!(std::fs::read(&person).unwrap(), own.as_bytes());
    assert_eq!(
        json_of(run("effective", "{}"))["mode"]["origin"],
        "theme",
        "the theme shows through once the person's key is gone"
    );
    assert_eq!(
        json_of(run("person-restore", &cleared.to_string())),
        json!({"restored": ["mode"]})
    );
    assert_eq!(std::fs::read(&person).unwrap(), own.as_bytes());

    // A failure: one line on standard error, nothing on standard output.
    for (verb, input) in [
        ("theme-set", r#"{"mode":"grid"}"#),
        ("theme-set", "not json"),
        ("person-restore", r#"{"scrolling_peek":121}"#),
    ] {
        let output = run(verb, input);
        assert!(!output.status.success(), "{verb} {input}");
        assert!(output.stdout.is_empty(), "{verb} {input}");
        let stderr = String::from_utf8(output.stderr).unwrap();
        let prefix = format!("hyprnux-hyprland-settings: window-modes {verb}: ");
        assert!(stderr.starts_with(&prefix), "{stderr:?}");
        assert_eq!(stderr.trim_end().lines().count(), 1, "{stderr:?}");
    }
    // The limit of 4096 bytes on standard input: a valid object followed by
    // spaces is taken up to it, and refused one byte above it, for its size
    // alone.
    let padded = |size: usize| format!("{both:<size$}");
    assert_eq!(
        json_of(run("theme-set", &padded(4096))),
        json!({"changed": false})
    );
    let output = run("theme-set", &padded(4097));
    assert!(!output.status.success());
    assert!(output.stdout.is_empty());
    let stderr = String::from_utf8(output.stderr).unwrap();
    assert!(stderr.contains("more than 4096 bytes"), "{stderr:?}");

    // An empty object removes the theme level.
    assert_eq!(json_of(run("theme-set", "{}")), json!({"changed": true}));
    assert!(!theme.exists());
    assert_eq!(json_of(run("theme-set", "{}")), json!({"changed": false}));
}

/// What a level holds never makes `effective`, `person-clear` or
/// `person-restore` fail. The person's file is read field by field: a wrong
/// value counts as the base normalizes it, a value that is not read still
/// masks the theme level (`unread`), and a text that is no file counts as no
/// file. Such a file, a hand-written one and one Settings wrote that the strict
/// reader does not read whole are never rewritten, and `kept` says so. A theme
/// level with a key written twice or one that is not known gives the keys it
/// does carry.
#[cfg(debug_assertions)]
#[test]
fn window_modes_theme_commands_degrade_when_a_level_is_wrong() {
    use std::io::Write;

    let sandbox = Sandbox::new("window-modes-degrade");
    seed(&sandbox);
    let run = |verb: &str, input: &str| -> Output {
        let mut child = sandbox
            .fixture(&["window-modes", verb])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let _ = child.stdin.take().unwrap().write_all(input.as_bytes());
        child.wait_with_output().unwrap()
    };
    let person = sandbox.path("config/hypr/hyprnux/window-modes.lua");
    sandbox.write(
        "state/hyprnux/theme/window-modes.lua",
        "-- generated by Hyprnux.\nreturn {\n    mode = \"floating\",\n    mode = \"scrolling\",\n    other = true,\n    scrolling_peek = 32,\n}\n",
    );

    // A theme level with a key written twice and one nobody knows: the last
    // value of the one, the other ignored.
    let effective = json_of(run("effective", "{}"));
    assert_eq!(effective["mode"]["theme"], "scrolling");
    assert_eq!(effective["scrolling_peek"]["theme"], 32);

    // A file Settings wrote with wrong values: the base's values, masking the
    // theme. The strict reader does not read them whole: it is kept as it is.
    let wrong = format!(
        "{MODES_HEADER}\nreturn {{\n    mode = \"bogus\",\n    scrolling_peek = 130,\n}}\n"
    );
    sandbox.write("config/hypr/hyprnux/window-modes.lua", &wrong);
    let effective = json_of(run("effective", "{}"));
    assert_eq!(effective["mode"]["origin"], "person");
    assert_eq!(effective["mode"]["value"], "tiling");
    assert_eq!(effective["scrolling_peek"]["origin"], "person");
    assert_eq!(effective["scrolling_peek"]["value"], 120);
    let kept = json_of(run("person-clear", "{}"));
    assert_eq!(
        kept,
        json!({"mode": "tiling", "scrolling_peek": 120, "kept": true})
    );
    assert_eq!(
        json_of(run("effective", "{}"))["mode"]["origin"],
        "person",
        "both keys are still there"
    );
    assert_eq!(
        json_of(run("person-restore", &kept.to_string())),
        json!({"restored": []})
    );
    assert_eq!(std::fs::read(&person).unwrap(), wrong.as_bytes());

    // A text that is no file: the theme level applies in full, nothing is
    // taken out or put back, and the file is left as it is. A no-break space
    // is one (Lua refuses it), even after Settings' own first line.
    let no_break = format!("{MODES_HEADER}\nreturn {{\u{a0}\n    mode = \"floating\",\n}}\n");
    for text in [
        "return {",
        "x = 1 return { mode = 'floating' }",
        no_break.as_str(),
    ] {
        sandbox.write("config/hypr/hyprnux/window-modes.lua", text);
        let effective = json_of(run("effective", "{}"));
        assert_eq!(effective["mode"]["origin"], "theme", "{text:?}");
        assert_eq!(effective["mode"]["person"], Value::Null, "{text:?}");
        assert_eq!(
            json_of(run("person-clear", "{}")),
            json!({"mode": null, "scrolling_peek": null, "kept": false}),
            "{text:?}"
        );
        assert_eq!(
            json_of(run("person-restore", r#"{"mode":"floating"}"#)),
            json!({"restored": []}),
            "{text:?}"
        );
        assert_eq!(std::fs::read_to_string(&person).unwrap(), text);
    }

    // A file written by hand, in any layout: read as the base reads it (a
    // fraction or a negative peek, a long comment and a `true` are what the
    // base normalizes to 57, 0 and 44, a field nobody knows is ignored), and
    // never rewritten, the answer saying so with `kept`.
    for (text, mode, peek) in [
        (
            "--[[ long ]] return { mode = 'floating', scrolling_peek = 56.5, frob = true }",
            json!("floating"),
            json!(57),
        ),
        (
            "return {\n    mode = true,\n    scrolling_peek = -3,\n}\n",
            json!("tiling"),
            json!(0),
        ),
        (
            "-- generated by Hyprnux Settings.\nreturn {\n    mode = \"floating\",\n}\n",
            json!("floating"),
            Value::Null,
        ),
    ] {
        sandbox.write("config/hypr/hyprnux/window-modes.lua", text);
        let effective = json_of(run("effective", "{}"));
        assert_eq!(effective["mode"]["person"], mode, "{text:?}");
        assert_eq!(effective["scrolling_peek"]["person"], peek, "{text:?}");
        assert_eq!(effective["mode"]["origin"], "person", "{text:?}");
        let kept = json_of(run("person-clear", "{}"));
        assert_eq!(
            kept,
            json!({"mode": mode, "scrolling_peek": peek, "kept": true}),
            "{text:?}"
        );
        assert_eq!(
            json_of(run("person-restore", &kept.to_string())),
            json!({"restored": []}),
            "{text:?}"
        );
        assert_eq!(std::fs::read_to_string(&person).unwrap(), text);
    }

    // A value that is not read: the key is there, it masks the theme level
    // with the base's own value, and `unread` says it. It is in no other
    // answer.
    let unread = "return {\n    mode = os.getenv(\"MODE\"),\n    scrolling_peek = 7,\n}\n";
    sandbox.write("config/hypr/hyprnux/window-modes.lua", unread);
    assert_eq!(
        json_of(run("effective", "{}")),
        json!({
            "mode": {"value": "tiling", "origin": "person", "person": "tiling", "theme": "scrolling", "unread": true},
            "scrolling_peek": {"value": 7, "origin": "person", "person": 7, "theme": 32}
        })
    );
    assert_eq!(
        json_of(run("person-clear", "{}")),
        json!({"mode": "tiling", "scrolling_peek": 7, "kept": true})
    );
    assert_eq!(std::fs::read_to_string(&person).unwrap(), unread);
}

/// Without the fixture (a debug build refuses the test home, a release
/// build finds no Hyprland session in the emptied environment): no
/// session, nothing written.
#[test]
fn without_a_fixture_input_and_gestures_write_nothing() {
    let sandbox = Sandbox::new("input-no-fixture");
    seed(&sandbox);
    sandbox.write(
        "config/hyprnux/hyprland.json",
        &json!({ "input": { "mouse": { "speed": 0.5 } },
                 "gestures": { "list": [{ "fingers": 3, "direction": "up", "action": "close" }] } })
        .to_string(),
    );
    for args in [
        &["input", "state"][..],
        &["input", "sync"],
        &["gestures", "state"],
        &["gestures", "sync"],
    ] {
        let answer = json_of(sandbox.command(args).output().unwrap());
        assert_eq!(answer["inSession"], false, "{args:?}");
        assert_eq!(answer["file"], Value::Null, "{args:?}");
    }
    assert!(!sandbox.path("config/hypr").exists(), "nothing written");
}

#[test]
fn the_input_and_gestures_commands_say_what_is_wrong() {
    let sandbox = Sandbox::new("input-usage");
    for (command, args) in [
        ("input", &["input"][..]),
        ("input", &["input", "nope"]),
        ("input", &["input", "preview", "input.mouse.speed", "x"]),
        ("input", &["input", "measure", "start", "p", "3"]),
        ("gestures", &["gestures"]),
        ("gestures", &["gestures", "sync", "--nope"]),
    ] {
        let output = sandbox.command(args).output().unwrap();
        assert_eq!(output.status.code(), Some(2), "{args:?}");
        let stderr = String::from_utf8_lossy(&output.stderr);
        assert!(stderr.starts_with("usage: "), "{stderr}");
        assert!(
            stderr.contains(&format!("hyprnux-hyprland-settings: {command}: ")),
            "{stderr}"
        );
        assert!(output.stdout.is_empty(), "{args:?}");
    }
}
