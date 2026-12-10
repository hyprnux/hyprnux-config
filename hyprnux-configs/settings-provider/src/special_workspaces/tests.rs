//! The special workspaces engine (Settings' `special_workspaces/tests.rs`,
//! the tests of what the utility took over: the model, the data file and
//! the apply; the catalog's, the page's and the keybinds source's stay in
//! Settings), then the commands.

use std::path::{Path, PathBuf};
use std::sync::Arc;

use serde_json::{json, Value};

use super::command::{self, Command};
use super::*;
use crate::compositor::{Compositor, FixtureCommands};
use crate::input_session::tests::{fake, session};
use crate::input_session::InputSession;
use crate::marked_lua::LuaError;
use crate::testing::test_dir;
use crate::update::UpdateError;

/// The writer the tests write their temporary folders with: the
/// utility's `FileWriter` has no QA instance (Settings' `Real(Qa)`).
const QA: FileWriter = FileWriter::Real;

/// No app is installed: every app of a workspace is left out.
fn no_apps(_id: &str) -> Option<Vec<String>> {
    None
}

/// A file of hyprnux-configs' `docs/`.
fn doc(name: &str) -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../docs")
        .join(name);
    let text = std::fs::read_to_string(&path).expect("hyprnux-configs' docs are in the checkout");
    serde_json::from_str(&text).expect("the vectors are JSON")
}

// -- The shared vectors ---------------------------------------------------

/// `docs/special-workspaces-vectors.json`'s cases: the format's rules
/// live there, never copied here.
fn vectors() -> Vec<Value> {
    doc("special-workspaces-vectors.json")["vectors"]
        .as_array()
        .expect("a vectors list")
        .clone()
}

/// A vector's data file as the Settings store holds it: the workspaces
/// keyed by name (the first of two with the same name kept, like the
/// base), each one's `label` in its `name` field, the rest as it is. A
/// list that isn't one of named tables stays a list.
fn store_of(file: &Value) -> Value {
    let mut store = file.clone();
    if let Some(list) = file.get("workspaces").and_then(Value::as_array) {
        let named: Option<Vec<(String, Value)>> = list
            .iter()
            .map(|workspace| {
                let mut workspace = workspace.as_object()?.clone();
                let name = workspace.remove("name")?.as_str()?.to_string();
                if let Some(label) = workspace.remove("label") {
                    workspace.insert(model::SHOWN_NAME.to_string(), label);
                }
                Some((name, Value::Object(workspace)))
            })
            .collect();
        if let Some(named) = named {
            let mut map = serde_json::Map::new();
            for (name, workspace) in named {
                map.entry(name).or_insert(workspace);
            }
            store["workspaces"] = Value::Object(map);
        }
    }
    store
}

/// The table `lua::generate` wrote, read back (the subset it writes: data
/// tables, double-quoted strings with its escapes, numbers), as JSON.
fn read_lua(text: &str) -> Value {
    let body: String = text
        .lines()
        .filter(|line| !line.starts_with("--"))
        .collect::<Vec<_>>()
        .join("\n");
    let body = body.trim().strip_prefix("return").expect("return …");
    let chars: Vec<char> = body.chars().collect();
    let mut at = 0;
    let value = lua_value(&chars, &mut at);
    skip_space(&chars, &mut at);
    assert_eq!(at, chars.len(), "nothing after the table");
    value
}

fn skip_space(chars: &[char], at: &mut usize) {
    while chars.get(*at).is_some_and(|c| c.is_whitespace()) {
        *at += 1;
    }
}

fn lua_value(chars: &[char], at: &mut usize) -> Value {
    skip_space(chars, at);
    match chars[*at] {
        '{' => lua_table(chars, at),
        '"' => Value::String(lua_string(chars, at)),
        _ => {
            let start = *at;
            while chars
                .get(*at)
                .is_some_and(|c| c.is_ascii_digit() || *c == '.' || *c == '-')
            {
                *at += 1;
            }
            let text: String = chars[start..*at].iter().collect();
            if text.contains('.') {
                json!(text.parse::<f64>().expect("a number"))
            } else {
                json!(text.parse::<i64>().expect("a whole number"))
            }
        }
    }
}

fn lua_string(chars: &[char], at: &mut usize) -> String {
    *at += 1;
    let mut out = String::new();
    loop {
        let c = chars[*at];
        *at += 1;
        match c {
            '"' => return out,
            '\\' => {
                let escaped = chars[*at];
                *at += 1;
                out.push(match escaped {
                    'n' => '\n',
                    'r' => '\r',
                    't' => '\t',
                    '\\' | '"' => escaped,
                    other => panic!("an escape lua_quote never writes: \\{other}"),
                });
            }
            c => out.push(c),
        }
    }
}

