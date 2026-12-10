//! `hyprctl binds -j`, parsed leniently: unknown JSON fields
//! are ignored (serde's default when a struct has no `deny_unknown_fields`),
//! and a missing field takes its own default rather than failing the parse.
//! Every bind Settings itself ever sees is Lua (`dispatcher: "__lua"`), so a
//! bind's actual action can't be read back from it — only its combo, submap
//! and description. `dispatcher`/`arg` are kept for one thing only: [`enrich`].
//!
//! # Physical-key binds
//!
//! Hyprland's JSON never says which key a Lua `code:NN` bind is on: it
//! reports `"key": ""` and `"keycode": 0`. The plain `hyprctl binds` prints
//! the key string as written instead (`key: SUPER + code:87`), and the Lua
//! registry ref in `arg` is the same in both outputs and unique per bind.
//! [`parse_text`] reads that plain output, strictly (it is compositor
//! output: anything off the exact block shape rejects the whole text), and
//! [`enrich`] fills `key` with `code:N` for each bind the two outputs agree
//! on. A bind they don't agree on, or whose `arg` isn't unique, keeps its
//! empty key: no guessing. A legacy (hyprlang) `code:` bind reports its
//! `keycode` in the JSON; [`parse`] reads that directly.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};

/// One live Hyprland keybind, as `hyprctl binds -j` reports it (and as a
/// debug fixture's session file keeps it).
#[derive(Debug, Clone, PartialEq, Eq, Default, Deserialize, Serialize)]
pub struct LiveBind {
    #[serde(default)]
    pub modmask: u32,
    /// The key token as spelled (`"c"`, `"Return"`, `"XF86AudioMute"`,
    /// `"mouse:272"`…), `code:N` for a physical-key bind once [`parse`] or
    /// [`enrich`] could tell which key; empty while unknown.
    #[serde(default)]
    pub key: String,
    #[serde(default)]
    pub keycode: u32,
    #[serde(default)]
    pub submap: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub mouse: bool,
    #[serde(default)]
    pub release: bool,
    #[serde(default)]
    pub non_consuming: bool,
    #[serde(default)]
    pub catch_all: bool,
    /// `__lua` for a Lua bind; only [`enrich`] reads it.
    #[serde(default)]
    pub dispatcher: String,
    /// A Lua bind's registry ref (unique per bind); only [`enrich`] reads
    /// it.
    #[serde(default)]
    pub arg: String,
}

/// The submaps the Hyprnux base builds *after* Settings' `keybinds.lua`
/// runs, so its `hl.unbind` lines never reach them. The one place this is
/// known; it follows the base's load order,
/// `hyprland/hyprland.lua`: `hyprnux/keybinds` is
/// a `gen` file of the `settings` phase (layer 4), and `hyprnux-tour` is
/// built by `defaults/binds/tour.lua` in the `policies` phase that follows
/// it. Every other submap counts as reached: `virtual-machine` is built at
/// layer 1 (`defaults/binds/submaps.lua`, through `defaults/binds`), a
/// package's or the machine's at layers 2–3. A submap of the user's own
/// `custom.lua` (layer 5) isn't reached either, but Settings can't tell it
/// apart, so it is taken as reached: a warning too many, never one missing.
pub const SUBMAPS_BUILT_AFTER_SETTINGS: &[&str] = &["hyprnux-tour"];

impl LiveBind {
    /// Whether this bind lives in the main submap (`""`): the only binds
    /// the Shortcuts page shows as rows, or a turn-off records (same rule
    /// as the shell's cheatsheet, `hyprnux-shell`'s `ShortcutsBinds.mjs`).
    pub fn in_main_submap(&self) -> bool {
        self.submap.is_empty()
    }

    /// Whether Settings' `hl.unbind` of this bind's combo removes it.
    /// Hyprland's `hl.unbind` removes the combo in every submap, but only
    /// from the binds made before it runs (see
    /// [`SUBMAPS_BUILT_AFTER_SETTINGS`]).
    pub fn reached_by_settings_unbind(&self) -> bool {
        !SUBMAPS_BUILT_AFTER_SETTINGS.contains(&self.submap.as_str())
    }

    /// Whether this bind carries a real description — the `main` vs
    /// `other` split reads this, not
    /// `description.is_empty()` directly, so the rule has one name.
    pub fn has_description(&self) -> bool {
        !self.description.is_empty()
    }

