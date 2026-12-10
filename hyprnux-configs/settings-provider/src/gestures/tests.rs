//! The gestures engine: its file, its keys, its callers (Settings'
//! `gestures/tests.rs`, the tests of what the utility took over; the
//! form's halves and the page's tests stay in Settings).

use std::path::{Path, PathBuf};

use serde_json::{json, Value};

use super::lua::{self, generate, read_apply_reply, ApplyReply, GesturesLua, MARKER};
use super::model::{self, Action, Direction, Gesture, Mods};
use super::*;
use crate::compositor::{Compositor, FixtureCommands};
use crate::input_session::tests::{fake, session};
use crate::input_session::{InputSession, STORE_FILE};
use crate::testing::test_dir;

/// The writer the tests write their temporary folders with: the
/// utility's `FileWriter` has no QA instance (Settings' `Real(Qa)`).
const QA: FileWriter = FileWriter::Real;

fn command(text: &str) -> Gesture {
    Gesture::new(3, Direction::Down, Action::Command(text.to_string()))
}

/// A command is a quoted string in the file, never code: one holding `"`
/// and `\` comes back the same from Lua (loaded as text, with an empty
/// environment); one holding a line break, a NUL or any other control
/// character (the C1 ones included) is refused before anything is
/// written, and the form says so.
#[test]
fn a_command_is_a_quoted_string_never_code() {
    let tricky = "notify-send \"hi\" \\ ok') os.exit(1) --";
    let lua = GesturesLua {
        list: Some(vec![command(tricky)]),
        options: Vec::new(),
    };
    let text = generate(&lua).unwrap();
    assert!(text.starts_with(&format!("{MARKER}\n")), "{text}");
    assert!(
        text.contains(r#"command = "notify-send \"hi\" \\ ok') os.exit(1) --" }"#),
        "{text}"
    );
    match lua_interpreter() {
        None => eprintln!(
            "SKIPPED the Lua part of a_command_is_a_quoted_string_never_code: no Lua 5.4/5.5"
        ),
        Some(bin) => {
            let dir = test_dir("gestures-quoted");
            let file = dir.path().join("gestures.lua");
            std::fs::write(&file, &text).unwrap();
            let out = std::process::Command::new(bin)
                .arg("-e")
                .arg(
                    "local t = assert(loadfile(os.getenv('GESTURES_FILE'), 't', {}))(); \
                     io.write(t.version, '|', t.gestures[1].command)",
                )
                .env("GESTURES_FILE", &file)
                .stdin(std::process::Stdio::null())
                .output()
                .unwrap();
            assert!(out.status.success(), "{out:?}");
            assert_eq!(String::from_utf8_lossy(&out.stdout), format!("1|{tricky}"));
        }
    }
    for bad in ["echo a\nrm -rf ~", "echo a\0b", "echo a\u{85}b"] {
        let lua = GesturesLua {
            list: Some(vec![command(bad)]),
            options: Vec::new(),
        };
        assert!(generate(&lua).is_err(), "{bad:?}");
        let dir = test_dir("gestures-refused");
        let path = lua::path(dir.path());
        assert!(matches!(
            lua::write(QA, &path, &lua, || true),
            Err(lua::LuaError::NotData(_))
        ));
        assert!(!path.exists());
    }
}

/// A workspace name or a command holding a C1 control character (U+0085)
/// is refused by the model and by the form, as the writer's literals
/// refuse it: it is never stored.
#[test]
fn a_c1_control_character_is_refused_in_a_text() {
    assert!(model::text_ok("echo ab", 512));
    assert!(!model::text_ok("echo a\u{85}b", 512));
    assert!(!model::text_ok("echo a\u{7f}b", 512));
    for (action, key) in [("special", "workspace"), ("command", "command")] {
        let entry = json!({
            "fingers": 3, "direction": "down", "action": action, key: "a\u{85}b",
        });
        assert!(model::parse_entry(&entry, None).is_err(), "{action}");
    }
}

/// A Lua 5.4 or 5.5 interpreter, `None` without one.
fn lua_interpreter() -> Option<&'static str> {
    ["lua5.5", "lua5.4", "lua"].into_iter().find(|bin| {
        std::process::Command::new(bin)
            .arg("-v")
            .output()
            .is_ok_and(|out| {
                let version = String::from_utf8_lossy(&out.stdout);
                version.starts_with("Lua 5.5") || version.starts_with("Lua 5.4")
            })
    })
}

