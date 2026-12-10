//! The special workspaces as the two generated files hold them: the
//! `special-workspaces` store read through the format's own rules (the
//! Hyprnux base's `special_workspaces` consumer in
//! `hyprnux-configs/hyprland/lib/consumers.lua`, its cases in
//! `hyprnux-configs/docs/special-workspaces-vectors.json`).
//!
//! The twin of Settings' `src/special_workspaces/model.rs`, copied
//! whole: Settings still writes the catalog and shows the page from it.
//! Both copies are held by the same cases, `docs/special-workspaces-vectors.json`,
//! `special-workspaces-json-vectors.json` and
//! `special-workspaces-launch-vectors.json` of hyprnux-configs: a change
//! to one copy is made to the other in the same commit.
//!
//! The store keys each workspace by its Hyprland name (the key Settings
//! made once, from the first name typed, which never changes) and keeps
//! the name the person sees and edits in the entry's own `name` field: the
//! base's `label`. So the files say `name = <key>` and
//! `label = <the name field>`.
//!
//! [`Model::from_store`] keeps only what the base accepts: a workspace
//! whose name it refuses is left out, and so is any field it would
//! refuse (a label, a layout, an opacity, a command, a window class).
//!
//! A workspace starts, when it opens empty, its `apps` (desktop-file ids,
//! in their order, each once) then its `launch` (the command typed in its
//! field): [`Workspace::commands`], each app as the words its `Exec=`
//! runs, at most [`LAUNCH_MAX`] in all. `launch` is read as the base reads
//! it: one command (a list of words), or a list of 1 to [`LAUNCH_MAX`]
//! commands (a file written by hand); one bad command, or more than
//! [`LAUNCH_MAX`], and none of it is kept. A store from before the app
//! list has only `launch`, the one command it always held, and stays as
//! it is (nothing to migrate: `launch` keeps its shape).
//! It is stricter than the base in two ways only: a text with any control
//! character (Unicode's, not only ASCII's) is left out, so none can reach
//! either file, and so is a label of only whitespace, which counts as
//! empty. A workspace's shown label is then the base's own: its label
//! when kept, else its name.

use std::collections::BTreeSet;

use serde_json::Value;

/// The format version both files carry (the store pins it too).
pub const VERSION: u64 = 1;

/// Hyprland's special workspace ids leave room for this many.
pub const MAX_WORKSPACES: usize = 97;

/// A name's longest length, in bytes (ASCII only).
pub const NAME_MAX: usize = 24;

/// A label's longest length, in characters.
pub const LABEL_MAX: usize = 40;

/// The store field holding a workspace's shown name (the base's `label`).
pub const SHOWN_NAME: &str = "name";

/// The most commands a workspace starts (the base refuses more).
pub const LAUNCH_MAX: usize = 8;

/// The name Hyprland keeps for its own special workspace.
const RESERVED_NAME: &str = "special";

/// The open and close animations, one for every workspace.
pub const ANIMATIONS: [&str; 5] = ["bottom", "top", "left", "right", "fade"];

/// The widest margin, and the widest pair on one axis, in %.
const MARGIN_MAX: f64 = 90.0;

/// The opacity's range, in %.
const OPACITY_MIN: f64 = 30.0;
const OPACITY_MAX: f64 = 100.0;

/// How a workspace fills the screen it opens on.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Layout {
    /// The whole screen.
    Full,
    /// The screen minus its [`Margins`].
    Margins,
}

impl Layout {
    /// The word both the store and the base use.
    pub fn word(self) -> &'static str {
        match self {
            Self::Full => "full",
            Self::Margins => "margins",
        }
    }
}

/// A [`Layout::Margins`] workspace's margins, in % of the screen's height
/// (top, bottom) and width (left, right): each 0 to 90 in steps of 0.5, at
/// most 90 on each axis.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Margins {
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
    pub left: f64,
}