fn lua_table(chars: &[char], at: &mut usize) -> Value {
    *at += 1;
    let mut fields = serde_json::Map::new();
    let mut items = Vec::new();
    loop {
        skip_space(chars, at);
        if chars[*at] == '}' {
            *at += 1;
            break;
        }
        if chars[*at].is_ascii_alphabetic() {
            let start = *at;
            while chars[*at].is_ascii_alphanumeric() || chars[*at] == '_' {
                *at += 1;
            }
            let key: String = chars[start..*at].iter().collect();
            skip_space(chars, at);
            assert_eq!(chars[*at], '=', "{key} = …");
            *at += 1;
            fields.insert(key, lua_value(chars, at));
        } else {
            items.push(lua_value(chars, at));
        }
        skip_space(chars, at);
        if chars[*at] == ',' {
            *at += 1;
        }
    }
    assert!(
        fields.is_empty() || items.is_empty(),
        "a table is a record or a list"
    );
    assert!(
        !(fields.is_empty() && items.is_empty()),
        "no empty table is written"
    );
    if items.is_empty() {
        Value::Object(fields)
    } else {
        Value::Array(items)
    }
}

/// The value at a problem's field path (`workspaces.term.always[2]`,
/// `workspaces[2]`, `version`; empty: the whole table) — a workspace's
/// name looks it up in the list, an index counts from 1.
fn at<'v>(value: Option<&'v Value>, path: &str) -> Option<&'v Value> {
    let mut current = value?;
    for segment in path.split('.').filter(|s| !s.is_empty()) {
        let (key, index) = match segment.split_once('[') {
            Some((key, rest)) => (
                key,
                Some(
                    rest.trim_end_matches(']')
                        .parse::<usize>()
                        .expect("an index"),
                ),
            ),
            None => (segment, None),
        };
        if !key.is_empty() {
            current = match current {
                Value::Array(list) => list.iter().find(|w| w["name"] == key)?,
                other => other.get(key)?,
            };
        }
        if let Some(index) = index {
            current = current.as_array()?.get(index.checked_sub(1)?)?;
        }
    }
    Some(current)
}

/// A problem's field path: what comes before its first `": "`, when that
/// is a path; else the whole table (an unknown top-level key). Never its
/// English words.
fn problem_path(problem: &str) -> &str {
    match problem.split_once(": ") {
        Some((path, _))
            if path
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || "._-[]".contains(c)) =>
        {
            path
        }
        _ => "",
    }
}

/// The path one level up (`workspaces.term.margins` → `workspaces.term`,
/// `workspaces[2]` → `workspaces`).
fn parent(path: &str) -> &str {
    match path.strip_suffix(']') {
        Some(_) => &path[..path.rfind('[').unwrap_or(0)],
        None => &path[..path.rfind('.').unwrap_or(0)],
    }
}

/// What the writer makes of a vector: the table it writes, `None` when it
/// writes nothing (a store at another version).
fn written(file: &Value) -> Option<Value> {
    let model = Model::from_store(&store_of(file))?;
    Some(read_lua(&lua::generate(&model, &no_apps)))
}

/// `file` as Settings writes the same workspaces: a `launch` that is a
/// list holding one command is that command, in the one-command form (the
/// base reads both the same, byte for byte).
fn in_settings_form(file: &Value) -> Value {
    let mut file = file.clone();
    for workspace in file
        .get_mut("workspaces")
        .and_then(Value::as_array_mut)
        .into_iter()
        .flatten()
    {
        if let Some(Value::Array(commands)) = workspace.get_mut("launch") {
            if let [one @ Value::Array(_)] = commands.as_slice() {
                let one = one.clone();
                workspace["launch"] = one;
            }
        }
    }
    file
}

/// Every vector the base accepts is written as it is (in Settings' form,
/// [`in_settings_form`]), and of every one it refuses, the part its first
/// problem names is left out: the base never reads from the utility
/// something it refuses.
#[test]
fn the_shared_vectors_are_written_as_the_base_accepts_them() {
    let vectors = vectors();
    assert!(vectors.len() > 50, "{}", vectors.len());
    let mut accepted = 0;
    for vector in &vectors {
        let name = vector["name"].as_str().unwrap();
        if vector["base_only"] == json!(true) {
            continue;
        }
        let file = &vector["file"];
        let output = written(file);
        let problems = vector["problems"].as_array().unwrap();
        match problems.first().and_then(Value::as_str) {
            None => {
                accepted += 1;
                assert_eq!(output, Some(in_settings_form(file)), "{name}");
            }
            Some(problem) => {
                // A part the file doesn't have (a layout's missing
                // margins): the part holding it.
                let mut path = problem_path(problem);
                while !path.is_empty() && at(Some(file), path).is_none() {
                    path = parent(path);
                }
                assert_ne!(
                    at(output.as_ref(), path),
                    at(Some(file), path),
                    "{name}: {path:?} is left out"
                );
            }
        }
    }
    assert!(accepted >= 15, "{accepted}");
}

/// `docs/special-workspaces-json-vectors.json`'s cases: how the shell
/// reads `special-workspaces.json`. The model keeps each case's
/// workspaces, by key, with the shown name; the icons are the shell's and
/// Settings' (its icon library), never this engine's.
#[test]
fn the_store_s_vectors_name_the_workspaces_as_the_shell_does() {
    let cases = doc("special-workspaces-json-vectors.json")["cases"]
        .as_array()
        .expect("a cases list")
        .clone();
    assert!(cases.len() >= 10, "{}", cases.len());
    for case in &cases {
        let name = case["name"].as_str().expect("a case name");
        let shown: Vec<Value> = Model::from_store(&case["file"])
            .map(|model| {
                model
                    .workspaces
                    .iter()
                    .map(|w| json!({ "key": w.name, "name": w.shown_label() }))
                    .collect()
            })
            .unwrap_or_default();
        let expected: Vec<Value> = case["shown"]
            .as_array()
            .expect("a shown list")
            .iter()
            .map(|w| json!({ "key": w["key"], "name": w["name"] }))
            .collect();
        assert_eq!(shown, expected, "{name}");
    }
}