/// The file holds only what changed: no list and every option at its
/// default is no file at all; an option out of its bounds is left to the
/// base; a parameter the action doesn't use is never written.
#[test]
fn the_file_holds_only_what_changed() {
    let defaults = json!({ "swipe": { "distance": 700, "invert": true } });
    assert!(GesturesLua::from_store(&defaults, None).is_empty());
    let changed =
        json!({ "swipe": { "distance": 300, "cancel_ratio": 7 }, "close_max_timeout": 500 });
    let text = generate(&GesturesLua::from_store(&changed, None)).unwrap();
    assert!(
        text.ends_with(
            "return {\n    version = 1,\n    swipe = {\n        distance = 300,\n    },\n    close_max_timeout = 500,\n}\n"
        ),
        "{text}"
    );
    assert!(lua::default_written("gestures.swipe.distance", &json!(700)));
    assert!(!lua::default_written(
        "gestures.swipe.distance",
        &json!(300)
    ));
    assert!(!lua::default_written("gestures.list", &json!([])));
    let empty = generate(&GesturesLua {
        list: Some(Vec::new()),
        options: Vec::new(),
    })
    .unwrap();
    assert!(empty.contains("    gestures = {},\n"), "{empty}");
    let mut moved = Gesture::new(3, Direction::Any, Action::Move);
    moved.scale = Some(1.5);
    let entry = lua::entry_literal(&moved).unwrap();
    assert_eq!(
        entry,
        "{ fingers = 3, direction = \"any\", action = \"move\", scale = 1.5 }"
    );
}

/// `apply()`'s answer: exactly `ok`, its problems one per line, no
/// `apply()` (a reload), and anything else shown as it came.
#[test]
fn the_apply_answer_is_read_strictly() {
    assert_eq!(read_apply_reply("ok"), ApplyReply::Ok);
    assert_eq!(read_apply_reply("ok\n"), ApplyReply::Ok);
    assert_eq!(
        read_apply_reply("hyprnux-settings: no apply"),
        ApplyReply::Absent
    );
    assert_eq!(
        read_apply_reply(
            "hyprnux-settings: problems\ngestures[2]: duplicate; skipped\n\nx\u{1b}y\n"
        ),
        ApplyReply::Problems(vec![
            "gestures[2]: duplicate; skipped".to_string(),
            "x?y".to_string()
        ])
    );
    for other in [
        "OK",
        " ok",
        "unknown request",
        "",
        "hyprnux-settings: problems\n",
    ] {
        assert!(
            matches!(read_apply_reply(other), ApplyReply::Unexpected(_)),
            "{other:?}"
        );
    }
    assert_eq!(
        read_apply_reply("hyprnux-settings: error boom"),
        ApplyReply::Unexpected("boom".to_string())
    );
    assert!(
        !lua::APPLY_CHUNK.contains('\n'),
        "one line, no value of the person's"
    );
}

/// The keys: `custom.<option>` only for an option of the file (Settings'
/// `the_keys_and_actions_follow_their_rules`, its keys half; the actions
/// are the page's).
#[test]
fn the_keys_follow_their_rules() {
    for key in [
        "problem",
        "problems",
        "custom",
        "custom.swipe.distance",
        "custom.close_max_timeout",
        "changed",
        "hasClose",
        "noShell",
        "shortcutOff",
        "drag.pending",
        "gestures",
        "drag.affected",
        "shortcuts",
        "workspaces",
    ] {
        assert!(check_key(key).is_ok(), "{key}");
    }
    for key in ["custom.swipe", "custom.list", "list", "custom."] {
        assert!(check_key(key).is_err(), "{key}");
    }
}