    /// This bind's [`super::combo::Combo`], `None` while its key is unknown
    /// (an empty `key`).
    pub fn combo(&self) -> Option<super::combo::Combo> {
        super::combo::Combo::from_live(self.modmask, &self.key)
    }
}

/// Parses `hyprctl binds -j`'s stdout. `Err` only when the reply isn't
/// even a JSON array (a genuinely broken reply, or `hyprctl` itself
/// failing) — a malformed *entry* can't happen, since every field of
/// [`LiveBind`] takes its own default, so a successful parse never
/// partially drops binds. A bind with an empty `key` and a `keycode` (the
/// legacy shape of a `code:` bind) gets `key = "code:<keycode>"`.
pub fn parse(json: &str) -> Result<Vec<LiveBind>, serde_json::Error> {
    let mut binds: Vec<LiveBind> = serde_json::from_str(json)?;
    for bind in &mut binds {
        if bind.key.is_empty() && bind.keycode != 0 {
            bind.key = format!("code:{}", bind.keycode);
        }
    }
    Ok(binds)
}

/// The dispatcher Hyprland reports for every Lua bind.
const LUA_DISPATCHER: &str = "__lua";

/// Above this, the plain `hyprctl binds` text is not read at all (a real
/// session prints well under 100 KiB).
pub const MAX_TEXT_BYTES: usize = 4 * 1024 * 1024;

/// One block of the plain `hyprctl binds` output.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TextBind {
    pub modmask: u32,
    pub submap: String,
    /// The key as Hyprland prints it: the bind's key, or for a bind with
    /// none (a Lua `code:` bind) the whole key string as written
    /// (`SUPER + code:87`).
    pub key: String,
    pub keycode: u32,
    pub description: String,
    pub dispatcher: String,
    pub arg: String,
}

/// The field lines of one block, in Hyprland's order (`HyprCtl.cpp`
/// `bindsRequest`).
const TEXT_FIELDS: [&str; 8] = [
    "modmask",
    "submap",
    "key",
    "keycode",
    "catchall",
    "description",
    "dispatcher",
    "arg",
];

/// Parses the plain `hyprctl binds` output, strictly: each block is a
/// `bind` line (with Hyprland's flag letters, in its order), the eight
/// tab-indented fields in their order, and a blank line. `None` for
/// anything else, the whole text rejected: a description holding a line
/// break, say, could otherwise pass for a block of its own.
pub fn parse_text(text: &str) -> Option<Vec<TextBind>> {
    if text.len() > MAX_TEXT_BYTES {
        return None;
    }
    let mut lines = text.split('\n');
    let mut binds = Vec::new();
    loop {
        let header = match lines.next() {
            None => break,
            // The trailing newline of the last block.
            Some("") if lines.clone().all(str::is_empty) => break,
            Some(header) => header,
        };
        if !is_bind_header(header) {
            return None;
        }
        let mut values: [&str; 8] = [""; 8];
        for (value, field) in values.iter_mut().zip(TEXT_FIELDS) {
            let line = lines.next()?;
            *value = line
                .strip_prefix('\t')?
                .strip_prefix(field)?
                .strip_prefix(": ")?;
        }
        let [modmask, submap, key, keycode, catchall, description, dispatcher, arg] = values;
        if !matches!(catchall, "true" | "false") {
            return None;
        }
        binds.push(TextBind {
            modmask: parse_u32(modmask)?,
            submap: submap.to_string(),
            key: key.to_string(),
            keycode: parse_u32(keycode)?,
            description: description.to_string(),
            dispatcher: dispatcher.to_string(),
            arg: arg.to_string(),
        });
        // The blank line closing the block, or the end of the text.
        match lines.next() {
            None | Some("") => {}
            Some(_) => return None,
        }
    }
    Some(binds)
}

/// `bind` followed by Hyprland's flag letters, each at most once and in its
/// order: `l m r e n a d x`.
fn is_bind_header(line: &str) -> bool {
    let Some(mut flags) = line.strip_prefix("bind") else {
        return false;
    };
    for flag in ["l", "m", "r", "e", "n", "a", "d", "x"] {
        flags = flags.strip_prefix(flag).unwrap_or(flags);
    }
    flags.is_empty()
}

/// Decimal digits only (no sign, no space), as Hyprland prints a number.
fn parse_u32(text: &str) -> Option<u32> {
    if text.is_empty() || !text.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    text.parse().ok()
}

