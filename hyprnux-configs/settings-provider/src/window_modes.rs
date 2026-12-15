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
//! writes it in one fixed layout and reads back only that grammar: a
//! `return { ... }` of strings, whole numbers and tables, `--` line comments,
//! `name =` and `["text"] =` fields, double-quoted strings with the escapes
//! `\\` and `\"`, numbers as plain digits (no sign, no point, no leading
//! zero). Anything else, or a top-level field it does not know, is refused
//! (`accepts` says no, the other operations fail): such a file is never
//! overwritten.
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
//!   value in force, its `origin` (`person`, `theme` or `default`) and what
//!   each level carries (`null` for nothing);
//! - `window-modes person-clear` ([`person_clear`]): takes the two keys out of
//!   the person's file, through the same edit the provider's `apply` makes,
//!   and answers the values they had (`{"mode":"tiling","scrolling_peek":null}`,
//!   `null` for a key that was not there). That answer is the only copy of
//!   the values: the file is written before the command exits. Nothing is
//!   written when there is nothing to take out or no file;
//! - `window-modes person-restore` ([`person_restore`]): reads that same
//!   object and puts each key back only while the person's file does not carry
//!   it (a value the person set since wins), creating the file in the
//!   provider's layout when there is none. It answers
//!   `{"restored":["mode"]}`, the keys written.
//!
//! # What a level holds never makes them fail
//!
//! `effective`, `person-clear` and `person-restore` read the two levels as the
//! base does (`lib/modes.lua`, `parse` and `parse_theme`), and the base never
//! refuses: prudence there means degrading. Only their own input (a bad JSON
//! object for `person-restore`), an unknown config folder and a write that
//! fails are errors. Otherwise:
//!
//! - a key of the person's file with a value the base does not take counts as
//!   the base takes it ([`base_mode`], [`base_peek`]: an unknown mode is
//!   `tiling`, a peek above 120 is 120, a value that is not a number is 44),
//!   still masks the theme level, and is what `effective` reports, what
//!   `person-clear` answers and what `person-restore` finds in place; a key
//!   written twice is the last one, as in a Lua table;
//! - a person's file this module cannot read (not UTF-8 text, too big, not a
//!   `return` of literals in the grammar above) counts as no file, as it does
//!   for the base when its loader refuses it: nothing to report, nothing to
//!   take out, nothing to put back, and the file is left as it is. So does a
//!   file whose two keys can be read but that cannot be written back whole (a
//!   bad workspace or class, a field this module does not know) for
//!   `person-clear` and `person-restore`, while `effective` still reports its
//!   two keys;
//! - a theme level this module cannot read counts as no level. In one it can
//!   read, a key the base does not know, or one with a value it does not take
//!   (a bad mode, a peek above 120), is ignored and the base's own value
//!   applies; a key written twice is the last one.
//!
//! The base reads a file in full Lua, this module in the grammar above (what
//! this crate writes): a file edited by hand outside it, with a negative or
//! fractional peek or a long comment, loads in the base and counts as no file
//! here.

use std::collections::BTreeMap;
use std::io::Read;
use std::path::{Path, PathBuf};

use hyprnux_settings_provider::{Accepted, Edit, ErrorCode, Handler, Hello, Op, WireError};
use serde::Serialize;
use serde_json::{Map, Value};

use crate::update::{update_file, FileWriter, UpdateError, Updated};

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

/// The general mode the base makes of the `mode` of the person's file
/// (`lib/modes.lua`, `parse`): the mode it says, else [`DEFAULT_MODE`].
fn base_mode(lit: &Lit) -> String {
    match lit {
        Lit::Str(text) if valid_mode(text) => text.clone(),
        Lit::Str(_) | Lit::Int(_) | Lit::Table(_) => DEFAULT_MODE.to_string(),
    }
}

/// The peek the base makes of the `scrolling_peek` of the person's file
/// (`parse`): a whole number is bounded to [`PEEK_MAX`], anything else is
/// [`PEEK_DEFAULT`].
fn base_peek(lit: &Lit) -> u32 {
    match lit {
        Lit::Int(n) => u32::try_from(*n).map_or(PEEK_MAX, |n| n.min(PEEK_MAX)),
        Lit::Str(_) | Lit::Table(_) => PEEK_DEFAULT,
    }
}

/// A workspace number written plainly (`7`, never `07` or `+7`), 1 to 99.
fn workspace_number(text: &str) -> Option<u32> {
    if text.is_empty() || !text.bytes().all(|b| b.is_ascii_digit()) || text.starts_with('0') {
        return None;
    }
    let n: u32 = text.parse().ok()?;
    (1..=WORKSPACE_MAX).contains(&n).then_some(n)
}

// ---------------------------------------------------------------- the reader

/// A literal of the file's grammar.
#[derive(Debug, PartialEq)]
enum Lit {
    Str(String),
    /// Plain digits: no sign, no point, no leading zero, at most nine of them.
    Int(u64),
    /// Fields in order: the name or `["text"]` key (`None` for a position) and the value.
    Table(Vec<(Option<String>, Lit)>),
}

struct Reader {
    chars: Vec<char>,
    at: usize,
}