/// Every control of `sections`, sub-pages' included, in order.
fn collect<'a>(sections: &'a Value, out: &mut Vec<&'a Value>) {
    for section in sections.as_array().into_iter().flatten() {
        for control in section["controls"].as_array().into_iter().flatten() {
            out.push(control);
            collect(&control["sections"], out);
        }
    }
}

/// The `(source, key)` pairs a condition or `nameFrom` names.
fn sourced(value: &Value) -> Vec<(String, String)> {
    let mut out = Vec::new();
    match value {
        Value::Object(fields) => {
            if let (Some(source), Some(key)) = (
                fields.get("source").and_then(Value::as_str),
                fields.get("key").and_then(Value::as_str),
            ) {
                out.push((source.to_string(), key.to_string()));
            }
            for field in fields.values() {
                out.extend(sourced(field));
            }
        }
        Value::Array(items) => items.iter().for_each(|item| out.extend(sourced(item))),
        _ => {}
    }
    out
}

/// Whether the source `source` of a page serves `key`; a source this
/// crate does not serve is not judged here.
fn serves(source: &str, key: &str) -> bool {
    match source {
        "gestures" => check_key(key).is_ok(),
        "pointing" => crate::pointing::check_key(key).is_ok(),
        _ => true,
    }
}

/// The Gestures page and the source agree: every key the page asks of the
/// `gestures` source (or of the `pointing` one) in a control, a condition
/// or a `nameFrom` is a key the source serves; each option of the file is
/// on the page with its default and the notice of a person's file right
/// after it; the drag choice is the pointing table's.
#[test]
fn the_page_and_the_source_agree() {
    let path = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../settings.d/hyprnux-configs/pointing/gestures.json");
    let text = std::fs::read_to_string(&path).expect("the Gestures page ships");
    let page: Value = serde_json::from_str(&text).expect("the page is JSON");
    assert_eq!(page["id"], json!("gestures"));
    let mut controls = Vec::new();
    collect(&page["sections"], &mut controls);

    for control in &controls {
        let source = control["source"].as_str();
        if let (Some(source), Some(key)) = (source, control["key"].as_str()) {
            assert!(serves(source, key), "{source}: {key}");
        }
        for name in ["condition", "nameFrom"] {
            for (source, key) in sourced(&control[name]) {
                assert!(serves(&source, &key), "{name}: {source}: {key}");
            }
        }
    }
    assert!(
        controls
            .iter()
            .any(|control| control["type"] == json!("list")
                && control["source"] == json!("gestures")
                && control["key"] == json!(keys::LIST)),
        "the page lists the gestures of the source"
    );

    for option in lua::OPTIONS {
        let key = format!("gestures.{}", option.key);
        let at = controls
            .iter()
            .position(|control| control["key"] == json!(key) && control.get("source").is_none())
            .unwrap_or_else(|| panic!("{key} is on the page"));
        assert_eq!(controls[at]["default"], option.default_value(), "{key}");
        assert!(lua::option_of_key(&key).is_some(), "{key}");
        let notice = controls
            .get(at + 1)
            .unwrap_or_else(|| panic!("{key}: the notice is missing"));
        let custom = format!("custom.{}", option.key);
        assert_eq!(notice["type"], json!("info"), "{key}");
        assert_eq!(
            notice["nameFrom"],
            json!({ "source": "gestures", "key": custom }),
            "{key}"
        );
        assert_eq!(
            notice["condition"],
            json!({ "source": "gestures", "key": custom, "ne": null }),
            "{key}"
        );
        assert!(check_key(&custom).is_ok(), "{custom}");
    }

    // The drag choice is a setting of the pointing table.
    let drag_key = "input.touchpad.drag_3fg";
    let (drag, below) = crate::pointing::settings::setting_of_key(drag_key)
        .unwrap_or_else(|| panic!("{drag_key} is a setting of the pointing table"));
    assert_eq!(below, "");
    let crate::pointing::settings::Kind::Integer { min, max } = drag.kind else {
        panic!("{drag_key} is a whole number");
    };
    let control = controls
        .iter()
        .find(|control| control["key"] == json!(drag_key))
        .unwrap_or_else(|| panic!("{drag_key} is on the page"));
    assert_eq!(control["default"].as_f64(), drag.default_json().as_f64());
    let offered: Vec<i64> = control["options"]
        .as_array()
        .expect("the drag choice's options")
        .iter()
        .filter_map(|option| option["value"].as_i64())
        .collect();
    assert_eq!(offered, (min..=max).collect::<Vec<_>>());
}