/// A workspace whose margins the base refuses opens on the whole screen:
/// never a `layout = "margins"` with no margins.
#[test]
fn refused_margins_leave_no_margins_layout() {
    for vector in vectors() {
        let Some(output) = written(&vector["file"]) else {
            continue;
        };
        for workspace in output["workspaces"].as_array().into_iter().flatten() {
            let margins = workspace.get("margins").is_some();
            assert_eq!(
                workspace.get("layout") == Some(&json!("margins")),
                margins,
                "{}",
                vector["name"]
            );
        }
    }
}

/// A store at another version (a newer format) generates nothing; one
/// without `version` is this one.
#[test]
fn only_this_version_of_the_store_is_read() {
    assert_eq!(Model::from_store(&json!({ "version": 2 })), None);
    assert_eq!(Model::from_store(&json!({ "version": "1" })), None);
    assert_eq!(Model::from_store(&json!({})), Some(Model::default()));
    assert_eq!(
        Model::from_store(&json!({ "version": 1 })),
        Some(Model::default())
    );
}

// -- The data file ----------------------------------------------------------

fn model(store: Value) -> Model {
    Model::from_store(&store).expect("version 1")
}

fn term() -> Model {
    model(
        json!({ "version": 1, "workspaces": { "term": { "name": "Terminal", "launch": ["foot"] } } }),
    )
}

#[test]
fn the_output_is_exact_sorted_and_deterministic() {
    let m = model(json!({
        "version": 1,
        "animation": "left",
        "workspaces": {
            "zed": { "layout": "full", "icon": "terminal", "shortcut": "SUPER + Z" },
            "notes": {
                "name": "Notes \"x\" \\ ]]",
                "layout": "margins",
                "margins": { "top": 0.5, "right": 10.0, "bottom": 33.5, "left": 10 },
                "opacity": 90.0,
                "launch": ["foot", "-e", "it's $HOME"],
                "always": ["com.slack.Slack"]
            }
        }
    }));
    let text = lua::generate(&m, &no_apps);
    assert_eq!(
        text,
        "-- ~/.config/hypr/hyprnux/special-workspaces.lua — generated by Hyprnux Settings. Do not edit this file.\n\
         -- Change it in Settings › Desktop › Special workspaces.\n\
         return {\n    version = 1,\n    animation = \"left\",\n    workspaces = {\n        {\n            \
         name = \"notes\",\n            label = \"Notes \\\"x\\\" \\\\ ]]\",\n            layout = \"margins\",\n            \
         margins = { top = 0.5, right = 10, bottom = 33.5, left = 10 },\n            opacity = 90,\n            \
         launch = { \"foot\", \"-e\", \"it's $HOME\" },\n            always = { \"com.slack.Slack\" },\n        },\n        \
         {\n            name = \"zed\",\n            layout = \"full\",\n        },\n    },\n}\n"
    );
    assert!(
        !text.contains("icon") && !text.contains("shortcut"),
        "{text}"
    );
    assert_eq!(lua::generate(&m, &no_apps), text);
    assert_eq!(
        lua::generate(&Model::default(), &no_apps),
        format!("{}\n-- Change it in Settings › Desktop › Special workspaces.\nreturn {{\n    version = 1,\n}}\n", lua::MARKER)
    );
}

/// An empty command field is stored as `null`: no `launch` at all.
#[test]
fn a_null_launch_is_left_out() {
    let m = model(json!({ "workspaces": { "term": { "launch": null, "always": [] } } }));
    let text = lua::generate(&m, &no_apps);
    assert!(
        !text.contains("launch") && !text.contains("always"),
        "{text}"
    );
    assert!(text.contains("name = \"term\""), "{text}");
}

// -- The apps a workspace starts ---------------------------------------------

/// A Lua value `lua::launch_field` wrote, read back as JSON.
fn read_lua_value(text: &str) -> Value {
    let chars: Vec<char> = text.chars().collect();
    let mut at = 0;
    let value = lua_value(&chars, &mut at);
    skip_space(&chars, &mut at);
    assert_eq!(at, chars.len(), "nothing after the value: {text}");
    value
}