/// Fills in the key of each Lua bind the JSON left empty, from `text`
/// ([`parse_text`]'s blocks), when they agree beyond doubt: the bind's
/// `arg` appears exactly once among the Lua binds of each output, the two
/// blocks have the same modmask, submap, description and keycode, and the
/// printed key parses as one `code:N` combo on that same modmask. Anything
/// else is left unknown. Returns how many binds were filled.
pub fn enrich(binds: &mut [LiveBind], text: &[TextBind]) -> usize {
    let mut text_by_arg: HashMap<&str, Vec<&TextBind>> = HashMap::new();
    for block in text.iter().filter(|b| b.dispatcher == LUA_DISPATCHER) {
        text_by_arg
            .entry(block.arg.as_str())
            .or_default()
            .push(block);
    }
    let mut json_count: HashMap<String, usize> = HashMap::new();
    for bind in binds.iter().filter(|b| b.dispatcher == LUA_DISPATCHER) {
        *json_count.entry(bind.arg.clone()).or_default() += 1;
    }
    let mut filled = 0;
    for bind in binds.iter_mut() {
        if !bind.key.is_empty() || bind.dispatcher != LUA_DISPATCHER || bind.arg.is_empty() {
            continue;
        }
        if json_count.get(&bind.arg) != Some(&1) {
            continue;
        }
        let Some([block]) = text_by_arg.get(bind.arg.as_str()).map(Vec::as_slice) else {
            continue;
        };
        if block.modmask != bind.modmask
            || block.submap != bind.submap
            || block.description != bind.description
            || block.keycode != bind.keycode
        {
            continue;
        }
        let Ok(combo) = super::combo::Combo::parse(&block.key) else {
            continue;
        };
        if combo.modmask != bind.modmask {
            continue;
        }
        if let Some(code) = combo.code() {
            bind.key = format!("code:{code}");
            filled += 1;
        }
    }
    filled
}

#[cfg(test)]
mod tests {
    use super::super::combo::Combo;
    use super::*;

