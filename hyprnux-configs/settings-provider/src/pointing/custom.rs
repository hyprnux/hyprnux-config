//! What the person's own Hyprland config sets for the Mouse, Touchpad and
//! Pointer pages, read from its text and never run: the very reading the
//! base's consumer makes before it hands Hyprland a change
//! (`hyprnux-configs`' `lib/input.lua`, `M.scan_custom`), so the pages say
//! « your file sets this » exactly where the base leaves a setting to it.
//!
//! **What is read.** `<hypr>/custom.lua`, then each file it requires with a
//! literal name under `custom/` (`require("custom.x")`, `require "custom/x"`:
//! `custom/x.lua` and `custom/x/init.lua`), and theirs, at most
//! [`MAX_FILES`] files of [`MAX_BYTES`]. In each, every `hl.config(…)` or
//! `hl.config{…}` and every `hl.device(…)`:
//!
//! - an `hl.config` with a table constructor sets the option paths of its
//!   fields, nested tables and `["a.b"]` keys followed; a computed key sets
//!   everything below it; an argument that isn't a table constructor (or
//!   `hl.config` passed around) sets everything;
//! - an `hl.device` sets the fields it names for the device of its literal
//!   `name`; a name that isn't a plain string literal stands for every
//!   device; a computed key or an argument that isn't a table sets every
//!   field.
//!
//! A call inside a condition, a loop or a function counts as made. A file
//! too large, or more files than the limit, set everything. It never sees a
//! call made through an alias (`local c = hl.config`), from a file required
//! by a computed name or from outside `custom/`: the same limits as the
//! base's, all on the side of seeing more. `hl.gesture` calls are noted too
//! (the file that adds gestures of its own).
//!
//! **Taking a setting back** (« Reprendre dans Réglages », [`take_back`]):
//! only when exactly one field of the whole chain sets it, a literal value
//! alone on its line in a literal table (`    follow_mouse = 2,`), with no
//! comment on that line (a long comment's opener would stop opening it once
//! the line is commented out, and the lines it hides would become code). On
//! the person's click, after the page has asked, that one line is commented
//! out, once a dated copy of the file is kept beside it; nothing else of the
//! file changes. Never done on its own.

use std::path::{Path, PathBuf};

use crate::update::FileWriter;
use crate::update::{update_file, UpdateError, Updated};

/// The most files read, and the most bytes of one: beyond, the person's
/// config counts as setting everything.
pub const MAX_FILES: usize = 32;
pub const MAX_BYTES: usize = 256 * 1024;

/// One token of a Lua text.
#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Tok {
    /// A string literal's text; `escaped` when a backslash is in it (its
    /// value isn't its text).
    Str {
        text: String,
        escaped: bool,
    },
    Id(String),
    Num,
    /// One punctuation byte.
    P(char),
}

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Token {
    pub(crate) tok: Tok,
    /// Its line, from 0.
    line: usize,
    /// Its bytes in the text: `start..end`.
    pub(crate) start: usize,
    pub(crate) end: usize,
}

const OPEN_WORDS: [&str; 4] = ["function", "if", "do", "repeat"];
const CLOSE_WORDS: [&str; 2] = ["end", "until"];

/// The level of a long bracket opening at `at` (`[[` is 0, `[==[` is 2).
fn long_bracket(bytes: &[u8], at: usize) -> Option<usize> {
    if bytes.get(at) != Some(&b'[') {
        return None;
    }
    let level = bytes[at + 1..].iter().take_while(|b| **b == b'=').count();
    (bytes.get(at + 1 + level) == Some(&b'[')).then_some(level)
}

/// Where `]` `=`×level `]` starts at or after `from`.
fn long_close(bytes: &[u8], from: usize, level: usize) -> Option<usize> {
    let close: Vec<u8> = std::iter::once(b']')
        .chain(std::iter::repeat_n(b'=', level))
        .chain(std::iter::once(b']'))
        .collect();
    bytes
        .get(from..)?
        .windows(close.len())
        .position(|window| window == close.as_slice())
        .map(|at| from + at)
}

