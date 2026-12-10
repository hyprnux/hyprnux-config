//! The `provider` command: protocol 1 of the Hyprnux settings standard
//! (`hyprnux-settings-provider`) for the format `hyprnux-keybinds`, the
//! bytes of `~/.config/hyprnux/keybinds.json`. Settings saves its
//! Shortcuts page through it: it reads the file, asks for the edited
//! bytes, checks the round-trip laws, and writes them itself.
//!
//! One key per entry of the file:
//!
//! - `bind.<id>`: a `binds[]` entry, as an object whose `id` is `<id>`;
//! - `override.<source>/<id>`: `overrides[source][id]`, a list of combos
//!   or `false`;
//! - `disabled.<modmask>:<key>`: the `disabled[]` entry of that combo
//!   (`<key>` lowercased, Hyprland's own identity of a combo), as an
//!   object.
//!
//! A value is taken only in the exact form `get` gives back (so what is
//! set reads back the same, law 2). An edit keeps every other entry where
//! it is; a new bind or disabled combo goes last. The bytes are the file
//! as Settings always wrote it: `serde_json`'s pretty form, unknown
//! top-level fields kept. A file of another `version`, or that is not
//! JSON, is refused (`accepts` says no, the other operations fail): it is
//! never overwritten.

use std::collections::BTreeMap;

use hyprnux_settings_provider::{Accepted, Edit, ErrorCode, Handler, Hello, Op, WireError};
use serde::de::DeserializeOwned;
use serde::Serialize;
use serde_json::Value;

use crate::model::{Bind, DisabledCombo, KeybindsFile, Override, CURRENT_VERSION};

/// The format id of `keybinds.json`.
pub const FORMAT: &str = "hyprnux-keybinds";

/// Answers Settings on standard input and output until it closes them.
pub fn serve_stdio() -> Result<(), String> {
    let stdin = std::io::stdin();
    let stdout = std::io::stdout();
    hyprnux_settings_provider::serve(stdin.lock(), stdout.lock(), &mut Keybinds)
        .map_err(|fault| fault.to_string())
}

/// The handler: it keeps nothing between requests.
pub struct Keybinds;

/// One key of the format.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Key {
    Bind(String),
    Override { source: String, id: String },
    Disabled { modmask: u32, key: String },
}

impl Key {
    fn parse(text: &str) -> Option<Self> {
        if let Some(id) = text.strip_prefix("bind.") {
            return (!id.is_empty()).then(|| Self::Bind(id.to_string()));
        }
        if let Some(rest) = text.strip_prefix("override.") {
            let (source, id) = rest.split_once('/')?;
            return (!source.is_empty() && !id.is_empty()).then(|| Self::Override {
                source: source.to_string(),
                id: id.to_string(),
            });
        }
        let rest = text.strip_prefix("disabled.")?;
        let (modmask_text, key) = rest.split_once(':')?;
        let modmask: u32 = modmask_text.parse().ok()?;
        // A modmask in its decimal form only, and a key in its lowercase
        // one: one key per combo.
        let canonical = modmask.to_string() == modmask_text && key == key.to_lowercase();
        (canonical && !key.is_empty()).then(|| Self::Disabled {
            modmask,
            key: key.to_string(),
        })
    }

    fn of_bind(bind: &Bind) -> String {
        format!("bind.{}", bind.id)
    }

    fn of_override(source: &str, id: &str) -> String {
        format!("override.{source}/{id}")
    }

    fn of_disabled(entry: &DisabledCombo) -> String {
        format!("disabled.{}:{}", entry.modmask, entry.key.to_lowercase())
    }

    /// Whether `entry` is the disabled combo `modmask`/`key` names.
    fn names(modmask: u32, key: &str, entry: &DisabledCombo) -> bool {
        entry.modmask == modmask && entry.key.to_lowercase() == key
    }
}

fn unparsable(message: impl Into<String>) -> WireError {
    WireError::new(ErrorCode::FormatUnparsable, message)
}

/// The file `bytes` hold (`None`: no file yet, the empty one).
fn read(bytes: Option<&[u8]>) -> Result<KeybindsFile, WireError> {
    let Some(bytes) = bytes else {
        return Ok(KeybindsFile::default());
    };
    let file: KeybindsFile = serde_json::from_slice(bytes)
        .map_err(|e| unparsable(format!("keybinds.json is not readable: {e}")))?;
    if file.version != CURRENT_VERSION {
        return Err(unparsable(format!(
            "keybinds.json has version {}, not {CURRENT_VERSION}",
            file.version
        )));
    }
    Ok(file)
}