/// `docs/special-workspaces-launch-vectors.json`: every case starts its
/// `commands`, and the file says its `launch` field as `written` says:
/// the shared vectors' form, one command as its words, several as a list
/// of them.
#[test]
fn the_launch_vectors_are_started_and_written() {
    let vectors = doc("special-workspaces-launch-vectors.json");
    let apps = vectors["apps"]
        .as_object()
        .expect("the apps' words")
        .clone();
    let words_of = move |id: &str| -> Option<Vec<String>> {
        serde_json::from_value(apps.get(id)?.clone()).expect("words or null")
    };
    let cases = vectors["cases"].as_array().expect("a cases list");
    assert!(cases.len() >= 15, "{}", cases.len());
    for case in cases {
        let name = case["name"].as_str().expect("a case name");
        let model = model(json!({ "version": 1, "workspaces": { "term": case["workspace"] } }));
        let commands = model.workspaces[0].commands(&words_of);
        assert_eq!(json!(commands), case["commands"], "{name}");
        let file = read_lua(&lua::generate(&model, &words_of));
        let written = file["workspaces"][0].get("launch").cloned();
        assert_eq!(
            written.unwrap_or(Value::Null),
            case["written"],
            "{name}: the file"
        );
        assert_eq!(
            lua::launch_field(&commands)
                .as_deref()
                .map_or(Value::Null, read_lua_value),
            case["written"],
            "{name}: launch_field"
        );
    }
}

/// One command is written as its words, 2 to 8 as a list of commands;
/// past 8, only the first 8 (the base refuses a longer list whole).
#[test]
fn one_command_is_written_as_its_words_and_several_as_a_list_of_commands() {
    let m = model(json!({ "workspaces": {
        "one": { "apps": ["foot.desktop"] },
        "two": { "apps": ["foot.desktop", "btop.desktop"] },
        "nine": { "apps": ["a1", "a2", "a3", "a4", "a5", "a6", "a7", "a8"], "launch": ["htop"] }
    } }));
    let words_of = |id: &str| Some(vec![id.trim_end_matches(".desktop").to_string()]);
    let text = lua::generate(&m, &words_of);
    let launch: Vec<&str> = text
        .lines()
        .filter(|line| line.trim_start().starts_with("launch = "))
        .collect();
    assert_eq!(
        launch,
        [
            "            launch = { { \"a1\" }, { \"a2\" }, { \"a3\" }, { \"a4\" }, { \"a5\" }, \
             { \"a6\" }, { \"a7\" }, { \"a8\" } },",
            "            launch = { \"foot\" },",
            "            launch = { { \"foot\" }, { \"btop\" } },",
        ],
        "{text}"
    );
    // launch_field itself never writes more than 8.
    let nine: Vec<Vec<String>> = (1..=9).map(|i| vec![format!("p{i}")]).collect();
    let field = read_lua_value(&lua::launch_field(&nine).unwrap());
    assert_eq!(field, json!(nine[..8]));
    assert_eq!(lua::launch_field(&nine[..1]).as_deref(), Some("{ \"p1\" }"));
    assert_eq!(lua::launch_field(&[]), None);
}

/// A store from before the app list (`launch` alone) reads as that one
/// command, and its file is the very same bytes as before: nothing about
/// it has to change.
#[test]
fn a_store_from_before_the_app_list_writes_the_same_file() {
    let m = model(json!({ "version": 1, "workspaces": {
        "term": { "name": "Terminal", "launch": ["foot", "--app-id=term"] }
    } }));
    assert_eq!(m.workspaces[0].apps, Vec::<String>::new());
    assert_eq!(
        m.workspaces[0].commands(&no_apps),
        [vec!["foot".to_string(), "--app-id=term".to_string()]]
    );
    assert_eq!(
        lua::generate(&m, &no_apps),
        format!(
            "{}\n-- Change it in Settings › Desktop › Special workspaces.\nreturn {{\n    \
             version = 1,\n    workspaces = {{\n        {{\n            name = \"term\",\n            \
             label = \"Terminal\",\n            launch = {{ \"foot\", \"--app-id=term\" }},\n        \
             }},\n    }},\n}}\n",
            lua::MARKER
        )
    );
}

/// An app's words go through the rule a command is read with: words the
/// base would refuse (a control character, a program with a space) leave
/// the app out.
#[test]
fn an_app_s_words_the_base_would_refuse_leave_it_out() {
    let m = model(json!({ "workspaces": { "term": {
        "apps": ["spaced.desktop", "control.desktop", "fine.desktop"]
    } } }));
    let words_of = |id: &str| match id {
        "spaced.desktop" => Some(vec!["my app".to_string()]),
        "control.desktop" => Some(vec!["app".to_string(), "a\u{85}b".to_string()]),
        "fine.desktop" => Some(vec!["fine".to_string()]),
        _ => None,
    };
    assert_eq!(
        m.workspaces[0].commands(&words_of),
        [vec!["fine".to_string()]]
    );
}

/// A name of only whitespace counts as empty: the key is shown, and the
/// data file says so; any other name is kept as stored (the catalog's
/// half of this test stays in Settings).
#[test]
fn a_whitespace_name_shows_the_key() {
    let m = model(json!({ "workspaces": {
        "term": { "name": "   " },
        "pad": { "name": "  Notes  " },
        "tab": { "name": "\u{2003}\u{a0}" }
    } }));
    let shown: Vec<(&str, &str)> = m
        .workspaces
        .iter()
        .map(|w| (w.name.as_str(), w.shown_label()))
        .collect();
    assert_eq!(
        shown,
        [("pad", "  Notes  "), ("tab", "tab"), ("term", "term")]
    );
    let lua_text = lua::generate(&m, &no_apps);
    assert_eq!(lua_text.matches("label =").count(), 1, "{lua_text}");
    assert!(lua_text.contains("label = \"  Notes  \""), "{lua_text}");
}