/// The tokens of `src`, comments left out, each with its line and bytes, and
/// whether every string and long comment of `src` is closed.
pub(crate) fn lex(src: &str) -> (Vec<Token>, bool) {
    let bytes = src.as_bytes();
    // The newlines before `counted` are `line`: each is counted once.
    let (mut line, mut counted) = (0, 0);
    let mut closed = true;
    let mut out = Vec::new();
    let mut i = 0;
    let n = bytes.len();
    while i < n {
        let c = bytes[i];
        if c.is_ascii_whitespace() {
            i += 1;
            continue;
        }
        if bytes[i..].starts_with(b"--") {
            i = match long_bracket(bytes, i + 2) {
                Some(level) => match long_close(bytes, i + 2, level) {
                    Some(at) => at + level + 2,
                    None => {
                        closed = false;
                        n
                    }
                },
                None => bytes[i..]
                    .iter()
                    .position(|b| *b == b'\n')
                    .map_or(n, |at| i + at + 1),
            };
            continue;
        }
        let (tok, next) = if let Some(level) = long_bracket(bytes, i) {
            let start = i + level + 2;
            let end = long_close(bytes, start, level);
            closed &= end.is_some();
            let text = String::from_utf8_lossy(&bytes[start..end.unwrap_or(n)]).into_owned();
            let tok = Tok::Str {
                text,
                escaped: false,
            };
            (tok, end.map_or(n, |at| at + level + 2))
        } else if c == b'"' || c == b'\'' {
            let mut j = i + 1;
            let mut escaped = false;
            while j < n && bytes[j] != c && bytes[j] != b'\n' {
                if bytes[j] == b'\\' {
                    escaped = true;
                    j += 1;
                }
                j += 1;
            }
            let end = j.min(n);
            let text = String::from_utf8_lossy(&bytes[i + 1..end]).into_owned();
            // Past its closing quote; an unclosed one ends at its line's end.
            let next = if bytes.get(end) == Some(&c) {
                end + 1
            } else {
                closed = false;
                end
            };
            (Tok::Str { text, escaped }, next)
        } else if c.is_ascii_alphabetic() || c == b'_' {
            let len = bytes[i..]
                .iter()
                .take_while(|b| b.is_ascii_alphanumeric() || **b == b'_')
                .count();
            let word = String::from_utf8_lossy(&bytes[i..i + len]).into_owned();
            (Tok::Id(word), i + len)
        } else if c.is_ascii_digit() {
            let len = bytes[i..]
                .iter()
                .take_while(|b| b.is_ascii_alphanumeric() || **b == b'.')
                .count();
            (Tok::Num, i + len)
        } else {
            // One byte of punctuation; a byte of a multi-byte character
            // outside a string is punctuation too.
            (Tok::P(c as char), i + 1)
        };
        line += bytes[counted..i].iter().filter(|b| **b == b'\n').count();
        counted = i;
        out.push(Token {
            tok,
            line,
            start: i,
            end: next,
        });
        i = next;
    }
    (out, closed)
}

pub(crate) fn is_p(tokens: &[Token], at: usize, c: char) -> bool {
    matches!(tokens.get(at), Some(Token { tok: Tok::P(p), .. }) if *p == c)
}

/// The index of the token that ends the expression starting at `i`: a `,`
/// or `;` or the closing bracket of the enclosing level (not consumed).
fn skip_value(tokens: &[Token], mut i: usize) -> usize {
    let mut depth: i64 = 0;
    while i < tokens.len() {
        match &tokens[i].tok {
            Tok::P('(' | '{' | '[') => depth += 1,
            Tok::P(')' | '}' | ']') => {
                if depth == 0 {
                    return i;
                }
                depth -= 1;
            }
            Tok::P(',' | ';') if depth == 0 => return i,
            Tok::Id(word) if OPEN_WORDS.contains(&word.as_str()) => depth += 1,
            Tok::Id(word) if CLOSE_WORDS.contains(&word.as_str()) => depth -= 1,
            _ => {}
        }
        i += 1;
    }
    i
}

/// A table constructor's entry: its key (`Some(None)` computed, `None`
/// positional), its value, and the tokens it spans.
#[derive(Debug, Clone)]
pub(crate) struct Entry {
    pub(crate) key: Option<Option<String>>,
    value: Node,
    pub(crate) first: usize,
    /// Just past its value.
    pub(crate) end: usize,
}

#[derive(Debug, Clone)]
pub(crate) enum Node {
    Table(Vec<Entry>),
    /// A plain string literal.
    Str(String),
    /// Anything else.
    Expr,
}

fn parse_value(tokens: &[Token], i: usize) -> (Node, usize) {
    if is_p(tokens, i, '{') {
        let (node, j) = parse_table(tokens, i);
        return (node, skip_value(tokens, j));
    }
    let j = skip_value(tokens, i);
    if j == i + 1 {
        if let Some(Token {
            tok: Tok::Str {
                text,
                escaped: false,
            },
            ..
        }) = tokens.get(i)
        {
            return (Node::Str(text.clone()), j);
        }
    }
    (Node::Expr, j)
}

/// The table constructor at `i` (`{`), and the index after its `}`.
pub(crate) fn parse_table(tokens: &[Token], mut i: usize) -> (Node, usize) {
    let mut entries = Vec::new();
    i += 1;
    while i < tokens.len() && !is_p(tokens, i, '}') {
        if is_p(tokens, i, ',') || is_p(tokens, i, ';') {
            i += 1;
            continue;
        }
        let first = i;
        let (mut key, mut at) = (None, i);
        match &tokens[i].tok {
            Tok::Id(name) if is_p(tokens, i + 1, '=') && !is_p(tokens, i + 2, '=') => {
                key = Some(Some(name.clone()));
                at = i + 2;
            }
            Tok::P('[') => match tokens.get(i + 1) {
                Some(Token {
                    tok:
                        Tok::Str {
                            text,
                            escaped: false,
                        },
                    ..
                }) if is_p(tokens, i + 2, ']') && is_p(tokens, i + 3, '=') => {
                    key = Some(Some(text.clone()));
                    at = i + 4;
                }
                _ => {
                    let close = skip_value(tokens, i + 1);
                    if is_p(tokens, close + 1, '=') {
                        key = Some(None);
                        at = close + 2;
                    }
                }
            },
            _ => {}
        }
        let (value, next) = parse_value(tokens, at);
        entries.push(Entry {
            key,
            value,
            first,
            end: next,
        });
        // A stray token: never loop on it.
        i = if next == at { next + 1 } else { next };
    }
    (Node::Table(entries), i + 1)
}

