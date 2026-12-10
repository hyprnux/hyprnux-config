//! The shared cases of `gestures.lua` (`hyprnux-configs`'
//! `docs/gesture-vectors.json`): the page reads a file the way the base
//! does ([`model::read_file`]), and its defaults are the base's.
//!
//! The file belongs to `hyprnux-configs`: every test that reads it fails
//! without it. `HYPRNUX_GESTURE_VECTORS` names another copy (a draft). The
//! `thresholds` cases test the base's runtime callbacks: Settings has
//! none, it doesn't read them.

use std::path::PathBuf;

use serde_json::{json, Map, Value};

use super::lua::OPTIONS;
use super::model::{self, Action, Adjust, Gesture};

/// Where the cases are.
fn path() -> PathBuf {
    match std::env::var_os("HYPRNUX_GESTURE_VECTORS") {
        Some(path) => PathBuf::from(path),
        None => PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../docs/gesture-vectors.json"),
    }
}

/// The cases: every test that reads them fails without the file.
pub(crate) fn cases() -> Value {
    let path = path();
    let text = std::fs::read_to_string(&path)
        .unwrap_or_else(|error| panic!("the base's cases, {}: {error}", path.display()));
    serde_json::from_str(&text).expect("gesture-vectors.json is JSON")
}

/// Every number as a float, so `2` and `2.0` compare equal.
fn numbers_as_floats(value: &Value) -> Value {
    match value {
        Value::Number(number) => json!(number.as_f64()),
        Value::Array(items) => Value::Array(items.iter().map(numbers_as_floats).collect()),
        Value::Object(map) => Value::Object(
            map.iter()
                .map(|(key, value)| (key.clone(), numbers_as_floats(value)))
                .collect(),
        ),
        other => other.clone(),
    }
}

/// What the base hands `hl.gesture` for `gesture`, read from `entry`
/// (`None`: a default), in the cases' notation.
fn emitted(gesture: &Gesture, entry: Option<&Value>) -> Value {
    let mut out = Map::new();
    out.insert("fingers".into(), json!(gesture.fingers));
    out.insert("direction".into(), json!(gesture.direction.hypr()));
    if !gesture.mods.is_empty() {
        out.insert("mods".into(), json!(gesture.mods.text()));
    }
    if let Some(scale) = gesture.scale {
        out.insert("scale".into(), json!(scale));
    }
    if gesture.any_app {
        out.insert("disable_inhibit".into(), json!(true));
    }
    let scale = gesture.scale.unwrap_or(1.0);
    // The mode as the entry gives it, for an action that takes one.
    let has_mode = entry.is_some_and(|entry| entry.get("mode").is_some())
        && model::parameters_of(gesture.action.word()).contains(&"mode");
    let mut native = |action: &str| {
        out.insert("action".into(), json!(action));
        if has_mode {
            if let Some(mode) = entry.and_then(|entry| entry.get("mode")) {
                out.insert("mode".into(), mode.clone());
            }
        }
    };
    let released = |runs: Value| {
        let threshold = if gesture.direction.is_pinch() {
            0.2
        } else {
            120.0
        } / scale;
        (runs, threshold)
    };
    let mut on_release = None;
    match &gesture.action {
        Action::Zoom { level, .. } => {
            native("cursor_zoom");
            if let Some(level) = level {
                out.insert("zoom_level".into(), json!(format!("{level}")));
            }
        }
        Action::Special(name) => {
            native("special");
            out.insert("workspace_name".into(), json!(name));
        }
        Action::Shortcut(id) => on_release = Some(released(json!({ "shortcut": id }))),
        Action::Page { forward } => {
            let key = if *forward { "Right" } else { "Left" };
            on_release = Some(released(
                json!({ "send_shortcut": { "mods": "ALT", "key": key } }),
            ));
        }
        Action::Command(command) => {
            on_release = Some(released(json!({ "exec_cmd": command })));
        }
        Action::Adjust(what) => {
            let name = match what {
                Adjust::Volume => "volume",
                Adjust::Brightness => "brightness",
            };
            out.insert("callbacks".into(), json!("steps"));
            out.insert(
                "runs".into(),
                json!({
                    "up": format!("hyprnux-configs/{name}Up"),
                    "down": format!("hyprnux-configs/{name}Down"),
                }),
            );
            out.insert("step".into(), json!(60.0 / scale));
        }
        other => native(other.word()),
    }
    if let Some((runs, threshold)) = on_release {
        out.insert("callbacks".into(), json!("on_release"));
        out.insert("runs".into(), runs);
        out.insert("threshold".into(), json!(threshold));
    }
    Value::Object(out)
}