/// No control character, ASCII's or Unicode's, reaches the file: a text
/// holding one is left out (the catalog's half stays in Settings).
#[test]
fn no_control_character_reaches_the_file() {
    let m = model(json!({ "workspaces": {
        "term": {
            "name": "a\u{1b}[31mb",
            "launch": ["foot", "a\u{85}b"],
            "always": ["x\u{0}", "kitty", "y\u{7f}", "z\u{9b}"]
        },
        "notes": { "name": "line\nbreak", "launch": ["sh\u{9}x"] }
    } }));
    let lua_text = lua::generate(&m, &no_apps);
    assert!(
        !lua_text.chars().any(|c| c.is_control() && c != '\n'),
        "{lua_text:?}"
    );
    assert!(
        !lua_text.contains("label") && !lua_text.contains("launch"),
        "{lua_text}"
    );
    assert!(lua_text.contains("always = { \"kitty\" }"), "{lua_text}");
}

#[test]
fn a_foreign_data_file_is_never_replaced() {
    let dir = test_dir("special-workspaces-lua-foreign");
    let path = lua::path(dir.path());
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    let marker_late = format!("\n{}\n", lua::MARKER);
    for foreign in ["return { version = 1 }\n", "", marker_late.as_str()] {
        std::fs::write(&path, foreign).unwrap();
        assert_eq!(
            lua::write(QA, &path, &term(), &no_apps, || true),
            Err(LuaError::ForeignFile(path.clone()))
        );
        assert_eq!(std::fs::read_to_string(&path).unwrap(), foreign);
    }
}

#[test]
fn the_data_file_is_written_only_with_the_base_and_only_on_change() {
    let dir = test_dir("special-workspaces-lua-write");
    let path = lua::path(dir.path());
    assert_eq!(
        lua::write(QA, &path, &term(), &no_apps, || false),
        Ok(WriteOutcome::NoBase)
    );
    assert!(!path.exists());
    assert_eq!(
        lua::write(QA, &path, &Model::default(), &no_apps, || true),
        Ok(WriteOutcome::Unchanged),
        "nothing to create"
    );
    assert!(!path.exists());
    assert_eq!(
        lua::write(QA, &path, &term(), &no_apps, || true),
        Ok(WriteOutcome::Written)
    );
    assert_eq!(
        std::fs::read_to_string(&path).unwrap(),
        lua::generate(&term(), &no_apps)
    );
    assert_eq!(
        lua::write(QA, &path, &term(), &no_apps, || true),
        Ok(WriteOutcome::Unchanged)
    );
    // Without the base even a file of ours is left byte for byte as it is.
    let before = std::fs::read(&path).unwrap();
    assert_eq!(
        lua::write(QA, &path, &Model::default(), &no_apps, || false),
        Ok(WriteOutcome::NoBase)
    );
    assert_eq!(std::fs::read(&path).unwrap(), before);
    // With it, the change is written.
    assert_eq!(
        lua::write(QA, &path, &Model::default(), &no_apps, || true),
        Ok(WriteOutcome::Written)
    );
    assert_eq!(
        lua::write(FileWriter::Refuse, &path, &term(), &no_apps, || panic!(
            "not asked"
        )),
        Err(LuaError::Update(UpdateError::Refused(path.clone())))
    );
}

// -- The apply ----------------------------------------------------------------

/// Seams over `config`, with `compositor` and the base's presence `base`.
fn seams(config: &Path, compositor: Compositor, base: bool) -> Seams {
    Seams {
        writer: QA,
        config_home: Some(config.to_path_buf()),
        compositor: Arc::new(compositor),
        base: Arc::new(move || base),
    }
}

/// A fake compositor that reloads.
fn fixture() -> Compositor {
    Compositor::fixture(PathBuf::new(), true)
}

/// The store's workspaces `workspaces`, at this version.
fn store(workspaces: Value) -> Model {
    model(json!({ "version": 1, "workspaces": workspaces }))
}

/// A changed file gets one reload; an unchanged one none, unless the last
/// reload failed.
#[test]
fn a_changed_file_reloads_once_and_an_unchanged_one_only_when_due() {
    let dir = test_dir("special-workspaces-apply");
    let s = seams(dir.path(), fixture(), true);
    let report = apply(&s, &term(), &no_apps, false);
    assert_eq!(report.lua, Ok(WriteOutcome::Written));
    assert_eq!(report.reload, Some(Ok(())));
    assert_eq!(report.problem(), None);
    assert_eq!(s.compositor.reload_count(), 1);

    let report = apply(&s, &term(), &no_apps, false);
    assert_eq!(report.lua, Ok(WriteOutcome::Unchanged));
    assert_eq!(report.reload, None);
    assert_eq!(s.compositor.reload_count(), 1);

    let report = apply(&s, &term(), &no_apps, true);
    assert_eq!(report.reload, Some(Ok(())));
    assert_eq!(s.compositor.reload_count(), 2);
}