/// What the person's files do: their own `custom.lua` calling
/// `hl.gesture` is named before a package's, and each option of the file
/// it sets is named; a package's file is found in name order.
#[test]
fn the_callers_name_the_files_that_add_gestures() {
    let dir = test_dir("gestures-callers");
    let hypr = dir.path().join("hypr");
    std::fs::create_dir_all(&hypr).unwrap();
    std::fs::write(
        hypr.join("custom.lua"),
        "hl.config({ gestures = { workspace_swipe_distance = 300 } })\n\
         hl.gesture({ fingers = 3, direction = \"up\", action = \"close\" })\n",
    )
    .unwrap();
    let scan = crate::pointing::custom::scan(&hypr);
    let callers = Callers::of(&scan, || Some("package.lua".to_string()));
    assert_eq!(callers.gestures.as_deref(), Some("custom.lua"));
    assert_eq!(
        callers.options,
        [("swipe.distance", "custom.lua".to_string())]
    );
    std::fs::write(hypr.join("custom.lua"), "-- nothing\n").unwrap();
    let scan = crate::pointing::custom::scan(&hypr);
    assert_eq!(
        Callers::of(&scan, || Some("package.lua".to_string())).gestures,
        Some("package.lua".to_string())
    );

    let packages = dir.path().join("hyprland.d");
    std::fs::create_dir_all(&packages).unwrap();
    std::fs::write(packages.join("a.lua"), "hl.config({})\n").unwrap();
    std::fs::write(
        packages.join("b.lua"),
        "hl.gesture({ fingers = 4, direction = \"down\", action = \"close\" })\n",
    )
    .unwrap();
    std::fs::write(packages.join("c.txt"), "hl.gesture({})\n").unwrap();
    let found =
        crate::pointing::custom::gesture_caller_in(&[dir.path().join("absent"), packages.clone()]);
    assert_eq!(found, Some(packages.join("b.lua").display().to_string()));
}

/// A gesture's modifiers are the base's words, in its order.
#[test]
fn the_modifiers_are_the_base_s_words() {
    let mods = Mods::NONE.with("SHIFT").with("SUPER");
    assert_eq!(mods.text(), "SUPER SHIFT");
    assert_eq!(Mods::parse(""), Some(Mods::NONE));
    assert_eq!(Mods::parse("SUPER SHIFT"), Some(mods));
    assert_eq!(Mods::parse("SUPER  SHIFT"), None);
    assert_eq!(Mods::parse("SUPER SUPER"), None);
}

