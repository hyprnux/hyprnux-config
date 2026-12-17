//! The `window-modes-provider` command: protocol 1 of the Hyprnux settings
//! standard (`hyprnux-settings-provider`) for the format
//! `hyprnux-window-modes`, the bytes of
//! `~/.config/hypr/hyprnux/window-modes.lua`: the desktop modes of the
//! Hyprnux base (`hyprland/lib/modes.lua` reads the file). Settings reads it,
//! asks for the edited bytes, checks the round-trip laws and writes them
//! itself.
//!
//! The file is a Lua data file with literals only (the package's CONTRIBUTING.md,
//! rule 9: the base loads it with an empty environment). This provider
//! writes it in one fixed layout and reads back only that grammar, the strict
//! reader: a `return { ... }` of strings, whole numbers and tables, `--` line
//! comments, `name =` and `["text"] =` fields, double-quoted strings with the
//! escapes `\\` and `\"`, numbers as plain digits (no sign, no point, no
//! leading zero), and only Lua's own spaces between them. Anything else, or a
//! top-level field it does not know, is refused (`accepts` says no, the other
//! operations fail): such a file is never overwritten. The strict reader is
//! the condition of every rewrite of the file, here and in the theme commands
//! below.
//!
//! One key per entry:
//!
//! - `mode`: the general mode, `"tiling"`, `"scrolling"` or `"floating"`;
//! - `scrolling_peek`: the pixels of the neighbouring windows
//!   shown on each side of a scrolling workspace, a whole number from 0 to
//!   120 (absent: the base's 44; 0: the layout as Hyprland makes it);
//! - `workspaces.<n>`: the mode of workspace `n` (1 to 99, written plainly),
//!   one of the same three; `workspaces` alone reads the whole map as an
//!   object (absent while it is empty) and replaces it as a whole;
//! - `floating_apps`: the classes that always float, a list of 1 to 200
//!   texts of 1 to 120 bytes without control characters, each once.
//!
//! A value is taken only in the exact form `get` gives back (so what is set
//! reads back the same, law 2): a list with a repeated class is refused, not
//! tidied. The limits are the ones of `hyprnux-configs`'s
//! `hyprland/lib/modes.lua` (`parse`), which refuses the same values, so the
//! file never says what the base would not read.
//!
//! The same module has the `window-modes reload` command ([`reload`]): the
//! change applies by itself after the save, by one reload of the Hyprland
//! config through [`crate::compositor::Compositor::reload`], the call every
//! other page of this crate makes after a write. A user systemd path unit
//! runs it when the file changes (the provider cannot: it sees bytes before
//! Settings writes them).
//!
//! The same run keeps a copy of the general mode in the `hyprland` store
//! ([`copy_general_mode`]): `windowModeGeneral`, the text of the
//! file's `mode` as the base reads it. The Window modes page swaps its
//! « Desktop direction » choice for a note while the general mode is Scrolling
//! (the desktops are vertical then anyway), and the gestures' defaults follow the
//! axis, both from this key: a page reads a store, never `window-modes.lua`.
//! It belongs here, after the save, for the same reason as the reload: the
//! provider only transforms bytes, and `~/.config/hyprnux` is a folder it is
//! denied.
//!
//! The copy is also made once at the start of every session, by
//! `window-modes sync-store` ([`sync_store`]): the copy and nothing else, no
//! reload. A path unit sees changes only, so without it the key would not
//! exist before the first save that follows an update.
//!
//! # The theme level
//!
//! An active desktop theme can set two of the file's keys, `mode` and
//! `scrolling_peek`, one level under the person's file: the person's file
//! carries only what the person changed, and a key it does not carry follows
//! the theme. Per key the order is the person's file, then the theme level,
//! then the base's own value ([`DEFAULT_MODE`], [`PEEK_DEFAULT`]); a key the
//! person's file carries masks the theme level whatever its value. The
//! `workspaces` and `floating_apps` keys exist only in the person's file.
//!
//! The theme level is `$XDG_STATE_HOME/hyprnux/theme/window-modes.lua`
//! (`~/.local/state/...` when that variable is unset or empty): a Lua data
//! file of literals, written here in one fixed layout under its own first line
//! ([`THEME_HEADER`]), with the two keys, each optional, and nothing else. The
//! base reads it with the person's file (`lib/modes.lua`, `M.settings`); the
//! copy of the general mode ([`copy_general_mode`], [`reload`],
//! [`sync_store`]) is the mode in force, so a theme level alone is enough to
//! act. Four commands, all JSON in and out (nothing else on standard output;
//! on a failure a non-zero exit code and one line on standard error), keep
//! the two levels apart:
//!
//! - `window-modes theme-set` ([`theme_set`]): reads
//!   `{"mode":"scrolling","scrolling_peek":32}` (each key optional) on
//!   standard input and writes the theme level atomically; `{}` removes it. A
//!   key that is not one of the two, or a bad value, is an error and nothing
//!   is written; so is a file whose first line is not [`THEME_HEADER`], which
//!   is never replaced nor removed. It answers `{"changed":true}`, or
//!   `{"changed":false}` when the file already had exactly that content;
//! - `window-modes effective` ([`effective`]): for each of the two keys, the
//!   value in force, its `origin` (`person`, `theme` or `default`), what
//!   each level carries (`null` for nothing) and, only for a person's key
//!   whose value is not read, `"unread":true`;
//! - `window-modes person-clear` ([`person_clear`]): takes the two keys out of
//!   the person's file, through the same edit the provider's `apply` makes,
//!   and answers the values they had and whether they are still there
//!   (`{"mode":"tiling","scrolling_peek":null,"kept":false}`, `null` for a key
//!   that was not there). That answer is the only copy of the values: the
//!   file is written before the command exits. Nothing is written when there
//!   is nothing to take out or no file, nor when the file was written by hand
//!   or cannot be written back whole: the answer then says `"kept":true`;
//! - `window-modes person-restore` ([`person_restore`]): reads that same
//!   object and puts each key back only while the person's file does not carry
//!   it (a value the person set since wins), creating the file in the
//!   provider's layout when there is none, and never rewriting a file written
//!   by hand. It answers `{"restored":["mode"]}`, the keys written.
//!
//! # What a level holds never makes them fail
//!
//! The base is the rule, and it runs a data file as Lua, which this module
//! never does: no reader written here follows it (`40 + 4`, `"til" .. "ing"`).
//! What matters to the program that applies a theme is where a key comes from:
//! a key the person's file carries masks the theme level. So `effective`,
//! `person-clear`, `person-restore` and the copy of the general mode read the
//! two levels with the token scanner of the pointing pages
//! ([`crate::pointing::custom`]), never refuse a file (prudence there means
//! degrading) and fail only on their own input (a bad JSON object for
//! `person-restore`), an unknown config folder and a write that fails.
//!
//! A level counts as a file when it is `return`, one table `{ ... }`, an
//! optional `;` and nothing else, comments aside, and it is at most 1 MiB,
//! with braces nested at most 50 deep, every string and long comment closed
//! and no byte Lua has no use for outside a string or a comment (a no-break
//! space, say). Any other text counts as no file: the theme level applies in
//! full, `effective` reports nothing for the person, `person-clear` answers
//! `null` for both keys, `person-restore` restores nothing, and the file is
//! left as it is. Only the first level of the table counts: a key is written
//! `name =` or `["name"] =`, the last one wins, and a computed key, a position
//! and a key that is not `mode` or `scrolling_peek` are ignored, whatever
//! their value. Then:
//!
//! - a key of the person's file masks the theme level whatever its value, and
//!   `nil` alone takes it out again (the key is not there). A value that is a
//!   string in quotes without a backslash, a decimal number (one `-` before it
//!   makes it negative), `true`, `false` or a table is read, and is what the
//!   base makes of it ([`person_mode`], [`person_peek`]): a mode that is not
//!   one is `tiling`; a peek below 0 is 0, one above 120 is 120, a fraction
//!   is rounded (`56.5` is 57), and anything that is not a number is 44. Any
//!   other value (an expression, a call, a name, a hexadecimal number, a
//!   string with a backslash or in long brackets) is not read: the key is
//!   there, with the base's own value, and `effective` says `"unread":true`;
//! - a key of the theme level counts only with a good value (`parse_theme`):
//!   a mode that is one, a whole number from 0 to 120 (`32.0` is one). Any other
//!   value, one not read included, is ignored as if the key were not there:
//!   nothing is bounded or rounded, and the base's own value applies;
//! - `person-clear` and `person-restore` never rewrite a file written by hand
//!   (its first line is not Settings' own, [`HEADER`]), nor a file the strict
//!   reader does not read whole, nor a person's key whose value is not read.
//!   `person-clear` then answers the values it reads, with `"kept":true`,
//!   because they still mask the theme level; `person-restore` restores
//!   nothing;
//! - the copy of the general mode is the `mode` that `effective` reports, and
//!   leaves the store as it is while that mode is not read.

use std::collections::BTreeMap;
use std::io::Read;
use std::path::{Path, PathBuf};

use hyprnux_settings_provider::{Accepted, Edit, ErrorCode, Handler, Hello, Op, WireError};
use serde::Serialize;
use serde_json::{Map, Value};

use crate::pointing::custom::{is_p, lex, parse_table, Entry, Node, Tok, Token};
use crate::update::{update_file, FileWriter, UpdateError, Updated, MAX_FILE_BYTES};

/// The format id of `window-modes.lua`.
pub const FORMAT: &str = "hyprnux-window-modes";

/// The `hyprland` store's key of the copy of the general mode (module doc).
pub const GENERAL_MODE_KEY: &str = "windowModeGeneral";

/// The general mode when the file says none, or is not there: the base's
/// own (`lib/modes.lua`: « missing or unknown: tiling »).
pub const DEFAULT_MODE: &str = "tiling";

/// The modes, as the base spells them (`lib/modes.lua` `M.MODES`).
pub const MODES: [&str; 3] = ["tiling", "scrolling", "floating"];
/// The highest workspace number (`M.WORKSPACE_MAX`).
pub const WORKSPACE_MAX: u32 = 99;
/// The most classes in the list (`M.APPS_MAX`).
pub const APPS_MAX: usize = 200;
/// The longest class, in bytes (`M.APP_LEN_MAX`).
pub const APP_LEN_MAX: usize = 120;
/// The peek the base uses when no level says one (`M.PEEK_DEFAULT`): the
/// provider writes nothing for it; `window-modes effective` reports it as the
/// default, and a test pins it to the base's.
pub const PEEK_DEFAULT: u32 = 44;
/// The highest peek, in pixels (`M.PEEK_MAX`).
pub const PEEK_MAX: u32 = 120;

/// The first line of the file: it says who wrote it and for whom.
const HEADER: &str =
    "-- ~/.config/hypr/hyprnux/window-modes.lua — generated by Hyprnux Settings. Do not edit this file.";

/// The first line of the theme level: a file of that name that does not start
/// with it is not ours, and is never replaced nor removed.
const THEME_HEADER: &str =
    "-- ~/.local/state/hyprnux/theme/window-modes.lua — generated by Hyprnux from the active desktop theme. Do not edit this file.";

/// The most bytes read from standard input by the commands that take JSON.
pub const MAX_INPUT_BYTES: u64 = 4096;

/// Answers Settings on standard input and output until it closes them.
pub fn serve_stdio() -> Result<(), String> {
    let stdin = std::io::stdin();
    let stdout = std::io::stdout();
    hyprnux_settings_provider::serve(stdin.lock(), stdout.lock(), &mut WindowModes)
        .map_err(|fault| fault.to_string())
}

/// The handler: it keeps nothing between requests.
pub struct WindowModes;

/// What the file holds.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Modes {
    mode: Option<String>,
    peek: Option<u32>,
    workspaces: BTreeMap<u32, String>,
    apps: Option<Vec<String>>,
}

fn valid_mode(text: &str) -> bool {
    MODES.contains(&text)
}

fn valid_app(text: &str) -> bool {
    !text.is_empty() && text.len() <= APP_LEN_MAX && !text.chars().any(|c| c.is_ascii_control())
}

/// A peek the base reads as it stands: a whole number from 0 to [`PEEK_MAX`].
fn valid_peek(n: u64) -> Option<u32> {
    u32::try_from(n).ok().filter(|n| *n <= PEEK_MAX)
}

/// A workspace number written plainly (`7`, never `07` or `+7`), 1 to 99.
fn workspace_number(text: &str) -> Option<u32> {
    if text.is_empty() || !text.bytes().all(|b| b.is_ascii_digit()) || text.starts_with('0') {
        return None;
    }
    let n: u32 = text.parse().ok()?;
    (1..=WORKSPACE_MAX).contains(&n).then_some(n)
}

// ------------------------------------------------------------ the strict reader

/// A literal of the file's grammar.
#[derive(Debug, PartialEq)]
enum Lit {
    Str(String),
    /// Plain digits: no sign, no point, no leading zero, at most nine of them.
    Int(u64),
    /// Fields in order: the name or `["text"]` key (`None` for a position) and
    /// the value.
    Table(Vec<(Option<String>, Lit)>),
}

/// The deepest table the strict reader reads.
const MAX_TABLE_DEPTH: usize = 3;

struct Reader {
    chars: Vec<char>,
    at: usize,
}

type Parsed<T> = Result<T, String>;

impl Reader {
    /// The grammar of the files this module writes and rewrites: strings,
    /// plain whole numbers and tables, three deep.
    fn new(text: &str) -> Self {
        Self {
            chars: text.chars().collect(),
            at: 0,
        }
    }

    fn peek(&self) -> Option<char> {
        self.chars.get(self.at).copied()
    }

    /// Spaces, line breaks and `--` line comments: only Lua's own six spaces
    /// (a no-break space is none, Lua refuses it). A long comment (`--[[`) is
    /// refused.
    fn skip(&mut self) -> Parsed<()> {
        loop {
            match self.peek() {
                Some(' ' | '\t' | '\n' | '\r' | '\x0b' | '\x0c') => self.at += 1,
                Some('-') if self.chars.get(self.at + 1) == Some(&'-') => {
                    if self.chars.get(self.at + 2) == Some(&'[') {
                        return Err("a long comment is not read".into());
                    }
                    self.at += 2;
                    while !matches!(self.peek(), None | Some('\n')) {
                        self.at += 1;
                    }
                }
                _ => return Ok(()),
            }
        }
    }

    fn eat(&mut self, c: char) -> Parsed<()> {
        self.skip()?;
        if self.peek() == Some(c) {
            self.at += 1;
            Ok(())
        } else {
            Err(format!("expected '{c}'"))
        }
    }

    fn word(&mut self) -> String {
        let start = self.at;
        while matches!(self.peek(), Some(c) if c.is_ascii_alphanumeric() || c == '_') {
            self.at += 1;
        }
        self.chars[start..self.at].iter().collect()
    }

    fn string(&mut self) -> Parsed<String> {
        self.eat('"')?;
        let mut out = String::new();
        loop {
            match self.peek() {
                None | Some('\n') => return Err("a string is not closed".into()),
                Some('"') => {
                    self.at += 1;
                    return Ok(out);
                }
                Some('\\') => {
                    self.at += 1;
                    match self.peek() {
                        Some(c @ ('\\' | '"')) => out.push(c),
                        _ => return Err("only the escapes \\\\ and \\\" are read".into()),
                    }
                    self.at += 1;
                }
                Some(c) => {
                    out.push(c);
                    self.at += 1;
                }
            }
        }
    }

    /// Plain digits: `0` or a number without a leading zero, at most nine
    /// digits, and nothing after them that would make another literal
    /// (`56.5`, `5e1`, `0x10`, `12abc`).
    fn number(&mut self) -> Parsed<u64> {
        let start = self.at;
        while matches!(self.peek(), Some(c) if c.is_ascii_digit()) {
            self.at += 1;
        }
        let digits: String = self.chars[start..self.at].iter().collect();
        if digits.len() > 9 || (digits.len() > 1 && digits.starts_with('0')) {
            return Err(
                "a number is written as plain digits, at most nine, no leading zero".into(),
            );
        }
        if matches!(self.peek(), Some(c) if c.is_ascii_alphanumeric() || c == '.' || c == '_') {
            return Err("only whole numbers in plain digits are read".into());
        }
        digits
            .parse()
            .map_err(|_| "a number is written as plain digits".into())
    }

    fn value(&mut self, depth: usize) -> Parsed<Lit> {
        self.skip()?;
        match self.peek() {
            Some('"') => Ok(Lit::Str(self.string()?)),
            Some(c) if c.is_ascii_digit() => Ok(Lit::Int(self.number()?)),
            Some('{') if depth < MAX_TABLE_DEPTH => self.table(depth),
            Some('{') => Err("tables are nested too deep".into()),
            _ => Err("expected a string, a number or a table".into()),
        }
    }

    fn table(&mut self, depth: usize) -> Parsed<Lit> {
        self.eat('{')?;
        let mut fields = Vec::new();
        loop {
            self.skip()?;
            match self.peek() {
                Some('}') => {
                    self.at += 1;
                    return Ok(Lit::Table(fields));
                }
                Some('[') => {
                    self.at += 1;
                    let key = self.string()?;
                    self.eat(']')?;
                    self.eat('=')?;
                    let value = self.value(depth + 1)?;
                    fields.push((Some(key), value));
                }
                Some(c) if c.is_ascii_alphabetic() || c == '_' => {
                    let name = self.word();
                    self.eat('=')?;
                    let value = self.value(depth + 1)?;
                    fields.push((Some(name), value));
                }
                Some(_) => fields.push((None, self.value(depth + 1)?)),
                None => return Err("a table is not closed".into()),
            }
            self.skip()?;
            match self.peek() {
                Some(',' | ';') => self.at += 1,
                Some('}') => {}
                _ => return Err("expected ',' or '}'".into()),
            }
        }
    }

    fn file(mut self) -> Parsed<Lit> {
        self.skip()?;
        if self.word() != "return" {
            return Err("a data file starts with return".into());
        }
        let table = self.value(0)?;
        self.skip()?;
        if self.peek().is_some() {
            return Err("nothing may follow the table".into());
        }
        match table {
            Lit::Table(_) => Ok(table),
            _ => Err("expected a table".into()),
        }
    }
}

fn as_str(lit: &Lit, what: &str) -> Parsed<String> {
    match lit {
        Lit::Str(s) => Ok(s.clone()),
        _ => Err(format!("{what}: expected a text")),
    }
}