/// The bytes Settings always wrote for `file`.
fn write(file: &KeybindsFile) -> Vec<u8> {
    serde_json::to_vec_pretty(file).expect("a KeybindsFile always serializes")
}

fn value_of<T: Serialize>(entry: &T) -> Value {
    serde_json::to_value(entry).expect("an entry always serializes")
}

/// `key`'s value in `file`, `None` when absent (or when `key` is not a key
/// of this format: no such entry can exist).
fn get_one(file: &KeybindsFile, key: &str) -> Option<Value> {
    match Key::parse(key)? {
        Key::Bind(id) => file.binds.iter().find(|b| b.id == id).map(value_of),
        Key::Override { source, id } => file.override_for(&source, &id).map(value_of),
        Key::Disabled { modmask, key } => file
            .disabled
            .iter()
            .find(|d| Key::names(modmask, &key, d))
            .map(value_of),
    }
}

/// `value` as a `T`, only when that is exactly how `get` would give it
/// back.
fn exact<T: Serialize + DeserializeOwned>(key: &str, value: &Value) -> Result<T, WireError> {
    let invalid =
        || WireError::new(ErrorCode::ValueInvalid, "not an entry of keybinds.json").with_key(key);
    let entry: T = serde_json::from_value(value.clone()).map_err(|_| invalid())?;
    if &value_of(&entry) != value {
        return Err(invalid());
    }
    Ok(entry)
}

fn apply_one(file: &mut KeybindsFile, edit: &Edit) -> Result<(), WireError> {
    let text = edit.key();
    let key = Key::parse(text).ok_or_else(|| {
        WireError::new(ErrorCode::KeyInvalid, "not a key of keybinds.json").with_key(text)
    })?;
    let value = match edit {
        Edit::Set { value, .. } => Some(value),
        Edit::Delete { .. } => None,
    };
    let mismatch =
        || WireError::new(ErrorCode::ValueInvalid, "the entry is not the key's").with_key(text);
    match key {
        Key::Bind(id) => match value {
            Some(value) => {
                let bind: Bind = exact(text, value)?;
                if bind.id != id {
                    return Err(mismatch());
                }
                match file.binds.iter_mut().find(|b| b.id == id) {
                    Some(slot) => *slot = bind,
                    None => file.binds.push(bind),
                }
            }
            None => file.binds.retain(|b| b.id != id),
        },
        Key::Override { source, id } => match value {
            Some(value) => {
                // `true` reads as off but is never written back as such.
                let entry: Override = exact(text, value)?;
                file.overrides.entry(source).or_default().insert(id, entry);
            }
            None => {
                if let Some(map) = file.overrides.get_mut(&source) {
                    map.remove(&id);
                    if map.is_empty() {
                        file.overrides.remove(&source);
                    }
                }
            }
        },
        Key::Disabled { modmask, key } => {
            let same = |d: &DisabledCombo| Key::names(modmask, &key, d);
            match value {
                Some(value) => {
                    let entry: DisabledCombo = exact(text, value)?;
                    if !same(&entry) {
                        return Err(mismatch());
                    }
                    match file.disabled.iter_mut().find(|d| same(d)) {
                        Some(slot) => *slot = entry,
                        None => file.disabled.push(entry),
                    }
                }
                None => file.disabled.retain(|d| !same(d)),
            }
        }
    }
    Ok(())
}

/// Every key `file` holds, once each: its binds, its overrides, its
/// disabled combos (a hand-edited file may repeat an id or a combo; the
/// first entry is the key's).
fn keys(file: &KeybindsFile) -> Vec<String> {
    let binds = file.binds.iter().map(Key::of_bind);
    let overrides = file
        .overrides
        .iter()
        .flat_map(|(source, actions)| actions.keys().map(move |id| Key::of_override(source, id)));
    let disabled = file.disabled.iter().map(Key::of_disabled);
    let mut seen = std::collections::HashSet::new();
    binds
        .chain(overrides)
        .chain(disabled)
        .filter(|key| seen.insert(key.clone()))
        .collect()
}