/// Hyprnux's defaults follow the axis of the desktops, as
/// `docs/gesture-vectors.json` has them: 3 fingers change desktop along
/// the axis (the other swipe of 3 fingers scrolls the columns on a vertical
/// axis, and does nothing on a horizontal one), the pinch is full screen,
/// 4 fingers any way move the window. The old defaults are gone: no 3-finger
/// move, no 4-finger desktop swipe, no launcher swipe.
#[test]
fn the_defaults_follow_the_axis_of_the_desktops() {
    let words = |vertical: bool| -> Vec<String> {
        model::defaults(vertical)
            .iter()
            .map(|gesture| {
                format!(
                    "{} {} {}",
                    gesture.fingers,
                    gesture.direction.word(),
                    gesture.action.word()
                )
            })
            .collect()
    };
    assert_eq!(
        words(false),
        ["3 horizontal workspace", "3 pinch fullscreen", "4 any move"]
    );
    assert_eq!(
        words(true),
        [
            "3 vertical workspace",
            "3 horizontal scroll_move",
            "3 pinch fullscreen",
            "4 any move"
        ]
    );
    for vertical in [false, true] {
        let list = model::defaults(vertical);
        assert_eq!(model::sorted(&list), list, "in the base's order");
        assert_eq!(model::defaults_known(None, vertical), list);
        let nothing_known = |_: &str| false;
        assert_eq!(
            model::defaults_known(Some(&nothing_known), vertical),
            list,
            "no default runs a shortcut: none depends on the session's"
        );
        assert!(
            model::conflicts(&list, model::Touchpad::default())
                .iter()
                .flatten()
                .all(|conflict| !conflict.blocks()),
            "a default list is never refused"
        );
        for gesture in &list {
            assert!(!matches!(gesture.action, Action::Shortcut(_)), "{vertical}");
            assert_ne!(
                (gesture.fingers, gesture.direction),
                (3, Direction::Any),
                "no 3-finger move"
            );
            assert_ne!(
                (gesture.fingers, gesture.direction),
                (4, Direction::Horizontal),
                "no 4-finger desktop swipe"
            );
        }
        // No list in the store: the file carries none, the base's defaults
        // for the axis apply; the list only stands for the conflicts.
        assert!(matches!(
            super::command::content_of(&json!({}), &[], model::Touchpad::default(), vertical),
            Content::File(_)
        ));
    }
}

// -- The `gestures` commands over the fake compositor: the tests
// Settings ran over its recorded session, through `command::run` as
// `main` runs it. --

/// A session over `dir` whose `apply()` answers `answer`, the base loaded.
fn gestures_session(dir: &Path, answer: &str) -> InputSession {
    session(dir, fake(&[("hyprnux.gestures.apply", answer)]), None)
}

/// Settings' save of the `hyprland` store, its `gestures` object `root`.
fn save_store(dir: &Path, root: Value) {
    let path = dir.join("hyprnux").join(STORE_FILE);
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(path, json!({ "gestures": root }).to_string()).unwrap();
}

/// The store's `gestures` object holding `list`.
fn root(list: &[Gesture]) -> Value {
    json!({ "list": list.iter().map(|g| Value::Object(g.to_entry())).collect::<Vec<_>>() })
}

/// `gestures <args>` over `session`: its answer.
fn run_gestures(session: &InputSession, args: &[&str]) -> Value {
    let args: Vec<String> = args.iter().map(|arg| arg.to_string()).collect();
    super::command::run(
        super::command::parse(&args).expect("a gestures command"),
        session,
    )
}

/// The commands run so far: `reload`, `repl <chunk>`…
fn commands(session: &InputSession) -> Vec<String> {
    session
        .compositor
        .command_log()
        .iter()
        .map(|argv| {
            assert_eq!(argv[0], HYPRCTL);
            argv[1..].join(" ")
        })
        .collect()
}

fn applies(session: &InputSession) -> usize {
    let chunk = format!("repl {}", lua::APPLY_CHUNK);
    commands(session).iter().filter(|c| **c == chunk).count()
}

fn reloads(session: &InputSession) -> usize {
    commands(session).iter().filter(|c| *c == "reload").count()
}