/// The literal module names a file requires.
fn requires(tokens: &[Token]) -> Vec<String> {
    let mut out = Vec::new();
    for (i, token) in tokens.iter().enumerate() {
        if token.tok != Tok::Id("require".into()) || (i > 0 && is_p(tokens, i - 1, '.')) {
            continue;
        }
        let at = if is_p(tokens, i + 1, '(') && is_p(tokens, i + 3, ')') {
            i + 2
        } else {
            i + 1
        };
        if let Some(Token {
            tok: Tok::Str {
                text,
                escaped: false,
            },
            ..
        }) = tokens.get(at)
        {
            out.push(text.clone());
        }
    }
    out
}

/// An option path an `hl.config` sets (`input.follow_mouse`; `""` for
/// everything), with the line that sets it when that line holds nothing
/// but this field and a literal value.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OptionSet {
    pub path: String,
    /// The file, relative to the hypr folder (`custom/general.lua`).
    pub file: String,
    /// The one line, from 0, when the field can be commented out alone.
    pub line: Option<usize>,
}

/// An `hl.device` call: the device it names (`None`: every device), the
/// fields it sets (`all`: every field).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeviceSet {
    pub name: Option<String>,
    pub all: bool,
    pub fields: Vec<String>,
    pub file: String,
}

/// What the chain of `custom.lua` sets, in the order its files are read.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CustomScan {
    /// Too many files or one too large: everything counts as set.
    pub all: bool,
    pub options: Vec<OptionSet>,
    pub devices: Vec<DeviceSet>,
    /// The last file that calls `hl.gesture`.
    pub gestures: Option<String>,
}

/// The file every setting is said to be set by when the chain can't be
/// read whole.
pub const ROOT_FILE: &str = "custom.lua";

impl CustomScan {
    /// The option paths that set `key` (`input.follow_mouse`): the path
    /// itself, one above it, or everything.
    fn setting<'a>(&'a self, key: &'a str) -> impl Iterator<Item = &'a OptionSet> + 'a {
        self.options.iter().filter(move |set| {
            set.path.is_empty()
                || set.path == key
                || key
                    .strip_prefix(set.path.as_str())
                    .is_some_and(|rest| rest.starts_with('.'))
        })
    }

    /// The last file that sets one of `keys`, as the base sees it.
    pub fn file_setting(&self, keys: &[String]) -> Option<String> {
        if self.all {
            return Some(ROOT_FILE.to_string());
        }
        keys.iter()
            .rev()
            .find_map(|key| self.setting(key).last())
            .map(|set| set.file.clone())
    }

    /// The one line that sets `keys` when it can be commented out alone:
    /// exactly one field of the whole chain sets them, at one of `keys`
    /// itself.
    pub fn line_setting(&self, keys: &[String]) -> Option<(&str, usize)> {
        if self.all {
            return None;
        }
        let found: Vec<&OptionSet> = self
            .options
            .iter()
            .filter(|set| keys.iter().any(|key| self.setting(key).any(|s| s == *set)))
            .collect();
        match found.as_slice() {
            [one] if keys.contains(&one.path) => Some((one.file.as_str(), one.line?)),
            _ => None,
        }
    }

    /// The last file whose `hl.device` sets `field` of the device `name`
    /// (or of every device), `None` with no field: whether it names it.
    pub fn device_file(&self, name: &str, field: Option<&str>) -> Option<String> {
        if self.all {
            return Some(ROOT_FILE.to_string());
        }
        self.devices
            .iter()
            .rev()
            .find(|set| {
                set.name.as_deref().is_none_or(|own| own == name)
                    && field.is_none_or(|field| set.all || set.fields.iter().any(|f| f == field))
            })
            .map(|set| set.file.clone())
    }
}

/// Whether the entry `entry` is alone on its line, so that `-- ` before it
/// comments it out and nothing else: its value on the same line, only
/// blanks before it there, and after it only a `,` or `;` and blanks. A
/// comment on the line (`-- mine`, or one that opens a long comment,
/// `--[[`, `--[=[`) or the end of one (`]]`) refuses it: put after `-- `, an
/// opener would no longer open its comment, and the lines it hides would
/// become code again.
fn alone_on_line(src: &str, tokens: &[Token], entry: &Entry) -> Option<usize> {
    let first = tokens.get(entry.first)?;
    let mut last = tokens.get(entry.end.checked_sub(1)?)?;
    if last.line != first.line {
        return None;
    }
    if let Some(separator) = tokens
        .get(entry.end)
        .filter(|token| matches!(token.tok, Tok::P(',' | ';')))
    {
        if separator.line != first.line {
            return None;
        }
        last = separator;
    }
    let bytes = src.as_bytes();
    let blank = |run: &[u8]| run.iter().all(u8::is_ascii_whitespace);
    let before = bytes[..first.start].rsplit(|b| *b == b'\n').next()?;
    let after = bytes[last.end..].split(|b| *b == b'\n').next()?;
    (blank(before) && blank(after)).then_some(first.line)
}

/// The option paths of `table` under `prefix`.
fn walk(
    src: &str,
    tokens: &[Token],
    entries: &[Entry],
    prefix: &str,
    file: &str,
    out: &mut Vec<OptionSet>,
) {
    for entry in entries {
        match &entry.key {
            Some(None) => out.push(OptionSet {
                path: prefix.to_string(),
                file: file.to_string(),
                line: None,
            }),
            Some(Some(key)) => {
                let path = if prefix.is_empty() {
                    key.clone()
                } else {
                    format!("{prefix}.{key}")
                };
                match &entry.value {
                    Node::Table(inner) => walk(src, tokens, inner, &path, file, out),
                    value => out.push(OptionSet {
                        path,
                        file: file.to_string(),
                        // A literal: a string, a number, true or false.
                        line: match value {
                            Node::Str(_) => alone_on_line(src, tokens, entry),
                            _ => literal_value(tokens, entry)
                                .then(|| alone_on_line(src, tokens, entry))
                                .flatten(),
                        },
                    }),
                }
            }
            None => {}
        }
    }
}