/// One workspace, every field one the base accepts.
#[derive(Debug, Clone, PartialEq)]
pub struct Workspace {
    /// Its key in the store: Hyprland's name for it.
    pub name: String,
    /// The store's `name` field: what it is called on screen.
    pub label: Option<String>,
    /// `None`: none stored (the base reads it as [`Layout::Full`]), or one
    /// left out.
    pub layout: Option<Layout>,
    /// Only with [`Layout::Margins`], and always with it.
    pub margins: Option<Margins>,
    /// 30 to 100.
    pub opacity: Option<u8>,
    /// The apps it starts when it opens empty, in order: desktop-file ids
    /// as the store lists them (text with no control character), each
    /// once.
    pub apps: Vec<String>,
    /// The commands started after the apps, each the program and its
    /// arguments: the store's `launch`, one command or several; empty for
    /// none.
    pub launch: Vec<Vec<String>>,
    /// Window classes that always open in it, as written; empty for none.
    pub always: Vec<String>,
}

impl Workspace {
    /// What the workspace is called on screen: its label, else its name
    /// (the base's own fallback).
    pub fn shown_label(&self) -> &str {
        self.label.as_deref().unwrap_or(&self.name)
    }

    /// What it starts when it opens empty, in order: each app's words
    /// (`words_of` its desktop-file id: `None` for one that isn't
    /// installed or can't be run, left out), then `launch`, the first
    /// [`LAUNCH_MAX`] only. Only commands the base takes: an app's words
    /// go through the rule `launch` is read with.
    pub fn commands(&self, words_of: &dyn Fn(&str) -> Option<Vec<String>>) -> Vec<Vec<String>> {
        self.apps
            .iter()
            .filter_map(|id| words_of(id))
            .filter(|words| valid_command(words))
            .chain(self.launch.iter().cloned())
            .take(LAUNCH_MAX)
            .collect()
    }
}

/// What both generated files say.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Model {
    pub animation: Option<&'static str>,
    /// Sorted by name, at most [`MAX_WORKSPACES`].
    pub workspaces: Vec<Workspace>,
}

impl Model {
    /// The store's content (its whole object: `version`, `animation`,
    /// `workspaces`). `None` when it holds another `version` (a newer
    /// format): nothing is generated from it, the files are left as they
    /// are. No `version` reads as this one (a file never saved yet).
    pub fn from_store(root: &Value) -> Option<Self> {
        match root.get("version") {
            None | Some(Value::Null) => {}
            Some(version) if version.as_u64() == Some(VERSION) => {}
            Some(_) => return None,
        }
        let animation = root
            .get("animation")
            .and_then(Value::as_str)
            .and_then(|word| ANIMATIONS.iter().find(|known| **known == word).copied());
        let mut workspaces: Vec<Workspace> = root
            .get("workspaces")
            .and_then(Value::as_object)
            .map(|entries| {
                entries
                    .iter()
                    .filter(|(name, _)| valid_name(name))
                    .filter_map(|(name, entry)| workspace(name, entry.as_object()?))
                    .collect()
            })
            .unwrap_or_default();
        workspaces.sort_by(|a, b| a.name.cmp(&b.name));
        workspaces.truncate(MAX_WORKSPACES);
        Some(Self {
            animation,
            workspaces,
        })
    }

    /// Nothing to say: no animation, no workspace.
    pub fn is_empty(&self) -> bool {
        self.animation.is_none() && self.workspaces.is_empty()
    }

    /// A workspace lists an app: its commands need the app catalog.
    pub fn lists_apps(&self) -> bool {
        self.workspaces.iter().any(|w| !w.apps.is_empty())
    }

    /// Every workspace's name.
    pub fn names(&self) -> BTreeSet<String> {
        self.workspaces.iter().map(|w| w.name.clone()).collect()
    }
}

/// A name the base takes: 1 to [`NAME_MAX`] of `a-z`, `0-9` and `-`,
/// starting with a letter, not `special`.
pub fn valid_name(name: &str) -> bool {
    let mut chars = name.chars();
    name.len() <= NAME_MAX
        && chars.next().is_some_and(|c| c.is_ascii_lowercase())
        && chars.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-')
        && name != RESERVED_NAME
}

/// A label kept: 1 to [`LABEL_MAX`] characters, none a control character,
/// not only whitespace (trimmed only to test: a kept label is as stored).
pub fn valid_label(label: &str) -> bool {
    !label.trim().is_empty() && label.chars().count() <= LABEL_MAX && !has_control(label)
}

/// Any control character, ASCII's or Unicode's.
pub fn has_control(text: &str) -> bool {
    text.chars().any(char::is_control)
}