impl Modes {
    /// What `bytes` hold (`None`: no file yet, the empty one), read by the
    /// strict reader: a file that this reads can be written back whole.
    fn read(bytes: Option<&[u8]>) -> Parsed<Self> {
        let Some(bytes) = bytes else {
            return Ok(Self::default());
        };
        let text = std::str::from_utf8(bytes).map_err(|_| "window-modes.lua is not UTF-8")?;
        let Lit::Table(fields) = Reader::new(text)
            .file()
            .map_err(|e| format!("window-modes.lua is not readable: {e}"))?
        else {
            unreachable!("file() gives a table")
        };
        let mut out = Self::default();
        let mut seen: Vec<&str> = Vec::new();
        for (key, lit) in &fields {
            let key = key
                .as_deref()
                .ok_or("window-modes.lua: a position in the top table")?;
            if seen.contains(&key) {
                return Err(format!("window-modes.lua: {key} twice"));
            }
            seen.push(key);
            match (key, lit) {
                ("mode", lit) => {
                    let mode = as_str(lit, "mode")?;
                    if !valid_mode(&mode) {
                        return Err(format!("window-modes.lua: mode {mode:?} is not one"));
                    }
                    out.mode = Some(mode);
                }
                ("scrolling_peek", lit) => {
                    out.peek = Some(match lit {
                        Lit::Int(n) => valid_peek(*n),
                        _ => None,
                    }
                    .ok_or_else(|| {
                        format!("window-modes.lua: scrolling_peek is a whole number from 0 to {PEEK_MAX}")
                    })?);
                }
                ("workspaces", Lit::Table(entries)) => {
                    for (k, v) in entries {
                        let k = k.as_deref().ok_or("workspaces: a position in the map")?;
                        let n = workspace_number(k)
                            .ok_or_else(|| format!("workspaces: {k:?} is not a workspace"))?;
                        let mode = as_str(v, "workspaces")?;
                        if !valid_mode(&mode) || out.workspaces.insert(n, mode).is_some() {
                            return Err(format!("workspaces.{k}: not a mode, or twice"));
                        }
                    }
                }
                ("floating_apps", Lit::Table(items)) => {
                    let mut apps = Vec::new();
                    for (k, v) in items {
                        let app = as_str(v, "floating_apps")?;
                        if k.is_some() || !valid_app(&app) || apps.contains(&app) {
                            return Err("floating_apps: a list of different classes".into());
                        }
                        apps.push(app);
                    }
                    if apps.len() > APPS_MAX {
                        return Err(format!("floating_apps: more than {APPS_MAX}"));
                    }
                    out.apps = Some(apps);
                }
                (other, _) => {
                    return Err(format!(
                        "window-modes.lua: {other} is not a field of this file"
                    ))
                }
            }
        }
        Ok(out)
    }

    /// The bytes Settings always writes for these modes.
    fn write(&self) -> Vec<u8> {
        fn quote(text: &str) -> String {
            let mut out = String::from("\"");
            for c in text.chars() {
                if c == '"' || c == '\\' {
                    out.push('\\');
                }
                out.push(c);
            }
            out.push('"');
            out
        }
        let mut text = format!("{HEADER}\nreturn {{\n");
        if let Some(mode) = &self.mode {
            text.push_str(&format!("    mode = {},\n", quote(mode)));
        }
        if let Some(peek) = self.peek {
            text.push_str(&format!("    scrolling_peek = {peek},\n"));
        }
        if !self.workspaces.is_empty() {
            text.push_str("    workspaces = {\n");
            for (n, mode) in &self.workspaces {
                text.push_str(&format!("        [\"{n}\"] = {},\n", quote(mode)));
            }
            text.push_str("    },\n");
        }
        if let Some(apps) = &self.apps {
            text.push_str("    floating_apps = {\n");
            for app in apps {
                text.push_str(&format!("        {},\n", quote(app)));
            }
            text.push_str("    },\n");
        }
        text.push_str("}\n");
        text.into_bytes()
    }

    fn get(&self, key: &str) -> Option<Value> {
        match Key::parse(key)? {
            Key::Mode => self.mode.clone().map(Value::from),
            Key::ScrollingPeek => self.peek.map(Value::from),
            Key::Workspaces => (!self.workspaces.is_empty()).then(|| {
                Value::Object(
                    self.workspaces
                        .iter()
                        .map(|(n, m)| (n.to_string(), Value::from(m.as_str())))
                        .collect::<Map<_, _>>(),
                )
            }),
            Key::Workspace(n) => self.workspaces.get(&n).cloned().map(Value::from),
            Key::Apps => self
                .apps
                .as_ref()
                .map(|apps| Value::Array(apps.iter().map(|a| Value::from(a.as_str())).collect())),
        }
    }

    fn keys(&self) -> Vec<String> {
        let mut out = Vec::new();
        if self.mode.is_some() {
            out.push("mode".to_string());
        }
        if self.peek.is_some() {
            out.push("scrolling_peek".to_string());
        }
        out.extend(self.workspaces.keys().map(|n| format!("workspaces.{n}")));
        if self.apps.is_some() {
            out.push("floating_apps".to_string());
        }
        out
    }

    fn apply_one(&mut self, edit: &Edit) -> Result<(), WireError> {
        let text = edit.key();
        let key = Key::parse(text).ok_or_else(|| {
            WireError::new(ErrorCode::KeyInvalid, "not a key of window-modes.lua").with_key(text)
        })?;
        let invalid =
            |why: &str| WireError::new(ErrorCode::ValueInvalid, why.to_string()).with_key(text);
        let value = match edit {
            Edit::Set { value, .. } => Some(value),
            Edit::Delete { .. } => None,
        };
        match key {
            Key::Mode => {
                self.mode = match value {
                    Some(Value::String(m)) if valid_mode(m) => Some(m.clone()),
                    Some(_) => return Err(invalid("a mode: tiling, scrolling or floating")),
                    None => None,
                }
            }
            Key::ScrollingPeek => {
                self.peek = match value {
                    Some(Value::Number(n)) => Some(
                        n.as_u64()
                            .and_then(valid_peek)
                            .ok_or_else(|| invalid("a whole number from 0 to 120"))?,
                    ),
                    Some(_) => return Err(invalid("a whole number from 0 to 120")),
                    None => None,
                }
            }
            Key::Workspace(n) => match value {
                Some(Value::String(m)) if valid_mode(m) => {
                    self.workspaces.insert(n, m.clone());
                }
                Some(_) => return Err(invalid("a mode: tiling, scrolling or floating")),
                None => {
                    self.workspaces.remove(&n);
                }
            },
            Key::Workspaces => match value {
                Some(Value::Object(map)) => {
                    let mut next = BTreeMap::new();
                    for (k, v) in map {
                        let n = workspace_number(k)
                            .ok_or_else(|| invalid("a workspace from 1 to 99"))?;
                        match v {
                            Value::String(m) if valid_mode(m) => next.insert(n, m.clone()),
                            _ => return Err(invalid("a mode: tiling, scrolling or floating")),
                        };
                    }
                    self.workspaces = next;
                }
                Some(_) => return Err(invalid("a map of workspace to mode")),
                None => self.workspaces.clear(),
            },
            Key::Apps => match value {
                Some(Value::Array(items)) => {
                    let mut apps: Vec<String> = Vec::new();
                    for item in items {
                        match item {
                            Value::String(a) if valid_app(a) && !apps.contains(a) => {
                                apps.push(a.clone())
                            }
                            _ => {
                                return Err(invalid(
                                    "a list of different classes, 1 to 120 characters",
                                ))
                            }
                        }
                    }
                    if apps.len() > APPS_MAX {
                        return Err(invalid("at most 200 classes"));
                    }
                    self.apps = Some(apps);
                }
                Some(_) => return Err(invalid("a list of classes")),
                None => self.apps = None,
            },
        }
        Ok(())
    }
}

/// One key of the format.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Key {
    Mode,
    ScrollingPeek,
    Workspaces,
    Workspace(u32),
    Apps,
}

impl Key {
    fn parse(text: &str) -> Option<Self> {
        match text {
            "mode" => Some(Self::Mode),
            "scrolling_peek" => Some(Self::ScrollingPeek),
            "workspaces" => Some(Self::Workspaces),
            "floating_apps" => Some(Self::Apps),
            _ => workspace_number(text.strip_prefix("workspaces.")?).map(Self::Workspace),
        }
    }
}

fn unparsable(message: impl Into<String>) -> WireError {
    WireError::new(ErrorCode::FormatUnparsable, message)
}

impl Handler for WindowModes {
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
        Ok(match Modes::read(bytes) {
            Ok(_) => Accepted {
                ok: true,
                reason: None,
            },
            Err(reason) => Accepted {
                ok: false,
                reason: Some(reason),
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
        let modes = Modes::read(bytes).map_err(unparsable)?;
        Ok(keys
            .iter()
            .map(|key| (key.clone(), modes.get(key)))
            .collect())
    }

    fn list(
        &mut self,
        _format: &str,
        _options: &Value,
        bytes: Option<&[u8]>,
    ) -> Result<Vec<String>, WireError> {
        Ok(Modes::read(bytes).map_err(unparsable)?.keys())
    }

    fn apply(
        &mut self,
        _format: &str,
        _options: &Value,
        bytes: Option<&[u8]>,
        edits: &[Edit],
    ) -> Result<Vec<u8>, WireError> {
        let mut modes = Modes::read(bytes).map_err(unparsable)?;
        for edit in edits {
            modes.apply_one(edit)?;
        }
        Ok(modes.write())
    }
}

// ------------------------------------------------- the copy of the general mode

/// Why the copy of the general mode could not be written.
#[derive(Debug)]
enum CopyError {
    /// `hyprland.json` is not a JSON object: it is Settings' store to
    /// repair, never to overwrite.
    InvalidStore,
    Update(UpdateError),
}

impl From<UpdateError> for CopyError {
    fn from(error: UpdateError) -> Self {
        Self::Update(error)
    }
}

/// The store text once its `windowModeGeneral` says `mode`: `None` when there
/// is nothing to write (the key already says it). The other keys are kept as
/// they are, the text written as Settings writes a store (pretty JSON, sorted
/// keys, no final newline).
fn store_with_mode(text: Option<&str>, mode: &str) -> Result<Option<String>, CopyError> {
    let mut store = match text {
        None => Map::new(),
        Some(text) => match serde_json::from_str::<Value>(text) {
            Ok(Value::Object(store)) => store,
            _ => return Err(CopyError::InvalidStore),
        },
    };
    if store.get(GENERAL_MODE_KEY).and_then(Value::as_str) == Some(mode) {
        return Ok(None);
    }
    store.insert(GENERAL_MODE_KEY.into(), Value::from(mode));
    Ok(Some(
        serde_json::to_string_pretty(&Value::Object(store)).expect("a JSON object is text"),
    ))
}

/// What [`copy_general_mode`] and [`sync_store`] did: `word` is `written`
/// (the store changed), `unchanged` (it already said it, or the mode is not
/// read), `noSession` (not in
/// a Hyprland session: nothing is copied), `invalidStore` (`hyprland.json` is
/// not a JSON object: left alone), `noFile` (only [`sync_store`]: there is
/// neither a `window-modes.lua` nor a theme level, so nothing is done) or
/// `failed` (`error` says why).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Copied {
    pub word: &'static str,
    pub error: Option<String>,
}

impl Copied {
    fn of(word: &'static str) -> Self {
        Self { word, error: None }
    }

    fn failed(why: impl Into<String>) -> Self {
        Self {
            word: "failed",
            error: Some(why.into()),
        }
    }
}

/// Where the base reads the data file, under the config folder `home`.
fn modes_file(home: &Path) -> PathBuf {
    home.join("hypr").join("hyprnux").join("window-modes.lua")
}

/// Where Settings keeps the `hyprland` store, under the config folder `home`.
fn store_file(home: &Path) -> PathBuf {
    home.join("hyprnux").join(crate::input_session::STORE_FILE)
}

/// Whether there is a file to act on (`window-modes.lua` under the config
/// folder `home`, or the theme level under the state folder `state`, `None`:
/// no such folder is known, whatever the file holds), and the general mode in
/// force: the one `effective` reports, the person's file first, then the theme
/// level, then [`DEFAULT_MODE`]; `None` while the person's `mode` is not read.
fn read_mode(home: &Path, state: Option<&Path>) -> (bool, Option<String>) {
    // Only a path that is not there is not a file: one that cannot be looked at is.
    let there = |path: &Path| path.try_exists().unwrap_or(true);
    let exists = there(&modes_file(home)) || state.is_some_and(|state| there(&theme_file(state)));
    let mode = effective_with(home, state).mode;
    (exists, (!mode.unread).then_some(mode.value))
}

/// Puts `mode` into the store under the config folder `home`, through the
/// `writer` that may write there; no mode (not read) leaves the store as it
/// is.
fn write_mode(writer: FileWriter, home: &Path, mode: Option<&str>) -> Copied {
    let Some(mode) = mode else {
        return Copied::of("unchanged");
    };
    let written = update_file(writer, &store_file(home), true, |text| {
        store_with_mode(text, mode)
    });
    match written {
        Ok(Updated::Written) => Copied::of("written"),
        Ok(Updated::Unchanged | Updated::Missing) => Copied::of("unchanged"),
        Err(CopyError::InvalidStore) => Copied::of("invalidStore"),
        Err(CopyError::Update(error)) => Copied::failed(format!("{error:?}")),
    }
}

/// [`copy_general_mode`] over its places: the config folder `home`, the state
/// folder `state` (the theme level) and the `writer` that may write there.
fn copy_with_theme(writer: FileWriter, home: &Path, state: Option<&Path>) -> Copied {
    write_mode(writer, home, read_mode(home, state).1.as_deref())
}

/// [`copy_with_theme`] without a theme level.
#[cfg(test)]
fn copy_with(writer: FileWriter, home: &Path) -> Copied {
    copy_with_theme(writer, home, None)
}

/// [`sync_store`] over its places: [`copy_with_theme`] while a file is there
/// (the person's or the theme level), nothing at all (not even the store
/// created) while none is.
fn sync_store_with_theme(writer: FileWriter, home: &Path, state: Option<&Path>) -> Copied {
    match read_mode(home, state) {
        (false, _) => Copied::of("noFile"),
        (true, mode) => write_mode(writer, home, mode.as_deref()),
    }
}

/// [`sync_store_with_theme`] without a theme level.
#[cfg(test)]
fn sync_store_with(writer: FileWriter, home: &Path) -> Copied {
    sync_store_with_theme(writer, home, None)
}

/// `copy` in a Hyprland session only, over the config folder the session
/// knows (the data files are the session's) and its state folder.
fn copy_in_session(
    session: &crate::input_session::InputSession,
    copy: fn(FileWriter, &Path, Option<&Path>) -> Copied,
) -> Copied {
    if !session.in_session {
        return Copied::of("noSession");
    }
    match session.config_home() {
        Some(home) => copy(session.writer(), &home, session.state_home.as_deref()),
        None => Copied::failed("the config folder is not known"),
    }
}

/// Keeps the general mode in force in the `hyprland` store, as
/// `windowModeGeneral` (module doc): the `mode` of `window-modes.lua`, else
/// the theme level's, else [`DEFAULT_MODE`]: the mode `window-modes effective`
/// reports, so the base, the command and the copy say the same thing for any
/// file. Every run, whatever the save changed, so the copy is true after any
/// of them. A level that says no valid mode gives [`DEFAULT_MODE`], a level
/// this module cannot read counts as no level, a person's `mode` it does not
/// read leaves the store as it is (`unchanged`), and a store that is not a
/// JSON object is left alone. Outside a Hyprland session nothing is copied
/// (the data files are the session's).
pub fn copy_general_mode(session: &crate::input_session::InputSession) -> Copied {
    copy_in_session(session, copy_with_theme)
}

// ----------------------------------------------------------------- the reload

/// The version of `window-modes reload`'s answer.
pub const RELOAD_VERSION: u32 = 1;

/// What one `window-modes reload` did, as one JSON object:
///
/// ```json
/// {"version": 1, "inSession": true, "reload": "done", "error": null,
///  "modeCopy": "written", "modeCopyError": null}
/// ```
///
/// `reload` is `done`, `failed` (`error` says why), `noSession` (not in a
/// Hyprland session: nothing to tell) or `noBase` (the Hyprnux base is not
/// loaded: nobody reads `window-modes.lua`). `modeCopy` is the copy of the
/// general mode into the `hyprland` store ([`copy_general_mode`]):
/// `written`, `unchanged`, `noSession`, `invalidStore` or `failed`
/// (`modeCopyError` says why). Both are done on every run, one never
/// stopping the other.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Reloaded {
    pub version: u32,
    pub in_session: bool,
    pub reload: &'static str,
    pub error: Option<String>,
    pub mode_copy: &'static str,
    pub mode_copy_error: Option<String>,
}

impl Reloaded {
    /// Whether the run failed at something it was asked to do: the reload
    /// or the copy (the unit that ran it then fails, and systemd shows it).
    pub fn failed(&self) -> bool {
        self.reload == "failed" || self.mode_copy == "failed"
    }
}

/// Makes Hyprland read `window-modes.lua` again, after Settings saved it.
///
/// This is the whole "apply" of the Window modes page, and it is the same
/// reload every other Hyprland page of this crate makes after a write
/// (`special-workspaces sync`, `input sync`, `gestures sync`, `apps sync`):
/// one [`Compositor::reload`], never a second path. It cannot run inside the
/// provider's `apply` (protocol 1: Settings writes the bytes afterwards), and
/// Hyprland does not watch the file itself (the base reads it with `loadfile`,
/// and only the main file and the `require`d ones are watched, Hyprland 0.57
/// Lua config); a user systemd path unit
/// (`hyprnux-window-modes.path`, inotify, no timer) runs this command once the
/// file changed.
///
/// The general mode is copied into the `hyprland` store first
/// ([`copy_general_mode`]), then Hyprland reloads: the same run, so one save
/// is one pass of the path unit. Neither stops the other.
pub fn reload(session: &crate::input_session::InputSession) -> Reloaded {
    reload_with(
        session.in_session,
        session.compositor.as_ref(),
        copy_general_mode(session),
        || crate::hypr_session::base_present(session.compositor.as_ref()),
    )
}

/// [`reload`] over its seams: whether this is a Hyprland session, the
/// compositor, what the copy of the general mode did, and the base's
/// presence (asked only in a session).
fn reload_with(
    in_session: bool,
    compositor: &crate::compositor::Compositor,
    copied: Copied,
    base_present: impl FnOnce() -> bool,
) -> Reloaded {
    let (reload, error) = if !in_session {
        ("noSession", None)
    } else if !base_present() {
        ("noBase", None)
    } else {
        match compositor.reload(None) {
            Ok(()) => ("done", None),
            Err(why) => ("failed", Some(why)),
        }
    };
    Reloaded {
        version: RELOAD_VERSION,
        in_session,
        reload,
        error,
        mode_copy: copied.word,
        mode_copy_error: copied.error,
    }
}