/// Whether an entry's value is one literal token: a number, `true`,
/// `false` or `nil`, or a negative number.
fn literal_value(tokens: &[Token], entry: &Entry) -> bool {
    let value: Vec<&Tok> = tokens[entry.first..entry.end]
        .iter()
        .map(|token| &token.tok)
        .skip_while(|tok| !matches!(tok, Tok::P('=')))
        .skip(1)
        .collect();
    match value.as_slice() {
        [Tok::Num] | [Tok::P('-'), Tok::Num] => true,
        [Tok::Id(word)] => matches!(word.as_str(), "true" | "false" | "nil"),
        _ => false,
    }
}

/// The file of `src` (`file`), read into `scan`.
fn read_calls(src: &str, file: &str, scan: &mut CustomScan) -> Vec<String> {
    let (tokens, _) = lex(src);
    for i in 0..tokens.len() {
        if tokens[i].tok != Tok::Id("hl".into()) || !is_p(&tokens, i + 1, '.') {
            continue;
        }
        let Some(Token {
            tok: Tok::Id(call), ..
        }) = tokens.get(i + 2)
        else {
            continue;
        };
        let at = i + 3;
        let opened = is_p(&tokens, at, '(') || is_p(&tokens, at, '{');
        match call.as_str() {
            "gesture" => scan.gestures = Some(file.to_string()),
            "config" if !opened => scan.options.push(OptionSet {
                path: String::new(),
                file: file.to_string(),
                line: None,
            }),
            "device" if !opened => scan.devices.push(DeviceSet {
                name: None,
                all: true,
                fields: Vec::new(),
                file: file.to_string(),
            }),
            "config" | "device" => {
                let arg = if is_p(&tokens, at, '(') { at + 1 } else { at };
                let entries = is_p(&tokens, arg, '{').then(|| match parse_table(&tokens, arg).0 {
                    Node::Table(entries) => entries,
                    _ => Vec::new(),
                });
                if call == "config" {
                    match entries {
                        Some(entries) => walk(src, &tokens, &entries, "", file, &mut scan.options),
                        None => scan.options.push(OptionSet {
                            path: String::new(),
                            file: file.to_string(),
                            line: None,
                        }),
                    }
                    continue;
                }
                let mut set = DeviceSet {
                    name: None,
                    all: entries.is_none(),
                    fields: Vec::new(),
                    file: file.to_string(),
                };
                for entry in entries.iter().flatten() {
                    match &entry.key {
                        Some(Some(key)) if key == "name" => {
                            set.name = match &entry.value {
                                Node::Str(name) => Some(name.clone()),
                                _ => None,
                            }
                        }
                        Some(Some(key)) => set.fields.push(key.clone()),
                        Some(None) => set.all = true,
                        None => {}
                    }
                }
                scan.devices.push(set);
            }
            _ => {}
        }
    }
    requires(&tokens)
}

/// A required module's files under `custom/`, relative to the hypr folder:
/// `custom/x.lua` and `custom/x/init.lua`; none for a name outside it.
fn module_files(name: &str) -> Vec<String> {
    let rel = if name.contains('/') {
        name.to_string()
    } else {
        name.replace('.', "/")
    };
    let plain = rel.strip_prefix("custom/").is_some_and(|rest| {
        !rest.is_empty()
            && rest
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-' | b'/'))
    });
    if !plain || rel.contains("//") {
        return Vec::new();
    }
    vec![format!("{rel}.lua"), format!("{rel}/init.lua")]
}

/// Reads the chain of `<hypr_dir>/custom.lua` (see the module doc). No
/// `custom.lua` reads as nothing set.
pub fn scan(hypr_dir: &Path) -> CustomScan {
    scan_with(&mut |file| read_bounded(&hypr_dir.join(file)))
}

/// [`scan`] with the files read by `read` (a path under the hypr folder,
/// its bytes, `None` when it can't be read).
fn scan_with(read: &mut dyn FnMut(&str) -> Option<Vec<u8>>) -> CustomScan {
    let mut scan = CustomScan::default();
    let mut queue = std::collections::VecDeque::from([ROOT_FILE.to_string()]);
    let mut seen = std::collections::HashSet::new();
    let mut files = 0;
    while let Some(file) = queue.pop_front() {
        if !seen.insert(file.clone()) {
            continue;
        }
        let Some(src) = read(&file) else {
            continue;
        };
        files += 1;
        if files > MAX_FILES || src.len() > MAX_BYTES {
            scan.all = true;
            return scan;
        }
        let src = String::from_utf8_lossy(&src).into_owned();
        for name in read_calls(&src, &file, &mut scan) {
            queue.extend(module_files(&name));
        }
    }
    scan
}

/// The folder packages drop their Hyprland files in, and the machine's
/// own (`hyprnux-configs`' `hyprland.lua`: both run before `custom.lua`).
pub const PACKAGES_DIR: &str = "/usr/share/hyprnux/hyprland.d";
pub const MACHINE_DIR: &str = "/etc/hyprnux/hyprland.d";