impl Handler for Keybinds {
    fn hello(&self) -> Hello {
        Hello {
            protocol: u64::from(hyprnux_settings_provider::PROTOCOL),
            name: env!("CARGO_PKG_NAME").to_string(),
            version: env!("CARGO_PKG_VERSION").to_string(),
            formats: vec![FORMAT.to_string()],
            ops: vec![Op::Accepts, Op::Get, Op::List, Op::Apply],
            preserves_comments: false,
        }
    }

    fn accepts(
        &mut self,
        _format: &str,
        _options: &Value,
        bytes: Option<&[u8]>,
    ) -> Result<Accepted, WireError> {
        Ok(match read(bytes) {
            Ok(_) => Accepted {
                ok: true,
                reason: None,
            },
            Err(error) => Accepted {
                ok: false,
                reason: Some(error.message),
            },
        })
    }

    fn get(
        &mut self,
        _format: &str,
        _options: &Value,
        bytes: Option<&[u8]>,
        keys: &[String],
    ) -> Result<BTreeMap<String, Option<Value>>, WireError> {
        let file = read(bytes)?;
        Ok(keys
            .iter()
            .map(|key| (key.clone(), get_one(&file, key)))
            .collect())
    }

    fn list(
        &mut self,
        _format: &str,
        _options: &Value,
        bytes: Option<&[u8]>,
    ) -> Result<Vec<String>, WireError> {
        Ok(keys(&read(bytes)?))
    }