    #[test]
    fn parses_a_bind_with_every_field() {
        let json = r#"[{
            "modmask": 64, "submap": "", "key": "c", "keycode": 54,
            "catch_all": false, "description": "App: Code editor",
            "dispatcher": "exec", "arg": "code",
            "mouse": false, "release": false, "repeat": false, "non_consuming": false
        }]"#;
        let binds = parse(json).unwrap();
        assert_eq!(binds.len(), 1);
        assert_eq!(binds[0].modmask, 64);
        assert_eq!(binds[0].key, "c");
        assert_eq!(binds[0].description, "App: Code editor");
        assert!(binds[0].has_description());
        assert_eq!(
            binds[0].combo(),
            Some(super::super::combo::Combo::new(64, "c"))
        );
    }

    #[test]
    fn missing_fields_take_their_default() {
        let json = r#"[{"key": "c"}]"#;
        let binds = parse(json).unwrap();
        assert_eq!(binds.len(), 1);
        assert_eq!(binds[0].modmask, 0);
        assert_eq!(binds[0].submap, "");
        assert!(!binds[0].has_description());
    }

    #[test]
    fn unknown_fields_are_ignored() {
        let json = r#"[{"key": "c", "somethingHyprlandAddsLater": 42}]"#;
        assert_eq!(parse(json).unwrap().len(), 1);
    }

    /// The synthetic `hyprctl binds -j` fixture: real field names/shapes, covering every case this parser
    /// and `rows.rs`'s reconciliation need to handle.
    #[test]
    fn the_synthetic_fixture_parses_every_shape_it_covers() {
        let json = std::fs::read_to_string(
            std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
                .join("tests/data/keybinds/hyprctl-binds.json"),
        )
        .unwrap();
        let binds = parse(&json).unwrap();
        assert_eq!(binds.len(), 13);

        let code_editor = binds
            .iter()
            .find(|b| b.description == "App: Code editor")
            .unwrap();
        assert_eq!(
            code_editor.combo(),
            Some(super::super::combo::Combo::new(64, "c"))
        );

        let control_center = binds
            .iter()
            .find(|b| b.description == "Shell: Toggle control center")
            .unwrap();
        assert_eq!(
            control_center.combo(),
            code_editor.combo(),
            "same combo, a real duplicate"
        );

        // The launcher tap's press/release pair.
        let taps: Vec<_> = binds
            .iter()
            .filter(|b| b.key == "Super_L" && b.description == "Shell: Toggle launcher")
            .collect();
        assert_eq!(taps.len(), 2);
        assert!(taps.iter().any(|b| b.release) && taps.iter().any(|b| !b.release));

        // Two legacy `code:` rows (empty `key`, a `keycode`) — one named,
        // one not — read as `code:24`/`code:25`.
        assert!(binds.iter().all(|b| !b.key.is_empty()));
        let unnamed = binds
            .iter()
            .find(|b| b.keycode == 24 && b.submap.is_empty())
            .unwrap();
        assert_eq!(unnamed.combo(), Some(Combo::new(0, "code:24")));
        let region = binds
            .iter()
            .find(|b| b.description == "Region screenshot")
            .unwrap();
        assert_eq!(region.combo(), Some(Combo::new(8, "code:25")));

        // A mouse bind.
        let mouse = binds.iter().find(|b| b.mouse).unwrap();
        assert_eq!(mouse.key, "mouse:272");

        // The two submap binds: parsed, though never rows (`rows.rs`).
        let vm = binds
            .iter()
            .find(|b| b.submap == "virtual-machine")
            .unwrap();
        assert!(!vm.in_main_submap());
        assert!(vm.reached_by_settings_unbind(), "built at layer 1");
        let lg = binds.iter().find(|b| b.submap == "lg").unwrap();
        assert!(!lg.has_description(), "an unnamed submap bind");
        assert!(binds.iter().any(LiveBind::in_main_submap));
    }

    #[test]
    fn only_a_submap_built_after_settings_escapes_its_unbind() {
        let bind = |submap: &str| LiveBind {
            submap: submap.to_string(),
            ..LiveBind::default()
        };
        assert!(bind("").reached_by_settings_unbind());
        assert!(bind("virtual-machine").reached_by_settings_unbind());
        assert!(bind("resize").reached_by_settings_unbind());
        assert!(!bind("hyprnux-tour").reached_by_settings_unbind());
    }

    #[test]
    fn an_empty_key_has_no_combo_but_a_legacy_keycode_is_its_code() {
        let json = r#"[{"modmask": 0, "key": "", "keycode": 24},
                       {"modmask": 64, "key": "", "keycode": 0}]"#;
        let binds = parse(json).unwrap();
        assert_eq!(binds[0].combo(), Some(Combo::new(0, "code:24")));
        assert_eq!(binds[1].combo(), None);
    }

    fn fixture(name: &str) -> String {
        std::fs::read_to_string(
            std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
                .join("tests/data/keybinds")
                .join(name),
        )
        .unwrap()
    }

    /// The real Hyprland 0.56.2 shape: `binds -j` leaves a Lua `code:`
    /// bind's key empty; the plain text names it.
    fn real_pair() -> (Vec<LiveBind>, Vec<TextBind>) {
        let binds = parse(&fixture("hyprctl-binds-lua.json")).unwrap();
        let text = parse_text(&fixture("hyprctl-binds-lua.txt")).expect("the real text parses");
        (binds, text)
    }

    #[test]
    fn the_real_text_output_parses_block_by_block() {
        let (binds, text) = real_pair();
        assert_eq!(text.len(), binds.len());
        let keypad = text.iter().find(|b| b.arg == "200").unwrap();
        assert_eq!(keypad.key, "SUPER + code:87");
        assert_eq!(keypad.modmask, 64);
        assert_eq!(keypad.keycode, 0);
        assert_eq!(keypad.description, "Workspace: Go to workspace 1 (keypad)");
        assert_eq!(keypad.dispatcher, "__lua");
        assert_eq!(text[0].key, "Q");
    }

    #[test]
    fn enrich_joins_the_two_outputs_on_the_lua_arg() {
        let (mut binds, text) = real_pair();
        assert_eq!(binds.iter().filter(|b| b.combo().is_none()).count(), 4);
        assert_eq!(enrich(&mut binds, &text), 4);
        let key = |arg: &str| binds.iter().find(|b| b.arg == arg).unwrap().key.clone();
        assert_eq!(key("200"), "code:87");
        assert_eq!(key("201"), "code:88");
        assert_eq!(key("209"), "code:90");
        assert_eq!(key("220"), "code:87");
        // Named binds are left as they were.
        assert_eq!(key("6"), "Q");
        assert!(binds.iter().all(|b| b.combo().is_some()));
    }

    #[test]
    fn enrich_leaves_a_bind_the_outputs_disagree_on_unknown() {
        let (binds, text) = real_pair();
        let enriched = |edit: &dyn Fn(&mut Vec<LiveBind>, &mut Vec<TextBind>)| {
            let (mut binds, mut text) = (binds.clone(), text.clone());
            edit(&mut binds, &mut text);
            enrich(&mut binds, &text);
            binds.iter().find(|b| b.arg == "200").map(|b| b.key.clone())
        };
        let block = |text: &mut Vec<TextBind>| -> usize {
            text.iter().position(|b| b.arg == "200").unwrap()
        };
        // A modmask mismatch, between the outputs or inside the key string.
        assert_eq!(
            enriched(&|_, t| {
                let i = block(t);
                t[i].modmask = 65;
            }),
            Some(String::new())
        );
        assert_eq!(
            enriched(&|_, t| {
                let i = block(t);
                t[i].key = "SUPER + SHIFT + code:87".into();
            }),
            Some(String::new())
        );
        // Another description: not the same bind.
        assert_eq!(
            enriched(&|_, t| {
                let i = block(t);
                t[i].description = "Something else".into();
            }),
            Some(String::new())
        );
        // A text arg seen twice: ambiguous.
        assert_eq!(
            enriched(&|_, t| {
                let i = block(t);
                let copy = t[i].clone();
                t.push(copy);
            }),
            Some(String::new())
        );
        // A JSON arg seen twice: ambiguous too.
        assert_eq!(
            enriched(&|b, _| {
                let copy = b.iter().find(|x| x.arg == "200").unwrap().clone();
                b.push(copy);
            }),
            Some(String::new())
        );
        // A named key or two keys in the printed string: not a code.
        assert_eq!(
            enriched(&|_, t| {
                let i = block(t);
                t[i].key = "SUPER + code:87 + code:88".into();
            }),
            Some(String::new())
        );
        assert_eq!(
            enriched(&|_, t| {
                let i = block(t);
                t[i].key = "SUPER + KP_End".into();
            }),
            Some(String::new())
        );
        // A non-Lua bind is never joined.
        assert_eq!(
            enriched(&|b, t| {
                b.iter_mut().find(|x| x.arg == "200").unwrap().dispatcher = "exec".into();
                let i = block(t);
                t[i].dispatcher = "exec".into();
            }),
            Some(String::new())
        );
        // No text at all (the call failed): every bind as it was.
        let (mut untouched, _) = real_pair();
        assert_eq!(enrich(&mut untouched, &[]), 0);
        assert_eq!(untouched, binds);
    }

    #[test]
    fn a_malformed_text_is_rejected_whole() {
        let good = fixture("hyprctl-binds-lua.txt");
        assert!(parse_text(&good).is_some());
        assert_eq!(parse_text(""), Some(Vec::new()));
        // A description holding a line break, forging a block of its own.
        let forged = good.replacen(
            "description: Window: Close",
            "description: Window: Close\n\nbindd\n\tmodmask: 64\n\tsubmap: \n\tkey: SUPER + code:10\n\tkeycode: 0\n\tcatchall: false\n\tdescription: x\n\tdispatcher: __lua\n\targ: 6",
            1,
        );
        assert_eq!(parse_text(&forged), None);
        for bad in [
            good.replacen("bindd", "bindq", 1),
            good.replacen("\tmodmask: 64", "\tmodmask: -64", 1),
            good.replacen("\tmodmask: 64", "\tmodmask:64", 1),
            good.replacen("\tkeycode: 0", "\tkeycode: 0x0", 1),
            good.replacen("\tcatchall: false", "\tcatchall: no", 1),
            good.replacen("\targ: 6\n", "\targ: 6\n\textra: 1\n", 1),
            good.replacen("\tsubmap: \n", "", 1),
            "bindd\n\tmodmask: 64\n".to_string(),
            "garbage".to_string(),
        ] {
            assert_eq!(parse_text(&bad), None, "{bad:.80?}");
        }
        assert_eq!(parse_text(&"x".repeat(MAX_TEXT_BYTES + 1)), None);
    }

    #[test]
    fn a_broken_reply_is_an_error() {
        assert!(parse("not json").is_err());
        assert!(
            parse("{}").is_err(),
            "an object, not an array, is still wrong-shaped"
        );
    }
}