type Parsed<T> = Result<T, String>;

impl Reader {
    fn new(text: &str) -> Self {
        Self {
            chars: text.chars().collect(),
            at: 0,
        }
    }

    fn peek(&self) -> Option<char> {
        self.chars.get(self.at).copied()
    }

    /// Spaces, line breaks and `--` line comments. A long comment (`--[[`) is not read.
    fn skip(&mut self) -> Parsed<()> {
        loop {
            match self.peek() {
                Some(c) if c.is_whitespace() => self.at += 1,
                Some('-') if self.chars.get(self.at + 1) == Some(&'-') => {
                    if self.chars.get(self.at + 2) == Some(&'[') {
                        return Err("a long comment is not read".into());
                    }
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
            Some('{') if depth < 3 => self.table(depth),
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
                    fields.push((Some(key), self.value(depth + 1)?));
                }
                Some(c) if c.is_ascii_alphabetic() || c == '_' => {
                    let name = self.word();
                    self.eat('=')?;
                    fields.push((Some(name), self.value(depth + 1)?));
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
            Lit::Str(_) | Lit::Int(_) => Err("expected a table".into()),
        }
    }
}

fn as_str(lit: &Lit, what: &str) -> Parsed<String> {
    match lit {
        Lit::Str(s) => Ok(s.clone()),
        Lit::Int(_) | Lit::Table(_) => Err(format!("{what}: expected a text")),
    }
}

impl Modes {
    /// What `bytes` hold (`None`: no file yet, the empty one).
    fn read(bytes: Option<&[u8]>) -> Parsed<Self> {
        Self::read_with(bytes, false)
    }

    /// [`Modes::read`], and with `lenient` the two keys the theme level shares
    /// are read as the base reads them ([`base_mode`], [`base_peek`]) and may
    /// be written twice, the last one counting: a wrong value or a repeated
    /// key then does not make the file unreadable. Everything else is as
    /// strict as ever.
    fn read_with(bytes: Option<&[u8]>, lenient: bool) -> Parsed<Self> {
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
            let shared = lenient && matches!(key, "mode" | "scrolling_peek");
            if !shared && seen.contains(&key) {
                return Err(format!("window-modes.lua: {key} twice"));
            }
            seen.push(key);
            match (key, lit) {
                ("mode", lit) if lenient => out.mode = Some(base_mode(lit)),
                ("scrolling_peek", lit) if lenient => out.peek = Some(base_peek(lit)),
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

/// The general mode the base takes from the bytes of `window-modes.lua`
/// (`None`: no file yet), as `lib/modes.lua` reads it: the file's `mode` (the
/// last one, as a Lua table constructor keeps it) when it is one of the
/// [`MODES`], [`DEFAULT_MODE`] when there is none or it is not one, and a
/// top-level field it does not know is not a reason to say nothing (the base
/// ignores it and says so once). Only a file outside the grammar this module
/// reads (not UTF-8, not a `return` of literals) gives `None`: what the base
/// makes of it is not known here.
pub fn general_mode(bytes: Option<&[u8]>) -> Option<&'static str> {
    let Some(bytes) = bytes else {
        return Some(DEFAULT_MODE);
    };
    match mode_field(bytes) {
        Field::Unknown => None,
        Field::Absent => Some(DEFAULT_MODE),
        Field::Said(mode) => Some(mode.unwrap_or(DEFAULT_MODE)),
    }
}

/// What a data file's `mode` field says, as the base reads it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Field {
    /// The bytes are outside the grammar this module reads: not known.
    Unknown,
    /// The file has no `mode` field.
    Absent,
    /// It has one (the last, as a Lua table constructor keeps it): one of the
    /// [`MODES`], or `None` for a value the base does not take.
    Said(Option<&'static str>),
}

fn mode_field(bytes: &[u8]) -> Field {
    let Ok(text) = std::str::from_utf8(bytes) else {
        return Field::Unknown;
    };
    let Ok(Lit::Table(fields)) = Reader::new(text).file() else {
        return Field::Unknown;
    };
    match fields
        .iter()
        .rev()
        .find(|(key, _)| key.as_deref() == Some("mode"))
    {
        None => Field::Absent,
        Some((_, Lit::Str(text))) => Field::Said(MODES.iter().copied().find(|mode| mode == text)),
        Some((_, Lit::Int(_) | Lit::Table(_))) => Field::Said(None),
    }
}

/// One of the two files the general mode comes from, as it was read.
#[derive(Debug, Clone, Copy)]
enum Level<'a> {
    Missing,
    /// There, but not readable as text, or too big.
    Unreadable,
    Bytes(&'a [u8]),
}

impl<'a> Level<'a> {
    fn of(file: &crate::input_session::WireFile, text: &'a Option<String>) -> Self {
        match (file.exists, text) {
            (false, _) => Self::Missing,
            (true, None) => Self::Unreadable,
            (true, Some(text)) => Self::Bytes(text.as_bytes()),
        }
    }
}

/// The general mode in force, from the person's file and the theme level:
/// the person's `mode` when that file carries the key (a bad value gives
/// [`DEFAULT_MODE`], never the theme's: the key masks it), else the theme
/// level's, else [`DEFAULT_MODE`]. `None` when the level that decides is
/// outside the grammar this module reads ([`general_mode`]'s meaning): what
/// the base makes of it is not known here. The theme level is looked at only
/// when the person's file has no `mode` key.
fn mode_in_force<'a>(person: Level<'a>, theme: Level<'a>) -> Option<&'static str> {
    let deciding = match person {
        Level::Missing => theme,
        Level::Unreadable => return None,
        Level::Bytes(bytes) => match mode_field(bytes) {
            Field::Unknown => return None,
            Field::Said(_) => person,
            Field::Absent => theme,
        },
    };
    match deciding {
        Level::Missing => general_mode(None),
        Level::Unreadable => None,
        Level::Bytes(bytes) => general_mode(Some(bytes)),
    }
}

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

/// The store text once its `windowModeGeneral` says `mode` (or says nothing
/// for `None`): `None` when there is nothing to write (the key already is
/// that, or `text` is no store yet and there is nothing to say). The other
/// keys are kept as they are, the text written as Settings writes a store
/// (pretty JSON, sorted keys, no final newline).
fn store_with_mode(text: Option<&str>, mode: Option<&str>) -> Result<Option<String>, CopyError> {
    let mut store = match text {
        None => Map::new(),
        Some(text) => match serde_json::from_str::<Value>(text) {
            Ok(Value::Object(store)) => store,
            _ => return Err(CopyError::InvalidStore),
        },
    };
    let already = store.get(GENERAL_MODE_KEY).and_then(Value::as_str) == mode;
    match mode {
        Some(_) if already => return Ok(None),
        Some(mode) => {
            store.insert(GENERAL_MODE_KEY.into(), Value::from(mode));
        }
        None => {
            if store.remove(GENERAL_MODE_KEY).is_none() {
                return Ok(None);
            }
        }
    }
    Ok(Some(
        serde_json::to_string_pretty(&Value::Object(store)).expect("a JSON object is text"),
    ))
}

/// What [`copy_general_mode`] and [`sync_store`] did: `word` is `written`
/// (the store changed), `unchanged` (it already said it), `noSession` (not in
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
/// no such folder is known), and the general mode in force ([`mode_in_force`],
/// with the same meaning of `None`: a file that decides is there but not
/// readable as text, or too big).
fn read_mode(home: &Path, state: Option<&Path>) -> (bool, Option<&'static str>) {
    let (person_file, person_text) =
        crate::input_session::read_data_file(&modes_file(home), HEADER);
    let theme =
        state.map(|state| crate::input_session::read_data_file(&theme_file(state), THEME_HEADER));
    let theme_level = match &theme {
        Some((file, text)) => Level::of(file, text),
        None => Level::Missing,
    };
    let mode = mode_in_force(Level::of(&person_file, &person_text), theme_level);
    let theme_exists = theme.as_ref().is_some_and(|(file, _)| file.exists);
    (person_file.exists || theme_exists, mode)
}

/// Puts `mode` (`None`: no key) into the store under the config folder
/// `home`, through the `writer` that may write there.
fn write_mode(writer: FileWriter, home: &Path, mode: Option<&'static str>) -> Copied {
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
    write_mode(writer, home, read_mode(home, state).1)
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
        (true, mode) => write_mode(writer, home, mode),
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
/// the theme level's, else [`DEFAULT_MODE`]. Every run, whatever the save
/// changed, so the copy is true after any of them. A level that says no valid
/// mode gives [`DEFAULT_MODE`], one the module cannot read removes the key
/// (the page then treats the mode as not Scrolling, its switch staying
/// active), and a store that is not a JSON object is left alone. Outside a
/// Hyprland session nothing is copied (the data files are the
/// session's).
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
    /// value. A `null` stands for no value only when `null_ok`.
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

    /// What a person's file carries of the two keys, as the base reads them
    /// ([`base_mode`], [`base_peek`]): a key with a bad value is there all the
    /// same, and a key written twice is the last one, as in a Lua table.
    fn of_fields(fields: &[(Option<String>, Lit)]) -> Self {
        Self {
            mode: last_of(fields, "mode").map(base_mode),
            scrolling_peek: last_of(fields, "scrolling_peek").map(base_peek),
        }
    }

    /// What a theme level's text holds, as the base reads it (`parse_theme`):
    /// each of the two keys when its last occurrence has a good value. A key
    /// with a bad value is ignored (nothing is bounded), so are the keys this
    /// module does not know, and a text that is not a table of literals in the
    /// grammar above holds nothing.
    fn from_theme_text(text: &str) -> Self {
        let Ok(Lit::Table(fields)) = Reader::new(text).file() else {
            return Self::default();
        };
        Self {
            mode: match last_of(&fields, "mode") {
                Some(Lit::Str(mode)) if valid_mode(mode) => Some(mode.clone()),
                _ => None,
            },
            scrolling_peek: match last_of(&fields, "scrolling_peek") {
                Some(Lit::Int(n)) => valid_peek(*n),
                _ => None,
            },
        }
    }
}

/// The value of the last field of a table named `name`, which is the one a Lua
/// table constructor keeps.
fn last_of<'a>(fields: &'a [(Option<String>, Lit)], name: &str) -> Option<&'a Lit> {
    fields
        .iter()
        .rev()
        .find(|(key, _)| key.as_deref() == Some(name))
        .map(|(_, lit)| lit)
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
/// nothing).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Layer<T> {
    pub value: T,
    pub origin: &'static str,
    pub person: Option<T>,
    pub theme: Option<T>,
}

/// What `window-modes effective` answers:
///
/// ```json
/// {"mode":{"value":"scrolling","origin":"theme","person":null,"theme":"scrolling"},
///  "scrolling_peek":{"value":32,"origin":"theme","person":null,"theme":32}}
/// ```
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Effective {
    pub mode: Layer<String>,
    pub scrolling_peek: Layer<u32>,
}

fn layer<T: Clone>(person: Option<T>, theme: Option<T>, default: T) -> Layer<T> {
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
    }
}

/// What the person's file carries of the two keys, as the base reads them
/// (module doc): nothing for a file that is not there or that this module
/// cannot read.
fn read_person(home: &Path) -> Keys {
    match read_text(&modes_file(home), HEADER) {
        Ok(Some(text)) => match Reader::new(&text).file() {
            Ok(Lit::Table(fields)) => Keys::of_fields(&fields),
            _ => Keys::default(),
        },
        Ok(None) | Err(_) => Keys::default(),
    }
}

/// What the theme level carries (module doc): nothing for a file that is not
/// there or that this module cannot read.
fn read_theme(state: &Path) -> Keys {
    match read_text(&theme_file(state), THEME_HEADER) {
        Ok(Some(text)) => Keys::from_theme_text(&text),
        Ok(None) | Err(_) => Keys::default(),
    }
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
        mode: layer(person.mode, theme.mode, DEFAULT_MODE.to_string()),
        scrolling_peek: layer(person.scrolling_peek, theme.scrolling_peek, PEEK_DEFAULT),
    }
}