/// A reload that failed shows.
#[test]
fn a_failed_reload_is_a_problem() {
    let dir = test_dir("special-workspaces-reload-failed");
    let s = seams(dir.path(), Compositor::Refuse, true);
    let report = apply(&s, &store(json!({ "term": {} })), &no_apps, false);
    assert_eq!(report.lua, Ok(WriteOutcome::Written));
    assert!(matches!(report.reload, Some(Err(_))));
    assert_eq!(report.problem(), Some(Problem::ReloadFailed));
}

/// A reload still due after a failed one is asked by no apply whose write
/// failed (Settings then keeps it due); once the file is there and
/// unchanged, the due reload is asked.
#[test]
fn a_failed_write_asks_no_reload() {
    let dir = test_dir("special-workspaces-reload-due");
    let config = dir.path();
    let s = seams(config, fixture(), true);
    let model = store(json!({ "term": {} }));

    // The data file can't be written (its folder is a file).
    let blocker = config.join("hypr");
    std::fs::write(&blocker, "").unwrap();
    let report = apply(&s, &model, &no_apps, true);
    assert_eq!(report.problem(), Some(Problem::WriteFailed));
    assert_eq!(report.reload, None);
    assert_eq!(s.compositor.reload_count(), 0);

    // The file is there and unchanged: the due reload is asked.
    std::fs::remove_file(&blocker).unwrap();
    let path = lua::path(config);
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(&path, lua::generate(&model, &no_apps)).unwrap();
    let report = apply(&s, &model, &no_apps, true);
    assert_eq!(report.lua, Ok(WriteOutcome::Unchanged));
    assert_eq!(report.reload, Some(Ok(())));
    assert_eq!(s.compositor.reload_count(), 1);
}

/// A foreign data file is the problem, left as it is, and reloads nothing.
#[test]
fn a_foreign_data_file_is_the_problem() {
    let dir = test_dir("special-workspaces-foreign-problem");
    let s = seams(dir.path(), fixture(), true);
    let path = lua::path(dir.path());
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(&path, "return {}\n").unwrap();
    let report = apply(&s, &store(json!({ "term": {} })), &no_apps, false);
    assert_eq!(report.problem(), Some(Problem::ForeignFile));
    assert_eq!(std::fs::read_to_string(&path).unwrap(), "return {}\n");
    assert_eq!(s.compositor.reload_count(), 0);
}

/// No home: the file has no place.
#[test]
fn no_home_is_the_problem() {
    let s = Seams {
        config_home: None,
        ..seams(Path::new("/nonexistent"), fixture(), true)
    };
    let report = apply(&s, &term(), &no_apps, false);
    assert_eq!(report.problem(), Some(Problem::NoHome));
    assert_eq!(report.reload, None);
}

/// Without the Hyprnux base, Hyprland doesn't read the file: while the
/// store holds a workspace, `problem` says so before any problem of the
/// file (a foreign one too), and a file of ours is left as it is (the
/// start-up reconcile brings it in line once the base is back). With no
/// workspace there is nothing to say.
#[test]
fn without_the_base_the_problem_says_nothing_reaches_hyprland() {
    let dir = test_dir("special-workspaces-no-base");
    let config = dir.path();
    let without = seams(config, fixture(), false);
    let animation = model(json!({ "version": 1, "animation": "top" }));
    assert_eq!(
        apply(&without, &animation, &no_apps, false).problem(),
        None,
        "no workspace: nothing unapplied"
    );
    let root = store(json!({ "term": {} }));
    assert_eq!(
        apply(&without, &root, &no_apps, false).problem(),
        Some(Problem::NoBase)
    );
    let path = lua::path(config);
    assert!(!path.exists(), "not created without the base");

    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(&path, "return {}\n").unwrap();
    assert_eq!(
        apply(&without, &root, &no_apps, false).problem(),
        Some(Problem::NoBase),
        "first"
    );
    // No workspace left: nothing to say, and the file isn't looked at.
    assert_eq!(
        apply(&without, &store(json!({})), &no_apps, false).problem(),
        None
    );
    assert_eq!(std::fs::read_to_string(&path).unwrap(), "return {}\n");

    std::fs::remove_file(&path).unwrap();
    let with = seams(config, fixture(), true);
    assert_eq!(apply(&with, &root, &no_apps, false).problem(), None);
    assert!(path.exists(), "created once the base is there");
}