/// An edit to the list, once saved: `gestures sync` writes the file, then
/// `apply()` in the session, no reload; the same content again runs
/// nothing; `apply()`'s problems are shown; a session without `apply()`
/// gets one reload.
#[test]
fn an_edit_is_applied_once_saved() {
    let dir = test_dir("gestures-apply");
    let path = lua::path(dir.path());
    let gestures = gestures_session(dir.path(), "ok");
    save_store(dir.path(), json!({}));
    let synced = run_gestures(&gestures, &["sync"]);
    assert!(!path.exists(), "nothing changed: no file");
    assert_eq!(synced["outcome"]["lua"], "unchanged");
    assert_eq!(
        commands(&gestures),
        [format!("repl {}", crate::hypr_session::BASE_LUA)],
        "only the base asked"
    );

    let list = vec![Gesture::new(3, Direction::Up, Action::Close)];
    save_store(dir.path(), root(&list));
    let synced = run_gestures(&gestures, &["sync"]);
    assert!(std::fs::read_to_string(&path)
        .unwrap()
        .contains("{ fingers = 3, direction = \"up\", action = \"close\" }"));
    assert_eq!((applies(&gestures), reloads(&gestures)), (1, 0));
    assert_eq!(synced["outcome"]["lua"], "written");
    assert_eq!(synced["outcome"]["problem"], Value::Null);
    assert_eq!(synced["outcome"]["session"], json!({ "kind": "applied" }));
    assert_eq!(synced["file"]["exists"], true);

    let synced = run_gestures(&gestures, &["sync"]);
    assert_eq!(applies(&gestures), 1, "unchanged: nothing run");
    assert_eq!(synced["outcome"]["lua"], "unchanged");
    assert_eq!(synced["outcome"]["session"], Value::Null);
    // The last reload failed: the session is told again, file unchanged.
    run_gestures(&gestures, &["sync", "--retry-reload"]);
    assert_eq!((applies(&gestures), reloads(&gestures)), (2, 0));

    let dir = test_dir("gestures-refused-apply");
    let refused = gestures_session(
        dir.path(),
        "hyprnux-settings: problems\ngestures[1].action: expected …; skipped",
    );
    save_store(dir.path(), root(&list));
    let synced = run_gestures(&refused, &["sync"]);
    assert_eq!(synced["outcome"]["problem"], "refused");
    assert_eq!(
        synced["outcome"]["problems"],
        json!(["gestures[1].action: expected …; skipped"])
    );

    let dir = test_dir("gestures-no-apply");
    let no_apply = gestures_session(dir.path(), "hyprnux-settings: no apply");
    save_store(dir.path(), root(&list));
    let synced = run_gestures(&no_apply, &["sync"]);
    assert_eq!((applies(&no_apply), reloads(&no_apply)), (1, 1));
    assert_eq!(synced["outcome"]["problem"], Value::Null);
    assert_eq!(
        synced["outcome"]["session"],
        json!({ "kind": "reloaded", "error": null })
    );
}

/// A file of the person's (or a package's) calling `hl.gesture`: `state`
/// says so, with the options it sets, and an apply is one reload, never
/// `apply()`.
#[test]
fn a_file_calling_hl_gesture_gets_one_reload() {
    let dir = test_dir("gestures-caller");
    let hypr = dir.path().join("hypr");
    std::fs::create_dir_all(&hypr).unwrap();
    std::fs::write(
        hypr.join("custom.lua"),
        "hl.config({ gestures = { workspace_swipe_distance = 300 } })\n\
         hl.gesture({ fingers = 3, direction = \"up\", action = \"close\" })\n",
    )
    .unwrap();
    let gestures = gestures_session(dir.path(), "ok");
    let state = run_gestures(&gestures, &["state"]);
    assert_eq!(state["callers"]["gestures"], json!("custom.lua"));
    assert_eq!(
        state["callers"]["options"],
        json!({ "swipe.distance": "custom.lua" })
    );
    assert_eq!(state["callers"]["options"]["swipe.invert"], Value::Null);
    assert!(state.get("outcome").is_none(), "state has no outcome");
    save_store(
        dir.path(),
        root(&[Gesture::new(4, Direction::Down, Action::Close)]),
    );
    run_gestures(&gestures, &["sync"]);
    assert_eq!((applies(&gestures), reloads(&gestures)), (0, 1));
}