// ----------------------------------------------------------- the start-up copy

/// The version of `window-modes sync-store`'s answer.
pub const SYNC_STORE_VERSION: u32 = 1;

/// What one `window-modes sync-store` did, as one JSON object:
///
/// ```json
/// {"version": 1, "inSession": true, "modeCopy": "written", "modeCopyError": null}
/// ```
///
/// `modeCopy` is the copy of the general mode into the `hyprland` store
/// ([`Copied`]): `written`, `unchanged`, `noSession`, `invalidStore`,
/// `noFile` (neither a `window-modes.lua` nor a theme level: nothing done) or
/// `failed` (`modeCopyError` says why). Hyprland is never asked anything.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StoreSynced {
    pub version: u32,
    pub in_session: bool,
    pub mode_copy: &'static str,
    pub mode_copy_error: Option<String>,
}

impl StoreSynced {
    /// Whether the copy failed (the run then exits 1, and the journal says why).
    pub fn failed(&self) -> bool {
        self.mode_copy == "failed"
    }
}

/// Copies the general mode into the `hyprland` store, and does nothing else:
/// no reload of Hyprland. It is run once at the start of the session by the
/// user unit `hyprnux-window-modes-store.service`, because
/// [`reload`] copies only after a save of the Window modes page: a person who
/// saved the file before an update, or never saved it, would otherwise have
/// no `windowModeGeneral` until the next save.
///
/// It is [`copy_general_mode`], with two differences made for a run nobody
/// asked for. No `window-modes.lua` and no theme level is nothing to do
/// (`noFile`): the base's mode is then [`DEFAULT_MODE`], which a store without
/// the key says too, so no store is created and no key added. And the store is written
/// only when its text changes, so the observers of the store (the shell
/// watches it) are woken for a real change only.
pub fn sync_store(session: &crate::input_session::InputSession) -> StoreSynced {
    let copied = copy_in_session(session, sync_store_with_theme);
    StoreSynced {
        version: SYNC_STORE_VERSION,
        in_session: session.in_session,
        mode_copy: copied.word,
        mode_copy_error: copied.error,
    }
}

// ------------------------------------------------------------- the theme level

/// Where the base reads the theme level, under the state folder `state`
/// (`lib/modes.lua`, `M.THEME_FILE`).
fn theme_file(state: &Path) -> PathBuf {
    state.join("hyprnux").join("theme").join("window-modes.lua")
}

/// The two keys the theme level and the person's file share, each optional:
/// the content of the theme level, what the person's file carries of them
/// (`window-modes person-clear` answers it) and the input of
/// `window-modes theme-set` and `window-modes person-restore`. It is written
/// as `{"mode": ..., "scrolling_peek": ...}`, `null` for no value.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct Keys {
    pub mode: Option<String>,
    pub scrolling_peek: Option<u32>,
}

fn mode_why() -> String {
    "mode: expected tiling, scrolling or floating".to_string()
}

fn peek_why() -> String {
    format!("scrolling_peek: expected a whole number from 0 to {PEEK_MAX}")
}

impl Keys {
    fn is_empty(&self) -> bool {
        self.mode.is_none() && self.scrolling_peek.is_none()
    }

    /// What a person's file carries of the two keys.
    fn of(modes: &Modes) -> Self {
        Self {
            mode: modes.mode.clone(),
            scrolling_peek: modes.peek,
        }
    }

    /// The object `text` holds: the two keys and nothing else, each a good
    /// value. A `null` stands for no value only when `null_ok`, which is also
    /// when the `kept` flag of an answer of `person-clear` is let through (and
    /// ignored).
    fn from_json(text: &str, null_ok: bool) -> Parsed<Self> {
        let value = serde_json::from_str::<Value>(text)
            .map_err(|error| format!("the input is not JSON: {error}"))?;
        let Value::Object(map) = value else {
            return Err("the input is not a JSON object".into());
        };
        let mut keys = Self::default();
        for (key, value) in &map {
            match key.as_str() {
                "mode" => match value {
                    Value::Null if null_ok => {}
                    Value::String(mode) if valid_mode(mode) => keys.mode = Some(mode.clone()),
                    _ => return Err(mode_why()),
                },
                "scrolling_peek" => match value {
                    Value::Null if null_ok => {}
                    Value::Number(n) => match n.as_u64().and_then(valid_peek) {
                        Some(peek) => keys.scrolling_peek = Some(peek),
                        None => return Err(peek_why()),
                    },
                    _ => return Err(peek_why()),
                },
                // The flag `person-clear` adds to its answer, when that whole
                // answer is given back to `person-restore`.
                "kept" if null_ok && value.is_boolean() => {}
                other => {
                    return Err(format!(
                        "{other}: not a key (the keys are mode and scrolling_peek)"
                    ))
                }
            }
        }
        Ok(keys)
    }

    /// The theme level's text: its fixed layout under [`THEME_HEADER`].
    fn theme_text(&self) -> String {
        let mut text = format!("{THEME_HEADER}\nreturn {{\n");
        if let Some(mode) = &self.mode {
            // One of the MODES: letters only, nothing to escape.
            text.push_str(&format!("    mode = \"{mode}\",\n"));
        }
        if let Some(peek) = self.scrolling_peek {
            text.push_str(&format!("    scrolling_peek = {peek},\n"));
        }
        text.push_str("}\n");
        text
    }

    /// What a theme level's text holds, as the base reads it (`parse_theme`):
    /// each of the two keys when its last occurrence has a good value. A key
    /// with a wrong value or one that is not read is ignored (nothing is
    /// bounded or rounded), so is any other key, whatever its value looks
    /// like, and a text that is no file holds nothing.
    fn from_theme_text(text: &str) -> Self {
        let Some(level) = read_level(text) else {
            return Self::default();
        };
        Self {
            mode: level.mode.as_ref().and_then(theme_mode),
            scrolling_peek: level.peek.as_ref().and_then(theme_peek),
        }
    }
}

/// What the person's file carries of the two keys: the values the base makes
/// of them ([`person_mode`], [`person_peek`]) and which of them were not read
/// (`keys` then has the base's own value for it, and the key masks the theme
/// level all the same).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
struct Person {
    keys: Keys,
    mode_unread: bool,
    peek_unread: bool,
}

impl Person {
    /// A text that is no file carries nothing (module doc).
    fn of_text(text: &str) -> Self {
        let Some(level) = read_level(text) else {
            return Self::default();
        };
        Self {
            keys: Keys {
                mode: level.mode.as_ref().map(person_mode),
                scrolling_peek: level.peek.as_ref().map(person_peek),
            },
            mode_unread: level.mode == Some(Said::Unread),
            peek_unread: level.peek == Some(Said::Unread),
        }
    }
}

// ------------------------------------------------------------ the levels' reader

/// The most braces open at once in a level's file: a file nested deeper counts
/// as no file (the scanner reads nested tables by recursion).
const MAX_BRACES: usize = 50;

/// What a level's file says of one of the two keys, as far as the scanner
/// reads it.
#[derive(Debug, Clone, PartialEq)]
enum Said {
    /// A string in quotes with no backslash in it.
    Text(String),
    /// A decimal number, its minus sign applied.
    Number(f64),
    /// `true`, `false` or a table: a value that is neither a mode nor a number.
    Other,
    /// Anything else (a name, an expression, a call, a hexadecimal number, a
    /// string with a backslash or in long brackets): the key is there, with no
    /// value that is read.
    Unread,
}

/// The two keys of a level's file; `None` for a key that is not there.
#[derive(Debug, Default)]
struct Level {
    mode: Option<Said>,
    peek: Option<Said>,
}

/// The two keys of the level whose text is `text` (module doc): `return`, one
/// table, an optional `;` and nothing else, the first level of the table
/// only, the last occurrence of a key winning. `None` for any other text,
/// which counts as no file.
fn read_level(text: &str) -> Option<Level> {
    let (tokens, closed) = lex(text);
    let mut open = 0_usize;
    let plain = closed
        && tokens.iter().all(|token| match token.tok {
            Tok::P('{') => {
                open += 1;
                open <= MAX_BRACES
            }
            Tok::P('}') => {
                open = open.saturating_sub(1);
                true
            }
            // Lua has no use for any other byte outside a string or a comment.
            Tok::P(c) => c.is_ascii_punctuation(),
            _ => true,
        });
    let returns_a_table = matches!(
        tokens.first(),
        Some(Token { tok: Tok::Id(word), .. }) if word.as_str() == "return"
    ) && is_p(&tokens, 1, '{');
    if !plain || !returns_a_table {
        return None;
    }
    let (Node::Table(entries), next) = parse_table(&tokens, 1) else {
        return None;
    };
    let alone = matches!(
        tokens.get(next..),
        Some(
            [] | [Token {
                tok: Tok::P(';'),
                ..
            }]
        )
    );
    if !alone || !is_p(&tokens, next - 1, '}') {
        return None;
    }
    let mut level = Level::default();
    for entry in &entries {
        let Some(Some(name)) = &entry.key else {
            continue;
        };
        let slot = match name.as_str() {
            "mode" => &mut level.mode,
            "scrolling_peek" => &mut level.peek,
            _ => continue,
        };
        *slot = said(text, value_of(&tokens, entry));
    }
    Some(level)
}

/// The tokens of the value of the field `entry`: what follows its `=`.
fn value_of<'a>(tokens: &'a [Token], entry: &Entry) -> &'a [Token] {
    let field = tokens.get(entry.first..entry.end).unwrap_or_default();
    let equals = field.iter().position(|token| token.tok == Tok::P('='));
    &field[equals.map_or(field.len(), |at| at + 1)..]
}

/// What the tokens `value` of a field say, `text` being the source they come
/// from; `None` for `nil`, which takes the key out again.
fn said(text: &str, value: &[Token]) -> Option<Said> {
    let kinds: Vec<&Tok> = value.iter().map(|token| &token.tok).collect();
    // The source of the last token: the string, or the number (after a `-`).
    let source = value
        .last()
        .and_then(|token| text.get(token.start..token.end));
    let number = source.and_then(|digits| digits.parse::<f64>().ok());
    Some(match kinds.as_slice() {
        [Tok::Id(word)] => match word.as_str() {
            "nil" => return None,
            "true" | "false" => Said::Other,
            _ => Said::Unread,
        },
        [Tok::P('{'), ..] => Said::Other,
        // A string in quotes (not in long brackets) with no backslash.
        [Tok::Str {
            text: string,
            escaped: false,
        }] if source.is_some_and(|s| s.starts_with(['"', '\''])) => Said::Text(string.clone()),
        [Tok::Num] => number.map_or(Said::Unread, Said::Number),
        [Tok::P('-'), Tok::Num] => number.map_or(Said::Unread, |v| Said::Number(-v)),
        _ => Said::Unread,
    })
}

/// The general mode the base makes of the `mode` of the person's file
/// (`lib/modes.lua`, `parse`): the mode it says, else [`DEFAULT_MODE`].
fn person_mode(said: &Said) -> String {
    match said {
        Said::Text(text) if valid_mode(text) => text.clone(),
        _ => DEFAULT_MODE.to_string(),
    }
}

/// The peek the base makes of the `scrolling_peek` of the person's file
/// (`parse`): a number below 0 is 0, one above [`PEEK_MAX`] is [`PEEK_MAX`],
/// any other is rounded (`math.floor(v + 0.5)`), and anything that is not a
/// number is [`PEEK_DEFAULT`].
fn person_peek(said: &Said) -> u32 {
    match said {
        Said::Number(v) if *v < 0.0 => 0,
        Said::Number(v) if *v > f64::from(PEEK_MAX) => PEEK_MAX,
        Said::Number(v) => (v + 0.5).floor() as u32,
        _ => PEEK_DEFAULT,
    }
}

/// The mode the base takes from the `mode` of the theme level
/// (`parse_theme`): the mode it says, and nothing for any other value (the
/// key is ignored, never bounded).
fn theme_mode(said: &Said) -> Option<String> {
    match said {
        Said::Text(text) if valid_mode(text) => Some(text.clone()),
        _ => None,
    }
}

/// The peek the base takes from the `scrolling_peek` of the theme level
/// (`parse_theme`): a whole number from 0 to [`PEEK_MAX`], written however
/// (`32.0` is one), and nothing for any other value.
fn theme_peek(said: &Said) -> Option<u32> {
    match said {
        Said::Number(v) if (0.0..=f64::from(PEEK_MAX)).contains(v) && *v == v.floor() => {
            Some(*v as u32)
        }
        _ => None,
    }
}

/// The failure of an edit made through [`update_file`]: the line that goes to
/// standard error.
#[derive(Debug)]
struct Fail(String);

impl From<UpdateError> for Fail {
    fn from(error: UpdateError) -> Self {
        Self(describe(&error))
    }
}

fn describe(error: &UpdateError) -> String {
    match error {
        UpdateError::Refused(path) => format!("{}: writing is refused here", path.display()),
        UpdateError::TooLarge(path) => {
            format!("{}: larger than the limit of 1 MiB", path.display())
        }
        UpdateError::NotText(path) => format!("{}: not UTF-8 text", path.display()),
        UpdateError::NotAFile(path) => format!("{}: not a regular file", path.display()),
        UpdateError::Busy(path) => {
            format!(
                "{}: kept changing while waiting for its lock",
                path.display()
            )
        }
        UpdateError::Io { path, kind } => format!("{}: {kind}", path.display()),
    }
}

fn wire(error: WireError) -> Fail {
    Fail(error.message)
}

fn text_of(bytes: Vec<u8>) -> String {
    String::from_utf8_lossy(&bytes).into_owned()
}

/// `path`'s text (`None`: no such file), `marker` being the first line it is
/// ours with. A file that is there but not readable as text, or too big, is an
/// error: it is never taken for a missing one.
fn read_text(path: &Path, marker: &str) -> Result<Option<String>, String> {
    let (file, text) = crate::input_session::read_data_file(path, marker);
    match (file.exists, text) {
        (false, _) => Ok(None),
        (true, Some(text)) => Ok(Some(text)),
        (true, None) => Err(format!(
            "{}: not readable as text, or too big",
            path.display()
        )),
    }
}

/// What the base loads from the level at `path`, as text: `None` for a path
/// it could load nothing from (no file, a folder, a file that cannot be
/// opened, a named pipe) and for a file over [`MAX_FILE_BYTES`], which this
/// module does not read. Bytes that are not UTF-8 read as the replacement
/// character: the base loads such a file all the same, and they can only be
/// in a comment or in a string that is none of the modes.
fn level_text(path: &Path) -> Option<String> {
    let bytes = crate::files::read_bounded(path, MAX_FILE_BYTES).ok()?;
    (bytes.len() as u64 <= MAX_FILE_BYTES).then(|| String::from_utf8_lossy(&bytes).into_owned())
}

/// An error unless `text`, what `path` holds, starts with the theme level's
/// own first line: any other file is left alone.
fn ensure_ours(path: &Path, text: &str) -> Result<(), Fail> {
    if text.lines().next() == Some(THEME_HEADER) {
        Ok(())
    } else {
        Err(Fail(format!(
            "{}: not written by Hyprnux for the theme level; left alone",
            path.display()
        )))
    }
}

/// Reads what the commands take on standard input: UTF-8 text of at most
/// [`MAX_INPUT_BYTES`].
pub fn read_input(reader: impl Read) -> Result<String, String> {
    let mut bytes = Vec::new();
    reader
        .take(MAX_INPUT_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| format!("standard input: {error}"))?;
    if bytes.len() as u64 > MAX_INPUT_BYTES {
        return Err(format!("standard input: more than {MAX_INPUT_BYTES} bytes"));
    }
    String::from_utf8(bytes).map_err(|_| "standard input is not UTF-8 text".to_string())
}

const NO_CONFIG: &str = "the config folder is not known";
const NO_STATE: &str = "the state folder is not known";

// --- theme-set

/// What `window-modes theme-set` did: `changed` is false when the file already
/// had exactly that content (or there was none to remove), and nothing was
/// written.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ThemeSet {
    pub changed: bool,
}

/// Writes the theme level from `input` (module doc): the keys it names, in
/// the fixed layout, atomically; an empty object removes the level. Nothing is
/// written for a bad input, and a file that is not ours is an error.
pub fn theme_set(
    session: &crate::input_session::InputSession,
    input: &str,
) -> Result<ThemeSet, String> {
    let state = session.state_home.as_deref().ok_or(NO_STATE)?;
    theme_set_with(session.writer(), state, input)
}

/// [`theme_set`] over its places: the state folder `state` and the `writer`
/// that may write there.
fn theme_set_with(writer: FileWriter, state: &Path, input: &str) -> Result<ThemeSet, String> {
    let keys = Keys::from_json(input, false)?;
    let path = theme_file(state);
    if keys.is_empty() {
        return remove_theme(writer, &path);
    }
    let updated = update_file(
        writer,
        &path,
        true,
        |text| -> Result<Option<String>, Fail> {
            if let Some(text) = text {
                ensure_ours(&path, text)?;
            }
            Ok(Some(keys.theme_text()))
        },
    )
    .map_err(|fail| fail.0)?;
    Ok(ThemeSet {
        changed: updated == Updated::Written,
    })
}

/// Removes the theme level `path` when it is ours; nothing when there is none.
fn remove_theme(writer: FileWriter, path: &Path) -> Result<ThemeSet, String> {
    if !writer.may_write(path) {
        return Err(describe(&UpdateError::Refused(path.to_path_buf())));
    }
    let Some(text) = read_text(path, THEME_HEADER)? else {
        return Ok(ThemeSet { changed: false });
    };
    ensure_ours(path, &text).map_err(|fail| fail.0)?;
    std::fs::remove_file(path).map_err(|error| format!("{}: {error}", path.display()))?;
    Ok(ThemeSet { changed: true })
}

// --- effective

/// One key of `window-modes effective`: the value in force, which level gave
/// it (`person`, `theme` or `default`) and what each level carries (`None`:
/// nothing). `unread` is only in the answer when it is `true`: the person's
/// file carries the key with a value this module does not read, so `value` and
/// `person` are the base's own and the key masks the theme level all the same.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Layer<T> {
    pub value: T,
    pub origin: &'static str,
    pub person: Option<T>,
    pub theme: Option<T>,
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub unread: bool,
}

/// What `window-modes effective` answers:
///
/// ```json
/// {"mode":{"value":"scrolling","origin":"theme","person":null,"theme":"scrolling"},
///  "scrolling_peek":{"value":44,"origin":"person","person":44,"theme":32,"unread":true}}
/// ```
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Effective {
    pub mode: Layer<String>,
    pub scrolling_peek: Layer<u32>,
}