/// Without the base a marked file already there is neither rewritten nor
/// reloaded, `retry_reload` included; with the base it is rewritten only
/// if it changes.
#[test]
fn without_the_base_a_marked_file_is_neither_rewritten_nor_reloaded() {
    let dir = test_dir("special-workspaces-no-base-marked");
    let config = dir.path();
    let path = lua::path(config);
    let with = seams(config, fixture(), true);
    assert_eq!(
        apply(&with, &term(), &no_apps, false).lua,
        Ok(WriteOutcome::Written)
    );
    let before = std::fs::read(&path).unwrap();

    let without = seams(config, fixture(), false);
    for retry in [false, true] {
        let report = apply(&without, &store(json!({ "other": {} })), &no_apps, retry);
        assert_eq!(report.lua, Ok(WriteOutcome::NoBase));
        assert_eq!(report.reload, None);
    }
    assert_eq!(
        std::fs::read(&path).unwrap(),
        before,
        "byte for byte as it was"
    );
    assert_eq!(without.compositor.reload_count(), 0);

    let changed = apply(&with, &store(json!({ "other": {} })), &no_apps, false);
    assert_eq!(changed.lua, Ok(WriteOutcome::Written));
    assert_eq!(with.compositor.reload_count(), 2);
    let again = apply(&with, &store(json!({ "other": {} })), &no_apps, false);
    assert_eq!(again.lua, Ok(WriteOutcome::Unchanged));
    assert_eq!(with.compositor.reload_count(), 2, "reloaded on change only");
}

/// The codes a manifest condition compares (`problem`), one per problem.
/// The `match` has no catch-all arm: a new problem must be given its code
/// here, and added to the list below it.
#[test]
fn the_problems_keep_their_codes() {
    let expected = |problem: Problem| match problem {
        Problem::NoBase => "noBase",
        Problem::ForeignFile => "foreignFile",
        Problem::WriteFailed => "writeFailed",
        Problem::NoHome => "noHome",
        Problem::ReloadFailed => "reloadFailed",
    };
    let all = [
        Problem::NoBase,
        Problem::ForeignFile,
        Problem::WriteFailed,
        Problem::NoHome,
        Problem::ReloadFailed,
    ];
    for problem in all {
        assert_eq!(problem.code(), expected(problem), "{problem:?}");
    }
    assert_eq!(
        all.map(Problem::code),
        [
            "noBase",
            "foreignFile",
            "writeFailed",
            "noHome",
            "reloadFailed"
        ]
    );
}

// -- The new account's starter files --------------------------------------

/// A file of `hyprnux-configs/skel/`, what `/etc/skel` gives a new account.
fn skel(path: &str) -> String {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../skel")
        .join(path);
    std::fs::read_to_string(&path).expect("hyprnux-configs is in the checkout")
}

/// A new account gets the Terminal workspace's store with the file
/// generated from it, byte for byte: its first sync rewrites nothing and
/// reloads nothing.
#[test]
fn the_skel_file_is_what_the_utility_generates_from_the_skel_store() {
    let store: Value =
        serde_json::from_str(&skel("hyprnux/special-workspaces.json")).expect("the store is JSON");
    let model = Model::from_store(&store).expect("the store is version 1");
    assert_eq!(
        lua::generate(&model, &no_apps),
        skel("hypr/hyprnux/special-workspaces.lua")
    );
}

/// A new account's store has the Terminal workspace alone, and its
/// shortcuts catalog has one action, `terminal`, the toggle of that
/// workspace.
#[test]
fn the_skel_store_and_catalog_hold_the_terminal_alone() {
    let store: Value =
        serde_json::from_str(&skel("hyprnux/special-workspaces.json")).expect("the store is JSON");
    assert_eq!(store["version"], json!(1));
    let names: Vec<&String> = store["workspaces"]
        .as_object()
        .expect("the workspaces are keyed by name")
        .keys()
        .collect();
    assert_eq!(names, ["terminal"]);
    assert_eq!(store["workspaces"]["terminal"]["name"], json!("Terminal"));

    let catalog: Value =
        serde_json::from_str(&skel("hyprnux/shortcuts.d/hyprnux-special-workspaces.json"))
            .expect("the catalog is JSON");
    assert_eq!(catalog["source"], json!("hyprnux-special-workspaces"));
    let actions = catalog["actions"].as_array().expect("the actions");
    assert_eq!(actions.len(), 1, "{actions:?}");
    assert_eq!(actions[0]["id"], json!("terminal"));
    assert_eq!(actions[0]["label"], json!("Terminal"));
}

// -- The commands -----------------------------------------------------------

fn words(args: &[&str]) -> Vec<String> {
    args.iter().map(|arg| arg.to_string()).collect()
}

/// The store Settings saved under `config`.
fn save_store(config: &Path, store: &Value) {
    std::fs::create_dir_all(config.join("hyprnux")).unwrap();
    std::fs::write(config.join("hyprnux").join(STORE_FILE), store.to_string()).unwrap();
}

#[test]
fn the_commands_parse_their_options_once_each() {
    assert_eq!(parse_ok(&["state"]), Command::State);
    assert_eq!(
        parse_ok(&["sync"]),
        Command::Sync {
            retry_reload: false,
            apps: None
        }
    );
    let Command::Sync { retry_reload, apps } = parse_ok(&[
        "sync",
        "--apps",
        r#"{"foot.desktop": ["/usr/bin/foot"], "gone.desktop": null, "odd.desktop": [1]}"#,
        "--retry-reload",
    ]) else {
        panic!("a sync");
    };
    assert!(retry_reload);
    let apps = apps.expect("--apps given");
    assert_eq!(
        apps.get("foot.desktop"),
        Some(&Some(vec!["/usr/bin/foot".to_string()]))
    );
    assert_eq!(apps.get("gone.desktop"), Some(&None));
    assert_eq!(apps.get("odd.desktop"), Some(&None), "not words");
    for bad in [
        &["state", "extra"][..],
        &["sync", "--retry-reload", "--retry-reload"],
        &["sync", "--apps"],
        &["sync", "--apps", "[]"],
        &["sync", "--apps", "not json"],
        &["sync", "--apps", "{}", "--apps", "{}"],
        &["sync", "--whole"],
        &["take-back"],
        &[],
    ] {
        assert!(command::parse(&words(bad)).is_err(), "{bad:?}");
    }
}