/// The first `.lua` file of `dirs` (in name order, each folder's own
/// files, at most [`MAX_FILES`] of [`MAX_BYTES`] in all) that calls
/// `hl.gesture`, by its path; a folder that can't be read has none. Its
/// requires aren't followed: a package's file calls what it adds itself.
pub fn gesture_caller_in(dirs: &[PathBuf]) -> Option<String> {
    let mut files = 0;
    for dir in dirs {
        let Ok(read) = std::fs::read_dir(dir) else {
            continue;
        };
        let mut paths: Vec<PathBuf> = read
            .filter_map(Result::ok)
            .map(|entry| entry.path())
            .filter(|path| path.extension().is_some_and(|ext| ext == "lua") && path.is_file())
            .collect();
        paths.sort();
        for path in paths {
            files += 1;
            if files > MAX_FILES {
                return None;
            }
            let Some(src) = read_bounded(&path).filter(|src| src.len() <= MAX_BYTES) else {
                continue;
            };
            let shown = path.display().to_string();
            let mut scan = CustomScan::default();
            read_calls(&String::from_utf8_lossy(&src), &shown, &mut scan);
            if scan.gestures.is_some() {
                return Some(shown);
            }
        }
    }
    None
}

/// At most [`MAX_BYTES`] + 1 bytes of `path`, `None` when it can't be read
/// or is not a regular file (a named pipe is never waited on).
fn read_bounded(path: &Path) -> Option<Vec<u8>> {
    crate::files::read_bounded(path, MAX_BYTES as u64).ok()
}

/// Why a setting wasn't taken back.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TakeBackError {
    /// No single line sets it alone (several, or one Settings can't
    /// comment out without touching something else): nothing written.
    NoLine,
    /// The copy or the file couldn't be written.
    Write(UpdateError),
}

/// What a take-back did: the line commented out, and the copy kept.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TakenBack {
    pub file: PathBuf,
    pub line: usize,
    pub copy: PathBuf,
}

/// Comments out the one line of the person's config that sets one of
/// `keys` (see the module doc), read afresh: first a copy of its file
/// beside it, named with `stamp` (`custom.lua.2026-10-15-024100.bak`), then
/// the file with `-- ` before that line and nothing else changed. The line
/// is found in the very text that is copied and rewritten (the chain is
/// read again with that text standing for its file), so a file changed
/// since the first read never has another line commented. Through
/// `writer` (nothing in a test build, a bench's files only in a QA
/// instance). Never more than that one line; nothing at all when the line
/// isn't there any more.
pub fn take_back(
    writer: FileWriter,
    hypr_dir: &Path,
    keys: &[String],
    stamp: &str,
) -> Result<TakenBack, TakeBackError> {
    take_back_reading(writer, hypr_dir, keys, stamp, &mut |file| {
        read_bounded(&hypr_dir.join(file))
    })
}

/// [`take_back`] with every read of the chain, the file's re-read included,
/// made by `read`.
fn take_back_reading(
    writer: FileWriter,
    hypr_dir: &Path,
    keys: &[String],
    stamp: &str,
    read: &mut dyn FnMut(&str) -> Option<Vec<u8>>,
) -> Result<TakenBack, TakeBackError> {
    let found = scan_with(read);
    let (file, _) = found.line_setting(keys).ok_or(TakeBackError::NoLine)?;
    let file = file.to_string();
    let path = hypr_dir.join(&file);
    let copy = hypr_dir.join(format!("{file}.{stamp}.bak"));
    // Read again within the scan's own bound: a file grown past it since
    // the scan is refused, nothing copied or written.
    let bytes = read(&file).ok_or_else(|| {
        TakeBackError::Write(UpdateError::Io {
            path: path.clone(),
            kind: std::io::ErrorKind::Other,
        })
    })?;
    if bytes.len() > MAX_BYTES {
        return Err(TakeBackError::NoLine);
    }
    let original = String::from_utf8(bytes).map_err(|_| {
        TakeBackError::Write(UpdateError::Io {
            path: path.clone(),
            kind: std::io::ErrorKind::InvalidData,
        })
    })?;
    // The line comes from `original` itself, the text copied and rewritten.
    let again = scan_with(&mut |name| {
        if name == file {
            Some(original.clone().into_bytes())
        } else {
            read(name)
        }
    });
    let (same, line) = again.line_setting(keys).ok_or(TakeBackError::NoLine)?;
    if same != file {
        return Err(TakeBackError::NoLine);
    }
    // The copy first, never over an existing file.
    let made = update_file(writer, &copy, true, |existing| match existing {
        None => Ok(Some(original.clone())),
        Some(_) => Err(UpdateError::Busy(copy.clone())),
    })
    .map_err(TakeBackError::Write)?;
    if made != Updated::Written {
        return Err(TakeBackError::Write(UpdateError::Busy(copy)));
    }
    let edited = update_file(writer, &path, false, |existing| {
        let Some(text) = existing else {
            return Ok(None);
        };
        // The file must still be the one the copy holds.
        if text != original {
            return Err(UpdateError::Busy(path.clone()));
        }
        Ok(Some(commented(text, line)))
    })
    .map_err(TakeBackError::Write)?;
    match edited {
        Updated::Written => Ok(TakenBack {
            file: path,
            line,
            copy,
        }),
        _ => Err(TakeBackError::NoLine),
    }
}