fn layer<T: Clone>(person: Option<T>, theme: Option<T>, default: T, unread: bool) -> Layer<T> {
    let (value, origin) = match (&person, &theme) {
        (Some(value), _) => (value.clone(), "person"),
        (None, Some(value)) => (value.clone(), "theme"),
        (None, None) => (default, "default"),
    };
    Layer {
        value,
        origin,
        person,
        theme,
        unread,
    }
}

/// What the person's file carries of the two keys (module doc): nothing for a
/// file that is not there or that counts as no file.
fn read_person(home: &Path) -> Person {
    level_text(&modes_file(home))
        .map(|text| Person::of_text(&text))
        .unwrap_or_default()
}

/// What the theme level carries (module doc): nothing for a file that is not
/// there or that this module cannot read.
fn read_theme(state: &Path) -> Keys {
    level_text(&theme_file(state))
        .map(|text| Keys::from_theme_text(&text))
        .unwrap_or_default()
}

/// What the two levels carry and which one wins, for each of the two keys.
/// Only an unknown config folder is an error: what the levels hold is read as
/// the base reads it (module doc).
pub fn effective(session: &crate::input_session::InputSession) -> Result<Effective, String> {
    let home = session.config_home().ok_or(NO_CONFIG)?;
    Ok(effective_with(&home, session.state_home.as_deref()))
}

/// [`effective`] over its places: the config folder `home` and the state
/// folder `state` (`None`: no theme level can be there).
fn effective_with(home: &Path, state: Option<&Path>) -> Effective {
    let person = read_person(home);
    let theme = state.map(read_theme).unwrap_or_default();
    Effective {
        mode: layer(
            person.keys.mode,
            theme.mode,
            DEFAULT_MODE.to_string(),
            person.mode_unread,
        ),
        scrolling_peek: layer(
            person.keys.scrolling_peek,
            theme.scrolling_peek,
            PEEK_DEFAULT,
            person.peek_unread,
        ),
    }
}

// --- person-clear and person-restore

/// What `window-modes person-clear` answers: the two keys as the person's
/// file carried them ([`Keys`]: the values the base reads, `null` for a key
/// the file did not carry) and whether they are still there.
///
/// ```json
/// {"mode":"floating","scrolling_peek":57,"kept":false}
/// ```
///
/// `kept` is `true` when the person's file carries one of the keys (in a file
/// that counts as a file, module doc) and the command did not take it out: the
/// file was written by hand (its first line is not Settings' own), or the
/// strict reader does not read it whole (a field it does not know, a value
/// outside its grammar, a value of the two keys that is not read, not UTF-8
/// text). The values are what `effective` reports for the person, and they
/// still mask the theme level. It is `false` when the keys were taken out,
/// when there was nothing to take out, and for a file that counts as no file
/// (over 1 MiB, not a `return` of one table, ...), whose keys are both `null`.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct Cleared {
    #[serde(flatten)]
    pub keys: Keys,
    pub kept: bool,
}

/// Takes `mode` and `scrolling_peek` out of the person's file and answers the
/// values they had as the base reads them ([`Cleared`]). The rest of the file
/// is what the provider's `apply` makes of it with those two deletions. The
/// answer is the only copy of the values: the file is written before this
/// returns. A file that is not there, or has neither key, is not written; one
/// written by hand, or that cannot be written back whole, is not written
/// either, and the answer says `kept`.
pub fn person_clear(session: &crate::input_session::InputSession) -> Result<Cleared, String> {
    let home = session.config_home().ok_or(NO_CONFIG)?;
    person_clear_with(session.writer(), &home)
}

/// The modes of the person's file `text` when it may be rewritten: its first
/// line is Settings' own (any other file was written by hand, and its
/// comments and layout would be lost), and the strict reader reads all of it.
fn rewritable(text: &str) -> Option<Modes> {
    if text.lines().next() != Some(HEADER) {
        return None;
    }
    Modes::read(Some(text.as_bytes())).ok()
}

/// [`person_clear`] over its places: the config folder `home` and the
/// `writer` that may write there.
fn person_clear_with(writer: FileWriter, home: &Path) -> Result<Cleared, String> {
    let path = modes_file(home);
    if read_text(&path, HEADER).is_err() {
        // Not text this module can write back: read, never written.
        let keys = read_person(home).keys;
        return Ok(Cleared {
            kept: !keys.is_empty(),
            keys,
        });
    }
    let mut person = Person::default();
    let mut removed = false;
    update_file(
        writer,
        &path,
        false,
        |text| -> Result<Option<String>, Fail> {
            let Some(text) = text else {
                return Ok(None);
            };
            // What the base reads, from the text that is locked here.
            person = Person::of_text(text);
            let Some(mut modes) = rewritable(text) else {
                return Ok(None);
            };
            // What is taken out is what is answered, or nothing is taken out.
            if person.keys.is_empty() || Keys::of(&modes) != person.keys {
                return Ok(None);
            }
            for key in ["mode", "scrolling_peek"] {
                modes
                    .apply_one(&Edit::Delete {
                        key: key.to_string(),
                    })
                    .map_err(wire)?;
            }
            removed = true;
            Ok(Some(text_of(modes.write())))
        },
    )
    .map_err(|fail| fail.0)?;
    Ok(Cleared {
        kept: !person.keys.is_empty() && !removed,
        keys: person.keys,
    })
}

/// What `window-modes person-restore` did: the keys it wrote, in the order
/// `mode`, `scrolling_peek`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Restored {
    pub restored: Vec<&'static str>,
}

/// Puts back the keys of `input` (what [`person_clear`] answered) that the
/// person's file does not carry now, whatever value it has for them: a value
/// the person set since wins. A file that is not there is created in the
/// provider's layout when there is something to put back; with nothing to put
/// back nothing is written. A file written by hand, or that this module cannot
/// read or write back whole, counts as one that carries them (module doc):
/// nothing is restored and it is left as it is. Only a bad `input` is an
/// error.
pub fn person_restore(
    session: &crate::input_session::InputSession,
    input: &str,
) -> Result<Restored, String> {
    let home = session.config_home().ok_or(NO_CONFIG)?;
    person_restore_with(session.writer(), &home, input)
}