/// Each file case: what the page reads is what the base does (gestures,
/// options, problems, in order). `vectors` are played on horizontal desktops,
/// `vectors_vertical` (the cases whose default list depends on the axis) on
/// vertical ones.
#[test]
fn the_page_reads_a_file_as_the_base_does() {
    let cases = cases();
    let catalog = cases["catalog"].clone();
    let list = |key: &str| cases[key].as_array().expect("a list of cases").clone();
    let (horizontal, vertical_cases) = (list("vectors"), list("vectors_vertical"));
    assert!(!horizontal.is_empty() && !vertical_cases.is_empty());
    let vectors: Vec<(bool, &Value)> = horizontal
        .iter()
        .map(|case| (false, case))
        .chain(vertical_cases.iter().map(|case| (true, case)))
        .collect();
    let mut failed = Vec::new();
    for (vertical, case) in &vectors {
        let vertical = *vertical;
        let name = case["name"].as_str().unwrap_or("?");
        let shortcuts: Vec<String> = case
            .get("catalog")
            .unwrap_or(&catalog)
            .as_array()
            .expect("a catalog")
            .iter()
            .filter_map(|id| id.as_str().map(str::to_string))
            .collect();
        let known = |id: &str| shortcuts.iter().any(|known| known == id);
        let file = case.get("file");
        let reading = model::read_file(file, Some(&known), vertical);
        let entries = file
            .and_then(|file| file.get("gestures"))
            .and_then(Value::as_array);
        let gestures: Vec<Value> = reading
            .emitted
            .iter()
            .enumerate()
            .map(|(at, gesture)| {
                let entry = reading
                    .places
                    .get(at)
                    .and_then(|place| entries.and_then(|entries| entries.get(place - 1)));
                emitted(gesture, entry)
            })
            .collect();
        let got_gestures = numbers_as_floats(&Value::Array(gestures));
        let want_gestures = numbers_as_floats(&case["gestures"]);
        if got_gestures != want_gestures {
            failed.push(format!(
                "{name}: gestures\n  got  {got_gestures}\n  want {want_gestures}"
            ));
        }
        let problems = json!(reading.problems);
        if problems != case["problems"] {
            failed.push(format!(
                "{name}: problems\n  got  {problems}\n  want {}",
                case["problems"]
            ));
        }
        if let Some(want) = case.get("options") {
            let got: Vec<Value> = reading
                .options
                .iter()
                .map(|(key, value)| json!([key, value]))
                .collect();
            let got = numbers_as_floats(&Value::Array(got));
            let want = numbers_as_floats(want);
            if got != want {
                failed.push(format!("{name}: options\n  got  {got}\n  want {want}"));
            }
        }
    }
    assert!(
        failed.is_empty(),
        "{} of {} cases differ:\n{}",
        failed.len(),
        vectors.len(),
        failed.join("\n")
    );
}

/// `defaults` in the cases' notation (the top-level `defaults` and
/// `defaults_vertical`, each gesture with every field).
fn shown_defaults(defaults: &[Gesture]) -> Value {
    let shown: Vec<Value> = defaults
        .iter()
        .map(|gesture| {
            let mut out = json!({
                "fingers": gesture.fingers,
                "direction": gesture.direction.word(),
                "hyprland_direction": gesture.direction.hypr(),
                "mods": gesture.mods.text(),
                "scale": gesture.scale.unwrap_or(1.0),
                "action": gesture.action.word(),
            });
            match &gesture.action {
                Action::Shortcut(id) => {
                    out["kind"] = json!("on_release");
                    out["shortcut"] = json!(id);
                    out["threshold"] = json!(120.0 / gesture.scale.unwrap_or(1.0));
                }
                other => {
                    out["kind"] = json!("native");
                    out["hyprland_action"] = json!(other.word());
                }
            }
            out
        })
        .collect();
    numbers_as_floats(&Value::Array(shown))
}

/// The base's frozen defaults: the page's default list is the same
/// gestures in the same order, for each axis of the desktops (the
/// top-level `defaults` for horizontal ones, `defaults_vertical` for
/// vertical ones), and the options the page shows by default hold the
/// values the base sends.
#[test]
fn the_page_s_defaults_are_the_base_s() {
    let cases = cases();
    for (vertical, frozen) in [
        (false, &cases["defaults"]),
        (true, &cases["defaults_vertical"]),
    ] {
        let defaults = model::defaults(vertical);
        assert_eq!(model::sorted(&defaults), defaults, "in the base's order");
        assert_eq!(
            shown_defaults(&defaults),
            numbers_as_floats(&frozen["gestures"]),
            "vertical: {vertical}"
        );
    }
    let frozen = &cases["defaults"];
    let sent = frozen["options"].as_object().expect("options");
    assert!(!sent.is_empty());
    for (key, value) in sent {
        let spec = model::OPTION_SPECS
            .iter()
            .find(|spec| spec.hypr == key)
            .unwrap_or_else(|| panic!("{key} is an option of the page"));
        let shown = OPTIONS
            .iter()
            .find(|option| option.key == spec.path)
            .unwrap_or_else(|| panic!("{} is on the page", spec.path))
            .default_value();
        assert_eq!(numbers_as_floats(&shown), numbers_as_floats(value), "{key}");
    }
}

/// Without hyprnux-shell the base's defaults are the same and it says
/// nothing (none runs a shortcut since the launcher swipe went): so does the
/// page, whatever the shortcuts of the session.
#[test]
fn without_the_shell_the_page_s_defaults_are_the_same_as_the_base_s() {
    let cases = cases();
    let case = cases["vectors"]
        .as_array()
        .expect("vectors")
        .iter()
        .find(|case| case.get("file").is_none() && case.get("catalog").is_some())
        .expect("the case without a file nor hyprnux-shell");
    let catalog: Vec<&str> = case["catalog"]
        .as_array()
        .expect("a catalog")
        .iter()
        .filter_map(Value::as_str)
        .collect();
    let known = |id: &str| catalog.contains(&id);
    let kept = model::defaults_known(Some(&known), false);
    assert_eq!(
        kept.len(),
        case["gestures"].as_array().expect("gestures").len()
    );
    assert_eq!(kept, model::defaults(false), "none is left out");
    assert!(case["problems"].as_array().expect("problems").is_empty());
}