/// One stored workspace, each field kept only when the base takes it; its
/// `name` field is the base's `label`.
fn workspace(name: &str, entry: &serde_json::Map<String, Value>) -> Option<Workspace> {
    let label = entry
        .get(SHOWN_NAME)
        .and_then(Value::as_str)
        .filter(|label| valid_label(label))
        .map(str::to_string);
    let mut layout = match entry.get("layout").and_then(Value::as_str) {
        Some("full") => Some(Layout::Full),
        Some("margins") => Some(Layout::Margins),
        _ => None,
    };
    let margins = match layout {
        Some(Layout::Margins) => entry.get("margins").and_then(margins),
        _ => None,
    };
    // Margins the base would refuse: the workspace falls back to the whole
    // screen rather than carry a layout with no margins.
    if layout == Some(Layout::Margins) && margins.is_none() {
        layout = None;
    }
    Some(Workspace {
        name: name.to_string(),
        label,
        layout,
        margins,
        opacity: entry.get("opacity").and_then(opacity),
        apps: entry.get("apps").map(apps).unwrap_or_default(),
        launch: entry.get("launch").map(launch).unwrap_or_default(),
        always: entry.get("always").map(always).unwrap_or_default(),
    })
}

/// The four margins, each 0 to 90 in steps of 0.5, at most 90 on each
/// axis, and no other key (the base refuses one).
fn margins(value: &Value) -> Option<Margins> {
    let sides = ["top", "right", "bottom", "left"];
    if !value
        .as_object()?
        .keys()
        .all(|key| sides.contains(&key.as_str()))
    {
        return None;
    }
    let side = |name: &str| {
        let v = value.get(name)?.as_f64()?;
        ((0.0..=MARGIN_MAX).contains(&v) && (v * 2.0).fract() == 0.0).then_some(v)
    };
    let margins = Margins {
        top: side("top")?,
        right: side("right")?,
        bottom: side("bottom")?,
        left: side("left")?,
    };
    (margins.top + margins.bottom <= MARGIN_MAX && margins.left + margins.right <= MARGIN_MAX)
        .then_some(margins)
}

/// A whole number from 30 to 100.
fn opacity(value: &Value) -> Option<u8> {
    let v = value.as_f64()?;
    ((OPACITY_MIN..=OPACITY_MAX).contains(&v) && v.fract() == 0.0).then_some(v as u8)
}

/// The commands the base takes from `launch`: one command (a list of
/// words), or a list of 1 to [`LAUNCH_MAX`] commands, a list being one
/// when its first item is. Any bad command, or too many, and none: the
/// base starts none of them either. `null` (an empty field) or anything
/// else: none.
fn launch(value: &Value) -> Vec<Vec<String>> {
    let Some(items) = value.as_array() else {
        return Vec::new();
    };
    let commands: Option<Vec<Vec<String>>> = match items.first() {
        Some(Value::Array(_)) if items.len() <= LAUNCH_MAX => items.iter().map(command).collect(),
        Some(Value::Array(_)) => None,
        _ => command(value).map(|words| vec![words]),
    };
    commands.unwrap_or_default()
}

/// One command the base takes (see [`valid_command`]): a list of words.
fn command(value: &Value) -> Option<Vec<String>> {
    let words: Vec<String> = value
        .as_array()?
        .iter()
        .map(|word| word.as_str().map(str::to_string))
        .collect::<Option<_>>()?;
    valid_command(&words).then_some(words)
}

/// A command the base takes: words with no control character, the first
/// one not empty and in one piece (no space).
pub fn valid_command(words: &[String]) -> bool {
    words.first().is_some_and(|program| {
        !program.is_empty()
            && !program.chars().any(char::is_whitespace)
            && !words.iter().any(|word| has_control(word))
    })
}

/// The desktop-file ids, in their order, each once (its first place
/// kept): text, not empty, no control character; anything that isn't a
/// list: none.
fn apps(value: &Value) -> Vec<String> {
    let mut ids: Vec<String> = Vec::new();
    for id in value
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
    {
        if !id.is_empty() && !has_control(id) && !ids.iter().any(|kept| kept == id) {
            ids.push(id.to_string());
        }
    }
    ids
}

/// The classes the base takes (not empty, not `.*`, no control
/// character), in their order; anything that isn't a list: none.
fn always(value: &Value) -> Vec<String> {
    value
        .as_array()
        .map(|classes| {
            classes
                .iter()
                .filter_map(Value::as_str)
                .filter(|class| !class.is_empty() && *class != ".*" && !has_control(class))
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default()
}