/// [`person_restore`] over its places: the config folder `home` and the
/// `writer` that may write there.
fn person_restore_with(writer: FileWriter, home: &Path, input: &str) -> Result<Restored, String> {
    let wanted = Keys::from_json(input, true)?;
    let path = modes_file(home);
    if read_text(&path, HEADER).is_err() {
        return Ok(Restored { restored: vec![] });
    }
    let mut restored: Vec<&'static str> = Vec::new();
    update_file(
        writer,
        &path,
        true,
        |text| -> Result<Option<String>, Fail> {
            let modes = match text {
                Some(text) => rewritable(text),
                None => Some(Modes::default()),
            };
            let Some(mut modes) = modes else {
                return Ok(None);
            };
            let mut put: Vec<&'static str> = Vec::new();
            if let (Some(mode), None) = (&wanted.mode, &modes.mode) {
                modes
                    .apply_one(&Edit::Set {
                        key: "mode".to_string(),
                        value: Value::from(mode.as_str()),
                    })
                    .map_err(wire)?;
                put.push("mode");
            }
            if let (Some(peek), None) = (wanted.scrolling_peek, modes.peek) {
                modes
                    .apply_one(&Edit::Set {
                        key: "scrolling_peek".to_string(),
                        value: Value::from(peek),
                    })
                    .map_err(wire)?;
                put.push("scrolling_peek");
            }
            if put.is_empty() {
                return Ok(None);
            }
            restored = put;
            Ok(Some(text_of(modes.write())))
        },
    )
    .map_err(|fail| fail.0)?;
    Ok(Restored { restored })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn get(bytes: &[u8], key: &str) -> Option<Value> {
        let mut got = WindowModes
            .get(FORMAT, &Value::Null, Some(bytes), &[key.to_string()])
            .unwrap();
        got.remove(key).unwrap()
    }

    fn list(bytes: &[u8]) -> Vec<String> {
        WindowModes.list(FORMAT, &Value::Null, Some(bytes)).unwrap()
    }

    fn apply(bytes: Option<&[u8]>, edits: &[Edit]) -> Result<Vec<u8>, WireError> {
        WindowModes.apply(FORMAT, &Value::Null, bytes, edits)
    }

    fn set(key: &str, value: Value) -> Edit {
        Edit::Set {
            key: key.into(),
            value,
        }
    }

    fn delete(key: &str) -> Edit {
        Edit::Delete { key: key.into() }
    }

    /// Laws 2 and 3 (spec 8.2), as Settings checks them after an apply.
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

    fn full() -> Vec<u8> {
        apply(
            None,
            &[
                set("mode", json!("scrolling")),
                set("scrolling_peek", json!(40)),
                set("workspaces.3", json!("floating")),
                set("workspaces.12", json!("tiling")),
                set("floating_apps", json!(["pavucontrol", "org.gnome.Calc"])),
            ],
        )
        .unwrap()
    }

    #[test]
    fn the_file_is_one_fixed_layout_of_literals() {
        let text = String::from_utf8(full()).unwrap();
        assert_eq!(
            text,
            "-- ~/.config/hypr/hyprnux/window-modes.lua — generated by Hyprnux Settings. Do not edit this file.\n\
             return {\n    mode = \"scrolling\",\n    scrolling_peek = 40,\n    workspaces = {\n        [\"3\"] = \"floating\",\n        [\"12\"] = \"tiling\",\n    },\n    floating_apps = {\n        \"pavucontrol\",\n        \"org.gnome.Calc\",\n    },\n}\n"
        );
        // Literals only (CONTRIBUTING.md rule 9): no call, no operator, no name but the three fields.
        for banned in ["(", ")", "..", "function", "require", "os.", "io."] {
            assert_eq!(
                text.lines().skip(1).filter(|l| l.contains(banned)).count(),
                0,
                "{banned}"
            );
        }
    }

    #[test]
    fn no_file_is_the_empty_one_and_an_empty_table_writes_back_the_same() {
        assert_eq!(Modes::read(None).unwrap(), Modes::default());
        assert!(list_none().is_empty());
        let bytes = apply(None, &[]).unwrap();
        assert_eq!(
            String::from_utf8(bytes.clone())
                .unwrap()
                .lines()
                .skip(1)
                .collect::<Vec<_>>(),
            vec!["return {", "}"]
        );
        assert_eq!(apply(Some(&bytes), &[]).unwrap(), bytes);
    }

    fn list_none() -> Vec<String> {
        Modes::read(None).unwrap().keys()
    }

    #[test]
    fn every_entry_has_its_key_and_reads_back() {
        let bytes = full();
        assert_eq!(
            list(&bytes),
            [
                "mode",
                "scrolling_peek",
                "workspaces.3",
                "workspaces.12",
                "floating_apps"
            ]
        );
        assert_eq!(get(&bytes, "mode"), Some(json!("scrolling")));
        assert_eq!(get(&bytes, "scrolling_peek"), Some(json!(40)));
        assert_eq!(get(&bytes, "workspaces.3"), Some(json!("floating")));
        assert_eq!(
            get(&bytes, "workspaces"),
            Some(json!({ "3": "floating", "12": "tiling" }))
        );
        assert_eq!(
            get(&bytes, "floating_apps"),
            Some(json!(["pavucontrol", "org.gnome.Calc"]))
        );
        assert_eq!(get(&bytes, "workspaces.4"), None);
        assert_eq!(get(&bytes, "nothing"), None);
    }

    #[test]
    fn setting_every_key_to_its_value_changes_nothing() {
        let bytes = full();
        let edits: Vec<Edit> = list(&bytes)
            .into_iter()
            .map(|key| {
                let value = get(&bytes, &key).unwrap();
                set(&key, value)
            })
            .collect();
        assert_eq!(apply(Some(&bytes), &edits).unwrap(), bytes);
        let whole = [set("workspaces", get(&bytes, "workspaces").unwrap())];
        assert_eq!(apply(Some(&bytes), &whole).unwrap(), bytes);
    }

    #[test]
    fn edits_keep_the_laws_and_every_other_entry() {
        let before = full();
        let edits = [
            set("mode", json!("floating")),
            set("scrolling_peek", json!(120)),
            set("workspaces.3", json!("scrolling")),
            set("workspaces.5", json!("floating")),
            delete("workspaces.12"),
            set("floating_apps", json!([])),
        ];
        let after = apply(Some(&before), &edits).unwrap();
        check_laws(&before, &edits, &after);
        assert_eq!(
            list(&after),
            [
                "mode",
                "scrolling_peek",
                "workspaces.3",
                "workspaces.5",
                "floating_apps"
            ]
        );
        let edits = [
            delete("mode"),
            delete("floating_apps"),
            delete("scrolling_peek"),
        ];
        let after2 = apply(Some(&after), &edits).unwrap();
        check_laws(&after, &edits, &after2);
        assert_eq!(list(&after2), ["workspaces.3", "workspaces.5"]);
        // the whole map goes at once; its entries are not edited keys of their own
        let after3 = apply(Some(&after2), &[delete("workspaces")]).unwrap();
        assert_eq!(get(&after3, "workspaces"), None);
        assert!(list(&after3).is_empty());
        let after2 = after3;
        // deleting what is not there changes nothing
        assert_eq!(
            apply(Some(&after2), &[delete("workspaces.9")]).unwrap(),
            after2
        );
    }

    #[test]
    fn a_value_the_base_would_not_read_is_refused() {
        let refuse = |edit: Edit, code: ErrorCode| {
            let error = apply(None, &[edit]).unwrap_err();
            assert_eq!(error.code, code, "{error:?}");
        };
        refuse(set("mode", json!("tabbed")), ErrorCode::ValueInvalid);
        refuse(set("mode", json!(1)), ErrorCode::ValueInvalid);
        refuse(
            set("workspaces.2", json!("follow")),
            ErrorCode::ValueInvalid,
        );
        refuse(
            set("workspaces", json!({ "2": "grid" })),
            ErrorCode::ValueInvalid,
        );
        refuse(
            set("workspaces", json!({ "02": "tiling" })),
            ErrorCode::ValueInvalid,
        );
        refuse(set("workspaces", json!("tiling")), ErrorCode::ValueInvalid);
        refuse(set("floating_apps", json!([""])), ErrorCode::ValueInvalid);
        refuse(
            set("floating_apps", json!(["a", "a"])),
            ErrorCode::ValueInvalid,
        );
        refuse(
            set("floating_apps", json!(["a\nb"])),
            ErrorCode::ValueInvalid,
        );
        refuse(
            set("floating_apps", json!(["x".repeat(APP_LEN_MAX + 1)])),
            ErrorCode::ValueInvalid,
        );
        refuse(set("floating_apps", json!([1])), ErrorCode::ValueInvalid);
        refuse(set("floating_apps", json!("a")), ErrorCode::ValueInvalid);
        let many: Vec<String> = (0..=APPS_MAX).map(|i| format!("app{i}")).collect();
        refuse(set("floating_apps", json!(many)), ErrorCode::ValueInvalid);
        for key in [
            "workspaces.0",
            "workspaces.100",
            "workspaces.07",
            "workspaces.x",
            "workspaces.",
            "other",
        ] {
            refuse(set(key, json!("tiling")), ErrorCode::KeyInvalid);
            refuse(delete(key), ErrorCode::KeyInvalid);
        }
        // the limits are accepted exactly
        let at_limit: Vec<String> = (0..APPS_MAX).map(|i| format!("app{i}")).collect();
        assert!(apply(
            None,
            &[
                set("floating_apps", json!(at_limit)),
                set("workspaces.99", json!("tiling")),
                set("workspaces.1", json!("tiling"))
            ]
        )
        .is_ok());
        assert!(apply(
            None,
            &[set("floating_apps", json!(["x".repeat(APP_LEN_MAX)]))]
        )
        .is_ok());
    }

    #[test]
    fn the_peek_is_a_whole_number_from_0_to_120_written_as_plain_digits() {
        // both ends, and a value in between, are taken and read back the same (law 2)
        for peek in [0u32, 1, 56, 119, 120] {
            let edits = [set("scrolling_peek", json!(peek))];
            let bytes = apply(None, &edits).unwrap();
            check_laws(b"return {}", &edits, &bytes);
            assert_eq!(
                String::from_utf8(bytes.clone()).unwrap().lines().nth(2),
                Some(format!("    scrolling_peek = {peek},").as_str())
            );
            assert_eq!(get(&bytes, "scrolling_peek"), Some(json!(peek)));
        }
        // no file, no key: the page's default (44) is only displayed, nothing is written
        assert_eq!(Modes::read(None).unwrap().get("scrolling_peek"), None);
        let bytes = apply(None, &[set("scrolling_peek", json!(56))]).unwrap();
        assert_eq!(
            apply(Some(&bytes), &[delete("scrolling_peek")]).unwrap(),
            apply(None, &[]).unwrap()
        );
        // anything else is refused, in the value and in the file
        for value in [
            json!(-1),
            json!(121),
            json!(1_000_000_000_000u64),
            json!(56.5),
            json!(56.0),
            json!("56"),
            json!(true),
            json!(null),
            json!([56]),
        ] {
            let error = apply(None, &[set("scrolling_peek", value.clone())]).unwrap_err();
            assert_eq!(error.code, ErrorCode::ValueInvalid, "{value}");
        }
        let accepted = |text: &str| {
            WindowModes
                .accepts(FORMAT, &Value::Null, Some(text.as_bytes()))
                .unwrap()
                .ok
        };
        for good in [
            "return { scrolling_peek = 0 }",
            "return { scrolling_peek = 120 }",
            "return { mode = \"scrolling\"; scrolling_peek = 56; }",
        ] {
            assert!(accepted(good), "{good}");
        }
        for bad in [
            "return { scrolling_peek = 121 }",
            "return { scrolling_peek = -1 }",
            "return { scrolling_peek = 56.5 }",
            "return { scrolling_peek = 5e1 }",
            "return { scrolling_peek = 0x10 }",
            "return { scrolling_peek = 056 }",
            "return { scrolling_peek = 1234567890 }",
            "return { scrolling_peek = 12abc }",
            "return { scrolling_peek = \"56\" }",
            "return { scrolling_peek = { 56 } }",
            "return { scrolling_peek = 56, scrolling_peek = 40 }",
            "return { mode = 5 }",
            "return { workspaces = { [\"2\"] = 5 } }",
            "return { floating_apps = { 5 } }",
            "return { 56 }",
        ] {
            assert!(!accepted(bad), "{bad}");
            let error = apply(Some(bad.as_bytes()), &[set("mode", json!("tiling"))]).unwrap_err();
            assert_eq!(error.code, ErrorCode::FormatUnparsable, "{bad:?}");
        }
    }

    #[test]
    fn quotes_and_backslashes_come_back_whole() {
        let odd = json!(["a\"b", "c\\d", "é ü", "--[[", "x = 1, y"]);
        let bytes = apply(None, &[set("floating_apps", odd.clone())]).unwrap();
        assert_eq!(get(&bytes, "floating_apps"), Some(odd));
    }

    #[test]
    fn a_file_it_cannot_read_is_refused_and_never_rewritten() {
        let accepted = |text: &str| {
            WindowModes
                .accepts(FORMAT, &Value::Null, Some(text.as_bytes()))
                .unwrap()
        };
        assert!(accepted("return {}").ok, "a hand-written empty table");
        assert!(
            accepted(
                "-- hi\nreturn { mode = \"floating\"; workspaces = { [\"2\"] = \"tiling\" } }"
            )
            .ok
        );
        for bad in [
            "",
            "return",
            "return 5",
            "return {",
            "return { mode = \"tabbed\" }",
            "return { mode = \"tiling\", mode = \"floating\" }",
            "return { other = \"tiling\" }",
            "return { \"tiling\" }",
            "return { mode = os.getenv(\"HOME\") }",
            "return { mode = \"tiling\" } x = 1",
            "return { workspaces = { [\"2\"] = \"tiling\", [\"2\"] = \"floating\" } }",
            "return { workspaces = { [\"0\"] = \"tiling\" } }",
            "return { floating_apps = { a = \"x\" } }",
            "return { floating_apps = { \"a\", \"a\" } }",
            "return { mode = \"til\\u{69}ng\" }",
            "--[[ long ]] return {}",
            "return { floating_apps = { { \"x\" } } }",
            "return { workspaces = { [\"1\"] = { { { { \"x\" } } } } } }",
            // A no-break space is no space to Lua.
            "return {\u{a0}mode = \"floating\" }",
            "return { mode = \"floating\" }\u{a0}",
        ] {
            let answer = accepted(bad);
            assert!(!answer.ok, "{bad:?}");
            assert!(answer.reason.is_some());
            let error = apply(Some(bad.as_bytes()), &[set("mode", json!("tiling"))]).unwrap_err();
            assert_eq!(error.code, ErrorCode::FormatUnparsable, "{bad:?}");
            assert!(WindowModes
                .list(FORMAT, &Value::Null, Some(bad.as_bytes()))
                .is_err());
        }
        assert!(
            !WindowModes
                .accepts(FORMAT, &Value::Null, Some(&[0xff, 0xfe]))
                .unwrap()
                .ok
        );
    }

    #[test]
    fn hello_names_the_format_and_the_four_operations() {
        let hello = WindowModes.hello();
        assert_eq!(hello.formats, [FORMAT]);
        assert_eq!(hello.ops, [Op::Accepts, Op::Get, Op::List, Op::Apply]);
        assert!(hyprnux_settings_provider::message::check_format(FORMAT));
    }

    /// The spelling the base reads (`hyprland/lib/modes.lua`) is the one written here: the modes and
    /// the limits are read from that file, so one side cannot move without the other.
    #[test]
    fn the_modes_and_limits_are_the_bases() {
        let path =
            std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../hyprland/lib/modes.lua");
        let lua = std::fs::read_to_string(path).unwrap();
        assert!(lua.contains("M.MODES = { \"tiling\", \"scrolling\", \"floating\" }"));
        assert!(lua.contains(&format!("M.WORKSPACE_MAX = {WORKSPACE_MAX}")));
        assert!(lua.contains(&format!("M.APPS_MAX = {APPS_MAX}")));
        assert!(lua.contains(&format!("M.APP_LEN_MAX = {APP_LEN_MAX}")));
        assert!(lua.contains(&format!("M.PEEK_DEFAULT = {PEEK_DEFAULT}")));
        assert!(lua.contains(&format!("M.PEEK_MAX = {PEEK_MAX}")));
        assert!(lua.contains("scrolling_peek = true"));
        assert!(lua.contains("M.FILE = \"hyprnux/window-modes\""));
        assert_eq!(MODES, ["tiling", "scrolling", "floating"]);
    }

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

    /// The reload that applies a save: one `Compositor::reload` in a session
    /// with the base, none outside a session or without the base, and a
    /// failed one is reported, not hidden.
    #[test]
    fn a_save_is_applied_by_one_reload_in_a_session_with_the_base() {
        let compositor = crate::compositor::Compositor::fixture(std::path::PathBuf::new(), true);
        let unchanged = || Copied::of("unchanged");
        let done = reload_with(true, &compositor, unchanged(), || true);
        assert_eq!(done.reload, "done");
        assert_eq!(done.error, None);
        assert!(!done.failed());
        assert_eq!(compositor.reload_count(), 1);

        let outside = reload_with(false, &compositor, unchanged(), || {
            panic!("the base is asked in a session only")
        });
        assert_eq!(outside.reload, "noSession");
        assert_eq!(compositor.reload_count(), 1);

        let no_base = reload_with(true, &compositor, unchanged(), || false);
        assert_eq!(no_base.reload, "noBase");
        assert_eq!(compositor.reload_count(), 1);

        let refused = reload_with(
            true,
            &crate::compositor::Compositor::Refuse,
            unchanged(),
            || true,
        );
        assert_eq!(refused.reload, "failed");
        assert!(refused.error.is_some());
        assert!(refused.failed());
    }

    /// The answer's shape, as the docs give it.
    #[test]
    fn the_reload_answer_is_one_json_object() {
        let compositor = crate::compositor::Compositor::fixture(std::path::PathBuf::new(), true);
        let answer = serde_json::to_value(reload_with(
            true,
            &compositor,
            Copied::of("written"),
            || true,
        ))
        .unwrap();
        assert_eq!(
            answer,
            json!({
                "version": 1, "inSession": true, "reload": "done", "error": null,
                "modeCopy": "written", "modeCopyError": null
            })
        );
    }

    /// A failed copy is reported and fails the run, but the reload is still made.
    #[test]
    fn a_failed_copy_does_not_stop_the_reload() {
        let compositor = crate::compositor::Compositor::fixture(std::path::PathBuf::new(), true);
        let answer = reload_with(true, &compositor, Copied::failed("why"), || true);
        assert_eq!(answer.reload, "done");
        assert_eq!(compositor.reload_count(), 1);
        assert_eq!(answer.mode_copy, "failed");
        assert_eq!(answer.mode_copy_error.as_deref(), Some("why"));
        assert!(answer.failed());
        let skipped = reload_with(true, &compositor, Copied::of("invalidStore"), || true);
        assert!(!skipped.failed(), "a store left alone is not a failure");
    }

    /// One case of the copy test: the person's file (`None`: no file), the
    /// theme level's text (`None`: no level) and the mode the base ends up with.
    type CopyCase<'a> = (Option<Vec<u8>>, Option<&'a str>, &'a str);

    /// The copy says the mode `effective` reports, which is the one the base
    /// reads (`lib/modes.lua`), for every file there can be: the same answer
    /// from the three.
    #[test]
    fn the_copy_says_the_mode_effective_says_for_any_file() {
        assert!(MODES.contains(&DEFAULT_MODE));
        let theme = theme_text_of(Some("scrolling"), Some(32));
        let with_theme = Some(theme.as_str());
        let floating = apply(None, &[set("mode", json!("floating"))]).unwrap();
        let cases: Vec<CopyCase<'_>> = vec![
            // No file, no field, a field that is no mode: the base's own.
            (None, None, "tiling"),
            (some(b"return {}"), None, "tiling"),
            (some(b"return { mode = \"oblique\" }"), None, "tiling"),
            (some(b"return { mode = { \"scrolling\" } }"), None, "tiling"),
            (some(b"return { mode = 5 }"), None, "tiling"),
            (some(b"return { mode = true }"), None, "tiling"),
            // What Settings wrote.
            (Some(full()), None, "scrolling"),
            (Some(floating.clone()), None, "floating"),
            // The last field wins, the bracket form is the same field, so is
            // the other quote, and an unknown field is ignored.
            (
                some(b"return { mode = \"floating\", mode = \"scrolling\" }"),
                None,
                "scrolling",
            ),
            (
                some(b"return { [\"mode\"] = \"scrolling\" }"),
                None,
                "scrolling",
            ),
            (
                some(b"return { ['mode'] = 'scrolling' }"),
                None,
                "scrolling",
            ),
            (
                some(b"-- a comment\nreturn { frob = \"x\", mode = \"scrolling\" }"),
                None,
                "scrolling",
            ),
            (
                some(b"--[[ long ]] return { mode = \"scrolling\" } --[==[ more ]==]"),
                None,
                "scrolling",
            ),
            // A workspace's mode is not the general one.
            (
                some(b"return { workspaces = { [\"2\"] = \"scrolling\" } }"),
                None,
                "tiling",
            ),
            // A key the person's file carries masks the theme level, whatever
            // its value; one it does not carry (or `nil`) follows it.
            (some(b"return { mode = \"bogus\" }"), with_theme, "tiling"),
            (some(b"return { mode = false }"), with_theme, "tiling"),
            (
                some(b"return { mode = \"floating\" }"),
                with_theme,
                "floating",
            ),
            (some(b"return { workspaces = {} }"), with_theme, "scrolling"),
            (some(b"return { mode = nil }"), with_theme, "scrolling"),
            (
                some(b"return { mode = \"floating\", mode = nil }"),
                with_theme,
                "scrolling",
            ),
            // A file the base does not load is no file: the theme level
            // applies, or the base's own mode.
            (some(b"return foo()"), None, "tiling"),
            (some(b"return foo()"), with_theme, "scrolling"),
            (some(b"not lua at all"), with_theme, "scrolling"),
            (
                some(b"return { mode = \"floating\" "),
                with_theme,
                "scrolling",
            ),
            (some(b""), with_theme, "scrolling"),
            (some(&[0xff, 0xfe]), None, "tiling"),
            (some(&[0xff, 0xfe]), with_theme, "scrolling"),
            // Bytes that are not UTF-8 in a comment: the base loads the file.
            (
                some(b"-- r\xe9gl\xe9\nreturn { mode = \"floating\" }"),
                with_theme,
                "floating",
            ),
            // A theme level the base does not load is no level.
            (None, Some("return {"), "tiling"),
        ];
        for (person, theme, expected) in cases {
            let (_dir, home, state) = two_levels("copy-effective", person.as_deref(), theme);
            let in_force = effective_with(&home, Some(&state)).mode.value;
            assert_eq!(in_force, expected, "{person:?} {theme:?}");
            assert_eq!(
                copy_with_theme(FileWriter::Real, &home, Some(&state)).word,
                "written",
                "{person:?} {theme:?}"
            );
            assert_eq!(
                stored(&home)[GENERAL_MODE_KEY],
                json!(expected),
                "{person:?} {theme:?}"
            );
        }
    }

    /// The store text: the other keys kept, Settings' own way of writing it.
    #[test]
    fn the_store_keeps_its_other_keys_and_is_written_as_settings_writes_it() {
        let written = |text: Option<&str>, mode: &str| store_with_mode(text, mode).unwrap();
        // No store yet.
        assert_eq!(
            written(None, "scrolling").as_deref(),
            Some("{\n  \"windowModeGeneral\": \"scrolling\"\n}")
        );
        // Other keys are kept, the keys sorted, and a number or a list stays as it is.
        let before = r#"{"zeta": [1, 2.5, "x"], "input": {"touchpad": {"tap_to_click": true}}}"#;
        let after = written(Some(before), "floating").unwrap();
        let expected = json!({
            "input": {"touchpad": {"tap_to_click": true}},
            "windowModeGeneral": "floating",
            "zeta": [1, 2.5, "x"],
        });
        assert_eq!(after, serde_json::to_string_pretty(&expected).unwrap());
        assert!(!after.ends_with('\n'));
        // Already that mode: nothing to write. Another, or a value that is no text: written.
        assert_eq!(written(Some(&after), "floating"), None);
        assert!(written(Some(&after), "scrolling").is_some());
        assert_eq!(
            written(Some(r#"{"windowModeGeneral": 5}"#), "tiling").as_deref(),
            Some("{\n  \"windowModeGeneral\": \"tiling\"\n}")
        );
        // Not an object: never overwritten.
        for bad in ["", "not json", "[1]", "\"x\"", "null", "{\"a\": 1"] {
            assert!(
                matches!(
                    store_with_mode(Some(bad), "tiling"),
                    Err(CopyError::InvalidStore)
                ),
                "{bad:?}"
            );
        }
    }

    /// `text` as the bytes of a file that is there.
    fn some(text: &[u8]) -> Option<Vec<u8>> {
        Some(text.to_vec())
    }

    /// A config folder `home` with `window-modes.lua` holding `modes`
    /// (nothing: no file) and the store holding `store` (nothing: none).
    fn config_with(
        label: &str,
        modes: Option<&[u8]>,
        store: Option<&str>,
    ) -> (tempfile::TempDir, PathBuf) {
        let dir = crate::testing::test_dir(label);
        let home = dir.path().join("config");
        if let Some(modes) = modes {
            std::fs::create_dir_all(modes_file(&home).parent().unwrap()).unwrap();
            std::fs::write(modes_file(&home), modes).unwrap();
        }
        if let Some(store) = store {
            std::fs::create_dir_all(store_file(&home).parent().unwrap()).unwrap();
            std::fs::write(store_file(&home), store).unwrap();
        }
        (dir, home)
    }

    fn stored(home: &Path) -> Value {
        serde_json::from_str(&std::fs::read_to_string(store_file(home)).unwrap()).unwrap()
    }

    /// The copy on disk: written when the mode changed and only then, atomically
    /// (no temporary file left), with the store's other keys untouched.
    #[test]
    fn the_copy_is_written_only_when_the_mode_changed_and_keeps_the_other_keys() {
        let other = r#"{"input":{"touchpad":{"tap_to_click":false}},"workspacePins":["a"]}"#;
        let (_dir, home) = config_with("window-modes-copy", Some(&full()), Some(other));
        let copy = |home: &Path| copy_with(FileWriter::Real, home);

        assert_eq!(copy(&home), Copied::of("written"));
        let first = std::fs::read(store_file(&home)).unwrap();
        assert_eq!(
            stored(&home),
            json!({
                "input": {"touchpad": {"tap_to_click": false}},
                "workspacePins": ["a"],
                "windowModeGeneral": "scrolling"
            })
        );
        // The same mode again: no write (the bytes and the inode are those of the first).
        let inode =
            std::os::unix::fs::MetadataExt::ino(&std::fs::metadata(store_file(&home)).unwrap());
        assert_eq!(copy(&home), Copied::of("unchanged"));
        assert_eq!(std::fs::read(store_file(&home)).unwrap(), first);
        assert_eq!(
            std::os::unix::fs::MetadataExt::ino(&std::fs::metadata(store_file(&home)).unwrap()),
            inode
        );

        // Another general mode follows, the other keys still there.
        let floating = apply(None, &[set("mode", json!("floating"))]).unwrap();
        std::fs::write(modes_file(&home), floating).unwrap();
        assert_eq!(copy(&home), Copied::of("written"));
        assert_eq!(stored(&home)["windowModeGeneral"], json!("floating"));
        assert_eq!(stored(&home)["workspacePins"], json!(["a"]));

        // No file any more: the base's own mode.
        std::fs::remove_file(modes_file(&home)).unwrap();
        assert_eq!(copy(&home), Copied::of("written"));
        assert_eq!(stored(&home)["windowModeGeneral"], json!("tiling"));

        // A file the base does not load is no file: the base's own mode again,
        // and the rest of the store stays.
        std::fs::write(modes_file(&home), full()).unwrap();
        assert_eq!(copy(&home), Copied::of("written"));
        assert_eq!(stored(&home)["windowModeGeneral"], json!("scrolling"));
        std::fs::write(modes_file(&home), [0xff, 0xfe]).unwrap();
        assert_eq!(copy(&home), Copied::of("written"));
        assert_eq!(
            stored(&home),
            json!({
                "input": {"touchpad": {"tap_to_click": false}},
                "workspacePins": ["a"],
                "windowModeGeneral": "tiling"
            })
        );
        assert_eq!(copy(&home), Copied::of("unchanged"));

        // Only the store is there afterwards: no temporary file.
        let names: Vec<_> = std::fs::read_dir(store_file(&home).parent().unwrap())
            .unwrap()
            .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        assert_eq!(names, ["hyprland.json"]);
    }

    /// No store yet: it is created, folder included. A store that is not a JSON
    /// object stays as it is, and a refused writer opens nothing.
    #[test]
    fn the_copy_creates_the_store_and_leaves_a_broken_one_or_a_refused_write_alone() {
        let (_dir, home) = config_with("window-modes-copy-new", Some(&full()), None);
        assert!(!store_file(&home).exists());
        assert_eq!(
            copy_with(FileWriter::Refuse, &home).word,
            "failed",
            "a refused writer is a failure, not a silent skip"
        );
        assert!(!store_file(&home).exists());
        assert_eq!(copy_with(FileWriter::Real, &home), Copied::of("written"));
        assert_eq!(stored(&home), json!({"windowModeGeneral": "scrolling"}));

        let (_dir, home) = config_with("window-modes-copy-bad", Some(&full()), Some("[1]"));
        assert_eq!(
            copy_with(FileWriter::Real, &home),
            Copied::of("invalidStore")
        );
        assert_eq!(std::fs::read_to_string(store_file(&home)).unwrap(), "[1]");
    }

    /// In a session `window-modes reload` copies, then reloads (one run, both
    /// answered); outside one it does neither; with no config folder the copy fails.
    #[test]
    fn a_session_copies_the_mode_then_reloads() {
        use crate::input_session::tests::{fake, session};
        let (_dir, home) = config_with("window-modes-copy-session", Some(&full()), None);

        let inside = session(&home, fake(&[]), None);
        let first = reload(&inside);
        assert_eq!((first.reload, first.mode_copy), ("done", "written"));
        assert_eq!(first.mode_copy_error, None);
        assert_eq!(inside.compositor.reload_count(), 1);
        assert_eq!(stored(&home), json!({"windowModeGeneral": "scrolling"}));
        let second = reload(&inside);
        assert_eq!((second.reload, second.mode_copy), ("done", "unchanged"));
        assert_eq!(inside.compositor.reload_count(), 2);

        let (_dir, home) = config_with("window-modes-copy-outside", Some(&full()), None);
        let outside = session(
            &home,
            crate::compositor::Compositor::fixture(PathBuf::new(), true).with_commands(
                crate::compositor::FixtureCommands {
                    no_hyprland: true,
                    ..Default::default()
                },
            ),
            None,
        );
        let answer = reload(&outside);
        assert_eq!(
            (answer.reload, answer.mode_copy),
            ("noSession", "noSession")
        );
        assert!(
            !store_file(&home).exists(),
            "nothing is written outside a session"
        );

        let no_folder = crate::input_session::InputSession::of(crate::session::Session {
            compositor: fake(&[]),
            paths: None,
            shortcuts_dirs: Vec::new(),
        });
        let lost = copy_general_mode(&no_folder);
        assert_eq!(lost.word, "failed");
        assert!(lost.error.is_some());
    }

    fn store_inode(home: &Path) -> u64 {
        std::os::unix::fs::MetadataExt::ino(&std::fs::metadata(store_file(home)).unwrap())
    }

    /// The copy of the session's start: nothing at all for a missing file (no
    /// store created, a store left byte for byte), the copy of a file that is
    /// there, and a write only when the store's key really changes.
    #[test]
    fn the_start_up_copy_does_nothing_without_the_file_and_writes_only_a_change() {
        let sync = |home: &Path| sync_store_with(FileWriter::Real, home);

        // No file and no store: nothing is created, not even the folder.
        let (_dir, home) = config_with("window-modes-sync-none", None, None);
        assert_eq!(sync(&home), Copied::of("noFile"));
        assert!(!store_file(&home).parent().unwrap().exists());

        // No file, a store: untouched whatever it holds (a stale key, a broken text).
        for store in [
            r#"{"workspacePins":["a"]}"#,
            r#"{"windowModeGeneral":"scrolling"}"#,
            "[1]",
        ] {
            let (_dir, home) = config_with("window-modes-sync-nofile", None, Some(store));
            let inode = store_inode(&home);
            assert_eq!(sync(&home), Copied::of("noFile"), "{store}");
            assert_eq!(std::fs::read_to_string(store_file(&home)).unwrap(), store);
            assert_eq!(store_inode(&home), inode, "{store}");
        }

        // The file is there: copied once, the other keys kept.
        let other = r#"{"workspacePins":["a"]}"#;
        let (_dir, home) = config_with("window-modes-sync-copy", Some(&full()), Some(other));
        assert_eq!(sync(&home), Copied::of("written"));
        assert_eq!(
            stored(&home),
            json!({"workspacePins": ["a"], "windowModeGeneral": "scrolling"})
        );
        // Again: no write, the bytes and the inode are the first run's.
        let first = std::fs::read(store_file(&home)).unwrap();
        let inode = store_inode(&home);
        assert_eq!(sync(&home), Copied::of("unchanged"));
        assert_eq!(std::fs::read(store_file(&home)).unwrap(), first);
        assert_eq!(store_inode(&home), inode);
        // A store that already says it, laid out otherwise: still not rewritten.
        let compact = r#"{"windowModeGeneral":"scrolling","workspacePins":["a"]}"#;
        std::fs::write(store_file(&home), compact).unwrap();
        let inode = store_inode(&home);
        assert_eq!(sync(&home), Copied::of("unchanged"));
        assert_eq!(std::fs::read_to_string(store_file(&home)).unwrap(), compact);
        assert_eq!(store_inode(&home), inode);

        // A file that says no mode reads as the base's own, and the store follows.
        std::fs::write(modes_file(&home), apply(None, &[]).unwrap()).unwrap();
        assert_eq!(sync(&home), Copied::of("written"));
        assert_eq!(stored(&home)["windowModeGeneral"], json!("tiling"));
        // A file the base does not load is no file: the base's own mode again.
        std::fs::write(modes_file(&home), full()).unwrap();
        assert_eq!(sync(&home), Copied::of("written"));
        assert_eq!(stored(&home)["windowModeGeneral"], json!("scrolling"));
        std::fs::write(modes_file(&home), [0xff, 0xfe]).unwrap();
        assert_eq!(sync(&home), Copied::of("written"));
        assert_eq!(
            stored(&home),
            json!({"workspacePins": ["a"], "windowModeGeneral": "tiling"})
        );
        assert_eq!(sync(&home), Copied::of("unchanged"));

        // The file is there and there is no store yet: the store is created.
        let (_dir, home) = config_with("window-modes-sync-new", Some(&full()), None);
        assert_eq!(
            sync_store_with(FileWriter::Refuse, &home).word,
            "failed",
            "a refused writer is a failure, not a silent skip"
        );
        assert!(!store_file(&home).exists());
        assert_eq!(sync(&home), Copied::of("written"));
        assert_eq!(stored(&home), json!({"windowModeGeneral": "scrolling"}));

        // A store that is not a JSON object stays as it is.
        let (_dir, home) = config_with("window-modes-sync-bad", Some(&full()), Some("[1]"));
        assert_eq!(sync(&home), Copied::of("invalidStore"));
        assert_eq!(std::fs::read_to_string(store_file(&home)).unwrap(), "[1]");
    }

    /// In a session `window-modes sync-store` copies and never reloads; outside
    /// one it does nothing; with no config folder the copy fails and the run
    /// with it. The answer is one JSON object.
    #[test]
    fn a_session_start_copies_the_mode_and_never_reloads() {
        use crate::input_session::tests::{fake, session};
        let (_dir, home) = config_with("window-modes-sync-session", Some(&full()), None);

        let inside = session(&home, fake(&[]), None);
        let first = sync_store(&inside);
        assert_eq!(
            serde_json::to_value(&first).unwrap(),
            json!({
                "version": 1, "inSession": true,
                "modeCopy": "written", "modeCopyError": null
            })
        );
        assert!(!first.failed());
        assert_eq!(stored(&home), json!({"windowModeGeneral": "scrolling"}));
        let second = sync_store(&inside);
        assert_eq!((second.in_session, second.mode_copy), (true, "unchanged"));
        assert_eq!(
            inside.compositor.reload_count(),
            0,
            "the copy only: Hyprland is never reloaded"
        );

        // No data file: nothing done, nothing created.
        let (_dir, home) = config_with("window-modes-sync-session-none", None, None);
        let answer = sync_store(&session(&home, fake(&[]), None));
        assert_eq!(answer.mode_copy, "noFile");
        assert!(!answer.failed());
        assert!(!store_file(&home).exists());

        let (_dir, home) = config_with("window-modes-sync-outside", Some(&full()), None);
        let outside = session(
            &home,
            crate::compositor::Compositor::fixture(PathBuf::new(), true).with_commands(
                crate::compositor::FixtureCommands {
                    no_hyprland: true,
                    ..Default::default()
                },
            ),
            None,
        );
        let answer = sync_store(&outside);
        assert_eq!((answer.in_session, answer.mode_copy), (false, "noSession"));
        assert!(!answer.failed());
        assert!(
            !store_file(&home).exists(),
            "nothing is written outside a session"
        );

        let no_folder = crate::input_session::InputSession::of(crate::session::Session {
            compositor: fake(&[]),
            paths: None,
            shortcuts_dirs: Vec::new(),
        });
        let lost = sync_store(&no_folder);
        assert_eq!(lost.mode_copy, "failed");
        assert!(lost.mode_copy_error.is_some());
        assert!(lost.failed());
    }

    /// The standard's conformance lines (this package's copy), with this provider's format in place of their `myfmt`.
    #[test]
    fn the_published_conformance_lines_hold() {
        let path = crate::testing::standard_file("examples/provider-protocol/conformance.json");
        let text = std::fs::read_to_string(&path).unwrap();
        let conformance: Value = serde_json::from_str(&text).unwrap();
        let mine = |text: &str| text.replace("myfmt", FORMAT);
        let cases = conformance["cases"].as_array().unwrap();
        let input: String = cases
            .iter()
            .map(|case| format!("{}\n", mine(case["request"].as_str().unwrap())))
            .collect();
        let mut output = Vec::new();
        hyprnux_settings_provider::serve(input.as_bytes(), &mut output, &mut WindowModes).unwrap();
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

    // ------------------------------------------------------ the theme level

    fn inode_of(path: &Path) -> u64 {
        use std::os::unix::fs::MetadataExt;
        std::fs::metadata(path).unwrap().ino()
    }

    /// A config folder and a state folder under one test folder, with the
    /// person's file and the theme level when given.
    fn two_levels(
        label: &str,
        person: Option<&[u8]>,
        theme: Option<&str>,
    ) -> (tempfile::TempDir, PathBuf, PathBuf) {
        let (dir, home) = config_with(label, person, None);
        let state = dir.path().join("state");
        if let Some(theme) = theme {
            std::fs::create_dir_all(theme_file(&state).parent().unwrap()).unwrap();
            std::fs::write(theme_file(&state), theme).unwrap();
        }
        (dir, home, state)
    }

    fn theme_text_of(mode: Option<&str>, peek: Option<u32>) -> String {
        Keys {
            mode: mode.map(str::to_string),
            scrolling_peek: peek,
        }
        .theme_text()
    }

    fn set_theme(state: &Path, input: &str) -> Result<ThemeSet, String> {
        theme_set_with(FileWriter::Real, state, input)
    }

    /// The base reads the theme level where this module writes it, and the
    /// default it reports is the base's.
    #[test]
    fn the_theme_level_is_where_and_what_the_base_reads() {
        let path =
            std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../hyprland/lib/modes.lua");
        let lua = std::fs::read_to_string(path).unwrap();
        assert!(lua.contains("M.THEME_FILE = \"hyprnux/theme/window-modes\""));
        assert_eq!(
            theme_file(Path::new("/state")),
            Path::new("/state/hyprnux/theme/window-modes.lua")
        );
        assert!(THEME_HEADER.starts_with("-- "));
        assert!(!THEME_HEADER.contains('\n'));
        assert_ne!(THEME_HEADER, HEADER);
    }

    #[test]
    fn theme_set_writes_one_fixed_layout_and_writes_nothing_for_the_same_content() {
        let (_dir, _home, state) = two_levels("theme-set", None, None);
        let path = theme_file(&state);

        let both = r#"{"mode":"scrolling","scrolling_peek":32}"#;
        assert_eq!(set_theme(&state, both), Ok(ThemeSet { changed: true }));
        let text = std::fs::read_to_string(&path).unwrap();
        let layout = "return {\n    mode = \"scrolling\",\n    scrolling_peek = 32,\n}\n";
        assert_eq!(text, format!("{THEME_HEADER}\n{layout}"));
        assert_eq!(text, theme_text_of(Some("scrolling"), Some(32)));
        // Written, no temporary file left beside it.
        assert_eq!(
            std::fs::read_dir(path.parent().unwrap()).unwrap().count(),
            1
        );
        // What was written reads back through the closed form.
        assert_eq!(
            Keys::from_theme_text(&text),
            Keys {
                mode: Some("scrolling".into()),
                scrolling_peek: Some(32)
            }
        );

        // The same content again, in another spelling of the input: no write.
        let inode = inode_of(&path);
        let again = r#"{ "scrolling_peek": 32, "mode": "scrolling" }"#;
        assert_eq!(set_theme(&state, again), Ok(ThemeSet { changed: false }));
        assert_eq!(inode_of(&path), inode);
        assert_eq!(std::fs::read_to_string(&path).unwrap(), text);

        // Each key is optional, and a key left out is no longer there.
        assert_eq!(
            set_theme(&state, r#"{"mode":"floating"}"#),
            Ok(ThemeSet { changed: true })
        );
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            format!("{THEME_HEADER}\nreturn {{\n    mode = \"floating\",\n}}\n")
        );
        assert_eq!(
            set_theme(&state, r#"{"scrolling_peek":0}"#),
            Ok(ThemeSet { changed: true })
        );
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            format!("{THEME_HEADER}\nreturn {{\n    scrolling_peek = 0,\n}}\n")
        );
        assert_eq!(
            set_theme(&state, &format!(r#"{{"scrolling_peek":{PEEK_MAX}}}"#)),
            Ok(ThemeSet { changed: true })
        );

        // `{}` removes the level; again, there is nothing to remove.
        assert_eq!(set_theme(&state, "{}"), Ok(ThemeSet { changed: true }));
        assert!(!path.exists());
        assert_eq!(set_theme(&state, "{}"), Ok(ThemeSet { changed: false }));
        assert!(!path.exists());
    }

    /// The bytes the tool writes, spelled out, are the texts the Lua test
    /// `modes: the theme level the tool writes sets the scrolling layout, on
    /// load and after a reload` (and its floating and emptied-file siblings,
    /// `hyprnux-configs/tests/unit/test_modes.lua`) loads into the base: the
    /// same literals, byte for byte. Change the shape of one and both break.
    #[test]
    fn the_texts_the_lua_test_of_the_theme_level_loads_are_the_bytes_the_tool_writes() {
        let header = "-- ~/.local/state/hyprnux/theme/window-modes.lua — generated by Hyprnux from the active desktop theme. Do not edit this file.\n";
        let scrolling =
            format!("{header}return {{\n    mode = \"scrolling\",\n    scrolling_peek = 44,\n}}\n");
        let floating = format!("{header}return {{\n    mode = \"floating\",\n}}\n");
        let (_dir, _home, state) = two_levels("theme-set-lua-texts", None, None);
        let path = theme_file(&state);

        assert_eq!(
            set_theme(&state, r#"{"mode":"scrolling","scrolling_peek":44}"#),
            Ok(ThemeSet { changed: true })
        );
        assert_eq!(std::fs::read_to_string(&path).unwrap(), scrolling);
        assert_eq!(
            set_theme(&state, r#"{"mode":"floating"}"#),
            Ok(ThemeSet { changed: true })
        );
        assert_eq!(std::fs::read_to_string(&path).unwrap(), floating);

        // What `person-clear` leaves of a person's file that held only the two
        // keys: the header and an empty table.
        let only_the_two = apply(
            None,
            &[
                set("mode", json!("scrolling")),
                set("scrolling_peek", json!(44)),
            ],
        )
        .unwrap();
        let (_dir, home, _state) = two_levels("person-clear-lua-text", Some(&only_the_two), None);
        person_clear_with(FileWriter::Real, &home).unwrap();
        assert_eq!(
            std::fs::read_to_string(modes_file(&home)).unwrap(),
            "-- ~/.config/hypr/hyprnux/window-modes.lua — generated by Hyprnux Settings. Do not edit this file.\nreturn {\n}\n"
        );
    }

    #[test]
    fn theme_set_refuses_a_bad_input_and_writes_nothing() {
        let (_dir, _home, state) = two_levels("theme-set-bad", None, None);
        let path = theme_file(&state);
        for input in [
            r#"{"mode":"grid"}"#,
            r#"{"mode":1}"#,
            r#"{"mode":null}"#,
            r#"{"scrolling_peek":121}"#,
            r#"{"scrolling_peek":-1}"#,
            r#"{"scrolling_peek":1.5}"#,
            r#"{"scrolling_peek":"3"}"#,
            r#"{"scrolling_peek":null}"#,
            r#"{"mode":"tiling","workspaces":{}}"#,
            r#"{"mode":"tiling","extra":1}"#,
            "[]",
            "null",
            "not json",
            "",
        ] {
            let why = set_theme(&state, input).unwrap_err();
            assert!(!why.is_empty() && !why.contains('\n'), "{input}: {why:?}");
            assert!(!path.exists(), "{input}");
        }
        assert!(!state.exists());

        // A bad input does not touch a level that is there either.
        set_theme(&state, r#"{"mode":"floating"}"#).unwrap();
        let before = std::fs::read(&path).unwrap();
        assert!(set_theme(&state, r#"{"mode":"floating","x":1}"#).is_err());
        assert!(set_theme(&state, r#"{"mode":"nope"}"#).is_err());
        assert_eq!(std::fs::read(&path).unwrap(), before);
    }

    #[test]
    fn theme_set_never_replaces_nor_removes_a_file_that_is_not_the_themes_own() {
        let foreign = "return { mode = \"floating\" }\n";
        let (_dir, _home, state) = two_levels("theme-set-foreign", None, Some(foreign));
        let path = theme_file(&state);
        let inode = inode_of(&path);
        for input in [r#"{"mode":"scrolling"}"#, "{}"] {
            let why = set_theme(&state, input).unwrap_err();
            assert!(why.contains("left alone"), "{input}: {why}");
            assert_eq!(std::fs::read_to_string(&path).unwrap(), foreign, "{input}");
            assert_eq!(inode_of(&path), inode, "{input}");
        }
        // The person's file marker is not the theme's.
        let person_header = format!("{HEADER}\nreturn {{}}\n");
        let (_dir, _home, state) = two_levels("theme-set-foreign2", None, Some(&person_header));
        assert!(set_theme(&state, r#"{"mode":"scrolling"}"#).is_err());
        assert_eq!(
            std::fs::read_to_string(theme_file(&state)).unwrap(),
            person_header
        );
    }

    #[test]
    fn theme_set_through_a_refusing_writer_writes_nothing() {
        let (_dir, _home, state) = two_levels("theme-set-refuse", None, None);
        for input in [r#"{"mode":"scrolling"}"#, "{}"] {
            let why = theme_set_with(FileWriter::Refuse, &state, input).unwrap_err();
            assert!(why.contains("refused"), "{input}: {why}");
        }
        assert!(!state.exists());
    }

    #[test]
    fn the_answers_are_the_json_the_commands_print() {
        assert_eq!(
            serde_json::to_value(ThemeSet { changed: false }).unwrap(),
            json!({"changed": false})
        );
        assert_eq!(
            serde_json::to_value(Keys {
                mode: Some("tiling".into()),
                scrolling_peek: None
            })
            .unwrap(),
            json!({"mode": "tiling", "scrolling_peek": null})
        );
        assert_eq!(
            serde_json::to_value(Restored {
                restored: vec!["mode", "scrolling_peek"]
            })
            .unwrap(),
            json!({"restored": ["mode", "scrolling_peek"]})
        );
        let (_dir, home, state) = two_levels(
            "answers-effective",
            Some(&full()),
            Some(&theme_text_of(Some("floating"), None)),
        );
        assert_eq!(
            serde_json::to_value(effective_with(&home, Some(&state))).unwrap(),
            json!({
                "mode": {"value": "scrolling", "origin": "person", "person": "scrolling", "theme": "floating"},
                "scrolling_peek": {"value": 40, "origin": "person", "person": 40, "theme": null}
            })
        );
        // `unread` is there for a key that is there with a value that is not
        // read, and for no other.
        let (_dir, home, state) = two_levels(
            "answers-unread",
            Some(&b"return { mode = f(), scrolling_peek = 7 }\n"[..]),
            Some(&theme_text_of(Some("floating"), Some(32))),
        );
        assert_eq!(
            serde_json::to_value(effective_with(&home, Some(&state))).unwrap(),
            json!({
                "mode": {"value": "tiling", "origin": "person", "person": "tiling", "theme": "floating", "unread": true},
                "scrolling_peek": {"value": 7, "origin": "person", "person": 7, "theme": 32}
            })
        );
        assert_eq!(
            serde_json::to_string(&person_clear_with(FileWriter::Real, &home).unwrap()).unwrap(),
            r#"{"mode":"tiling","scrolling_peek":7,"kept":true}"#
        );
    }

    #[test]
    fn effective_names_the_level_each_value_comes_from() {
        let person_mode = br#"return { mode = "floating" }"#.as_slice();
        let person_peek = b"return { scrolling_peek = 80 }".as_slice();
        let theme = theme_text_of(Some("scrolling"), Some(32));

        // Nothing at all: the defaults, no error.
        let (_dir, home, state) = two_levels("eff-none", None, None);
        let found = effective_with(&home, Some(&state));
        assert_eq!(
            found.mode,
            layer(None, None, DEFAULT_MODE.to_string(), false)
        );
        assert_eq!(found.mode.origin, "default");
        assert_eq!(found.mode.value, "tiling");
        assert_eq!(found.scrolling_peek.origin, "default");
        assert_eq!(found.scrolling_peek.value, PEEK_DEFAULT);
        assert_eq!(found.scrolling_peek.person, None);
        assert_eq!(found.scrolling_peek.theme, None);

        // The theme level alone.
        let (_dir, home, state) = two_levels("eff-theme", None, Some(&theme));
        let found = effective_with(&home, Some(&state));
        assert_eq!(found.mode.origin, "theme");
        assert_eq!(found.mode.value, "scrolling");
        assert_eq!(found.mode.person, None);
        assert_eq!(found.mode.theme.as_deref(), Some("scrolling"));
        assert_eq!(found.scrolling_peek.origin, "theme");
        assert_eq!(found.scrolling_peek.value, 32);

        // The person's file alone.
        let (_dir, home, state) = two_levels("eff-person", Some(&full()), None);
        let found = effective_with(&home, Some(&state));
        assert_eq!(found.mode.origin, "person");
        assert_eq!(found.mode.theme, None);
        assert_eq!(found.scrolling_peek.origin, "person");
        assert_eq!(found.scrolling_peek.value, 40);

        // Both: the person's key wins, key by key.
        let (_dir, home, state) = two_levels("eff-both", Some(person_mode), Some(&theme));
        let found = effective_with(&home, Some(&state));
        assert_eq!(found.mode.origin, "person");
        assert_eq!(found.mode.value, "floating");
        assert_eq!(found.mode.theme.as_deref(), Some("scrolling"));
        assert_eq!(found.scrolling_peek.origin, "theme");
        assert_eq!(found.scrolling_peek.value, 32);
        let (_dir, home, state) = two_levels("eff-both2", Some(person_peek), Some(&theme));
        let found = effective_with(&home, Some(&state));
        assert_eq!(found.mode.origin, "theme");
        assert_eq!(found.scrolling_peek.origin, "person");
        assert_eq!(found.scrolling_peek.value, 80);
        assert_eq!(found.scrolling_peek.theme, Some(32));

        // No state folder known: the person's file and the defaults.
        let (_dir, home, _state) = two_levels("eff-nostate", Some(person_mode), None);
        let found = effective_with(&home, None);
        assert_eq!(found.mode.value, "floating");
        assert_eq!(found.scrolling_peek.origin, "default");
    }

    /// What the person's file says of its two keys, as `effective` reads it:
    /// `-` for a key that is not there, `?` for one that is not read, else the
    /// value the base makes of it.
    fn shown(text: &str) -> (String, String) {
        let person = Person::of_text(text);
        let show = |value: Option<String>, unread: bool| match (value, unread) {
            (None, _) => "-".to_string(),
            (Some(_), true) => "?".to_string(),
            (Some(value), false) => value,
        };
        (
            show(person.keys.mode, person.mode_unread),
            show(
                person.keys.scrolling_peek.map(|peek| peek.to_string()),
                person.peek_unread,
            ),
        )
    }

    /// The table of a level's file: `lines` in the first level of a `return`.
    fn table_of(lines: &str) -> String {
        format!("return {{\n{lines}\n}}\n")
    }

    /// Texts that hold `mode = "floating"` and count as no file all the same.
    fn not_files() -> Vec<String> {
        let braces = |depth: usize| format!("{}{}", "{".repeat(depth), "}".repeat(depth));
        vec![
            "x = 1 return { mode = \"floating\" }".to_string(),
            "return { mode = \"floating\" } x = 1".to_string(),
            "return { mode = \"floating\" };;".to_string(),
            "return { mode = \"floating\" } --[[ not closed".to_string(),
            "return { mode = 'floating }".to_string(),
            "return { mode = [[floating }".to_string(),
            "return { mode = \"floating\"".to_string(),
            "return {\u{a0}mode = \"floating\" }".to_string(),
            format!("return {{ mode = \"floating\", x = {} }}", braces(51)),
            format!("return {{ mode = \"floating\", x = {} }}", braces(100_000)),
        ]
    }

    /// The person's file is read field by field, `shown` as the base reads it
    /// (`tests/unit/test_modes.lua` pins the base's values): a key that is
    /// there masks the theme level, whatever its value; `nil` takes it out.
    #[test]
    fn the_person_file_is_read_field_by_field() {
        // The lines of the table, then the mode and the peek shown.
        for (lines, mode, peek) in [
            // The peek: a decimal number, bounded and rounded as the base does.
            ("scrolling_peek = 32", "-", "32"),
            ("scrolling_peek = 56.5", "-", "57"),
            ("scrolling_peek = 56.4", "-", "56"),
            ("scrolling_peek = 119.5", "-", "120"),
            ("scrolling_peek = 120.4", "-", "120"),
            ("scrolling_peek = 200", "-", "120"),
            ("scrolling_peek = 1e2", "-", "100"),
            ("scrolling_peek = 007", "-", "7"),
            ("scrolling_peek = -3", "-", "0"),
            ("scrolling_peek = - 3", "-", "0"),
            // Not a number: 44. Not read: `?`, and the key is there.
            ("scrolling_peek = true", "-", "44"),
            ("scrolling_peek = \"40\"", "-", "44"),
            ("scrolling_peek = { 40 }", "-", "44"),
            ("scrolling_peek = 0x10", "-", "?"),
            ("scrolling_peek = 40 + 4", "-", "?"),
            ("scrolling_peek = math.max(1, 2)", "-", "?"),
            ("scrolling_peek = some_name", "-", "?"),
            // `nil` is no key, and the last occurrence wins.
            ("scrolling_peek = nil", "-", "-"),
            ("scrolling_peek = 5, scrolling_peek = 9", "-", "9"),
            ("scrolling_peek = 5, scrolling_peek = nil", "-", "-"),
            ("scrolling_peek = nil, scrolling_peek = 9", "-", "9"),
            // The mode, in any spelling of the key.
            ("mode = 'floating'", "floating", "-"),
            ("[\"mode\"] = \"scrolling\"", "scrolling", "-"),
            ("['mode'] = 'floating'", "floating", "-"),
            ("[ [[mode]] ] = 'floating'", "floating", "-"),
            (
                "mode = 'floating', ['mode'] = 'scrolling'",
                "scrolling",
                "-",
            ),
            ("mode = 'floating', mode = nil", "-", "-"),
            ("mode = nil", "-", "-"),
            // What is no mode is tiling; what is not read is `?`.
            ("mode = 'oblique'", "tiling", "-"),
            ("mode = ''", "tiling", "-"),
            ("mode = 3", "tiling", "-"),
            ("mode = false", "tiling", "-"),
            ("mode = {}", "tiling", "-"),
            ("mode = \"til\" .. \"ing\"", "?", "-"),
            ("mode = [[floating]]", "?", "-"),
            ("mode = \"\\102loating\"", "?", "-"),
            ("mode = os.getenv(\"HOME\")", "?", "-"),
            // Other keys and other places cost the two keys nothing.
            (
                "frob = { a = { b = 1 } }, mode = 'floating'",
                "floating",
                "-",
            ),
            ("frob = f(1, 2), mode = 'floating'", "floating", "-"),
            (
                "[1 + 1] = 'x', 'floating', mode = 'scrolling'",
                "scrolling",
                "-",
            ),
            (
                "workspaces = { mode = 'floating' }, scrolling_peek = 5",
                "-",
                "5",
            ),
            ("frob = \"mode = 'floating'\"", "-", "-"),
            ("-- mode = 'floating'", "-", "-"),
            ("--[[ mode = 'floating' ]] scrolling_peek = 7", "-", "7"),
            ("mode = 'floating';\n scrolling_peek = 7;", "floating", "7"),
        ] {
            assert_eq!(
                shown(&table_of(lines)),
                (mode.to_string(), peek.to_string()),
                "{lines}"
            );
        }
        // The file as a whole: a `;` after the table, or a table nested 40 deep.
        let nested = format!(
            "return {{ mode = 'floating', x = {} }}",
            "{".repeat(40) + &"}".repeat(40)
        );
        for text in [
            "return { mode = 'floating' };",
            "return{mode='floating'}",
            nested.as_str(),
        ] {
            assert_eq!(shown(text).0, "floating", "{text}");
        }
        for text in not_files() {
            assert_eq!(
                shown(&text),
                ("-".to_string(), "-".to_string()),
                "{text:.40}"
            );
        }
    }

    /// A key of the theme level counts only with a good value (`parse_theme`);
    /// the other, a bad or unread value and any other key are ignored.
    #[test]
    fn the_theme_level_takes_a_good_value_and_nothing_else() {
        for (lines, mode, peek) in [
            (
                "mode = 'floating', scrolling_peek = 32",
                Some("floating"),
                Some(32),
            ),
            (
                "mode = 'scrolling', scrolling_peek = 32.0",
                Some("scrolling"),
                Some(32),
            ),
            ("scrolling_peek = 1e2", None, Some(100)),
            ("scrolling_peek = -0", None, Some(0)),
            ("scrolling_peek = 32.5", None, None),
            ("scrolling_peek = -1", None, None),
            ("scrolling_peek = 121", None, None),
            ("scrolling_peek = 0x10", None, None),
            ("mode = 'nope', scrolling_peek = 32", None, Some(32)),
            ("mode = 40 + 4, scrolling_peek = 7", None, Some(7)),
            ("mode = [[floating]], scrolling_peek = true", None, None),
            ("mode = nil, scrolling_peek = {}", None, None),
            ("mode = 'floating', mode = nil", None, None),
            ("mode = 'floating', mode = 'nope'", None, None),
            (
                "mode = 'a', mode = 'floating', scrolling_peek = 1, scrolling_peek = 2",
                Some("floating"),
                Some(2),
            ),
            (
                "other = true, frob = f(1, 2), mode = 'floating'",
                Some("floating"),
                None,
            ),
        ] {
            let theme = Keys::from_theme_text(&table_of(lines));
            assert_eq!(theme.mode.as_deref(), mode, "{lines}");
            assert_eq!(theme.scrolling_peek, peek, "{lines}");
        }
        for text in not_files() {
            assert_eq!(Keys::from_theme_text(&text), Keys::default(), "{text:.40}");
        }
    }

    /// A level that is not UTF-8 reads with the replacement character: bytes
    /// in a comment cost nothing, and such bytes elsewhere make it no file.
    #[test]
    fn a_level_that_is_not_utf8_is_read_as_text_with_replacements() {
        let theme = theme_text_of(Some("scrolling"), Some(32));
        let comment = b"-- r\xe9gl\xe9\nreturn { mode = 'floating' }\n".as_slice();
        let (_dir, home, state) = two_levels("latin1", Some(comment), Some(&theme));
        assert_eq!(effective_with(&home, Some(&state)).mode.origin, "person");
        // Written by hand as far as the clear can tell: kept as it is.
        let keys = Keys {
            mode: Some("floating".into()),
            scrolling_peek: None,
        };
        assert_eq!(
            person_clear_with(FileWriter::Real, &home),
            Ok(Cleared { keys, kept: true })
        );
        assert_eq!(std::fs::read(modes_file(&home)).unwrap(), comment);
        std::fs::write(theme_file(&state), comment).unwrap();
        assert_eq!(
            effective_with(&home, Some(&state)).mode.theme.as_deref(),
            Some("floating")
        );
        std::fs::write(modes_file(&home), b"\xff\xfe\n").unwrap();
        std::fs::write(theme_file(&state), b"\xff\xfe").unwrap();
        let found = effective_with(&home, Some(&state));
        assert_eq!(
            (found.mode.origin, found.scrolling_peek.origin),
            ("default", "default")
        );
    }

    /// A person's file that is no file: the theme level applies in full, and
    /// the file is left as it is (a folder in its place too).
    #[test]
    fn a_person_file_that_counts_as_no_file_lets_the_theme_apply_in_full() {
        let theme = theme_text_of(Some("scrolling"), Some(32));
        let texts: Vec<&[u8]> = vec![
            b"this is not a table (",
            b"return { mode = \"tiling\" } print(1)\n",
            b"return 5\n",
            b"return\n",
            b"\xff\xfe\n",
            b"",
        ];
        for person in texts {
            let (_dir, home, state) = two_levels("eff-broken-person", Some(person), Some(&theme));
            let found = effective_with(&home, Some(&state));
            assert_eq!(found.mode.origin, "theme", "{person:?}");
            assert_eq!(found.mode.value, "scrolling", "{person:?}");
            assert_eq!(found.mode.person, None, "{person:?}");
            assert_eq!(found.scrolling_peek.origin, "theme", "{person:?}");
            assert_eq!(found.scrolling_peek.value, 32, "{person:?}");
            assert_eq!(found.scrolling_peek.person, None, "{person:?}");
            assert_eq!(std::fs::read(modes_file(&home)).unwrap(), person);
        }
        let (_dir, home, state) = two_levels("eff-person-dir", None, Some(&theme));
        std::fs::create_dir_all(modes_file(&home)).unwrap();
        let found = effective_with(&home, Some(&state));
        assert_eq!(found.mode.origin, "theme");
        assert_eq!(found.scrolling_peek.person, None);
    }

    #[test]
    fn person_clear_gives_the_values_back_and_restore_writes_the_same_bytes() {
        let (_dir, home, _state) = two_levels("clear-restore", Some(&full()), None);
        let before = std::fs::read(modes_file(&home)).unwrap();

        let cleared = person_clear_with(FileWriter::Real, &home).unwrap();
        assert_eq!(
            cleared,
            Cleared {
                keys: Keys {
                    mode: Some("scrolling".into()),
                    scrolling_peek: Some(40)
                },
                kept: false
            }
        );
        let middle = std::fs::read(modes_file(&home)).unwrap();
        assert_eq!(get(&middle, "mode"), None);
        assert_eq!(get(&middle, "scrolling_peek"), None);
        // The rest is what an apply of the two deletions makes of the file.
        assert_eq!(
            middle,
            apply(Some(&before), &[delete("mode"), delete("scrolling_peek")]).unwrap()
        );
        assert_eq!(get(&middle, "workspaces.3"), Some(json!("floating")));
        assert_eq!(
            get(&middle, "floating_apps"),
            Some(json!(["pavucontrol", "org.gnome.Calc"]))
        );

        // The answer as it is, given back: the same bytes.
        let answer = serde_json::to_string(&cleared).unwrap();
        assert_eq!(
            answer,
            r#"{"mode":"scrolling","scrolling_peek":40,"kept":false}"#
        );
        assert_eq!(
            person_restore_with(FileWriter::Real, &home, &answer),
            Ok(Restored {
                restored: vec!["mode", "scrolling_peek"]
            })
        );
        assert_eq!(std::fs::read(modes_file(&home)).unwrap(), before);
    }

    #[test]
    fn person_clear_answers_null_for_a_key_that_was_not_there() {
        let only_mode = apply(None, &[set("mode", json!("tiling"))]).unwrap();
        let (_dir, home, _state) = two_levels("clear-one", Some(&only_mode), None);
        let cleared = person_clear_with(FileWriter::Real, &home).unwrap();
        assert_eq!(
            serde_json::to_value(&cleared).unwrap(),
            json!({"mode": "tiling", "scrolling_peek": null, "kept": false})
        );
        assert_eq!(
            std::fs::read(modes_file(&home)).unwrap(),
            apply(None, &[]).unwrap()
        );
        // Restoring only what was there.
        assert_eq!(
            person_restore_with(
                FileWriter::Real,
                &home,
                r#"{"mode":"tiling","scrolling_peek":null}"#
            ),
            Ok(Restored {
                restored: vec!["mode"]
            })
        );
        assert_eq!(std::fs::read(modes_file(&home)).unwrap(), only_mode);
    }

    #[test]
    fn person_clear_with_nothing_to_remove_writes_nothing() {
        // A file with neither key: the same inode, the same bytes.
        let others = apply(None, &[set("workspaces.3", json!("floating"))]).unwrap();
        let (_dir, home, _state) = two_levels("clear-nothing", Some(&others), None);
        let inode = inode_of(&modes_file(&home));
        assert_eq!(
            person_clear_with(FileWriter::Real, &home),
            Ok(Cleared::default())
        );
        assert_eq!(inode_of(&modes_file(&home)), inode);
        assert_eq!(std::fs::read(modes_file(&home)).unwrap(), others);

        // A file written by hand that has neither key is not rewritten either.
        let by_hand = "return {   workspaces = { [\"3\"] = \"floating\" } }\n";
        let (_dir, home, _state) = two_levels("clear-by-hand", Some(by_hand.as_bytes()), None);
        assert_eq!(
            person_clear_with(FileWriter::Real, &home),
            Ok(Cleared::default())
        );
        assert_eq!(std::fs::read_to_string(modes_file(&home)).unwrap(), by_hand);

        // No file: nulls, nothing created, not even the folder.
        let (_dir, home, _state) = two_levels("clear-nofile", None, None);
        let cleared = person_clear_with(FileWriter::Real, &home).unwrap();
        assert_eq!(
            serde_json::to_value(&cleared).unwrap(),
            json!({"mode": null, "scrolling_peek": null, "kept": false})
        );
        assert!(!modes_file(&home).parent().unwrap().exists());
    }

    /// The whole answer of `person-clear` is a good input for `person-restore`
    /// (its `kept` flag is let through there and ignored), and for no other
    /// command.
    #[test]
    fn the_kept_flag_is_let_through_by_person_restore_only() {
        for flag in ["true", "false"] {
            let (_dir, home, _state) = two_levels("kept-flag", None, None);
            let input = format!(r#"{{"mode":"floating","scrolling_peek":null,"kept":{flag}}}"#);
            assert_eq!(
                person_restore_with(FileWriter::Real, &home, &input),
                Ok(Restored {
                    restored: vec!["mode"]
                }),
                "{flag}"
            );
        }
        let (_dir, home, state) = two_levels("kept-flag-bad", None, None);
        for input in [
            r#"{"mode":"floating","kept":1}"#,
            r#"{"kept":"yes"}"#,
            r#"{"kept":null}"#,
        ] {
            assert!(
                person_restore_with(FileWriter::Real, &home, input).is_err(),
                "{input}"
            );
        }
        assert!(!modes_file(&home).exists());
        let why = theme_set_with(
            FileWriter::Real,
            &state,
            r#"{"mode":"floating","kept":false}"#,
        )
        .unwrap_err();
        assert!(why.contains("kept"), "{why}");
        assert!(!theme_file(&state).exists());
    }

    #[test]
    fn person_restore_does_not_overwrite_a_key_set_since() {
        let since = apply(None, &[set("mode", json!("floating"))]).unwrap();
        let (_dir, home, _state) = two_levels("restore-since", Some(&since), None);
        let input = r#"{"mode":"scrolling","scrolling_peek":40}"#;
        assert_eq!(
            person_restore_with(FileWriter::Real, &home, input),
            Ok(Restored {
                restored: vec!["scrolling_peek"]
            })
        );
        let after = std::fs::read(modes_file(&home)).unwrap();
        assert_eq!(get(&after, "mode"), Some(json!("floating")));
        assert_eq!(get(&after, "scrolling_peek"), Some(json!(40)));

        // Both keys set since: nothing restored, nothing written.
        let inode = inode_of(&modes_file(&home));
        let both = r#"{"mode":"tiling","scrolling_peek":0}"#;
        assert_eq!(
            person_restore_with(FileWriter::Real, &home, both),
            Ok(Restored { restored: vec![] })
        );
        assert_eq!(inode_of(&modes_file(&home)), inode);
        assert_eq!(std::fs::read(modes_file(&home)).unwrap(), after);
    }

    #[test]
    fn person_restore_creates_the_file_in_the_fixed_layout_only_when_it_has_something_to_put() {
        let (_dir, home, _state) = two_levels("restore-create", None, None);
        for nothing in ["{}", r#"{"mode":null,"scrolling_peek":null}"#] {
            assert_eq!(
                person_restore_with(FileWriter::Real, &home, nothing),
                Ok(Restored { restored: vec![] })
            );
            assert!(!modes_file(&home).exists(), "{nothing}");
        }
        assert_eq!(
            person_restore_with(FileWriter::Real, &home, r#"{"scrolling_peek":12}"#),
            Ok(Restored {
                restored: vec!["scrolling_peek"]
            })
        );
        assert_eq!(
            std::fs::read(modes_file(&home)).unwrap(),
            apply(None, &[set("scrolling_peek", json!(12))]).unwrap()
        );
        // Through a refusing writer there is an error and no file.
        let (_dir, home, _state) = two_levels("restore-refuse", None, None);
        assert!(person_restore_with(FileWriter::Refuse, &home, r#"{"mode":"tiling"}"#).is_err());
        assert!(!modes_file(&home).exists());
    }

    #[test]
    fn person_restore_refuses_a_bad_input_and_writes_nothing() {
        let (_dir, home, _state) = two_levels("restore-bad", Some(&full()), None);
        let before = std::fs::read(modes_file(&home)).unwrap();
        for input in [
            r#"{"mode":"grid"}"#,
            r#"{"scrolling_peek":121}"#,
            r#"{"scrolling_peek":2.5}"#,
            r#"{"workspaces":{}}"#,
            r#"[]"#,
            "nope",
        ] {
            assert!(
                person_restore_with(FileWriter::Real, &home, input).is_err(),
                "{input}"
            );
        }
        assert_eq!(std::fs::read(modes_file(&home)).unwrap(), before);
    }

    /// A file Settings wrote, however it is laid out, is taken apart by the
    /// strict reader: the clear rewrites it in the provider's layout, and the
    /// answer given back puts the two keys again.
    #[test]
    fn a_settings_file_in_another_layout_is_cleared_and_restored() {
        let text = format!(
            "{HEADER}\n-- note\nreturn {{ mode = \"scrolling\",   scrolling_peek = 9;\n workspaces = {{ [\"3\"] = \"floating\" }} }}\n"
        );
        let (_dir, home, _state) = two_levels("clear-layout", Some(text.as_bytes()), None);
        let cleared = person_clear_with(FileWriter::Real, &home).unwrap();
        assert_eq!(
            serde_json::to_string(&cleared).unwrap(),
            r#"{"mode":"scrolling","scrolling_peek":9,"kept":false}"#
        );
        assert_eq!(
            std::fs::read(modes_file(&home)).unwrap(),
            apply(None, &[set("workspaces.3", json!("floating"))]).unwrap()
        );
        let answer = serde_json::to_string(&cleared).unwrap();
        assert_eq!(
            person_restore_with(FileWriter::Real, &home, &answer),
            Ok(Restored {
                restored: vec!["mode", "scrolling_peek"]
            })
        );
        let after = std::fs::read(modes_file(&home)).unwrap();
        assert_eq!(get(&after, "mode"), Some(json!("scrolling")));
        assert_eq!(get(&after, "scrolling_peek"), Some(json!(9)));
        assert_eq!(get(&after, "workspaces.3"), Some(json!("floating")));
    }

    /// A text that counts as no file (module doc) carries nothing: no error,
    /// nothing taken out, nothing put back, nothing written.
    #[test]
    fn a_person_file_that_counts_as_no_file_is_left_alone_by_clear_and_restore() {
        let mut texts: Vec<Vec<u8>> = not_files().into_iter().map(String::into_bytes).collect();
        texts.extend([
            b"not lua at all (".to_vec(),
            b"return 5\n".to_vec(),
            b"\xff\xfe\n".to_vec(),
            Vec::new(),
            // Settings' own first line, and a no-break space, which Lua
            // refuses and the strict reader does not skip.
            format!("{HEADER}\nreturn {{\u{a0}\n    mode = \"floating\",\n}}\n").into_bytes(),
        ]);
        for text in texts {
            let (_dir, home, _state) = two_levels("not-loaded", Some(text.as_slice()), None);
            let inode = inode_of(&modes_file(&home));
            // No error, nothing taken out, nothing put back, nothing written.
            assert_eq!(
                person_clear_with(FileWriter::Real, &home),
                Ok(Cleared::default()),
                "{text:?}"
            );
            assert_eq!(
                person_restore_with(
                    FileWriter::Real,
                    &home,
                    r#"{"mode":"floating","scrolling_peek":3}"#
                ),
                Ok(Restored { restored: vec![] }),
                "{text:?}"
            );
            assert_eq!(std::fs::read(modes_file(&home)).unwrap(), text, "{text:?}");
            assert_eq!(inode_of(&modes_file(&home)), inode, "{text:?}");
        }
        // A folder in the file's place is left alone too.
        let (_dir, home, _state) = two_levels("clear-dir", None, None);
        std::fs::create_dir_all(modes_file(&home)).unwrap();
        assert_eq!(
            person_clear_with(FileWriter::Real, &home),
            Ok(Cleared::default())
        );
        assert_eq!(
            person_restore_with(FileWriter::Real, &home, r#"{"mode":"floating"}"#),
            Ok(Restored { restored: vec![] })
        );
        assert!(modes_file(&home).is_dir());
    }

    /// A named pipe where a level file belongs is no file: the read gives
    /// `None` at once instead of waiting for a writer.
    #[test]
    fn a_level_that_is_a_named_pipe_reads_as_no_file() {
        let dir = crate::testing::test_dir("level-fifo");
        let path = dir.path().join("window-modes.lua");
        crate::testing::make_fifo(&path);
        assert_eq!(level_text(&path), None);
    }

    /// A file over the size limit is one this module does not read, whatever
    /// it holds: no file for every command, and it is left as it is. (The base
    /// has no limit: a known difference, the documented one.)
    #[test]
    fn a_person_file_over_the_size_limit_counts_as_no_file() {
        let mut text = b"return { mode = \"floating\" } --".to_vec();
        text.resize(MAX_FILE_BYTES as usize + 1, b'x');
        let theme = theme_text_of(Some("scrolling"), Some(32));
        let (_dir, home, state) = two_levels("too-big", Some(text.as_slice()), Some(&theme));
        let found = effective_with(&home, Some(&state));
        assert_eq!(found.mode.person, None);
        assert_eq!(found.mode.origin, "theme");
        assert_eq!(
            person_clear_with(FileWriter::Real, &home),
            Ok(Cleared::default())
        );
        assert_eq!(
            person_restore_with(FileWriter::Real, &home, r#"{"mode":"floating"}"#),
            Ok(Restored { restored: vec![] })
        );
        assert_eq!(std::fs::read(modes_file(&home)).unwrap(), text);
    }

    /// A file that is not rewritten whole is never rewritten, and
    /// `person-clear` still says what the person carries there, with `kept`:
    /// that is what `effective` says, and it still masks the theme level. Such
    /// a file is one written by hand (its first line is not Settings' own), or
    /// one the strict reader does not read whole, or one with a value that is
    /// not read.
    #[test]
    fn a_person_file_that_is_not_rewritten_is_read_and_kept() {
        let theme = theme_text_of(Some("scrolling"), Some(32));
        let own = |lines: &str| format!("{HEADER}\nreturn {{\n{lines}}}\n");
        // The text, then the mode and the peek the person carries.
        let cases: Vec<(String, Option<&str>, Option<u32>)> = vec![
            // Written by hand: a layout of Settings' own does not make it Settings'.
            (
                "return {\n    mode = \"floating\",\n}\n".into(),
                Some("floating"),
                None,
            ),
            (
                "return { mode = \"tiling\", extra = 1 }\n".into(),
                Some("tiling"),
                None,
            ),
            (
                "--[[ note ]] return { scrolling_peek = 56.5 }\n".into(),
                None,
                Some(57),
            ),
            (
                "-- note\nreturn { mode = 'floating', scrolling_peek = -3 }\n".into(),
                Some("floating"),
                Some(0),
            ),
            // Not a value that is read.
            (
                "return { mode = os.getenv(\"HOME\"), scrolling_peek = 5 }\n".into(),
                Some("tiling"),
                Some(5),
            ),
            // Settings' own first line, and more than the strict reader reads.
            (
                own("    mode = \"bogus\",\n    scrolling_peek = 130,\n"),
                Some("tiling"),
                Some(120),
            ),
            (
                own("    mode = nil,\n    scrolling_peek = 7,\n"),
                None,
                Some(7),
            ),
            (
                own("    mode = \"floating\",\n    mode = \"scrolling\",\n"),
                Some("scrolling"),
                None,
            ),
            (
                own("    scrolling_peek = 0x10,\n"),
                None,
                Some(PEEK_DEFAULT),
            ),
            (
                own("    mode = \"floating\",\n    frob = true,\n"),
                Some("floating"),
                None,
            ),
            (
                own("    scrolling_peek = 5,\n    workspaces = { [\"0\"] = \"floating\" },\n"),
                None,
                Some(5),
            ),
        ];
        for (text, mode, peek) in cases {
            let keys = Keys {
                mode: mode.map(str::to_string),
                scrolling_peek: peek,
            };
            let (_dir, home, state) = two_levels("kept", Some(text.as_bytes()), Some(&theme));
            let inode = inode_of(&modes_file(&home));
            let seen = effective_with(&home, Some(&state));
            assert_eq!(seen.mode.person, keys.mode, "{text:?}");
            assert_eq!(seen.scrolling_peek.person, keys.scrolling_peek, "{text:?}");
            assert_eq!(
                person_clear_with(FileWriter::Real, &home),
                Ok(Cleared { keys, kept: true }),
                "{text:?}"
            );
            // Still there, still masking the theme level.
            let bytes = text.as_bytes();
            assert_eq!(std::fs::read(modes_file(&home)).unwrap(), bytes, "{text:?}");
            assert_eq!(inode_of(&modes_file(&home)), inode, "{text:?}");
            assert_eq!(
                effective_with(&home, Some(&state)).mode.origin == "person",
                seen.mode.person.is_some(),
                "{text:?}"
            );
            // Nothing is put back over it either.
            assert_eq!(
                person_restore_with(
                    FileWriter::Real,
                    &home,
                    r#"{"mode":"floating","scrolling_peek":3}"#
                ),
                Ok(Restored { restored: vec![] }),
                "{text:?}"
            );
            assert_eq!(std::fs::read(modes_file(&home)).unwrap(), bytes, "{text:?}");
        }
        // A file that carries neither key: nothing to keep, nothing to take out.
        let (_dir, home, _state) =
            two_levels("kept-none", Some(&b"return { frob = true }\n"[..]), None);
        assert_eq!(
            person_clear_with(FileWriter::Real, &home),
            Ok(Cleared::default())
        );
        assert_eq!(
            std::fs::read(modes_file(&home)).unwrap(),
            b"return { frob = true }\n"
        );
    }

    /// A key that is there with a value that is not read masks the theme
    /// level with the base's own value (`unread`); the clear keeps it, and the
    /// copy leaves the store as it is.
    #[test]
    fn an_unread_key_masks_the_theme_level_and_says_so() {
        let theme = theme_text_of(Some("scrolling"), Some(32));
        let person = b"return {\n    mode = pick(\"floating\"),\n    scrolling_peek = 0x10,\n}\n";
        let (_dir, home, state) = two_levels("unread", Some(person.as_slice()), Some(&theme));
        let found = effective_with(&home, Some(&state));
        assert_eq!(
            found.mode,
            layer(
                Some("tiling".into()),
                Some("scrolling".into()),
                DEFAULT_MODE.into(),
                true
            )
        );
        assert_eq!(
            found.scrolling_peek,
            layer(Some(PEEK_DEFAULT), Some(32), PEEK_DEFAULT, true)
        );
        let keys = Keys {
            mode: Some("tiling".into()),
            scrolling_peek: Some(PEEK_DEFAULT),
        };
        assert_eq!(
            person_clear_with(FileWriter::Real, &home),
            Ok(Cleared { keys, kept: true })
        );
        assert_eq!(std::fs::read(modes_file(&home)).unwrap(), person);
        // No store, or one that says another mode: the same, and no error.
        assert_eq!(
            copy_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("unchanged")
        );
        assert!(!store_file(&home).exists());
        std::fs::create_dir_all(store_file(&home).parent().unwrap()).unwrap();
        std::fs::write(store_file(&home), r#"{"windowModeGeneral":"floating"}"#).unwrap();
        assert_eq!(
            sync_store_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("unchanged")
        );
        assert_eq!(stored(&home), json!({"windowModeGeneral": "floating"}));
    }

    #[test]
    fn a_write_that_fails_is_still_an_error_for_clear_and_restore() {
        let (_dir, home, _state) = two_levels("clear-refuse", Some(&full()), None);
        let before = std::fs::read(modes_file(&home)).unwrap();
        let why = person_clear_with(FileWriter::Refuse, &home).unwrap_err();
        assert!(why.contains("refused"), "{why}");
        let why =
            person_restore_with(FileWriter::Refuse, &home, r#"{"mode":"floating"}"#).unwrap_err();
        assert!(why.contains("refused"), "{why}");
        assert_eq!(std::fs::read(modes_file(&home)).unwrap(), before);
    }

    // ------------------------------------------ the copy takes the theme level

    #[test]
    fn the_store_copy_takes_the_themes_mode_when_the_person_has_none() {
        // No person's file, a theme level: the copy acts.
        let (_dir, home, state) = two_levels(
            "copy-theme",
            None,
            Some(&theme_text_of(Some("scrolling"), None)),
        );
        assert_eq!(
            copy_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("written")
        );
        assert_eq!(stored(&home), json!({"windowModeGeneral": "scrolling"}));
        assert_eq!(
            copy_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("unchanged")
        );

        // The person's file without a mode: still the theme's.
        let only_peek = apply(None, &[set("scrolling_peek", json!(30))]).unwrap();
        let (_dir, home, state) = two_levels(
            "copy-theme-peek-person",
            Some(&only_peek),
            Some(&theme_text_of(Some("floating"), Some(20))),
        );
        assert_eq!(
            copy_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("written")
        );
        assert_eq!(stored(&home), json!({"windowModeGeneral": "floating"}));

        // The person's mode wins.
        let (_dir, home, state) = two_levels(
            "copy-person-wins",
            Some(&full()),
            Some(&theme_text_of(Some("floating"), None)),
        );
        assert_eq!(
            copy_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("written")
        );
        assert_eq!(stored(&home), json!({"windowModeGeneral": "scrolling"}));

        // A theme level with no mode, and nothing from the person: the default.
        let (_dir, home, state) = two_levels(
            "copy-theme-no-mode",
            None,
            Some(&theme_text_of(None, Some(20))),
        );
        assert_eq!(
            copy_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("written")
        );
        assert_eq!(stored(&home), json!({"windowModeGeneral": "tiling"}));

        // A theme level that cannot be read, and nothing from the person: no
        // level, so the base's own mode, as for an unreadable person's file.
        let (_dir, home, state) = two_levels("copy-theme-garbage", None, Some("garbage (\n"));
        std::fs::create_dir_all(store_file(&home).parent().unwrap()).unwrap();
        std::fs::write(store_file(&home), r#"{"windowModeGeneral":"scrolling"}"#).unwrap();
        assert_eq!(
            copy_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("written")
        );
        assert_eq!(stored(&home), json!({"windowModeGeneral": "tiling"}));
    }

    #[test]
    fn the_start_up_copy_acts_with_a_theme_level_and_no_person_file() {
        let (_dir, home, state) = two_levels(
            "sync-theme",
            None,
            Some(&theme_text_of(Some("scrolling"), None)),
        );
        // Not "no file": the theme level is a file to act on.
        assert_eq!(
            sync_store_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("written")
        );
        assert_eq!(stored(&home), json!({"windowModeGeneral": "scrolling"}));
        // Without a state folder it is the former answer.
        let (_dir, home, _state) = two_levels("sync-theme-nostate", None, None);
        assert_eq!(
            sync_store_with_theme(FileWriter::Real, &home, None),
            Copied::of("noFile")
        );
        assert!(!store_file(&home).parent().unwrap().exists());
        // Neither level: still nothing at all.
        let (_dir, home, state) = two_levels("sync-neither", None, None);
        assert_eq!(
            sync_store_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("noFile")
        );
        assert!(!store_file(&home).parent().unwrap().exists());
    }
}