fn parse_ok(args: &[&str]) -> Command {
    command::parse(&words(args)).expect("a command")
}

fn sync(session: &InputSession, apps: Option<&str>) -> Value {
    let mut args = vec!["sync"];
    if let Some(apps) = apps {
        args.extend(["--apps", apps]);
    }
    command::run(parse_ok(&args), session)
}

/// In a session with the base: the store read from disk, the file
/// written with the apps' words Settings gave (an app the base would
/// refuse left out), one reload; then nothing more to do.
#[test]
fn sync_writes_the_file_from_the_store_and_reloads() {
    let dir = test_dir("special-workspaces-sync");
    let config = dir.path();
    save_store(
        config,
        &json!({ "version": 1, "workspaces": { "term": {
            "name": "Terminal", "apps": ["foot.desktop", "bad.desktop", "gone.desktop"]
        } } }),
    );
    let session = session(config, fake(&[]), None);
    let apps = r#"{"foot.desktop": ["/usr/bin/foot"], "bad.desktop": ["my app"]}"#;
    let answer = sync(&session, Some(apps));
    let path = lua::path(config);
    assert_eq!(
        answer,
        json!({
            "version": 1,
            "inSession": true,
            "file": { "path": path.display().to_string(), "exists": true, "foreign": false },
            "outcome": { "error": null, "lua": "written", "problem": null, "reload": { "error": null } },
        })
    );
    let text = std::fs::read_to_string(&path).unwrap();
    assert!(text.contains("launch = { \"/usr/bin/foot\" },"), "{text}");
    assert_eq!(session.compositor.reload_count(), 1);

    let answer = sync(&session, Some(apps));
    assert_eq!(answer["outcome"]["lua"], json!("unchanged"));
    assert_eq!(answer["outcome"]["reload"], json!(null));
    assert_eq!(session.compositor.reload_count(), 1);
    assert_eq!(
        command::run(Command::State, &session),
        json!({ "version": 1, "inSession": true,
                "file": { "path": path.display().to_string(), "exists": true, "foreign": false } })
    );
}

/// What keeps a sync from applying is its `error`, and nothing is
/// written: a store at another version, one listing an app without
/// `--apps`, one that isn't JSON, a refused session.
#[test]
fn a_sync_that_cannot_apply_says_why_and_writes_nothing() {
    let dir = test_dir("special-workspaces-sync-errors");
    let config = dir.path();
    let session = session(config, fake(&[]), None);
    let path = lua::path(config);
    let cases = [
        (
            json!({ "version": 2, "workspaces": { "term": {} } }),
            "otherVersion",
        ),
        (
            json!({ "version": 1, "workspaces": { "term": { "apps": ["foot.desktop"] } } }),
            "appsUnknown",
        ),
    ];
    for (store, error) in cases {
        save_store(config, &store);
        let answer = sync(&session, None);
        assert_eq!(answer["outcome"]["error"], json!(error));
        assert_eq!(answer["outcome"]["lua"], json!(null));
        assert!(!path.exists(), "{error}");
    }
    std::fs::write(config.join("hyprnux").join(STORE_FILE), "[").unwrap();
    assert_eq!(
        sync(&session, Some("{}"))["outcome"]["error"],
        json!("invalidJson")
    );
    assert_eq!(session.compositor.reload_count(), 0);

    let refused = InputSession::of(crate::session::Session {
        compositor: Compositor::Refuse,
        paths: None,
        shortcuts_dirs: Vec::new(),
    });
    let answer = sync(&refused, Some("{}"));
    assert_eq!(answer["outcome"]["error"], json!("refused"));
    assert_eq!(answer["file"], json!(null));
}

/// Outside a Hyprland session the file has no place: nothing written,
/// nothing reloaded, and the workspaces don't reach Hyprland.
#[test]
fn outside_a_session_nothing_is_written() {
    let dir = test_dir("special-workspaces-sync-outside");
    let config = dir.path();
    save_store(
        config,
        &json!({ "version": 1, "workspaces": { "term": {} } }),
    );
    let outside = session(
        config,
        Compositor::fixture(PathBuf::new(), true).with_commands(FixtureCommands {
            no_hyprland: true,
            ..FixtureCommands::default()
        }),
        None,
    );
    let answer = sync(&outside, None);
    assert_eq!(answer["inSession"], json!(false));
    assert_eq!(answer["file"], json!(null));
    assert_eq!(answer["outcome"]["problem"], json!("noBase"));
    assert_eq!(answer["outcome"]["lua"], json!(null));
    assert!(!lua::path(config).exists());
    assert_eq!(outside.compositor.reload_count(), 0);
    assert!(outside.compositor.command_log().is_empty());
}