// --- person-clear and person-restore

/// Takes `mode` and `scrolling_peek` out of the person's file and answers the
/// values they had as the base reads them (`null`: the key was not there), as
/// [`Keys`] writes them. The rest of the file is what the provider's `apply`
/// makes of it with those two deletions. The answer is the only copy of the
/// values: the file is written before this returns. A file that is not there,
/// or has neither key, is not written; one this module cannot read or write
/// back whole counts as no file (module doc): `null` for both keys, and it is
/// left as it is.
pub fn person_clear(session: &crate::input_session::InputSession) -> Result<Keys, String> {
    let home = session.config_home().ok_or(NO_CONFIG)?;
    person_clear_with(session.writer(), &home)
}

/// [`person_clear`] over its places: the config folder `home` and the
/// `writer` that may write there.
fn person_clear_with(writer: FileWriter, home: &Path) -> Result<Keys, String> {
    let path = modes_file(home);
    if read_text(&path, HEADER).is_err() {
        return Ok(Keys::default());
    }
    let mut before = Keys::default();
    update_file(
        writer,
        &path,
        false,
        |text| -> Result<Option<String>, Fail> {
            let Some(text) = text else {
                return Ok(None);
            };
            let Ok(mut modes) = Modes::read_with(Some(text.as_bytes()), true) else {
                return Ok(None);
            };
            before = Keys::of(&modes);
            if before.is_empty() {
                return Ok(None);
            }
            for key in ["mode", "scrolling_peek"] {
                modes
                    .apply_one(&Edit::Delete {
                        key: key.to_string(),
                    })
                    .map_err(wire)?;
            }
            Ok(Some(text_of(modes.write())))
        },
    )
    .map_err(|fail| fail.0)?;
    Ok(before)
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
/// back nothing is written. A file this module cannot read or write back whole
/// counts as one that carries them (module doc): nothing is restored and it is
/// left as it is. Only a bad `input` is an error.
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
            let Ok(mut modes) = Modes::read_with(text.map(str::as_bytes), true) else {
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

    /// The general mode, as the base reads the file (`lib/modes.lua`).
    #[test]
    fn the_general_mode_is_read_as_the_base_reads_it() {
        assert!(MODES.contains(&DEFAULT_MODE));
        let of = |text: &str| general_mode(Some(text.as_bytes()));
        // No file, no field, a field that is no mode: the base's own.
        assert_eq!(general_mode(None), Some("tiling"));
        assert_eq!(
            general_mode(Some(&apply(None, &[]).unwrap())),
            Some("tiling")
        );
        assert_eq!(of("return { mode = \"oblique\" }"), Some("tiling"));
        assert_eq!(of("return { mode = { \"scrolling\" } }"), Some("tiling"));
        // What Settings wrote.
        assert_eq!(general_mode(Some(&full())), Some("scrolling"));
        let floating = apply(None, &[set("mode", json!("floating"))]).unwrap();
        assert_eq!(general_mode(Some(&floating)), Some("floating"));
        // The last field wins, the bracket form is the same field, an unknown field is ignored.
        assert_eq!(
            of("return { mode = \"floating\", mode = \"scrolling\" }"),
            Some("scrolling")
        );
        assert_eq!(
            of("return { [\"mode\"] = \"scrolling\" }"),
            Some("scrolling")
        );
        assert_eq!(
            of("-- a comment\nreturn { frob = \"x\", mode = \"scrolling\" }"),
            Some("scrolling")
        );
        // A workspace's mode is not the general one.
        assert_eq!(
            of("return { workspaces = { [\"2\"] = \"scrolling\" } }"),
            Some("tiling")
        );
        // Outside the grammar: not known.
        assert_eq!(of("return foo()"), None);
        assert_eq!(of("not lua at all"), None);
        assert_eq!(of("--[[ long ]] return { mode = \"scrolling\" }"), None);
        assert_eq!(general_mode(Some(&[0xff, 0xfe])), None);
    }

    /// The store text: the other keys kept, Settings' own way of writing it.
    #[test]
    fn the_store_keeps_its_other_keys_and_is_written_as_settings_writes_it() {
        let written = |text: Option<&str>, mode: Option<&str>| store_with_mode(text, mode).unwrap();
        // No store yet.
        assert_eq!(
            written(None, Some("scrolling")).as_deref(),
            Some("{\n  \"windowModeGeneral\": \"scrolling\"\n}")
        );
        assert_eq!(written(None, None), None);
        // Other keys are kept, the keys sorted, and a number or a list stays as it is.
        let before = r#"{"zeta": [1, 2.5, "x"], "input": {"touchpad": {"tap_to_click": true}}}"#;
        let after = written(Some(before), Some("floating")).unwrap();
        let expected = json!({
            "input": {"touchpad": {"tap_to_click": true}},
            "windowModeGeneral": "floating",
            "zeta": [1, 2.5, "x"],
        });
        assert_eq!(after, serde_json::to_string_pretty(&expected).unwrap());
        assert!(!after.ends_with('\n'));
        // Already that mode: nothing to write. Another, or a value that is no text: written.
        assert_eq!(written(Some(&after), Some("floating")), None);
        assert!(written(Some(&after), Some("scrolling")).is_some());
        assert_eq!(
            written(Some(r#"{"windowModeGeneral": 5}"#), Some("tiling")).as_deref(),
            Some("{\n  \"windowModeGeneral\": \"tiling\"\n}")
        );
        // No mode known: the key goes, the others stay, and nothing is written when it is not there.
        assert_eq!(
            written(Some(&after), None),
            Some(
                serde_json::to_string_pretty(
                    &json!({"input": {"touchpad": {"tap_to_click": true}}, "zeta": [1, 2.5, "x"]})
                )
                .unwrap()
            )
        );
        assert_eq!(written(Some(r#"{"a": 1}"#), None), None);
        // Not an object: never overwritten.
        for bad in ["", "not json", "[1]", "\"x\"", "null", "{\"a\": 1"] {
            assert!(
                matches!(
                    store_with_mode(Some(bad), Some("tiling")),
                    Err(CopyError::InvalidStore)
                ),
                "{bad:?}"
            );
        }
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

        // A file this module cannot read: no copy at all, the rest of the store stays.
        std::fs::write(modes_file(&home), [0xff, 0xfe]).unwrap();
        assert_eq!(copy(&home), Copied::of("written"));
        assert_eq!(
            stored(&home),
            json!({"input": {"touchpad": {"tap_to_click": false}}, "workspacePins": ["a"]})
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
        // A file this module cannot read removes the key: the page's switch stays active.
        std::fs::write(modes_file(&home), [0xff, 0xfe]).unwrap();
        assert_eq!(sync(&home), Copied::of("written"));
        assert_eq!(stored(&home), json!({"workspacePins": ["a"]}));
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

    /// The standard's conformance lines, with this provider's format in place of their `myfmt`.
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
    }

    #[test]
    fn effective_names_the_level_each_value_comes_from() {
        let person_mode = br#"return { mode = "floating" }"#.as_slice();
        let person_peek = b"return { scrolling_peek = 80 }".as_slice();
        let theme = theme_text_of(Some("scrolling"), Some(32));

        // Nothing at all: the defaults, no error.
        let (_dir, home, state) = two_levels("eff-none", None, None);
        let found = effective_with(&home, Some(&state));
        assert_eq!(found.mode, layer(None, None, DEFAULT_MODE.to_string()));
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

    /// The mode and the peek the base makes of a wrong value are the ones the
    /// Lua tests pin (`tests/unit/test_modes.lua`, the person's file masks the
    /// theme level with them).
    #[test]
    fn a_wrong_value_is_the_one_the_base_makes_of_it() {
        assert_eq!(base_mode(&Lit::Str("floating".into())), "floating");
        for lit in [
            Lit::Str("bogus".into()),
            Lit::Str(String::new()),
            Lit::Int(5),
            Lit::Table(vec![]),
        ] {
            assert_eq!(base_mode(&lit), DEFAULT_MODE, "{lit:?}");
        }
        assert_eq!(base_peek(&Lit::Int(0)), 0);
        assert_eq!(base_peek(&Lit::Int(77)), 77);
        assert_eq!(base_peek(&Lit::Int(u64::from(PEEK_MAX))), PEEK_MAX);
        for above in [121, 130, 999_999_999, u64::MAX] {
            assert_eq!(base_peek(&Lit::Int(above)), PEEK_MAX, "{above}");
        }
        for lit in [Lit::Str("wide".into()), Lit::Table(vec![])] {
            assert_eq!(base_peek(&lit), PEEK_DEFAULT, "{lit:?}");
        }
    }

    /// The person's file with `lines` for the two keys, and a workspace that
    /// the clear leaves alone.
    fn person_with(lines: &str) -> String {
        format!(
            "return {{\n{lines}    workspaces = {{\n        [\"3\"] = \"floating\",\n    }},\n}}\n"
        )
    }

    #[test]
    fn effective_reads_a_wrong_value_of_the_person_as_the_base_does() {
        let theme = theme_text_of(Some("scrolling"), Some(32));
        for (lines, mode, peek) in [
            (
                "    mode = \"bogus\",\n    scrolling_peek = 130,\n",
                "tiling",
                PEEK_MAX,
            ),
            (
                "    mode = 5,\n    scrolling_peek = \"wide\",\n",
                "tiling",
                PEEK_DEFAULT,
            ),
            (
                "    mode = {},\n    scrolling_peek = {},\n",
                "tiling",
                PEEK_DEFAULT,
            ),
            (
                "    mode = \"floating\",\n    mode = \"scrolling\",\n    scrolling_peek = 5,\n    scrolling_peek = 9,\n",
                "scrolling",
                9,
            ),
        ] {
            let person = person_with(lines);
            let (_dir, home, state) =
                two_levels("eff-wrong", Some(person.as_bytes()), Some(&theme));
            let found = effective_with(&home, Some(&state));
            // The person's key masks the theme level, with the value the base reads.
            assert_eq!(found.mode.origin, "person", "{lines}");
            assert_eq!(found.mode.value, mode, "{lines}");
            assert_eq!(found.mode.person.as_deref(), Some(mode), "{lines}");
            assert_eq!(found.mode.theme.as_deref(), Some("scrolling"));
            assert_eq!(found.scrolling_peek.origin, "person", "{lines}");
            assert_eq!(found.scrolling_peek.value, peek, "{lines}");
            assert_eq!(found.scrolling_peek.person, Some(peek), "{lines}");
            assert_eq!(found.scrolling_peek.theme, Some(32));
            // Reading changes nothing.
            assert_eq!(std::fs::read_to_string(modes_file(&home)).unwrap(), person);
        }
    }

    #[test]
    fn effective_takes_a_person_file_it_cannot_read_for_no_file() {
        let theme = theme_text_of(Some("scrolling"), Some(32));
        let texts: Vec<&[u8]> = vec![
            b"this is not a table (",
            b"return { mode = \"tiling\", mode = }\n",
            b"return { mode = os.getenv(\"HOME\") }\n",
            b"return 5\n",
            b"\xff\xfe\n",
            b"",
            // The base loads these, the grammar of this module does not (module
            // doc): a long comment, a peek that is not plain digits.
            b"return { mode = \"tiling\" } --[[ more ]]\n",
            b"return { scrolling_peek = 5.5 }\n",
            b"return { scrolling_peek = -3 }\n",
        ];
        for person in texts {
            let (_dir, home, state) = two_levels("eff-broken-person", Some(person), Some(&theme));
            // No person level, so the theme level applies in full (the base
            // does the same for the files it cannot load).
            let found = effective_with(&home, Some(&state));
            assert_eq!(found.mode.origin, "theme", "{person:?}");
            assert_eq!(found.mode.value, "scrolling", "{person:?}");
            assert_eq!(found.mode.person, None, "{person:?}");
            assert_eq!(found.scrolling_peek.origin, "theme", "{person:?}");
            assert_eq!(found.scrolling_peek.value, 32, "{person:?}");
            assert_eq!(found.scrolling_peek.person, None, "{person:?}");
            assert_eq!(std::fs::read(modes_file(&home)).unwrap(), person);
        }
        // A folder in the file's place.
        let (_dir, home, state) = two_levels("eff-person-dir", None, Some(&theme));
        std::fs::create_dir_all(modes_file(&home)).unwrap();
        let found = effective_with(&home, Some(&state));
        assert_eq!(found.mode.origin, "theme");
        assert_eq!(found.scrolling_peek.person, None);
    }

    #[test]
    fn effective_reads_the_theme_level_as_the_base_does() {
        // The theme level's text, then the mode and the peek it carries.
        for (theme, mode, peek) in [
            // A key this module does not know, the person's own keys included.
            (
                "return { mode = \"floating\", other = true, workspaces = {} }\n",
                Some("floating"),
                None,
            ),
            // A key written twice is the last one.
            (
                "return { mode = \"tiling\", mode = \"floating\", scrolling_peek = 1, scrolling_peek = 2 }\n",
                Some("floating"),
                Some(2),
            ),
            (
                "return { mode = \"floating\", mode = \"nope\" }\n",
                None,
                None,
            ),
            // A bad value is ignored, never bounded, and leaves the other key alone.
            (
                "return { mode = \"nope\", scrolling_peek = 121 }\n",
                None,
                None,
            ),
            (
                "return { mode = \"nope\", scrolling_peek = 32 }\n",
                None,
                Some(32),
            ),
            (
                "return { mode = 5, scrolling_peek = \"3\" }\n",
                None,
                None,
            ),
            // Not a table of literals: no level.
            ("return 3\n", None, None),
            ("garbage (\n", None, None),
            ("return { mode = os.getenv(\"HOME\") }\n", None, None),
            ("", None, None),
        ] {
            let (_dir, home, state) = two_levels("eff-theme-degrade", None, Some(theme));
            let found = effective_with(&home, Some(&state));
            assert_eq!(found.mode.theme.as_deref(), mode, "{theme}");
            assert_eq!(found.scrolling_peek.theme, peek, "{theme}");
            assert_eq!(found.mode.person, None, "{theme}");
            let origin = |present: bool| if present { "theme" } else { "default" };
            assert_eq!(found.mode.origin, origin(mode.is_some()), "{theme}");
            assert_eq!(
                found.scrolling_peek.origin,
                origin(peek.is_some()),
                "{theme}"
            );
            // The person's file still wins over whatever the level holds.
            let (_dir, home, state) = two_levels("eff-theme-degrade2", Some(&full()), Some(theme));
            let found = effective_with(&home, Some(&state));
            assert_eq!(found.mode.origin, "person", "{theme}");
            assert_eq!(found.scrolling_peek.value, 40, "{theme}");
        }
        // A theme level that is not text is no level either.
        let (_dir, home, state) = two_levels("eff-theme-bytes", None, None);
        std::fs::create_dir_all(theme_file(&state).parent().unwrap()).unwrap();
        std::fs::write(theme_file(&state), b"\xff\xfe").unwrap();
        assert_eq!(effective_with(&home, Some(&state)).mode.origin, "default");
    }

    #[test]
    fn person_clear_gives_the_values_back_and_restore_writes_the_same_bytes() {
        let (_dir, home, _state) = two_levels("clear-restore", Some(&full()), None);
        let before = std::fs::read(modes_file(&home)).unwrap();

        let cleared = person_clear_with(FileWriter::Real, &home).unwrap();
        assert_eq!(
            cleared,
            Keys {
                mode: Some("scrolling".into()),
                scrolling_peek: Some(40)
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

        // The values the clear answered, given back: the same bytes.
        let answer = serde_json::to_string(&cleared).unwrap();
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
            json!({"mode": "tiling", "scrolling_peek": null})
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
            Ok(Keys::default())
        );
        assert_eq!(inode_of(&modes_file(&home)), inode);
        assert_eq!(std::fs::read(modes_file(&home)).unwrap(), others);

        // A file that is not in this layout but is in the grammar, and has
        // neither key, is not rewritten either.
        let loose = "return {   workspaces = { [\"3\"] = \"floating\" } }\n";
        let (_dir, home, _state) = two_levels("clear-loose", Some(loose.as_bytes()), None);
        assert_eq!(
            person_clear_with(FileWriter::Real, &home),
            Ok(Keys::default())
        );
        assert_eq!(std::fs::read_to_string(modes_file(&home)).unwrap(), loose);

        // No file: nulls, nothing created, not even the folder.
        let (_dir, home, _state) = two_levels("clear-nofile", None, None);
        let cleared = person_clear_with(FileWriter::Real, &home).unwrap();
        assert_eq!(
            serde_json::to_value(&cleared).unwrap(),
            json!({"mode": null, "scrolling_peek": null})
        );
        assert!(!modes_file(&home).parent().unwrap().exists());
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

    #[test]
    fn person_clear_and_restore_take_a_wrong_value_as_the_base_does() {
        for (lines, answer) in [
            (
                "    mode = \"bogus\",\n    scrolling_peek = 130,\n",
                json!({"mode": "tiling", "scrolling_peek": 120}),
            ),
            (
                "    mode = 5,\n    scrolling_peek = \"wide\",\n",
                json!({"mode": "tiling", "scrolling_peek": 44}),
            ),
            (
                "    mode = \"floating\",\n    mode = \"scrolling\",\n    scrolling_peek = 5,\n    scrolling_peek = 9,\n",
                json!({"mode": "scrolling", "scrolling_peek": 9}),
            ),
        ] {
            let person = person_with(lines);
            let (_dir, home, _state) = two_levels("clear-wrong", Some(person.as_bytes()), None);
            // What `effective` says the person has is what the clear takes out.
            let seen = effective_with(&home, None);
            let cleared = person_clear_with(FileWriter::Real, &home).unwrap();
            assert_eq!(serde_json::to_value(&cleared).unwrap(), answer, "{lines}");
            assert_eq!(seen.mode.person, cleared.mode, "{lines}");
            assert_eq!(
                seen.scrolling_peek.person, cleared.scrolling_peek,
                "{lines}"
            );
            // Both keys are gone; the rest is the provider's layout of it.
            let middle = std::fs::read(modes_file(&home)).unwrap();
            assert_eq!(get(&middle, "mode"), None, "{lines}");
            assert_eq!(get(&middle, "scrolling_peek"), None, "{lines}");
            let rest = apply(None, &[set("workspaces.3", json!("floating"))]).unwrap();
            assert_eq!(middle, rest, "{lines}");
            // The answer given back puts the values the base had read.
            assert_eq!(
                person_restore_with(FileWriter::Real, &home, &answer.to_string()),
                Ok(Restored {
                    restored: vec!["mode", "scrolling_peek"]
                }),
                "{lines}"
            );
            let after = std::fs::read(modes_file(&home)).unwrap();
            assert_eq!(get(&after, "mode"), Some(answer["mode"].clone()));
            assert_eq!(
                get(&after, "scrolling_peek"),
                Some(answer["scrolling_peek"].clone())
            );
        }
    }

    #[test]
    fn person_restore_does_not_overwrite_a_key_that_has_a_wrong_value() {
        let person = person_with("    mode = \"bogus\",\n    scrolling_peek = 130,\n");
        let (_dir, home, _state) = two_levels("restore-wrong", Some(person.as_bytes()), None);
        let inode = inode_of(&modes_file(&home));
        assert_eq!(
            person_restore_with(
                FileWriter::Real,
                &home,
                r#"{"mode":"floating","scrolling_peek":3}"#
            ),
            Ok(Restored { restored: vec![] })
        );
        assert_eq!(std::fs::read_to_string(modes_file(&home)).unwrap(), person);
        assert_eq!(inode_of(&modes_file(&home)), inode);
    }

    #[test]
    fn a_person_file_that_cannot_be_read_or_written_back_whole_counts_as_no_file() {
        let texts: Vec<&[u8]> = vec![
            b"not lua at all (",
            b"return { mode = \"tiling\" } -- and more\nprint(1)\n",
            b"return { scrolling_peek = 5.5 }\n",
            b"\xff\xfe\n",
            // Keys it reads, but a field it would lose in writing the file
            // back, or a workspace that is none.
            b"return { mode = \"tiling\", extra = 1 }\n",
            b"return { scrolling_peek = 5, workspaces = { [\"0\"] = \"floating\" } }\n",
        ];
        for text in texts {
            let (_dir, home, _state) = two_levels("hand-edited", Some(text), None);
            let inode = inode_of(&modes_file(&home));
            // No error, nothing taken out, nothing put back, nothing written.
            assert_eq!(
                person_clear_with(FileWriter::Real, &home),
                Ok(Keys::default()),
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
            Ok(Keys::default())
        );
        assert_eq!(
            person_restore_with(FileWriter::Real, &home, r#"{"mode":"floating"}"#),
            Ok(Restored { restored: vec![] })
        );
        assert!(modes_file(&home).is_dir());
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
    fn the_general_mode_in_force_is_the_persons_then_the_themes_then_the_default() {
        let person = |text: &'static str| Level::Bytes(text.as_bytes());
        let theme = Level::Bytes(b"return { mode = \"scrolling\" }");
        let theme_peek_only = Level::Bytes(b"return { scrolling_peek = 30 }");
        let with_mode = person("return { mode = \"floating\" }");
        let without = person("return { workspaces = {} }");

        assert_eq!(
            mode_in_force(Level::Missing, Level::Missing),
            Some("tiling")
        );
        assert_eq!(mode_in_force(Level::Missing, theme), Some("scrolling"));
        assert_eq!(mode_in_force(with_mode, theme), Some("floating"));
        assert_eq!(mode_in_force(with_mode, Level::Missing), Some("floating"));
        assert_eq!(mode_in_force(without, theme), Some("scrolling"));
        assert_eq!(mode_in_force(without, theme_peek_only), Some("tiling"));
        assert_eq!(mode_in_force(without, Level::Missing), Some("tiling"));
        // A key the person has masks the theme even with a bad value.
        assert_eq!(
            mode_in_force(person("return { mode = \"bogus\" }"), theme),
            Some("tiling")
        );
        // What decides cannot be read: not known.
        assert_eq!(mode_in_force(person("garbage ("), theme), None);
        assert_eq!(mode_in_force(Level::Unreadable, theme), None);
        assert_eq!(mode_in_force(Level::Missing, Level::Unreadable), None);
        assert_eq!(mode_in_force(without, person("garbage (")), None);
        // The theme is not looked at when the person's key decides.
        assert_eq!(
            mode_in_force(with_mode, person("garbage (")),
            Some("floating")
        );
    }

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

        // A theme level that cannot be read, and nothing from the person: the
        // key goes (not known), as for an unreadable person's file.
        let (_dir, home, state) = two_levels("copy-theme-garbage", None, Some("garbage (\n"));
        std::fs::create_dir_all(store_file(&home).parent().unwrap()).unwrap();
        std::fs::write(store_file(&home), r#"{"windowModeGeneral":"scrolling"}"#).unwrap();
        assert_eq!(
            copy_with_theme(FileWriter::Real, &home, Some(&state)),
            Copied::of("written")
        );
        assert_eq!(stored(&home), json!({}));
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