    fn apply(
        &mut self,
        _format: &str,
        _options: &Value,
        bytes: Option<&[u8]>,
        edits: &[Edit],
    ) -> Result<Vec<u8>, WireError> {
        let mut file = read(bytes)?;
        for edit in edits {
            apply_one(&mut file, edit)?;
        }
        Ok(write(&file))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{Action, RemovedBind};
    use serde_json::json;

    const NO_OPTIONS: Value = Value::Null;

    fn sample() -> KeybindsFile {
        let mut file = KeybindsFile::default();
        file.binds.push(Bind {
            id: "b1".to_string(),
            keys: "SUPER + ALT + F".to_string(),
            name: "Firefox".to_string(),
            enabled: true,
            action: Action::App {
                app: "firefox.desktop".to_string(),
            },
        });
        file.binds.push(Bind {
            id: "b2".to_string(),
            keys: "SUPER + T".to_string(),
            name: "Term".to_string(),
            enabled: false,
            action: Action::Command {
                command: "foot".to_string(),
            },
        });
        file.overrides.insert(
            "hyprnux-shell".to_string(),
            [
                ("launcher".to_string(), Override::Off),
                (
                    "overview".to_string(),
                    Override::Combos(vec!["SUPER + TAB".to_string()]),
                ),
            ]
            .into(),
        );
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "Q".to_string(),
            removed: vec![RemovedBind {
                description: "Window: Close".to_string(),
                submap: String::new(),
            }],
        });
        file.extra.insert("future".to_string(), json!({"a": 1}));
        file
    }

    fn get(bytes: &[u8], key: &str) -> Option<Value> {
        Keybinds
            .get(FORMAT, &NO_OPTIONS, Some(bytes), &[key.to_string()])
            .unwrap()
            .remove(key)
            .flatten()
    }

    fn list(bytes: &[u8]) -> Vec<String> {
        Keybinds.list(FORMAT, &NO_OPTIONS, Some(bytes)).unwrap()
    }

    fn apply(bytes: Option<&[u8]>, edits: &[Edit]) -> Result<Vec<u8>, WireError> {
        Keybinds.apply(FORMAT, &NO_OPTIONS, bytes, edits)
    }

    fn set(key: &str, value: Value) -> Edit {
        Edit::Set {
            key: key.to_string(),
            value,
        }
    }

    fn delete(key: &str) -> Edit {
        Edit::Delete {
            key: key.to_string(),
        }
    }

    /// Laws 2 and 3 (spec 8.2), as Settings checks them after an apply:
    /// each edit's key reads back what was set (nothing after a delete),
    /// every other key of `before` reads the same.
    fn check_laws(before: &[u8], edits: &[Edit], after: &[u8]) {
        for edit in edits {
            match edit {
                Edit::Set { key, value } => assert_eq!(get(after, key).as_ref(), Some(value)),
                Edit::Delete { key } => assert_eq!(get(after, key), None),
            }
        }
        for key in list(before) {
            if edits.iter().any(|edit| edit.key() == key) {
                continue;
            }
            assert_eq!(get(before, &key), get(after, &key), "{key}");
        }
    }

    #[test]
    fn the_bytes_are_the_ones_settings_always_wrote() {
        let file = sample();
        let bytes = serde_json::to_vec_pretty(&file).unwrap();
        assert_eq!(apply(Some(&bytes), &[]).unwrap(), bytes);
        assert_eq!(
            apply(None, &[]).unwrap(),
            serde_json::to_vec_pretty(&KeybindsFile::default()).unwrap()
        );
    }

    #[test]
    fn every_entry_has_its_key() {
        let bytes = write(&sample());
        assert_eq!(
            list(&bytes),
            [
                "bind.b1",
                "bind.b2",
                "override.hyprnux-shell/launcher",
                "override.hyprnux-shell/overview",
                "disabled.64:q"
            ]
        );
        assert_eq!(
            get(&bytes, "override.hyprnux-shell/launcher"),
            Some(json!(false))
        );
        assert_eq!(
            get(&bytes, "override.hyprnux-shell/overview"),
            Some(json!(["SUPER + TAB"]))
        );
        assert_eq!(
            get(&bytes, "bind.b2").unwrap()["action"],
            json!({"type": "command", "command": "foot"})
        );
        assert_eq!(get(&bytes, "disabled.64:q").unwrap()["key"], json!("Q"));
        for absent in [
            "bind.b9",
            "override.x/y",
            "disabled.64:w",
            "version",
            "disabled.064:q",
            "disabled.64:Q",
        ] {
            assert_eq!(get(&bytes, absent), None, "{absent}");
        }
    }

    /// Law 1 (GetPut): setting every key to the value it reads leaves the
    /// bytes as they are.
    #[test]
    fn setting_every_key_to_its_value_changes_nothing() {
        let bytes = write(&sample());
        let edits: Vec<Edit> = list(&bytes)
            .iter()
            .map(|key| set(key, get(&bytes, key).unwrap()))
            .collect();
        assert_eq!(apply(Some(&bytes), &edits).unwrap(), bytes);
    }

    #[test]
    fn edits_keep_the_laws_and_every_other_entry_in_place() {
        let before = write(&sample());
        let new_bind = json!({"id": "b3", "keys": "SUPER + E", "name": "Files",
            "enabled": true, "action": {"type": "catalog", "source": "hyprnux-configs", "id": "files"}});
        let edits = [
            set(
                "bind.b1",
                json!({"id": "b1", "keys": "SUPER + B", "name": "Firefox",
                "enabled": false, "action": {"type": "app", "app": "firefox.desktop"}}),
            ),
            set("bind.b3", new_bind),
            delete("bind.b2"),
            set(
                "override.hyprnux-configs/browser",
                json!(["SUPER + W", "SUPER + ALT + W"]),
            ),
            delete("override.hyprnux-shell/launcher"),
            set(
                "disabled.8:return",
                json!({"modmask": 8, "key": "Return", "removed": []}),
            ),
            delete("disabled.64:q"),
        ];
        let after = apply(Some(&before), &edits).unwrap();
        check_laws(&before, &edits, &after);
        let file: KeybindsFile = serde_json::from_slice(&after).unwrap();
        let ids: Vec<&str> = file.binds.iter().map(|b| b.id.as_str()).collect();
        assert_eq!(ids, ["b1", "b3"], "b1 kept its place, b3 went last");
        assert_eq!(file.extra.get("future"), Some(&json!({"a": 1})));
        assert_eq!(
            list(&after).last().map(String::as_str),
            Some("disabled.8:return")
        );
    }

    #[test]
    fn a_value_not_in_the_exact_form_get_gives_is_refused() {
        let bytes = write(&sample());
        let refused = [
            // `enabled` would read back `true`.
            set(
                "bind.b1",
                json!({"id": "b1", "keys": "K", "name": "N", "action": {"type": "app", "app": "a"}}),
            ),
            // Another bind's id.
            set(
                "bind.b1",
                json!({"id": "b2", "keys": "K", "name": "N", "enabled": true, "action": {"type": "app", "app": "a"}}),
            ),
            // `true` would read back `false`.
            set("override.a/b", json!(true)),
            set("override.a/b", json!("SUPER + A")),
            // Another combo.
            set(
                "disabled.64:q",
                json!({"modmask": 64, "key": "W", "removed": []}),
            ),
            // `removed` would read back `[]`.
            set("disabled.64:w", json!({"modmask": 64, "key": "w"})),
        ];
        for edit in refused {
            let error = apply(Some(&bytes), std::slice::from_ref(&edit)).unwrap_err();
            assert_eq!(error.code, ErrorCode::ValueInvalid, "{edit:?}");
            assert_eq!(error.key.as_deref(), Some(edit.key()));
        }
        for key in [
            "version",
            "bind.",
            "override.a",
            "override./b",
            "disabled.x:q",
            "disabled.64:",
            "disabled.64:Q",
        ] {
            let error = apply(Some(&bytes), &[delete(key)]).unwrap_err();
            assert_eq!(error.code, ErrorCode::KeyInvalid, "{key}");
        }
    }

    #[test]
    fn a_file_it_cannot_read_is_refused_and_never_rewritten() {
        for bytes in [&b"{ not json"[..], br#"{"version": 2, "binds": []}"#] {
            let accepted = Keybinds.accepts(FORMAT, &NO_OPTIONS, Some(bytes)).unwrap();
            assert!(!accepted.ok && accepted.reason.is_some());
            let error = apply(Some(bytes), &[delete("bind.b1")]).unwrap_err();
            assert_eq!(error.code, ErrorCode::FormatUnparsable);
            assert!(Keybinds.list(FORMAT, &NO_OPTIONS, Some(bytes)).is_err());
        }
        assert!(Keybinds.accepts(FORMAT, &NO_OPTIONS, None).unwrap().ok);
    }

    #[test]
    fn hello_names_the_format_and_the_four_operations() {
        let hello = Keybinds.hello();
        assert_eq!(hello.protocol, 1);
        assert_eq!(hello.formats, [FORMAT]);
        assert_eq!(hello.ops, [Op::Accepts, Op::Get, Op::List, Op::Apply]);
        assert!(hyprnux_settings_provider::check_format(FORMAT));
    }

    #[test]
    fn a_repeated_entry_is_listed_once() {
        let mut file = sample();
        file.binds.push(file.binds[0].clone());
        file.disabled.push(DisabledCombo {
            modmask: 64,
            key: "q".to_string(),
            removed: Vec::new(),
        });
        let bytes = write(&file);
        assert_eq!(list(&bytes), list(&write(&sample())));
        assert_eq!(get(&bytes, "disabled.64:q").unwrap()["key"], json!("Q"));
    }

    /// Every field the expected answer gives is in the answer with that
    /// value; an array holds every element it lists (the standard's own
    /// comparison, `hyprnux-settings-provider`'s `tests/vectors.rs`).
    fn holds(found: &Value, expected: &Value) -> bool {
        match (found, expected) {
            (Value::Object(found), Value::Object(expected)) => expected
                .iter()
                .all(|(key, value)| found.get(key).is_some_and(|f| holds(f, value))),
            (Value::Array(found), Value::Array(expected)) => expected
                .iter()
                .all(|value| found.iter().any(|f| holds(f, value))),
            _ => found == expected,
        }
    }

    /// The standard's conformance lines
    /// (`docs/standard/examples/provider-protocol/conformance.json`), with
    /// this provider's format in place of their `myfmt`.
    #[test]
    fn the_published_conformance_lines_hold() {
        let Some(path) =
            crate::testing::standard_file("examples/provider-protocol/conformance.json")
        else {
            return;
        };
        let text = std::fs::read_to_string(&path).unwrap();
        let conformance: Value = serde_json::from_str(&text).unwrap();
        let mine = |text: &str| text.replace("myfmt", FORMAT);
        let cases = conformance["cases"].as_array().unwrap();
        let input: String = cases
            .iter()
            .map(|case| format!("{}\n", mine(case["request"].as_str().unwrap())))
            .collect();
        let mut output = Vec::new();
        hyprnux_settings_provider::serve(input.as_bytes(), &mut output, &mut Keybinds).unwrap();
        let answers: Vec<Value> = String::from_utf8(output)
            .unwrap()
            .lines()
            .map(|line| serde_json::from_str(line).unwrap())
            .collect();
        assert_eq!(answers.len(), cases.len());
        for (case, answer) in cases.iter().zip(&answers) {
            let expected: Value = serde_json::from_str(&mine(&case["answer"].to_string())).unwrap();
            assert!(holds(answer, &expected), "{}: {answer}", case["name"]);
        }
    }
}