/// Without the base a marked `gestures.lua` already there is neither
/// rewritten nor reloaded nor applied, `--retry-reload` included; with the
/// base it is rewritten only when the store changes it.
#[test]
fn without_the_base_a_marked_gestures_file_is_left_alone() {
    let dir = test_dir("gestures-no-base-marked");
    let path = lua::path(dir.path());
    let with = gestures_session(dir.path(), "ok");
    save_store(
        dir.path(),
        root(&[Gesture::new(3, Direction::Up, Action::Close)]),
    );
    assert_eq!(run_gestures(&with, &["sync"])["outcome"]["lua"], "written");
    let before = std::fs::read(&path).unwrap();

    save_store(
        dir.path(),
        root(&[Gesture::new(4, Direction::Up, Action::Close)]),
    );
    let without = session(dir.path(), fake(&[("hyprnux.lib ~= nil", "false")]), None);
    for args in [&["sync"][..], &["sync", "--retry-reload"]] {
        let synced = run_gestures(&without, args);
        assert_eq!(synced["outcome"]["lua"], "noBase", "{args:?}");
        assert_eq!(synced["outcome"]["session"], Value::Null, "{args:?}");
    }
    assert_eq!(std::fs::read(&path).unwrap(), before, "byte for byte");
    assert_eq!((applies(&without), reloads(&without)), (0, 0));

    assert_eq!(run_gestures(&with, &["sync"])["outcome"]["lua"], "written");
    assert_ne!(std::fs::read(&path).unwrap(), before);
    assert_eq!(
        run_gestures(&with, &["sync"])["outcome"]["lua"],
        "unchanged"
    );
}

/// Two enabled gestures on the same fingers, direction and modifiers:
/// nothing is written (Hyprland would refuse the second), nothing run but
/// the base's question, and the outcome says why.
#[test]
fn a_duplicate_is_never_written() {
    let dir = test_dir("gestures-duplicate");
    let path = lua::path(dir.path());
    let list = vec![
        Gesture::new(3, Direction::Up, Action::Close),
        Gesture::new(3, Direction::Up, Action::Fullscreen { maximize: false }),
    ];
    assert_eq!(
        super::command::content_of(&root(&list), &[], model::Touchpad::default(), false),
        Content::Duplicate
    );
    let gestures = gestures_session(dir.path(), "ok");
    save_store(dir.path(), root(&list));
    let synced = run_gestures(&gestures, &["sync"]);
    assert!(!path.exists());
    assert_eq!(synced["outcome"]["problem"], "duplicate");
    assert_eq!(synced["outcome"]["lua"], Value::Null);
    assert_eq!((applies(&gestures), reloads(&gestures)), (0, 0));
}

/// Outside a Hyprland session nothing has a place and nothing runs; a
/// refused session reads no store; a wrong command is a usage error.
#[test]
fn the_gestures_commands_outside_a_session_and_their_words() {
    let dir = test_dir("gestures-outside");
    save_store(
        dir.path(),
        root(&[Gesture::new(3, Direction::Up, Action::Close)]),
    );
    let outside = session(
        dir.path(),
        Compositor::fixture(PathBuf::new(), true).with_commands(FixtureCommands {
            no_hyprland: true,
            ..FixtureCommands::default()
        }),
        None,
    );
    let synced = run_gestures(&outside, &["sync"]);
    assert_eq!(synced["inSession"], false);
    assert_eq!(synced["file"], Value::Null);
    assert!(!lua::path(dir.path()).exists());
    assert!(outside.compositor.command_log().is_empty());

    let refused = InputSession::of(crate::session::Session {
        compositor: Compositor::Refuse,
        paths: None,
        shortcuts_dirs: Vec::new(),
    });
    let synced = run_gestures(&refused, &["sync"]);
    assert_eq!(synced["outcome"]["error"], "refused");
    assert_eq!(synced["inSession"], false);

    let parse = |args: &[&str]| {
        super::command::parse(&args.iter().map(|arg| arg.to_string()).collect::<Vec<_>>())
    };
    assert_eq!(parse(&["state"]), Ok(super::command::Command::State));
    assert_eq!(
        parse(&["sync", "--retry-reload"]),
        Ok(super::command::Command::Sync { retry_reload: true })
    );
    for wrong in [
        &[][..],
        &["nope"],
        &["state", "extra"],
        &["sync", "--nope"],
        &["sync", "--retry-reload", "--retry-reload"],
    ] {
        assert!(parse(wrong).is_err(), "{wrong:?}");
    }
}