/// `text` with `-- ` before its line `line` (from 0), every other byte as
/// it was.
fn commented(text: &str, line: usize) -> String {
    let mut out = String::with_capacity(text.len() + 3);
    for (at, piece) in text.split_inclusive('\n').enumerate() {
        if at == line {
            let indent = piece.len() - piece.trim_start().len();
            out.push_str(&piece[..indent]);
            out.push_str("-- ");
            out.push_str(&piece[indent..]);
        } else {
            out.push_str(piece);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The writer the tests write their temporary folders with: the
    /// utility's `FileWriter` has no QA instance (Settings' `Real(Qa)`).
    const QA: FileWriter = FileWriter::Real;

    fn write(dir: &Path, file: &str, text: &str) {
        let path = dir.join(file);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, text).unwrap();
    }

    /// A named pipe where `custom.lua` belongs reads as no file, at once.
    #[test]
    fn a_named_pipe_reads_as_no_file() {
        let dir = crate::testing::test_dir("pointing-fifo");
        let path = dir.path().join("custom.lua");
        crate::testing::make_fifo(&path);
        assert_eq!(read_bounded(&path), None);
    }

    fn paths(scan: &CustomScan) -> Vec<(&str, &str)> {
        scan.options
            .iter()
            .map(|set| (set.path.as_str(), set.file.as_str()))
            .collect()
    }

    /// The chain is read as the base reads it: custom.lua, then the files
    /// it requires under custom/ by a literal name; option paths of literal
    /// tables, nested and `["a.b"]` keys followed; comments and strings
    /// never count.
    #[test]
    fn the_chain_is_read_as_the_base_reads_it() {
        let dir = tempfile::tempdir().unwrap();
        write(
            dir.path(),
            "custom.lua",
            "-- hl.config({ input = { sensitivity = 1 } })\nrequire(\"custom.general\")\nrequire \"other.thing\"\nrequire(\"custom.\" .. x)\nlocal s = \"hl.config({ cursor = { no_warps = true } })\"\nhl.config({ [\"input.left_handed\"] = true })\n",
        );
        write(
            dir.path(),
            "custom/general.lua",
            "hl.config({\n    input = {\n        follow_mouse = 2,\n        touchpad = { tap_to_click = false },\n    },\n    cursor = { no_warps = true },\n})\nhl.device({ name = \"apple-inc.-magic-trackpad\", sensitivity = 0.3 })\nhl.device({ name = pad, accel_profile = \"flat\" })\nhl.gesture({ fingers = 3 })\n",
        );
        write(
            dir.path(),
            "other/thing.lua",
            "hl.config({ input = { kb_layout = \"fr\" } })\n",
        );
        let scan = scan(dir.path());
        assert!(!scan.all);
        assert_eq!(
            paths(&scan),
            [
                ("input.left_handed", "custom.lua"),
                ("input.follow_mouse", "custom/general.lua"),
                ("input.touchpad.tap_to_click", "custom/general.lua"),
                ("cursor.no_warps", "custom/general.lua"),
            ]
        );
        assert_eq!(scan.gestures.as_deref(), Some("custom/general.lua"));
        let keys = |key: &str| vec![key.to_string()];
        assert_eq!(
            scan.file_setting(&keys("input.follow_mouse")).as_deref(),
            Some("custom/general.lua")
        );
        assert_eq!(scan.file_setting(&keys("input.sensitivity")), None);
        // A device: by its name, a computed name for every device.
        let pad = "apple-inc.-magic-trackpad";
        assert_eq!(
            scan.device_file(pad, Some("sensitivity")).as_deref(),
            Some("custom/general.lua")
        );
        assert_eq!(scan.device_file("other", Some("sensitivity")), None);
        assert_eq!(
            scan.device_file("other", Some("accel_profile")).as_deref(),
            Some("custom/general.lua")
        );
        assert_eq!(
            scan.device_file("other", None).as_deref(),
            Some("custom/general.lua")
        );
        // The one line of `follow_mouse`, alone on it; the touchpad's tap
        // shares its line with its table, so it has none.
        assert_eq!(
            scan.line_setting(&keys("input.follow_mouse")),
            Some(("custom/general.lua", 2))
        );
        assert_eq!(
            scan.line_setting(&keys("input.touchpad.tap_to_click")),
            None
        );
        assert_eq!(scan.line_setting(&keys("cursor.no_warps")), None);
    }

    /// On the side of seeing more: a computed key sets everything below
    /// it, a table passed by name everything, `hl.config` passed around
    /// everything; too many files, or one too large, everything.
    #[test]
    fn what_cannot_be_read_counts_as_set() {
        let dir = tempfile::tempdir().unwrap();
        write(
            dir.path(),
            "custom.lua",
            "hl.config({ input = { [k] = 1 } })\n",
        );
        let found = scan(dir.path());
        assert_eq!(paths(&found), [("input", "custom.lua")]);
        assert!(found
            .file_setting(&["input.sensitivity".to_string()])
            .is_some());
        assert!(found
            .file_setting(&["cursor.no_warps".to_string()])
            .is_none());
        write(
            dir.path(),
            "custom.lua",
            "local t = {}\nhl.config(t)\nlocal c = hl.config\n",
        );
        let found = scan(dir.path());
        assert!(found
            .file_setting(&["cursor.no_warps".to_string()])
            .is_some());
        let mut requires = String::new();
        for n in 0..MAX_FILES {
            requires.push_str(&format!("require(\"custom.f{n}\")\n"));
            write(dir.path(), &format!("custom/f{n}.lua"), "-- nothing\n");
        }
        write(dir.path(), "custom.lua", &requires);
        let found = scan(dir.path());
        assert!(found.all);
        assert_eq!(
            found
                .file_setting(&["input.sensitivity".to_string()])
                .as_deref(),
            Some(ROOT_FILE)
        );
        assert_eq!(found.line_setting(&["input.sensitivity".to_string()]), None);
        write(dir.path(), "custom.lua", &"-".repeat(MAX_BYTES + 1));
        assert!(scan(dir.path()).all);
        assert_eq!(scan(&dir.path().join("none")), CustomScan::default());
    }

    /// Taking back comments out the one line, after a dated copy; the rest
    /// of the file stays byte for byte; a setting set twice, or on a line
    /// shared with other text, isn't touched; the copy never overwrites.
    #[test]
    fn taking_back_comments_out_only_the_named_line() {
        let dir = crate::testing::test_dir("pointing-take-back");
        let text = "hl.config({\n    input = {\n        follow_mouse = 2,\n        mouse_refocus = false,\n    },\n})\n";
        write(dir.path(), "custom.lua", text);
        let keys = vec!["input.follow_mouse".to_string()];
        let done = take_back(QA, dir.path(), &keys, "2026-10-15-024100").expect("taken back");
        assert_eq!(done.line, 2);
        assert_eq!(std::fs::read_to_string(&done.copy).unwrap(), text);
        assert!(done.copy.ends_with("custom.lua.2026-10-15-024100.bak"));
        assert_eq!(
            std::fs::read_to_string(dir.path().join("custom.lua")).unwrap(),
            "hl.config({\n    input = {\n        -- follow_mouse = 2,\n        mouse_refocus = false,\n    },\n})\n"
        );
        let after = scan(dir.path());
        assert_eq!(after.file_setting(&keys), None);
        assert!(after
            .file_setting(&["input.mouse_refocus".to_string()])
            .is_some());
        // Again: nothing sets it any more.
        assert_eq!(
            take_back(QA, dir.path(), &keys, "2026-10-15-024200"),
            Err(TakeBackError::NoLine)
        );
        // Set twice: untouched.
        let twice = "hl.config({ input = {\n    sensitivity = 1,\n} })\nhl.config({\n    input = {\n        sensitivity = 0.5,\n    },\n})\n";
        write(dir.path(), "custom.lua", twice);
        let keys = vec!["input.sensitivity".to_string()];
        assert_eq!(
            take_back(QA, dir.path(), &keys, "x"),
            Err(TakeBackError::NoLine)
        );
        assert_eq!(
            std::fs::read_to_string(dir.path().join("custom.lua")).unwrap(),
            twice
        );
        // A copy of that name already there: nothing written.
        let once = "hl.config({\n    input = {\n        sensitivity = 1,\n    },\n})\n";
        write(dir.path(), "custom.lua", once);
        write(dir.path(), "custom.lua.y.bak", "older");
        assert!(matches!(
            take_back(QA, dir.path(), &keys, "y"),
            Err(TakeBackError::Write(_))
        ));
        assert_eq!(
            std::fs::read_to_string(dir.path().join("custom.lua")).unwrap(),
            once
        );
        assert_eq!(
            std::fs::read_to_string(dir.path().join("custom.lua.y.bak")).unwrap(),
            "older"
        );
        // Refused by the writer: nothing at all.
        assert!(take_back(FileWriter::Refuse, dir.path(), &keys, "z").is_err());
        assert!(!dir.path().join("custom.lua.z.bak").exists());
        assert_eq!(
            std::fs::read_to_string(dir.path().join("custom.lua")).unwrap(),
            once
        );
    }

    /// The line commented is the one of the text copied and rewritten: the
    /// file the first read saw was another (here, the line that sets the
    /// field was higher), so that read's line number must never be used.
    #[test]
    fn a_file_changed_between_two_reads_never_has_another_line_commented() {
        let dir = crate::testing::test_dir("pointing-take-back-changed");
        let keys = vec!["input.follow_mouse".to_string()];
        // What the first read saw: the setting on line 2 (from 0).
        let stale = "hl.config({\n    input = {\n        follow_mouse = 2,\n        mouse_refocus = false,\n    },\n})\n";
        // What is on disk when it is copied: two lines were added above.
        let now = "-- mine\nlocal a = 1\nhl.config({\n    input = {\n        follow_mouse = 2,\n        mouse_refocus = false,\n    },\n})\n";
        write(dir.path(), "custom.lua", now);
        let mut first = true;
        let done = take_back_reading(QA, dir.path(), &keys, "s", &mut |file| {
            if file == "custom.lua" && std::mem::take(&mut first) {
                Some(stale.as_bytes().to_vec())
            } else {
                read_bounded(&dir.path().join(file))
            }
        })
        .expect("taken back");
        assert_eq!(done.line, 4, "the line of the text rewritten, not 2");
        assert_eq!(
            std::fs::read_to_string(dir.path().join("custom.lua")).unwrap(),
            now.replace("        follow_mouse = 2,", "        -- follow_mouse = 2,")
        );
        assert_eq!(std::fs::read_to_string(&done.copy).unwrap(), now);

        // Changed so that the setting is no more there: nothing written.
        let gone = "hl.config({\n    input = {\n        mouse_refocus = false,\n    },\n})\n";
        write(dir.path(), "custom.lua", gone);
        let mut first = true;
        let result = take_back_reading(QA, dir.path(), &keys, "t", &mut |file| {
            if file == "custom.lua" && std::mem::take(&mut first) {
                Some(stale.as_bytes().to_vec())
            } else {
                read_bounded(&dir.path().join(file))
            }
        });
        assert_eq!(result, Err(TakeBackError::NoLine));
        assert!(!dir.path().join("custom.lua.t.bak").exists());
        assert_eq!(
            std::fs::read_to_string(dir.path().join("custom.lua")).unwrap(),
            gone
        );
    }

    /// The file is read again within the scan's bound: one that grows past
    /// it between the scan and that re-read gets nothing written, no copy.
    #[test]
    fn a_file_grown_past_the_bound_since_the_scan_is_left_alone() {
        let dir = crate::testing::test_dir("pointing-take-back-grown");
        let keys = vec!["input.follow_mouse".to_string()];
        let text = "hl.config({\n    input = {\n        follow_mouse = 2,\n    },\n})\n";
        write(dir.path(), "custom.lua", text);
        let mut reads = 0;
        let result = take_back_reading(QA, dir.path(), &keys, "g", &mut |file| {
            if file != "custom.lua" {
                return read_bounded(&dir.path().join(file));
            }
            reads += 1;
            if reads == 1 {
                // The scan sees the file as it is.
                read_bounded(&dir.path().join(file))
            } else {
                // The re-read finds it grown past the bound (a bounded
                // read is at most one byte over).
                Some(vec![b'-'; MAX_BYTES + 1])
            }
        });
        assert_eq!(result, Err(TakeBackError::NoLine));
        assert_eq!(reads, 2, "scan, then the re-read");
        assert!(!dir.path().join("custom.lua.g.bak").exists());
        assert_eq!(
            std::fs::read_to_string(dir.path().join("custom.lua")).unwrap(),
            text
        );
        // The same file, still within the bound, is taken back.
        let done = take_back(QA, dir.path(), &keys, "h").expect("taken back");
        assert_eq!(std::fs::read_to_string(done.copy).unwrap(), text);
    }

    /// A line with a comment on it is never taken back: nothing written,
    /// no copy. After `-- `, a long comment's opener (`--[[`, `--[=[`) would
    /// open nothing, and the lines it hides would become code; the end of
    /// one before the field (`]]`) would leave the field as code; a plain
    /// comment is refused as well.
    #[test]
    fn a_line_with_a_comment_is_never_taken_back() {
        let dir = crate::testing::test_dir("pointing-take-back-comment");
        let keys = vec!["input.follow_mouse".to_string()];
        for text in [
            "hl.config({\n    input = {\n        follow_mouse = 2, --[[\n        mouse_refocus = false,\n        ]]\n    },\n})\n",
            "hl.config({\n    input = {\n        follow_mouse = 2, --[=[\n        mouse_refocus = false,\n        ]=]\n    },\n})\n",
            "hl.config({\n    input = {\n        follow_mouse = 2 --[[ a ]]\n    },\n})\n",
            "hl.config({\n    input = {\n        follow_mouse = 2, -- mine\n    },\n})\n",
            "hl.config({\n    input = { --[[\n        ]] follow_mouse = 2,\n    },\n})\n",
            "hl.config({\n    input = {\n        --[[ a ]] follow_mouse = 2,\n    },\n})\n",
        ] {
            write(dir.path(), "custom.lua", text);
            let found = scan(dir.path());
            assert!(found.file_setting(&keys).is_some(), "{text}");
            assert_eq!(found.line_setting(&keys), None, "{text}");
            assert_eq!(
                take_back(QA, dir.path(), &keys, "c"),
                Err(TakeBackError::NoLine),
                "{text}"
            );
            assert!(!dir.path().join("custom.lua.c.bak").exists(), "{text}");
            assert_eq!(
                std::fs::read_to_string(dir.path().join("custom.lua")).unwrap(),
                text
            );
        }
    }

    /// A value that isn't a literal, or a line shared with another field,
    /// has no line to take back.
    #[test]
    fn only_a_literal_alone_on_its_line_can_be_taken_back() {
        let dir = tempfile::tempdir().unwrap();
        for (key, text, line) in [
            ("input.sensitivity", "hl.config({\n    input = {\n        sensitivity = -0.5,\n    },\n})\n", Some(2)),
            ("input.accel_profile", "hl.config({\n    input = {\n        accel_profile = \"flat\";\n    },\n})\n", Some(2)),
            ("input.accel_profile", "hl.config({\n    input = {\n        accel_profile = \"a--b\",\t\r\n    },\n})\n", Some(2)),
            ("input.accel_profile", "hl.config({\n    input = {\n        accel_profile = [[--[[]],\n    },\n})\n", Some(2)),
            ("input.sensitivity", "hl.config({\n    input = {\n        sensitivity = x + 1,\n    },\n})\n", None),
            ("input.sensitivity", "hl.config({\n    input = {\n        sensitivity = 1, left_handed = true,\n    },\n})\n", None),
            ("input.sensitivity", "hl.config({ input = { sensitivity = 1 } })\n", None),
            ("input.sensitivity", "hl.config({\n    input = {\n        sensitivity =\n            1,\n    },\n})\n", None),
        ] {
            write(dir.path(), "custom.lua", text);
            let keys = vec![key.to_string()];
            assert_eq!(scan(dir.path()).line_setting(&keys).map(|(_, l)| l), line, "{text}");
        }
    }
}
